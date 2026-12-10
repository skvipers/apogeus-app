import 'dart:io';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:apogeus_app/chat.dart';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/setup_wizard.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_reliability_test.dart' as chat;

class SetupApi extends chat.FakeApi {
  String account = 'owner';
  int probes = 0;
  bool modelReady = false, rejectFirstProbe = true, failContact = false;
  String? loseStepAck;
  final steps = <String, String>{};
  final attempts = <(String, String?)>[];
  Json identity = {
    'owner_name': 'Мира',
    'assistant_name': 'Апогеус',
    'address': 'вы',
    'configured': false
  };
  Json routine = {
    'initiative_mode': 'balanced',
    'quiet_hours': '23:00-09:00',
    'timezone': 'UTC',
    'configured': false
  };
  Json dto() => {
        'version': 1,
        'state': steps.containsKey('first_task')
            ? 'completed'
            : steps.isEmpty
                ? 'pending'
                : 'active',
        'steps': Map.of(steps),
        'act': steps.containsKey('first_task')
            ? {'id': 'act', 'title': 'Акт ввода в эксплуатацию'}
            : null,
        'readiness': [
          for (final key in ['core', 'model', 'memory', 'profile', 'routine'])
            {
              'id': key,
              'label': {
                'core': 'Ядро',
                'model': 'Модель',
                'memory': 'Память',
                'profile': 'Профиль',
                'routine': 'Распорядок'
              }[key],
              'status': key == 'model' && !modelReady
                  ? 'pending'
                  : steps[key == 'profile' ? 'identity' : key] == 'skipped'
                      ? 'skipped'
                      : 'ready',
              'detail': 'Данные сервера'
            },
        ],
        'capabilities': {
          'plan': true,
          'project': false,
          'music': false,
          'note': false
        },
      };
  bool failCatalog = false;
  Json style = {'address': 'вы', 'humor': 1, 'verbosity': 1};
  final previews = <Json>[];
  final connections = <String, Json>{
    'default': {'id': 'default', 'kind': 'echo', 'model': ''},
  };
  List<dynamic> dialog = ['default'];
  final profile = {'name': 'Мира', 'birthday': '', 'about': 'Учу французский'};
  Json view() => {
        'roles': {'dialog': dialog},
        'connections': connections,
        'catalog': [
          {
            'kind': 'codex',
            'status': 'ready',
            'default_model': 'sample',
            'label': 'Codex'
          }
        ],
      };

  @override
  Future<Json> get(String path) async {
    if (path == 'session') {
      return {
        ...await super.get(path),
        'role': 'owner',
        'account_id': account,
        'assistant_name': 'Апогеус'
      };
    }
    if (path == 'owner/first-contact') {
      if (failContact) throw const SocketException('offline');
      return dto();
    }
    if (path == 'owner/first-contact/identity') return identity;
    if (path == 'owner/first-contact/routine') return routine;
    if (path == 'models') {
      if (failCatalog) throw const SocketException('offline');
      return view();
    }
    if (path == 'owner/profile') return profile;
    if (path == 'owner/personality') return style;
    if (path == 'appearance/themes') return {'names': [], 'themes': {}};
    if (path == 'settings') return {'modules': []};
    return super.get(path);
  }

  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    if (path == 'owner/first-contact/step') {
      final step = data['step'] as String, status = data['status'] as String;
      attempts.add((step, id));
      expect(id, isNotEmpty);
      steps[step] = status;
      if (step == 'welcome' && status == 'skipped') {
        for (final key in ['identity', 'routine', 'principles', 'readiness']) {
          steps.putIfAbsent(key, () => 'skipped');
        }
      }
      if (loseStepAck == step) {
        loseStepAck = null;
        throw const SocketException('lost reply');
      }
      return dto();
    }
    if (path == 'owner/first-contact/identity') {
      return identity = {...data['fields'] as Map, 'configured': true};
    }
    if (path == 'owner/first-contact/routine') {
      return routine = {...data['fields'] as Map, 'configured': true};
    }
    if (path == 'models/connections') {
      connections[data['id']] = Map.of(data);
      return view();
    }
    if (path == 'owner/personality/preview') {
      expect(method, 'POST');
      previews.add(data);
      return {'text': 'Ответ на пробу'};
    }
    if (path == 'owner/personality') {
      expect(method, 'PATCH');
      style = Json.from(data);
      return style;
    }
    if (path.startsWith('models/connections/') && path.endsWith('/test')) {
      probes++;
      if (rejectFirstProbe && probes == 1) {
        return {'ok': false, 'needs_auth': true};
      }
      modelReady = true;
      return {'ok': true, 'reply': 'OK'};
    }
    if (path == 'models/roles') {
      expect(method, 'PUT');
      dialog = data['roles']['dialog'];
      return view();
    }
    return super.write(path, data, method: method, id: id);
  }
}

Future<void> press(WidgetTester tester, String label) async {
  final button = find.text(label);
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      'clean chat fixes model login, resumes personality and sends the selected task exactly once',
      (tester) async {
    tester.view.physicalSize = const Size(370, 460);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('apogeus-intro-');
    final api = SetupApi()..loseAck = false;
    final draft = TextEditingController(text: 'мой черновик');
    Future<void> start() async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body:
                  ChatScreen(draft: draft, api: api, storageDirectory: dir))));
      await tester.pumpAndSettle();
    }

    Future<void> restart() async {
      await tester.pumpWidget(const SizedBox());
      await start();
    }

    try {
      await start();
      final card = find.byType(SetupWizard);
      expect(find.ancestor(of: card, matching: find.byType(ListView)),
          findsOneWidget);
      final y = tester.getTopLeft(find.text('Подключение модели')).dy;
      final viewport = tester
          .getRect(find.ancestor(of: card, matching: find.byType(ListView)));
      expect(y, inInclusiveRange(viewport.top, viewport.bottom));
      await press(tester, 'Подключить и проверить');
      expect(find.textContaining('codex login'), findsOneWidget);
      await restart();
      await press(tester, 'Проверить модель');
      await press(tester, 'Использовать эту модель');
      expect(api.connections[api.dialog.single]?['kind'], 'codex');
      await press(tester, 'Познакомимся');
      await press(tester, 'На ты');
      await press(tester, 'Настроить характер');
      await press(tester, 'Пропустить шаг');
      expect(
          tester
              .widget<SegmentedButton<String>>(find.byType(SegmentedButton<String>))
              .selected,
          {'ты'});
      await press(tester, 'Настроить характер');
      await press(tester, 'Разобрать задачу');
      await press(tester, 'Отправить на пробу');
      await tester.enterText(
          find.widgetWithText(TextField, 'Продолжить диалог'),
          'А если у меня час?');
      await restart();
      expect(find.text('Ответ на пробу'), findsOneWidget);
      expect(find.text('А если у меня час?'), findsOneWidget);
      await press(tester, 'Применить характер');
      expect(api.style['address'], 'ты');
      expect(find.text('Знакомство с Оператором'), findsOneWidget);
      await press(tester, 'Пропустить шаг');
      expect(find.text('Рабочий распорядок'), findsOneWidget);
      await press(tester, 'Пропустить шаг');
      await press(tester, 'Понятно, продолжим');
      expect(find.textContaining('Пропущено · Данные сервера'), findsWidgets);
      await press(tester, 'Перейти к первой задаче');
      expect(find.text('Настроить музыку'), findsNothing);
      await press(tester, 'Спланировать день');
      expect(api.accepted.length, 1);
      expect(api.accepted.values.single['text'], contains('спланировать'));
      expect(api.steps, {
        'model': 'completed',
        'welcome': 'completed',
        'identity': 'skipped',
        'routine': 'skipped',
        'principles': 'completed',
        'readiness': 'completed',
        'first_task': 'completed'
      });
      expect(draft.text, 'мой черновик');
      await restart();
      expect(find.text('Познакомимся'), findsNothing);
      expect(find.text('Продолжить знакомство'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox());
      draft.dispose();
      api.client.close();
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets(
      'an installed model is probed automatically; skip all waits for confirmation and reuses request keys',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('apogeus-first-contact-');
    final api = SetupApi()..rejectFirstProbe = false;
    api.connections['real'] = {
      'id': 'real',
      'kind': 'codex',
      'model': 'sample'
    };
    api.dialog = ['real'];
    final session = await api.get('session');
    int composed = 0;
    try {
      Future<void> open({bool manual = false}) async {
        await tester.pumpWidget(MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
                body: ListView(children: [
              SetupWizard(
                  key: UniqueKey(),
                  api: api,
                  session: session,
                  hasConversation: false,
                  openRequested: manual,
                  directory: dir,
                  onStart: (_, __) => fail('Unrequested chat message'),
                  onCompose: () => composed++)
            ]))));
        await tester.pumpAndSettle();
      }

      await open();
      expect(api.probes, 1);
      expect(find.text('Добро пожаловать домой.'), findsOneWidget);
      api.loseStepAck = 'welcome';
      final skip = find.text('Начать без настройки');
      final focus = Focus.of(tester.element(skip));
      for (var tab = 0; tab < 6 && !focus.hasFocus; tab++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(focus.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('С чего начнём?'), findsNothing);
      await press(tester, 'Начать без настройки');
      final retries = api.attempts.where((e) => e.$1 == 'welcome').toList();
      expect(retries, hasLength(2));
      expect(retries.first.$2, retries.last.$2);
      api.loseStepAck = 'first_task';
      await press(tester, 'Просто поговорить');
      expect(composed, 0);
      await press(tester, 'Просто поговорить');
      expect(composed, 1);
      expect(api.steps['first_task'], 'skipped');
      await open();
      expect(find.text('Добро пожаловать домой.'), findsNothing);
      await open(manual: true);
      expect(find.text('Добро пожаловать домой.'), findsOneWidget);
      await press(tester, 'Познакомимся');
      expect(find.text('Знакомство с Оператором'), findsOneWidget);
      await press(tester, 'На ты');
      await press(tester, 'Продолжить');
      expect(api.identity['address'], 'ты');
      expect(api.steps['identity'], 'completed');
      await press(tester, 'Активный помощник');
      await press(tester, 'Продолжить');
      expect(api.routine['initiative_mode'], 'active');
      expect(api.steps['routine'], 'completed');
      expect(find.text('Последнее слово — за тобой.'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      api.client.close();
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets(
      'legacy theme resumes at routine, closed card stays quiet until explicitly requested',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('apogeus-intro-migrate-');
    final api = SetupApi()..modelReady = true;
    final session = await api.get('session');
    final id = sha256.convert(utf8.encode(jsonEncode(
        [api.base.origin, session['instance_id'], session['account_id']])));
    final checkpoint = File('${dir.path}/setup-$id.json')
      ..writeAsStringSync(
          jsonEncode({'done': false, 'step': 'theme', 'owner_name': 'Мира'}));
    Future<void> open({bool manual = false}) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ListView(children: [
        SetupWizard(
            key: UniqueKey(),
            api: api,
            session: session,
            hasConversation: true,
            openRequested: manual,
            directory: dir,
            onStart: (_, __) => fail('Unrequested chat message'))
      ]))));
      await tester.pumpAndSettle();
    }

    try {
      await open();
      expect(find.text('Рабочий распорядок'), findsOneWidget);
      expect(jsonDecode(checkpoint.readAsStringSync())['version'], 1);
      api.failContact = true;
      await open();
      expect(find.text('Рабочий распорядок'), findsOneWidget);
      expect(find.text('Повторить подключение'), findsOneWidget);
      await tester.tap(find.byTooltip('Свернуть знакомство · /intro'));
      await tester.pumpAndSettle();
      await open();
      expect(find.text('Рабочий распорядок'), findsNothing);
      api.failContact = false;
      await open(manual: true);
      expect(find.text('Рабочий распорядок'), findsOneWidget);
      expect(api.probes, 0);
    } finally {
      await tester.pumpWidget(const SizedBox());
      api.client.close();
      dir.deleteSync(recursive: true);
    }
  });
}
