import 'dart:io';

import 'package:apogeus_app/chat.dart';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/chat_store.dart';
import 'package:apogeus_app/music_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_reliability_test.dart' show FakeApi;
import 'music_player_test.dart' show FakeSpotify, firstUri, secondUri, playback;

const steps = [
  {'query': 'Tycho', 'comment': 'Первая история'},
  {'query': 'Missing', 'comment': 'Вторая история'},
  {'query': 'Second', 'comment': 'Третья история'},
];

Json guideMessage() => {
      'id': 'guide',
      'role': 'assistant',
      'seq': 1,
      'text': 'Экскурсия',
      'status': 'complete',
      'attachments': [],
      'action_ids': [],
      'cards': [
        {
          'type': 'music_player',
          'tracks': [],
          'spotify_client_id': 'configured',
          'guide': steps
        }
      ]
    };

void main() {
  testWidgets(
      'a skipped story stays hidden after restart until its track finishes on replay',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('apogeus-guide-replay-');
    final api = FakeApi()..accepted['guide'] = guideMessage();
    final draft = TextEditingController();

    Future<MusicSession> open(FakeSpotify service) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
        body: ChatScreen(draft: draft, api: api, storageDirectory: dir),
      )));
      await tester.pump();
      final session =
          tester.widget<MusicPanel>(find.byType(MusicPanel).first).session;
      session.spotify.dispose();
      session.spotify = service..token = 'session';
      session.spotifyClient = 'configured';
      return session;
    }

    Future<void> replay() async {
      final compositions = find.text('Композиции');
      await tester.ensureVisible(compositions);
      await tester.tap(compositions);
      await tester.pumpAndSettle();
      final start = find.text('Начать экскурсию сначала');
      await tester.ensureVisible(start);
      await tester.tap(start);
      await tester.pump();
    }

    const skipped = 'Пропущен трек «Missing»';
    try {
      final first = await open(FakeSpotify()..snapshot = playback(firstUri, 0));
      await replay();
      expect(find.text(skipped), findsOneWidget);
      expect(find.text('Вторая история'), findsNothing);
      first.readSnapshot(playback(firstUri, 100000));
      first.readSnapshot(playback(secondUri, 0));
      first.readSnapshot(playback(secondUri, 100000, playing: false));
      await tester.pump();
      expect(find.text('Первая история'), findsOneWidget);
      expect(find.text('Третья история'), findsOneWidget);
      expect(find.text('Вторая история'), findsNothing);
      await tester.pumpWidget(const SizedBox());

      final service = FakeSpotify()..snapshot = playback(firstUri, 0);
      service.catalog
        ..clear()
        ..['Missing'] = firstUri;
      final second = await open(service);
      expect(find.text(skipped), findsOneWidget);
      expect(find.text('Третья история'), findsOneWidget);
      expect(find.text('Вторая история'), findsNothing);
      await replay();
      second.readSnapshot(playback(firstUri, 100000, playing: false));
      await tester.pump();
      expect(find.text(skipped), findsNothing);
      expect(find.text('Пропущен трек «Tycho»'), findsOneWidget);
      expect(find.text('Пропущен трек «Second»'), findsOneWidget);
      for (final step in steps) {
        expect(find.text(step['comment']!), findsOneWidget);
      }
    } finally {
      await tester.pumpWidget(const SizedBox());
      draft.dispose();
      api.client.close();
      dir.deleteSync(recursive: true);
    }
  });

  test(
      'legacy progress survives new outcomes and a changed card rejects stale updates',
      () async {
    final dir = Directory.systemTemp.createTempSync('apogeus-guide-cache-');
    final api = FakeApi();
    final store = ChatStore(dir, api.base);
    try {
      final account = await api.get('session');
      store.select(account);
      store.edit((s) {
        s['messages']['guide'] = guideMessage();
        s['musicGuides'] = {'guide': 0};
      });
      expect(store.recordGuideOutcome('guide', 2, steps[2], GuideOutcome.heard),
          isTrue);
      expect(store.guideProgress('guide', 0, steps[0]),
          (heard: true, skipped: false));
      expect(store.guideProgress('guide', 1, steps[1]),
          (heard: false, skipped: false));
      expect(store.guideProgress('guide', 2, steps[2]),
          (heard: true, skipped: false));

      final replacement = {'query': 'Changed', 'comment': 'Новая история'};
      store.edit(
          (s) => s['messages']['guide']['cards'][0]['guide'][2] = replacement);
      expect(
          store.recordGuideOutcome('guide', 2, steps[2], GuideOutcome.skipped),
          isFalse);
      expect(store.guideProgress('guide', 2, replacement),
          (heard: false, skipped: false));
      store.select({...account, 'account_id': 'other'});
      expect(store.guideProgress('guide', 0, steps[0]),
          (heard: false, skipped: false));
    } finally {
      store.close();
      api.client.close();
      dir.deleteSync(recursive: true);
    }
  });
}
