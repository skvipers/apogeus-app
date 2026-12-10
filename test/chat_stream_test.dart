import 'dart:io';

import 'package:apogeus_app/chat_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:apogeus_app/omi_avatar.dart';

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

  testWidgets('typing sheet advances every 140 ms and freezes on frame one for reduced motion', (tester) async {
    Widget avatar(bool still) => MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: const Center(child: OmiTypingAvatar(height: 36)),
    );
    AlignmentGeometry position() => tester.widget<OverflowBox>(find.byType(OverflowBox)).alignment;
    await tester.pumpWidget(avatar(false));
    expect(position(), Alignment.topLeft);
    await tester.pump(const Duration(milliseconds: 141));
    expect(position(), isNot(Alignment.topLeft));
    await tester.pump(const Duration(milliseconds: 1539));
    expect(position(), Alignment.topLeft);
    await tester.pumpWidget(avatar(true));
    await tester.pump(const Duration(milliseconds: 280));
    expect(position(), Alignment.topLeft);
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
