import 'dart:async';
import 'dart:io';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/appearance.dart';
import 'package:apogeus_app/chat_store.dart';
import 'package:apogeus_app/music_library.dart';
import 'package:apogeus_app/music_player.dart';
import 'package:apogeus_app/onboarding_modules.dart';
import 'package:apogeus_app/spotify_connect.dart';
import 'package:apogeus_app/ui_strings.dart';
import 'package:apogeus_app/chat.dart';
import 'chat_reliability_test.dart' show FakeApi;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class AudioClient extends LocalChannelClient {
  AudioClient() : super(Uri.parse('http://127.0.0.1/'));
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      http.StreamedResponse(Stream.value(surfaceNoise()), 200);
}

class AudioApi extends ChatApi {
  final audioClient = AudioClient();
  @override
  LocalChannelClient get client => audioClient;
}

const firstUri = 'spotify:track:0000000000000000000000';
const secondUri = 'spotify:track:1111111111111111111111';
const newYearGuide = [
  {'query': 'ABBA - Happy New Year', 'comment': 'История ABBA'},
  {'query': 'Qzvornik - Sleigh Clockwork RZ9V4P', 'comment': 'Вымышленная история'},
  {'query': 'Wham! - Last Christmas', 'comment': 'История Wham!'},
];

Map<String, dynamic> playback(String uri, int progress, {bool playing = true}) => {
  'device': {'id': 'one'},
  'item': {'name': uri, 'uri': uri, 'duration_ms': 100000},
  'progress_ms': progress,
  'is_playing': playing,
};

class FakeSpotify extends SpotifyConnect {
  final catalog = {'Tycho': firstUri, 'Second': secondUri};
  final searches = <String>[];
  String? failedQuery;
  @override
  Future<String?> findTrack(String id, String query) async {
    searches.add(query);
    if (query == failedQuery) throw StateError('Поиск Spotify недоступен.');
    return catalog[query];
  }
  final commands = <String>[];
  Completer<void>? pauseReply;
  Map? snapshot;
  Map<String, dynamic>? playBody;
  @override
  Future<dynamic> player(String id, String method, String action,
      {String? device,
      Map<String, dynamic>? body,
      Map<String, String>? parameters,
      bool interactive = false}) async {
    if (action == 'devices') {
      if (interactive) token = 'session';
      return {
        'devices': [
          {'id': 'one', 'name': 'Kitchen', 'is_active': true}
        ]
      };
    }
    if (method == 'GET') {
      return snapshot ?? {
        'device': {'id': 'one'},
        'item': {
          'name': 'A Walk',
          'artists': [
            {'name': 'Tycho'}
          ]
        },
        'is_playing': true
      };
    }
    commands.add('$method $action $device');
    if (action == 'shuffle') snapshot?['shuffle_state'] = parameters?['state'] == 'true';
    if (action == 'play') playBody = body;
    if (action == 'pause') await pauseReply?.future;
    return null;
  }
}

MusicSession connectedGuide(FakeSpotify service) {
  final session = MusicSession(ChatApi());
  session.spotify.dispose();
  session.spotify = service..token = 'session';
  session.spotifyClient = 'configured';
  return session;
}

void main() {
  testWidgets('a connected folder goes straight into the player queue without picking files', (tester) async {
    uiLanguage.value = 'en';
    addTearDown(() => uiLanguage.value = 'ru');
    final dir = Directory.systemTemp.createTempSync('music-queue-');
    final album = Directory('${dir.path}/Album')..createSync();
    File('${album.path}/a.WAV').writeAsBytesSync([1]);
    Directory('${album.path}/Disc 2').createSync();
    File('${album.path}/Disc 2/b.flac').writeAsBytesSync([2]);
    File('${album.path}/empty.mp3').createSync();
    File('${album.path}/notes.txt').writeAsStringSync('notes');
    final api = FakeApi();
    final store = ChatStore(dir, api.base)..select({'account_id': 'owner', 'device_id': 'dev'});
    store.edit((data) => data['musicFolders'] = [{'id': 'album', 'path': album.path}]);
    final library = _NoopMusicLibrary(api)..attach(store);
    final session = MusicSession(api);
    try {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body:
        MusicPanel(session: session, id: 'player', tracks: const []))));
      await tester.tap(find.byTooltip('Play'));
      await tester.pumpAndSettle();
      final add = find.byTooltip('Add folder to queue');
      expect(tester.getCenter(add).dx, lessThan(tester.getCenter(find.byTooltip('Remove folder')).dx));
      Future<void> tapFolder() async {
        await tester.runAsync(() async {
          await tester.tap(add);
          for (var i = 0; i < 100; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
            await tester.pump();
            if (tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.playlist_add)).onPressed != null) break;
          }
        });
        await tester.pumpAndSettle();
      }
      await tapFolder();
      expect(find.text('Added to queue: 2'), findsOneWidget);
      expect(session.queue.map((track) => track['title']), unorderedEquals(['a', 'b']));
      expect(session.card, 'player');
      expect(session.playing, isFalse);
      session.index = 1;
      final selected = session.queue[session.index];
      await tapFolder();
      expect(find.text('Tracks are already in the queue'), findsOneWidget);
      expect(session.queue.length, 2);
      expect(session.queue[session.index], same(selected));
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Queue'));
      await tester.pumpAndSettle();
      expect(find.byType(PopupMenuItem<int>), findsNWidgets(2));
    } finally {
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      library.dispose();
      store.close();
      api.client.close();
      dir.deleteSync(recursive: true);
    }
  });

  test('adding to an active queue preserves playback, index and existing tracks', () {
    final api = FakeApi();
    final session = MusicSession(api)..card = 'playing'..playing = true..index = 1;
    session.queue = [{'id': 'remote', 'title': 'Remote'}, {'local': 'old.wav', 'title': 'Old'}];
    final current = session.queue[1];
    final count = session.enqueueFolder('different-card', [], [
      {'local': 'old.wav', 'title': 'Old'}, {'local': 'new.wav', 'title': 'New'}
    ]);
    expect(count, 1);
    expect(session.queue.map((e) => e['title']), ['Remote', 'Old', 'New']);
    expect(session.queue[session.index], same(current));
    expect(session.card, 'playing');
    expect(session.playing, isTrue);
    expect(session.generation, 0);
    session.dispose();
    api.client.close();
  });

  testWidgets('a chat socket disconnect preserves the Spotify guide and its next cue', (tester) async {
    final dir = Directory.systemTemp.createTempSync('guide-offline-');
    final api = FakeApi(), draft = TextEditingController();
    api.accepted['m'] = {
      'id':'m', 'role':'assistant', 'seq':1, 'text':'Джаз', 'status':'complete',
      'attachments':[], 'action_ids':[], 'cards':[{'type':'music_player','tracks':[],
        'spotify_client_id':'configured', 'guide':[
          {'query':'Tycho','comment':'Первый комментарий'}, {'query':'Second','comment':'Второй комментарий'}]}]
    };
    try {
      await tester.pumpWidget(MaterialApp(home: Scaffold(
        body: ChatScreen(draft: draft, api: api, storageDirectory: dir))));
      await tester.pump();
      final session = tester.widget<MusicPanel>(find.byType(MusicPanel).first).session;
      final service = FakeSpotify()..token = 'session';
      session.spotify.dispose();
      session.spotify = service;
      session.spotifyClient = 'configured';
      service.snapshot = playback(firstUri, 0);
      await tester.ensureVisible(find.text('Композиции'));
      await tester.tap(find.text('Композиции'));
      await tester.pumpAndSettle();
      final replay = find.text('Начать экскурсию сначала');
      await tester.ensureVisible(replay);
      await tester.tap(replay);
      await tester.pump();
      expect(find.text('Первый комментарий'), findsNothing);
      await api.ws.close();
      await tester.pump();
      session.readSnapshot(playback(firstUri, 100000));
      session.readSnapshot(playback(secondUri, 0));
      await tester.pump();
      expect(find.text('Первый комментарий'), findsOneWidget);
      expect(find.text('Второй комментарий'), findsNothing);
      session.readSnapshot(playback(secondUri, 100000, playing: false));
      await tester.pump();
      expect(find.text('Второй комментарий'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      draft.dispose();
      api.client.close();
      dir.deleteSync(recursive:true);
    }
  });
  test('login resumes the pending guide once and starts an ordered queue at zero', () async {
    final s = MusicSession(ChatApi()), service = FakeSpotify();
    s.spotify.dispose();
    s.spotify = service;
    addTearDown(s.dispose);
    final steps = [
      {'query': 'Tycho', 'comment': 'First'}, {'query': 'Second', 'comment': 'Next'}
    ];
    service.snapshot = {'device': {'id': 'one'}, 'shuffle_state': true};
    Future<void>? resumed;
    s.onGuideConnected = (id) {
      expect(id, 'guide');
      resumed = s.startGuide(id, [], steps, 'configured', (_, __) {});
    };
    await s.startGuide('guide', [], steps, 'configured', (_, __) {});
    expect(service.commands, isEmpty);
    await s.connectSpotify('other', 'configured', []);
    expect(resumed, isNotNull);
    await resumed;
    expect(service.commands, ['PUT shuffle one', 'PUT play one']);
    expect(service.playBody, {'uris': ['spotify:track:0000000000000000000000',
      'spotify:track:1111111111111111111111'], 'position_ms': 0});
    expect(s.card, 'guide');
    await s.connectSpotify('other', 'configured', []);
    expect(service.commands.length, 2);
  });
  testWidgets('a five-minute pause releases the guide without revealing later cues', (tester) async {
    final session = MusicSession(ChatApi()), service = FakeSpotify();
    session.spotify.dispose();
    session.spotify = service;
    session.spotifyClient = 'configured';
    service.token = 'test';
    final first = {'uri': 'spotify:track:0000000000000000000000', 'name':'One', 'duration_ms':100000};
    final state = {'device': {'id': 'one'}, 'is_playing': true, 'item': first, 'progress_ms': 99000};
    service.snapshot = state;
    final lines = <String>[];
    try {
      await session.startGuide('m', [], [
        {'query':'Tycho','comment':'First'}, {'query':'Second','comment':'Next'}
      ], 'configured', (_, line) => lines.add(line));
      expect(lines, isEmpty);
      service.snapshot = {...state, 'is_playing':false};
      session.readSnapshot(service.snapshot);
      await tester.pump(const Duration(minutes:5, seconds:1));
      session.readSnapshot(state);
      session.readSnapshot({...state,'item':{...first,'uri':'spotify:track:1111111111111111111111'}});
      expect(lines, isEmpty);
    } finally {
      session.dispose();
    }
  });
  test('missing middle track preserves the queue and stories of both New Year songs', () async {
    final service = FakeSpotify()..snapshot = playback(firstUri, 0);
    service.catalog.addAll({
      'ABBA - Happy New Year': firstUri,
      'Wham! - Last Christmas': secondUri,
    });
    final session = connectedGuide(service);
    addTearDown(session.dispose);
    final skipped = <int>[], stories = <(int, String)>[];
    await session.startGuide('new-year', [], newYearGuide, 'configured',
      (i, story) => stories.add((i, story)), onSkipped: skipped.add);
    expect(service.searches, newYearGuide.map((step) => step['query']));
    expect(service.playBody, {'uris': [firstUri, secondUri], 'position_ms': 0});
    expect(skipped, [1]);
    expect(stories, isEmpty);
    session.readSnapshot(playback(firstUri, 99995));
    await Future<void>.delayed(const Duration(milliseconds: 15));
    session.readSnapshot(playback(secondUri, 10));
    expect(stories, [(0, 'История ABBA')]);
    session.readSnapshot(playback(secondUri, 99000, playing: false));
    session.readSnapshot(null);
    expect(stories, [(0, 'История ABBA')]);
    session.readSnapshot(playback(secondUri, 99000));
    final end = playback(secondUri, 100000, playing: false);
    session.readSnapshot(end);
    session.readSnapshot(end);
    expect(stories, [(0, 'История ABBA'), (2, 'История Wham!')]);
  });

  test('manual next cancels the guide before the pending story', () async {
    final service = FakeSpotify()..snapshot = playback(firstUri, 99000);
    final session = connectedGuide(service);
    addTearDown(session.dispose);
    final lines = <String>[];
    await session.startGuide('message', [], [
      {'query': 'Tycho', 'comment': 'First'}, {'query': 'Second', 'comment': 'Next'},
    ], 'configured', (_, line) => lines.add(line));
    await session.spotifyAction('next');
    session.readSnapshot(playback(secondUri, 0));
    session.readSnapshot(playback(secondUri, 100000, playing: false));
    expect(lines, isEmpty);
  });

  for (final (label, progress, expected) in [
    ('autoplay after the last song', 100000, [1]),
    ('external switch midway through the last song', 50000, <int>[]),
  ]) {
    test('$label resolves only a completed story', () async {
      final service = FakeSpotify()..snapshot = playback(secondUri, 0);
      final session = connectedGuide(service);
      addTearDown(session.dispose);
      final stories = <int>[];
      await session.startGuide('message', [], [
        {'query': 'missing', 'comment': 'Missing'},
        {'query': 'Second', 'comment': 'Second story'},
      ], 'configured', (index, _) => stories.add(index));
      expect(service.playBody?['uris'], [secondUri]);
      session.readSnapshot(playback(secondUri, progress));
      expect(stories, isEmpty);
      session.readSnapshot(playback('spotify:track:2222222222222222222222', 0));
      expect(stories, expected);
    });
  }

  test('an empty player confirms the last story only after its full duration was observed', () async {
    final service = FakeSpotify()..snapshot = playback(secondUri, 0);
    final session = connectedGuide(service);
    addTearDown(session.dispose);
    final stories = <int>[];
    await session.startGuide('message', [], [
      {'query': 'missing', 'comment': 'Missing'},
      {'query': 'Second', 'comment': 'Second story'},
    ], 'configured', (index, _) => stories.add(index));
    session.readSnapshot(playback(secondUri, 95000));
    session.readSnapshot(null);
    expect(stories, isEmpty);
    session.readSnapshot(playback(secondUri, 100000));
    expect(stories, isEmpty);
    session.readSnapshot(null);
    session.readSnapshot(null);
    expect(stories, [1]);
  });

  test('all songs unavailable leaves an actionable error and sends no play command', () async {
    final service = FakeSpotify();
    final session = connectedGuide(service);
    addTearDown(session.dispose);
    await session.startGuide('new-year', [], newYearGuide, 'configured',
      (_, __) => fail('An unavailable track cannot have a story'));
    expect(service.searches, hasLength(3));
    expect(service.commands, isEmpty);
    expect(session.error, isNotEmpty);
    expect(session.connectionErrorCard, 'new-year');
  });

  test('search failure is surfaced instead of classifying a song as missing', () async {
    final service = FakeSpotify()..failedQuery = newYearGuide[1]['query'];
    service.catalog['ABBA - Happy New Year'] = firstUri;
    final session = connectedGuide(service);
    addTearDown(session.dispose);
    final skipped = <int>[];
    await session.startGuide('new-year', [], newYearGuide, 'configured',
      (_, __) => fail('No playback occurred'), onSkipped: skipped.add);
    expect(skipped, isEmpty);
    expect(service.searches, newYearGuide.take(2).map((step) => step['query']));
    expect(session.error, 'Поиск Spotify недоступен.');
    expect(service.commands, isEmpty);
  });
  test('Spotify search plays only with a connected session and a match', () async {
    final session = MusicSession(ChatApi()), service = FakeSpotify();
    session.spotify.dispose();
    session.spotify = service;
    session.spotifyClient = 'configured';
    addTearDown(session.dispose);
    await session.playSpotifyQuery('m', 'configured', 'Tycho');
    expect(service.commands, isEmpty);
    service.token = 'test';
    await session.playSpotifyQuery('m', 'configured', 'missing');
    expect(service.commands, isEmpty);
    await session.playSpotifyQuery('m', 'configured', 'Tycho');
    expect(service.commands, contains('PUT play one'));
    expect(session.spotifyTitle, 'A Walk');
  });
  testWidgets('source selector keeps readable text after a theme switch',
      (tester) async {
    final session = MusicSession(ChatApi());
    addTearDown(session.dispose);
    for (final brightness in [Brightness.light, Brightness.dark]) {
      await tester.pumpWidget(MaterialApp(
        themeAnimationDuration: Duration.zero,
        theme: Appearance.current.build(brightness),
        home: Scaffold(body: MusicPanel(session: session, id: 'm', tracks: const [])),
      ));
      await tester.pumpAndSettle();
      final selector = tester.widget<DropdownButton<String>>(
          find.byType(DropdownButton<String>));
      final fg = selector.style!.color!.computeLuminance();
      final bg = selector.dropdownColor!.computeLuminance();
      final contrast = fg > bg ? (fg + .05)/(bg + .05) : (bg + .05)/(fg + .05);
      expect(contrast, greaterThanOrEqualTo(4.5));
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      expect(find.text('Spotify Connect').last.hitTestable(), findsOneWidget);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('Spotify uses the full card and compact transport',
      (tester) async {
    final session = MusicSession(ChatApi()), service = FakeSpotify();
    session.spotify.dispose();
    session.spotify = service;
    const tracks = [
      {'id': 'saved', 'title': 'Local track'}
    ];
    Widget panel(bool compact) => MaterialApp(
        home: Scaffold(
            body: MusicPanel(
                session: session,
                id: 'msg',
                tracks: tracks,
                spotifyClientId: 'id',
                compact: compact)));
    await tester.pumpWidget(panel(false));
    await tester.tap(find.text('Моя музыка'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spotify Connect').last);
    await tester.pumpAndSettle();
    expect(find.text('Tycho'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Виниловый звук'), findsNothing);
    await tester.pumpWidget(panel(true));
    expect(find.text('A Walk'), findsOneWidget);
    await tester.tap(find.byTooltip('Пауза'));
    await tester.pump();
    await tester.tap(find.byTooltip('Следующий'));
    await tester.pump();
    expect(service.commands, ['PUT pause one', 'POST next one']);
    await tester.pumpWidget(panel(false));
    await tester.tap(find.text('Spotify Connect').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Моя музыка').last);
    await tester.pumpAndSettle();
    expect(find.text('Local track'), findsOneWidget);
    expect(find.text('Виниловый звук'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets('switches to local music before Spotify rejects pause',
      (tester) async {
    final session = MusicSession(ChatApi()), service = FakeSpotify();
    session.spotify.dispose();
    session.spotify = service;
    const tracks = [
      {'id': 'saved', 'title': 'Local track'}
    ];
    await session.connectSpotify('msg', 'id', tracks);
    service.pauseReply = Completer<void>();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: MusicPanel(session: session, id: 'msg', tracks: tracks))));
    await tester.tap(find.text('Spotify Connect').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Моя музыка').last);
    await tester.pumpAndSettle();
    expect(session.spotifyDevice, isNull);
    expect(find.text('Local track'), findsOneWidget);
    expect(service.commands, ['PUT pause one']);
    service.pauseReply!.completeError(StateError('Spotify 403 Premium'));
    await tester.pumpAndSettle();
    expect(find.text('Виниловый звук'), findsOneWidget);
    expect(session.card, 'msg');
    expect(session.error, isNull);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  test('remote cards can reference only server track identifiers', () {
    final key = 'a' * 64;
    expect(
        musicTracks([
          {'id': key, 'title': 'Calm', 'local': 'private.wav'},
          {'id': '../file', 'title': 'x'}
        ]),
        [
          {'id': key, 'title': 'Calm', 'album': null}
        ]);
  });

  testWidgets('opening a historical record leaves audio stopped',
      (tester) async {
    final session = MusicSession(ChatApi());
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 320,
                child: MusicPanel(session: session, id: 'old', tracks: const [
                  {'id': 'old', 'title': 'Calm'}
                ])))));
    expect(find.text('Calm'), findsOneWidget);
    expect(find.byTooltip('Включить'), findsOneWidget);
    expect(session.card, isNull);
    await tester.tap(find.text('Виниловый звук'));
    await tester.pump();
    expect(session.vinyl, isTrue);
    expect(session.playing, isFalse);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets('active record docks only while outside the chat viewport',
      (tester) async {
    final api = FakeApi(), draft = TextEditingController();
    final dir = Directory.systemTemp.createTempSync('music-dock-');
    for (var i = 1; i <= 35; i++) {
      api.accepted['m$i'] = {
        'id': 'm$i',
        'role': 'assistant',
        'seq': i,
        'text': 'Message $i',
        'attachments': [],
        'action_ids': [],
        'status': 'complete',
        if (i == 35)
          'cards': [
            {
              'type': 'music_player',
              'tracks': [
                {'id': 'a' * 64, 'title': 'Calm'}
              ]
            }
          ]
      };
    }
    try {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body:
                  ChatScreen(draft: draft, api: api, storageDirectory: dir))));
      await tester.pump();
      final full = tester.widget<MusicPanel>(find.byType(MusicPanel));
      full.session.queue = full.tracks;
      full.session.card = full.id;
      full.session.publish();
      await tester.pumpAndSettle();
      Finder mini() =>
          find.byWidgetPredicate((w) => w is MusicPanel && w.compact);
      expect(mini(), findsNothing);
      final scroll =
          tester.widget<ListView>(find.byType(ListView).first).controller!;
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(mini(), findsOneWidget);
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      expect(mini(), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox());
      api.client.close();
      draft.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  test('native engine plays, pauses, seeks and mixes surface noise', () async {
    final dir = await Directory.systemTemp.createTemp('apogeus-music-');
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            channel,
            (call) async =>
                call.method == 'getTemporaryDirectory' ? dir.path : null);
    final file = File('${dir.path}/test.wav');
    await file.writeAsBytes(surfaceNoise());
    final session = MusicSession(AudioApi());
    try {
      session.start(
          'new',
          [
            {'local': file.path, 'title': 'Test'}
          ],
          0);
      await session.pending;
      expect(session.error, isNull);
      expect(session.playing, isTrue);
      session.pause();
      expect(session.engine.getPause(session.voice!), isTrue);
      session.vinyl = true;
      session.applyVinyl();
      expect(session.engine.getPause(session.surface!), isTrue);
      session.seek(500);
      session.pause();
      expect(session.engine.getPause(session.surface!), isFalse);
      expect(session.length.inMilliseconds, 3000);
      session.start(
          'shared',
          [
            {'id': 'a' * 64, 'title': 'Shared'}
          ],
          0);
      await session.pending;
      expect(session.error, isNull);
      expect(session.playing, isTrue);
      expect(session.length.inMilliseconds, 3000);
      final cache = session.download!;
      session.stop();
      await session.pending;
      expect(await cache.exists(), isFalse);

      final stories = <int>[];
      final finished = Completer<void>();
      await session.startGuide('local-guide', [
        {'local': file.path, 'title': 'First'},
        {'local': file.path, 'title': 'Second'},
      ], [
        {'query': 'First', 'comment': 'First story'},
        {'query': 'Second', 'comment': 'Second story'},
      ], '', (index, _) {
        stories.add(index);
        if (index == 1) finished.complete();
      });
      await session.pending;
      expect(stories, isEmpty);
      await finished.future.timeout(const Duration(seconds: 15));
      expect(stories, [0, 1]);
    } finally {
      session.dispose();
      await session.pending;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await dir.delete(recursive: true);
    }
  }, skip: Platform.environment['APOGEUS_AUDIO_TEST'] != '1');

  testWidgets(
      'music player localizes controls, vinyl, queue and errors across live RU/EN switches while keeping personal track names intact',
      (tester) async {
    addTearDown(() => uiLanguage.value = 'ru');
    final dir = Directory.systemTemp.createTempSync('music-i18n-');
    final api = FakeApi();
    final store = ChatStore(dir, api.base)
      ..select({'account_id': 'owner', 'device_id': 'dev-1'});
    final library = _NoopMusicLibrary(api)..attach(store);
    final session = MusicSession(api);
    final tracks = <Json>[
      {
        'id': 'a' * 64,
        'title': 'Музыка',
        'album': 'Виниловый вечер',
        'source': 'Ноутбук',
      },
      {
        'id': 'b' * 64,
        'title': 'Пауза',
        'album': 'Очередь',
      },
    ];
    try {
      session.card = 'card-1';
      session.queue = tracks;
      session.index = 0;

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 640,
            child: MusicPanel(session: session, id: 'card-1', tracks: tracks),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // RU assertions: UI chrome in Russian, personal track/album/source intact.
      expect(find.text('Моя музыка'), findsOneWidget);
      expect(find.text('Музыка'), findsOneWidget);
      expect(find.text('Виниловый вечер'), findsOneWidget);
      expect(find.text('Папка на устройстве «Ноутбук»'), findsOneWidget);
      expect(find.text('Виниловый звук'), findsOneWidget);
      expect(find.byTooltip('Включить'), findsOneWidget);
      expect(find.byTooltip('Предыдущий'), findsOneWidget);
      expect(find.byTooltip('Следующий'), findsOneWidget);
      expect(find.byTooltip('Вперемешку'), findsOneWidget);
      expect(find.byTooltip('Повтор очереди'), findsOneWidget);
      expect(find.byTooltip('Выбрать файлы'), findsOneWidget);
      expect(find.byTooltip('Музыкальные папки'), findsOneWidget);
      expect(find.byTooltip('В избранное'), findsOneWidget);
      expect(find.byTooltip('Другое устройство'), findsOneWidget);
      expect(find.byTooltip('Остановить'), findsOneWidget);
      expect(find.byTooltip('Очередь'), findsOneWidget);

      // Toggle favorite to check liked tooltip in RU, then switch to EN.
      await tester.tap(find.byTooltip('В избранное'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Убрать из избранного'), findsOneWidget);
      expect(find.byTooltip('Избранное'), findsOneWidget);

      // Trigger a parameterized Spotify error while in RU.
      final service = FakeSpotify()..token = 'session';
      session.spotify.dispose();
      session.spotify = service;
      session.spotifyClient = 'configured';
      await session.playSpotifyQuery('card-1', 'configured', 'Кино — Группа крови');
      await tester.pumpAndSettle();
      expect(
          find.text('В Spotify нет совпадения для «Кино — Группа крови».'),
          findsOneWidget);

      // Live switch RU -> EN without recreating the widget tree.
      uiLanguage.value = 'en';
      await tester.pumpAndSettle();

      expect(find.text('My Music'), findsOneWidget);
      expect(find.text('Vinyl sound'), findsOneWidget);
      expect(find.byTooltip('Play'), findsOneWidget);
      expect(find.byTooltip('Enable'), findsNothing);
      expect(find.byTooltip('Previous'), findsOneWidget);
      expect(find.byTooltip('Next'), findsOneWidget);
      expect(find.byTooltip('Shuffle'), findsOneWidget);
      expect(find.byTooltip('Repeat queue'), findsOneWidget);
      expect(find.byTooltip('Select files'), findsOneWidget);
      expect(find.byTooltip('Music folders'), findsOneWidget);
      expect(find.byTooltip('Remove from favorites'), findsOneWidget);
      expect(find.byTooltip('Favorites'), findsOneWidget);
      expect(find.byTooltip('Other device'), findsOneWidget);
      expect(find.byTooltip('Stop'), findsOneWidget);
      expect(find.byTooltip('Queue'), findsOneWidget);
      expect(find.text('Folder on device "Ноутбук"'), findsOneWidget);
      expect(find.text('No match for "Кино — Группа крови" in Spotify.'),
          findsOneWidget);

      // Personal track/album names must NOT be translated even when they match UI keys.
      expect(find.text('Музыка'), findsOneWidget);
      expect(find.text('Виниловый вечер'), findsOneWidget);
      expect(find.text('Music'), findsNothing);

      // Open Queue menu in EN: personal track names ("Музыка", "Пауза") remain intact.
      await tester.tap(find.byTooltip('Queue'));
      await tester.pumpAndSettle();
      expect(find.text('Пауза'), findsOneWidget);
      expect(find.text('Pause'), findsNothing);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();

      // Empty queue uses app-owned fallback title ("Music" in EN, "Музыка" in RU).
      session.card = null;
      session.queue = [];
      session.publish();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 640,
            child: MusicPanel(session: session, id: 'empty', tracks: const []),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Music'), findsOneWidget);
      uiLanguage.value = 'ru';
      await tester.pumpAndSettle();
      expect(find.text('Музыка'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      library.dispose();
      store.close();
      api.client.close();
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets(
      'device selector and music folders dialogs update live on RU/EN switch and preserve device/folder names',
      (tester) async {
    addTearDown(() => uiLanguage.value = 'ru');
    final dir = Directory.systemTemp.createTempSync('music-dialogs-i18n-');
    final api = _DevicesMusicApi();
    final store = ChatStore(dir, api.base)
      ..select({'account_id': 'owner', 'device_id': 'dev-1'});
    store.edit((s) => s['musicFolders'] = [
          {'id': 'f1', 'path': '/home/owner/Музыка'}
        ]);
    final library = _NoopMusicLibrary(api)..attach(store);
    library.status = 'Папки недоступны. Повтор подключения через 30 с.';
    final session = MusicSession(api);
    const tracks = <Json>[
      {'id': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 'title': 'Ночной джаз'}
    ];
    try {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 640,
            child: MusicPanel(session: session, id: 'card-dev', tracks: tracks),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // Open "Other device" dialog in RU.
      await tester.tap(find.byTooltip('Другое устройство'));
      await tester.pumpAndSettle();
      expect(find.text('Воспроизведение на другом устройстве'), findsOneWidget);
      expect(find.text('Домашняя колонка'), findsOneWidget);
      expect(find.byTooltip('Возобновить'), findsOneWidget);
      expect(find.text('Играть здесь'), findsOneWidget);

      await tester.tap(find.text('Играть здесь'));
      await tester.pumpAndSettle();
      expect(find.text('Устройство подтвердило команду.'), findsOneWidget);

      // Switch to EN while the device dialog is open.
      uiLanguage.value = 'en';
      await tester.pumpAndSettle();
      expect(find.text('Playback on another device'), findsOneWidget);
      expect(find.text('Домашняя колонка'), findsOneWidget);
      expect(find.byTooltip('Resume'), findsOneWidget);
      expect(find.text('Play here'), findsOneWidget);
      expect(find.text('Device confirmed the command.'), findsOneWidget);
      expect(find.text('Close'), findsOneWidget);

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Empty device list hint in EN matches "Music folders" button label.
      api.devicesList = [];
      await tester.tap(find.byTooltip('Other device'));
      await tester.pumpAndSettle();
      expect(
          find.text(
              'On the target device, open "Music folders" and allow playback.'),
          findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Open "Music folders" dialog in EN, check live status and remove tooltip.
      await tester.tap(find.byTooltip('Music folders'));
      await tester.pumpAndSettle();
      expect(find.text('Music folders on this device'), findsOneWidget);
      expect(find.text('Allow playback on this device'), findsOneWidget);
      expect(find.text('/home/owner/Музыка'), findsOneWidget);
      expect(find.text('Музыка'), findsOneWidget);
      expect(find.byTooltip('Remove folder'), findsOneWidget);
      expect(find.text('Folders are unavailable. Reconnecting in 30 s.'),
          findsOneWidget);

      // Switch back to RU while the folders dialog is open.
      uiLanguage.value = 'ru';
      await tester.pumpAndSettle();
      expect(find.text('Музыкальные папки этого устройства'), findsOneWidget);
      expect(find.byTooltip('Отключить папку'), findsOneWidget);
      expect(find.text('Папки недоступны. Повтор подключения через 30 с.'),
          findsOneWidget);
      await tester.tap(find.text('Готово'));
      await tester.pumpAndSettle();
    } finally {
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      library.dispose();
      store.close();
      api.client.close();
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets(
      'guide panel and music folder setup re-localize live without duplicating entries or translating stories',
      (tester) async {
    addTearDown(() => uiLanguage.value = 'ru');
    final dir = Directory.systemTemp.createTempSync('music-guide-i18n-');
    final api = FakeApi();
    final draft = TextEditingController();
    api.accepted['m'] = {
      'id': 'm',
      'role': 'assistant',
      'seq': 1,
      'text': 'Музыкальная экскурсия',
      'status': 'complete',
      'attachments': [],
      'action_ids': [],
      'cards': [
        {
          'type': 'music_player',
          'tracks': [],
          'spotify_client_id': 'configured',
          'guide': [
            {'query': 'Tycho', 'comment': 'Авторский комментарий'},
            {'query': 'Missing Track', 'comment': 'Скрытый комментарий'},
          ],
        }
      ]
    };
    try {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ChatScreen(draft: draft, api: api, storageDirectory: dir),
        ),
      ));
      await tester.pump();
      final session =
          tester.widget<MusicPanel>(find.byType(MusicPanel).first).session;
      final service = FakeSpotify()
        ..token = 'session'
        ..snapshot = playback(firstUri, 0);
      session.spotify.dispose();
      session.spotify = service;
      session.spotifyClient = 'configured';

      await tester.ensureVisible(find.text('Композиции'));
      await tester.tap(find.text('Композиции'));
      await tester.pumpAndSettle();
      expect(find.text('Начать экскурсию сначала'), findsOneWidget);
      await tester.tap(find.text('Начать экскурсию сначала'));
      await tester.pump();
      expect(find.text('Пропущен трек «Missing Track»'), findsOneWidget);
      session.readSnapshot(playback(firstUri, 100000, playing: false));
      await tester.pump();
      expect(find.text('Авторский комментарий'), findsOneWidget);

      // Switch to EN: guide UI chrome translates, personal query & story stay intact.
      uiLanguage.value = 'en';
      await tester.pumpAndSettle();
      expect(find.text('Tracks'), findsOneWidget);
      expect(find.text('Restart tour'), findsOneWidget);
      expect(find.text('Track "Missing Track" skipped'), findsOneWidget);
      expect(find.text('Авторский комментарий'), findsOneWidget);

      // Verify MusicFoldersSetup deduplicates added paths and re-translates errors on switch.
      final folderApi = _FolderSetupApi();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MusicFoldersSetup(
            api: folderApi,
            module: const {
              'id': 'music',
              'config': {
                'folders': ['/srv/jazz']
              }
            },
            next: () {},
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('On server: /srv/jazz'), findsOneWidget);
      await tester.tap(find.text('Server'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '/srv/jazz');
      await tester.pump();
      await tester.tap(find.text('Connect server folder'));
      await tester.pumpAndSettle();
      expect(find.text('On server: /srv/jazz'), findsOneWidget);

      folderApi.failWith404 = true;
      await tester.enterText(find.byType(TextField), '/srv/other');
      await tester.pump();
      await tester.tap(find.text('Connect server folder'));
      await tester.pumpAndSettle();
      expect(
          find.text(
              'Update the Apogeus server to connect its folder from the wizard.'),
          findsOneWidget);

      uiLanguage.value = 'ru';
      await tester.pumpAndSettle();
      expect(find.text('На сервере: /srv/jazz'), findsOneWidget);
      expect(
          find.text(
              'Обновите сервер Apogeus для подключения его папки из мастера.'),
          findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      draft.dispose();
      api.client.close();
      dir.deleteSync(recursive: true);
    }
  });
}

class _NoopMusicLibrary extends MusicLibrary {
  _NoopMusicLibrary(ChatApi api) : super(api, (_) async => false);
  @override
  void refresh() {}
}

class _DevicesMusicApi extends ChatApi {
  List<Map<String, dynamic>> devicesList = [
    {'machine_id': 'speaker-1', 'name': 'Домашняя колонка'}
  ];
  @override
  Future<Json> get(String path) async {
    if (path == 'music/devices') return {'devices': devicesList};
    return {};
  }

  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    if (path == 'music/control') return {'ok': true};
    return {};
  }
}

class _FolderSetupApi extends ChatApi {
  bool failWith404 = false;
  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    if (failWith404) throw ApiFailure(404, 'not_found', null);
    return {'folder': data['path']};
  }
}
