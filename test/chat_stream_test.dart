import 'dart:io';
import 'package:flutter_svg/flutter_svg.dart';

import 'package:apogeus_app/chat_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:apogeus_app/omi_avatar.dart';

String vectorAsset(WidgetTester tester) =>
    (tester.widget<SvgPicture>(find.byType(SvgPicture)).bytesLoader as SvgAssetLoader).assetName;

void main() {
  test('waiting ends on the first text, a completed empty reply or failure', () {
    final owner = {'role': 'owner', 'origin': 'app', 'id': 'o', 'status': 'accepted'};
    final reply = {'role': 'assistant', 'reply_to': 'o', 'status': 'streaming', 'text': ''};
    expect(awaitingChatReply([reply, owner]), isTrue);
    expect(awaitingChatReply([{...reply, 'text': 'A'}, owner]), isFalse);
    expect(awaitingChatReply([{...reply, 'status': 'complete'}, owner]), isFalse);
    expect(awaitingChatReply([{...owner, 'status': 'failed'}]), isFalse);
    expect(awaitingChatReply([{...reply, 'reply_to': 'other', 'text': 'A'}, owner]), isTrue);
  });

  testWidgets('typing SVG advances every 140 ms and freezes on frame one for reduced motion', (tester) async {
    Widget avatar(bool still) => MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: const Center(child: OmiLiveAvatar(height: 36, typing: true)),
    );
    String position() => vectorAsset(tester);
    await tester.pumpWidget(avatar(false));
    expect(position(), endsWith('_01.svg'));
    await tester.pump(const Duration(milliseconds: 141));
    expect(position(), isNot(endsWith('_01.svg')));
    await tester.pump(const Duration(milliseconds: 1539));
    expect(position(), endsWith('_01.svg'));
    await tester.pumpWidget(avatar(true));
    await tester.pump(const Duration(milliseconds: 280));
    expect(position(), endsWith('_01.svg'));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('idle variations play once; music and typing follow activity', (tester) async {
    Future<void> show({bool playing = false, bool typing = false, bool still = false, bool active = true}) =>
        tester.pumpWidget(MediaQuery(data: MediaQueryData(disableAnimations: still),
          child: Center(child: OmiLiveAvatar(height: 36, playing: playing, typing: typing, active: active))));
    String clip() => vectorAsset(tester).replaceFirst(RegExp(r'_\d{2}\.svg$'), '');
    String frame() => vectorAsset(tester);
    await show();
    expect(clip(), endsWith('omi_idle'));
    await tester.pump(const Duration(seconds: 7));
    expect(clip(), endsWith('omi_idle'));
    final sequences = <String>[];
    for (var i = 0; i < 420; i++) {
      await tester.pump(const Duration(milliseconds: 125));
      final asset = clip();
      if (sequences.isEmpty || sequences.last != asset) sequences.add(asset);
    }
    expect(sequences, contains('assets/omi/omi_idle_blink'));
    expect(sequences, contains('assets/omi/omi_idle_look'));
    for (var i = 0; i < sequences.length - 1; i++) {
      if (!sequences[i].endsWith('omi_idle')) {
        expect(sequences[i+1], 'assets/omi/omi_idle');
      }
    }
    await show(playing: true);
    expect(clip(), endsWith('omi_music'));
    await show(playing: true, typing: true);
    expect(clip(), endsWith('omi_typing'));
    await show(playing: true, still: true);
    await tester.pump(const Duration(milliseconds: 800));
    expect(frame(), endsWith('_01.svg'));
    expect(clip(), endsWith('omi_music'));
    await show(active: false);
    await tester.pump(const Duration(seconds: 50));
    expect(frame(), endsWith('_01.svg'));
    expect(clip(), endsWith('omi_idle'));
    await tester.pumpWidget(const SizedBox());
  });

  test(
      'a streamed message survives restart and reconciles with the final reply',
      () {
    final dir = Directory.systemTemp.createTempSync('apogeus-delta-');
    final uri = Uri.parse('http://127.0.0.1:8765/api/v1/');
    var store = ChatStore(dir, uri);
    try {
      store.select({
        'instance_id': 'i',
        'assistant_id': 'a',
        'account_id': 'u',
        'device_id': 'd',
        'conversation_id': 'c'
      });
      final draft = {
        'id': 'r',
        'role': 'assistant',
        'status': 'streaming',
        'text': ''
      };
      store.event({'cursor': '1', 'type': 'message.created', 'data': draft});
      final delta = {
        'cursor': '2',
        'type': 'message.delta',
        'data': {'id': 'r', 'delta': 'Hi'}
      };
      store.event(delta);
      store.close();
      store = ChatStore(dir, uri);
      store.event(delta);
      expect(store.current!['messages']['r']['text'], 'Hi');
      store.event({
        'cursor': '3',
        'type': 'message.updated',
        'data': {...draft, 'status': 'complete', 'text': 'Hello!'}
      });
      expect(store.current!['messages'].length, 1);
      expect(store.current!['messages']['r']['text'], 'Hello!');
    } finally {
      store.close();
      dir.deleteSync(recursive: true);
    }
  });
}
