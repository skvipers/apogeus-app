import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:apogeus_app/attachment_preview.dart';
import 'package:apogeus_app/atmosphere.dart';
import 'package:apogeus_app/chat.dart';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/chat_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class Socket extends StreamView<dynamic> implements WebSocket {
  Socket(this.controller) : super(controller.stream);
  final StreamController<dynamic> controller;
  @override
  Duration? pingInterval;
  @override
  Future<void> close([int? code, String? reason]) async {
    if (!controller.isClosed) controller.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeApi extends ChatApi {
  bool available = true, loseAck = true;
  final keys = <String>[], cursors = <String>[];
  final accepted = <String, Json>{};
  late Socket ws;
  @override
  Future<Json> get(String path) async {
    if (!available) throw const SocketException('offline');
    if (path == 'session') {
      return {
        'account_id': 'owner',
        'instance_id': 'i',
        'device_id': 'd',
        'assistant_id': 'a',
        'conversation_id': 'c',
        'max_upload_bytes': 100,
        'accepted_mime_types': []
      };
    }
    return {
      'cursor': 'initial',
      'next_before': null,
      'actions': [],
      'settings': {'effective_assistant_name': 'Omi'},
      'messages': accepted.values.toList()
    };
  }

  @override
  Future<Uint8List> attachmentBytes(Json item) async =>
      Uint8List.fromList(utf8.encode('# Заголовок файла'));

  @override
  Future<WebSocket> events(String cursor) async {
    cursors.add(cursor);
    return ws = Socket(StreamController<dynamic>());
  }

  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    keys.add(id!);
    final m = accepted.putIfAbsent(
        id,
        () => {
              'id': id,
              'client_key': id,
              'role': 'owner',
              'text': data['text'],
              'seq': accepted.length + 1,
              'attachments': [],
              'action_ids': [],
              'status': 'accepted'
            });
    if (loseAck) {
      loseAck = false;
      throw ApiFailure(503, 'mock_response_lost', const Duration(seconds: 4));
    }
    return m;
  }
}

void main() {
  testWidgets('phone shows source badges in history and labels in semantics and reply previews', (tester) async {
    final dir = Directory.systemTemp.createTempSync('apogeus-message-source-');
    final api = FakeApi(), draft = TextEditingController();
    const module = 'Напоминания о встречах и событиях';
    const quoted = '$module · Модуль — Подготовить доклад';
    tester.view.physicalSize = const Size(360, 960);
    tester.view.devicePixelRatio = 1;
    final semantics = tester.ensureSemantics();
    Json row(String id, int seq, String body) => {
      'id': id, 'seq': seq, 'text': body, 'role': 'assistant', 'origin': 'core',
      'status': 'complete', 'attachments': [], 'action_ids': [],
    };
    api.accepted.addAll({
      'module': {...row('module',1,'[$module] Подготовить доклад'),
        'source': {'kind':'module','label':module}},
      'system': {...row('system',2,'Сервис запущен'), 'role':'system'},
      'agent': {...row('agent',3,'Продолжим'), 'reply_to':'module', 'source':{'kind':'agent'}},
      'owner': {...row('owner',5,'Обсудим доклад'), 'role':'owner', 'origin':'app', 'reply_to':'module'},
      'initiative': {...row('initiative',4,'Есть идея'), 'source':{'kind':'initiative'}},
    });
    Future<void> open() async {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        home: Scaffold(body: ChatScreen(draft: draft, api: api, storageDirectory: dir)),
      ));
      await tester.pump();
    }

    try {
      await open();
      expect(find.text(module), findsOneWidget);
      for (final status in ['Модуль', 'Система', 'Инициатива']) {
        expect(find.text(status), findsNothing);
        expect(find.byTooltip(status), findsOneWidget);
      }
      expect(find.byIcon(Icons.extension_outlined), findsOneWidget);
      expect(find.byIcon(Icons.bolt_outlined), findsOneWidget);
      await tester.longPress(find.byTooltip('Система'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Система', findRichText: true), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.bySemanticsLabel(RegExp('Система')), findsWidgets);
      expect(find.text(quoted), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      api.available = false;
      await open();
      expect(find.byTooltip('Модуль'), findsOneWidget);
      expect(find.text(quoted), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      draft.dispose();
      api.client.close();
      semantics.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('guide history restores only the cues heard on this device', (tester) async {
    final dir = Directory.systemTemp.createTempSync('apogeus-guide-');
    final api = FakeApi(), draft = TextEditingController();
    api.accepted['m'] = {
      'id':'m', 'role':'assistant', 'seq':1, 'text':'Вечер джаза', 'status':'complete',
      'attachments':[], 'action_ids':[], 'cards':[{'type':'music_player','tracks':[],
        'guide':[{'query':'One','comment':'Слушай бас.'},{'query':'Two','comment':'А теперь рояль.'}]}]
    };
    final cache = ChatStore(dir, api.base);
    cache.select(await api.get('session'));
    cache.edit((s) => s['musicGuides'] = {'m':0});
    cache.close();
    try {
      await tester.pumpWidget(MaterialApp(home: Scaffold(
        body: ChatScreen(draft: draft, api: api, storageDirectory: dir))));
      await tester.pump();
      expect(find.text('Слушай бас.'), findsOneWidget);
      expect(find.text('А теперь рояль.'), findsNothing);
      expect(find.text('Композиции'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      draft.dispose();
      api.client.close();
      dir.deleteSync(recursive:true);
    }
  });
  testWidgets('snapshot and replay are quiet; live reply starts snow once',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('apogeus-atmosphere-');
    final api = FakeApi();
    final draft = TextEditingController();
    Json row(String id, int seq) => {
          'id': id, 'seq': seq, 'role': 'assistant', 'text': 'Открытка',
          'status': 'complete', 'attachments': [], 'action_ids': [],
          'cards': [
            {'type': 'greeting_postcard', 'text': 'С праздником!'},
            {'type': 'atmosphere_snow', 'event_id': id, 'expires_at':
              DateTime.now().millisecondsSinceEpoch ~/ 1000 + 90},
          ],
        };
    api.accepted['old'] = row('old', 1);
    try {
      await tester.pumpWidget(MaterialApp(
        builder: (_, child) => Atmosphere(child: child!),
        home: Scaffold(body: ChatScreen(draft: draft, api: api, storageDirectory: dir)),
      ));
      await tester.pump();
      expect(find.text('Выключить снег'), findsNothing);
      await tester.tap(find.text('Распахнуть'));
      await tester.pump();
      expect(find.text('С праздником!'), findsOneWidget);
      Future<void> deliver(String cursor, String id, int seq, bool live) async {
        api.ws.controller.add(jsonEncode({'cursor': cursor, 'type': 'message.created',
          'live': live, 'data': row(id, seq)}));
        await tester.pump();
        await tester.pump();
      }
      await deliver('2', 'replay', 2, false);
      expect(find.text('Выключить снег'), findsNothing);
      await deliver('3', 'fresh', 3, true);
      await tester.tap(find.text('Выключить снег'));
      await deliver('4', 'fresh', 3, true);
      expect(find.text('Выключить снег'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox());
      draft.dispose();
      api.client.close();
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('chat opens Markdown attachments with a generic content type',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('apogeus-preview-');
    final api = FakeApi();
    final draft = TextEditingController();
    api.accepted['doc'] = {
      'id': 'doc',
      'role': 'assistant',
      'seq': 1,
      'text': 'Файл',
      'attachments': [
        {'id': 'a', 'name': 'план.md', 'mime_type': 'application/octet-stream'}
      ],
      'action_ids': [],
      'status': 'accepted',
    };
    try {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body:
                  ChatScreen(draft: draft, api: api, storageDirectory: dir))));
      await tester.pump();
      await tester.tap(find.text('план.md'));
      await tester.pumpAndSettle();
      expect(find.byType(DocumentMarkdown), findsOneWidget);
      expect(find.text('Заголовок файла', findRichText: true), findsOneWidget);
      await tester.tap(find.byTooltip('Закрыть'));
      await tester.pumpAndSettle();
      expect(find.byType(DocumentMarkdown), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox());
      api.client.close();
      draft.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets('arrows recall commands after restart and restore the draft',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('apogeus-history-');
    final api = FakeApi()..loseAck = false;
    final draft = TextEditingController();
    addTearDown(api.client.close);

    Future<void> start() async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ChatScreen(draft: draft, api: api, storageDirectory: dir),
        ),
      ));
      await tester.pump();
    }

    try {
      await start();
      for (final text in ['/help', 'обычное сообщение', '/theme use Мята']) {
        await tester.enterText(find.byType(TextField), text);
        await tester.tap(find.byTooltip('Отправить'));
        await tester.pump();
      }
      await tester.pumpWidget(const SizedBox());
      api.accepted.clear();
      await start();
      await tester.enterText(find.byType(TextField), 'черновик');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(draft.text, '/theme use Мята');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(draft.text, '/help');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      expect(draft.text, '/theme use Мята');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      expect(draft.text, 'черновик');
    } finally {
      await tester.pumpWidget(const SizedBox());
      draft.dispose();
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets(
      'restores offline FIFO, retries lost response once per key, resumes cursor and resyncs',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('apogeus-test-');
    final api = FakeApi();
    final draft = TextEditingController();
    Future<void> start() async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body:
                  ChatScreen(draft: draft, api: api, storageDirectory: dir))));
      await tester.pump();
    }

    Future<void> stop() async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }

    try {
      await start();
      api.ws.controller.add(jsonEncode({
        'cursor': 'saved',
        'type': 'settings.updated',
        'data': {'effective_assistant_name': 'Nova'}
      }));
      await tester.pump();
      api.available = false;
      await api.ws.close();
      await tester.pump();
      for (final text in ['first', 'second']) {
        await tester.enterText(find.byType(TextField), text);
        await tester.tap(find.byTooltip('Отправить'));
        await tester.pump();
      }
      expect(find.text('В очереди'), findsNWidgets(2));
      await stop();
      await start();
      expect(find.text('Nova'), findsOneWidget);
      expect(find.text('В очереди'), findsNWidgets(2));
      api.available = true;
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(api.cursors.last, 'saved');
      expect(api.keys.length, 1);
      await stop();
      await start();
      expect(api.keys.length, 1);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(api.keys.length, 3);
      expect(api.keys[0], api.keys[1]);
      expect(api.accepted.values.map((m) => m['text']), ['first', 'second']);
      api.ws.controller.add(jsonEncode({'type': 'resync_required'}));
      await api.ws.close();
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(api.cursors.last, 'initial');
      expect(find.text('Принято'), findsNWidgets(2));
    } finally {
      await stop();
      draft.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
