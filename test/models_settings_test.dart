import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/models_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeModelsApi extends ChatApi {
  final Map<String, Json> connections = {
    'alpha': {
      'id': 'alpha',
      'kind': 'codex',
      'model': 'gpt-5.4',
      'capabilities': ['dialog', 'code_agent'],
    },
  };
  final Map<String, List<String>> roles = {
    'dialog': ['alpha'],
    'routine': ['alpha'],
    'code': ['alpha'],
    'agents': ['alpha'],
  };
  final List<Json> agents = [
    {
      'name': 'designer',
      'description': 'UI/UX дизайнер',
      'provider': '',
      'model': '',
      'effective_connection': 'alpha',
    },
  ];
  final List<({String method, String path, Json data})> writes = [];

  Json _view() => {
        'catalog': [
          {
            'kind': 'claude_code',
            'label': 'Claude Code',
            'status': 'ready',
            'detail': 'CLI найден',
            'hint': 'Claude Code CLI',
            'default_model': 'sonnet',
            'suggested_models': ['sonnet', 'opus'],
            'detected_models': [],
          },
          {
            'kind': 'ollama',
            'label': 'Ollama (локально)',
            'status': 'ready',
            'detail': 'сервер отвечает, моделей: 1',
            'hint': 'Локальные модели',
            'default_model': 'qwen3:8b',
            'default_url': 'http://localhost:11434',
            'suggested_models': ['qwen3:8b'],
            'detected_models': ['qwen3:8b'],
          },
        ],
        'connections': {
          for (final e in connections.entries) e.key: Map<String, dynamic>.from(e.value),
        },
        'roles': {
          for (final e in roles.entries) e.key: List<String>.from(e.value),
        },
        'role_meta': {
          'dialog': {'label': 'Диалог', 'description': 'Основной собеседник'},
          'routine': {'label': 'Рутина', 'description': 'Фоновые задачи'},
          'code': {'label': 'Разработка', 'description': 'Кодовые агенты'},
          'agents': {'label': 'Агенты', 'description': 'Исполнители'},
        },
        'agents': agents.map((e) => Map<String, dynamic>.from(e)).toList(),
        'instance_limits': {},
      };

  @override
  Future<Json> get(String path) async {
    if (path == 'models') return _view();
    throw ApiFailure(404, 'not_found', null);
  }

  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    writes.add((method: method, path: path, data: Map.of(data)));
    if (path == 'models/connections/alpha/test') {
      return {'id': 'alpha', 'ok': true, 'latency_ms': 320, 'reply': 'OK'};
    }
    if (path == 'models/connections' && method == 'POST') {
      final cid = data['id'] as String;
      connections[cid] = {
        'id': cid,
        'kind': data['kind'],
        'model': data['model'] ?? '',
        'capabilities': ['dialog'],
      };
      return {'id': cid, ..._view()};
    }
    if (path == 'models/roles' && method == 'PUT') {
      final next = data['roles'] as Map;
      for (final e in next.entries) {
        roles['${e.key}'] = (e.value as List).map((x) => '$x').toList();
      }
      return _view();
    }
    if (path == 'models/agents/designer' && method == 'PATCH') {
      agents[0]['provider'] = data['provider'];
      agents[0]['model'] = data['model'];
      agents[0]['effective_connection'] =
          (data['provider'] as String).isEmpty ? 'alpha' : data['provider'];
      return {'agent': 'designer', ..._view()};
    }
    return _view();
  }
}

void main() {
  testWidgets('device picker shows field focus and switches machines from the keyboard', (tester) async {
    final api = FakeModelsApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ListView(children: [
        ModelsSettingsPanel(api: api, initialData: {
          ...api._view(),
          'machines': const [
            {'id': 'main'},
            {'id': 'work', 'label': 'Рабочий ПК', 'status': 'online'},
          ],
        }),
      ])),
    ));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final field = find.byWidgetPredicate((w) =>
        w is InputDecorator && w.decoration.labelText == 'Устройство');
    expect(tester.widget<InputDecorator>(field).isFocused, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Сканировать Рабочий ПК'), findsOneWidget);
  });

  testWidgets('models settings tests connection, adds from catalog, updates agent',
      (tester) async {
    tester.view.physicalSize = const Size(1024, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final api = FakeModelsApi();
    addTearDown(api.client.close);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [ModelsSettingsPanel(api: api)],
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('alpha'), findsOneWidget);
    await tester.tap(find.text('Тест'));
    await tester.pumpAndSettle();
    expect(find.textContaining('OK · 320 мс'), findsOneWidget);

    await tester.tap(find.text('Каталог'));
    await tester.pumpAndSettle();
    expect(find.text('Claude Code'), findsOneWidget);
    await tester.tap(find.text('Подключить').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(api.connections.containsKey('claude_code'), isTrue);

    await tester.tap(find.text('Агенты'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Изменить'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'opus');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(api.writes.last.path, 'models/agents/designer');
    expect(api.writes.last.data['model'], 'opus');
  });
}
