import 'dart:io';

import 'package:apogeus_app/appearance.dart';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/projects.dart';
import 'package:apogeus_app/project_files.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeWorkspaceApi extends ChatApi {
  String currentId = "main";
  final List<Json> machines = [
    {'id': 'main', 'label': 'Основной ПК', 'kind': 'local', 'status': 'online', 'host': ''},
    {'id': 'laptop', 'label': 'Ноут', 'kind': 'remote', 'status': 'offline', 'host': 'laptop.lan'},
  ];
  final List<Json> projects = [
    {
      'id': 'sample',
      'name': 'Sample App',
      'goal': 'Поддержка проектов в UI',
      'bindings': {'main': {'path': r'D:\projects\sample-app'}},
      'open_decisions': [],
      'thread_count': 1,
      'active_threads': 1,
    },
  ];
  final List<Json> threads = [
    {
      'id': 'thr-1',
      'project_id': 'sample',
      'project_name': 'Sample App',
      'title': 'Основная ветка',
      'status': 'active',
      'machine_id': 'main',
      'machine_label': 'Основной ПК',
      'machine_status': 'online',
      'folder_path': r'D:\projects\sample-app',
      'model_id': 'codex_pro',
      'locked_by_other': false,
      'messages': [
        {'role': 'owner', 'text': 'Начинаем интеграцию', 'origin': 'pc'},
      ],
      'runs': [],
    },
  ];
  final List<({String path, Json data})> writes = [];

  Json _snap() => {
        'machines': machines,
        'projects': projects,
        'threads': threads,
        'locks': const [],
      };

  @override
  Future<Json> get(String path) async {
    if (Uri.parse(path).path == 'workspace') return _snap();
    if (path == 'notes') return {'notes': []};
    if (path == 'models') {
      return {
        'connections': {'codex_pro': {}, 'claude_main': {}}
      };
    }
    if (path == 'workspace/threads/thr-1') return Map<String, dynamic>.from(threads[0]);
    if (path == 'workspace/projects/sample/resume') {
      return {
        'project': projects[0],
        'threads': threads,
        'most_recent': threads[0],
        'most_unfinished': null,
        'locks': const [],
      };
    }
    throw ApiFailure(404, 'not_found', null);
  }

  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    writes.add((path: path, data: Map.of(data)));
    if(path == 'workspace/threads/thr-1/inspect'){
      return switch(data['op']){
        'list' => {'entries':[{'name':'README.md','dir':false}]},
        'read' => {'text':'# Fixture manual'},
        _ => {'text':'## main\n M README.md'},
      };
    }
    if (path == 'workspace/projects') {
      if (data['action'] == 'unbind') {
        (projects.firstWhere((p) => p['id'] == data['project_id'])['bindings'] as Map).remove(data['machine_id']);
        return _snap();
      }
      if (data['action'] == 'bind') {
        final target = projects.firstWhere((p) => p['id'] == data['project_id']);
        final bindings = Map<String, dynamic>.from((target['bindings'] as Map?) ?? {});
        final existing = bindings[data['machine_id']];
        if (data['append'] == true && existing is Map) {
          bindings[data['machine_id']] = {
            ...existing, 'additional_paths': [...?existing['additional_paths'], data['path']],
          };
        } else {
          bindings[data['machine_id']] = {'path': data['path']};
        }
        target['bindings'] = bindings;
        return {'project': target, ..._snap()};
      }
      final created = <String, dynamic>{
        'id': 'prj-${projects.length + 1}',
        'name': data['name'],
        'goal': data['goal'] ?? '',
        'default_machine': data['default_machine'] ?? data['machine_id'] ?? 'main',
        'bindings': data['path'] != null
            ? {
                '${data['machine_id'] ?? 'main'}': {'path': data['path']},
              }
            : <String, dynamic>{},
        'open_decisions': <dynamic>[],
        'thread_count': 0,
        'active_threads': 0,
      };
      projects.add(created);
      return {'project': created, ..._snap()};
    }
    if (path == 'workspace/threads/start') {
      final thread = {...threads.first, 'id': 'thr-new', 'title': data['text'],
        'messages': [{'role': 'owner', 'text': data['text']}]};
      threads.add(thread);
      return {'thread': thread, 'action_id': '77', 'text': 'Подтвердите запуск агента', ..._snap()};
    }
    if (path == 'workspace/machines/announce') {
      return {'machine': {'id': currentId}, ..._snap()};
    }
    if (path == 'workspace/threads/thr-1/open') {
      return {'thread': threads[0], ..._snap()};
    }
    if (path == 'workspace/threads/thr-1/message') {
      (threads[0]['messages'] as List).add({
        'role': 'owner',
        'text': data['text'],
        'origin': data['origin'],
      });
      return {'thread': threads[0], ..._snap()};
    }
    if (path == 'workspace/threads/thr-1/run') {
      return {
        'status': 'pending',
        'action_id': '77',
        'text': 'Запустить задачу «${data['task']}»?',
        ..._snap(),
      };
    }
    if (path == 'actions/77/decision') {
      (threads[0]['runs'] as List).add({
        'status': 'done',
        'task': 'проверить сборку',
        'summary': 'Всё чисто',
        'changed_files': ['lib/projects.dart'],
      });
      return {'state': 'approved'};
    }
    return _snap();
  }
}

void main() {
  testWidgets('project Notes button opens linked notes', (tester) async {
    final api = _FakeWorkspaceApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ProjectsScreen(active: true, api: api))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sample App'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Заметки'));
    await tester.pumpAndSettle();
    expect(find.text('Связанные заметки'), findsOneWidget);
    expect(find.text('Создать заметку'), findsOneWidget);
    expect(find.text('Привязать существующую'), findsOneWidget);
  });

  testWidgets('project inspector reads Markdown and shows worktree diff', (tester) async {
    final api=_FakeWorkspaceApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:ProjectFiles(api,'thr-1'))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('README.md'));
    await tester.pumpAndSettle();
    expect(find.text('Fixture manual'),findsOneWidget);
    expect(api.writes.last.data['relative'],'README.md');
    await tester.tap(find.text('Изменения'));
    await tester.pumpAndSettle();
    expect(api.writes.last.data['op'],'diff');
    expect(find.textContaining(' M README.md'),findsOneWidget);
  });

  testWidgets('workspace overview opens a project and survives a narrow resize',
      (tester) async {
    tester.view.physicalSize = const Size(1024, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _FakeWorkspaceApi();
    addTearDown(api.client.close);

    await tester.pumpWidget(MaterialApp(
      theme: Appearance().build(Brightness.light),
      home: Scaffold(body: ProjectsScreen(active: true, api: api)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Рабочее пространство'), findsOneWidget);
    expect(find.text('Проекты: 1 · Машины: 2'), findsOneWidget);

    await tester.tap(find.text('Открыть проект'));
    await tester.pumpAndSettle();
    expect(find.text('Рабочее пространство'), findsNothing);
    expect(find.text('Основная ветка'), findsOneWidget);

    await tester.tap(find.text('Машины (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Основной ПК'), findsOneWidget);
    expect(find.text('Основная ветка'), findsNothing);
    await tester.tap(find.text('Проекты (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Основная ветка'), findsOneWidget);

    tester.view.physicalSize = const Size(360, 720);
    await tester.pumpAndSettle();
    expect(find.text('Основная ветка'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new chat focuses the first message and creates on send', (tester) async {
    final api = _FakeWorkspaceApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ProjectsScreen(active: true, api: api))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sample App'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Новый чат'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
    expect(api.writes.any((w) => w.path == 'workspace/threads/start'), isFalse);
    await tester.enterText(find.byType(TextField), 'Проверить сборку');
    await tester.tap(find.text('Отправить'));
    await tester.pumpAndSettle();
    expect(api.writes.where((w) => w.path == 'workspace/threads/start').single.data['text'], 'Проверить сборку');
    expect(find.text('Проверить сборку'), findsWidgets);
    expect(find.text('Подтвердите запуск агента'), findsOneWidget);
  });
  testWidgets('first project message uses the model on the chosen machine', (tester) async {
    final api = _FakeWorkspaceApi();
    addTearDown(api.client.close);
    api.projects.first['default_machine'] = 'laptop';
    api.projects.first['bindings']['laptop'] = {'path': '/project'};
    api.machines.last['executor_models'] = ['local_coder'];
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:ProjectsScreen(active:true, api:api))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sample App'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Новый чат'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('По умолчанию').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('local_coder').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField),'Сообщение на ПК');
    await tester.ensureVisible(find.text('Отправить'));
    await tester.tap(find.text('Отправить'));
    await tester.pumpAndSettle();
    final sent = api.writes.singleWhere((w)=>w.path=='workspace/threads/start');
    expect(sent.data['machine_id'],'laptop');
    expect(sent.data['model_id'],'local_coder');
  });

  for (final device in ['main', 'laptop']) {
    testWidgets('desktop $device announces at login and badges only its own card', (tester) async {
      final api = _FakeWorkspaceApi()..currentId = device;
      addTearDown(api.client.close);
      for (final m in api.machines) {
        m['hostname'] = Platform.localHostname;
        m['is_current'] = m['id'] == 'main'; // Shared snapshot after a write.
      }
      Widget screen(bool active) => MaterialApp(
        home: Scaffold(body: ProjectsScreen(active: active, api: api)),
      );
      await tester.pumpWidget(screen(false));
      await tester.pumpAndSettle();
      expect(api.writes.where((w) => w.path.endsWith('/announce')), hasLength(1));
      await tester.pumpWidget(screen(true));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Машины (2)'));
      await tester.pumpAndSettle();
      final badge = find.text('Это устройство');
      expect(badge, findsOneWidget);
      expect(find.descendant(of: find.byKey(ValueKey(device)), matching: badge),
          findsOneWidget);
    });
  }

  testWidgets('projects screen opens thread, sends message, runs task and approves',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final api = _FakeWorkspaceApi();
    addTearDown(api.client.close);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ProjectsScreen(active: true, api: api)),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Sample App'), findsOneWidget);
    await tester.tap(find.text('Sample App'));
    await tester.pumpAndSettle();

    expect(find.text('Основная ветка'), findsOneWidget);
    await tester.tap(find.text('Основная ветка'));
    await tester.pumpAndSettle();

    expect(find.text('Начинаем интеграцию'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Продолжаем с телефона');
    await tester.tap(find.byTooltip('Отправить в чат проекта'));
    await tester.pumpAndSettle();
    expect(find.text('Продолжаем с телефона'), findsOneWidget);

    await tester.tap(find.text('Запустить задачу'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'проверить сборку',
    );
    await tester.tap(find.text('Запустить'));
    await tester.pumpAndSettle();

    expect(find.text('Требуется подтверждение'), findsOneWidget);
    await tester.tap(find.text('Подтвердить'));
    await tester.pumpAndSettle();

    expect(api.writes.any((w) => w.path == 'actions/77/decision'), isTrue);
    expect(find.text('lib/projects.dart'), findsOneWidget);
  });

  test('suggestProjectNameFromPath extracts folder name across OS path styles', () {
    expect(suggestProjectNameFromPath(r'D:\projects\sample-app'), 'sample-app');
    expect(suggestProjectNameFromPath(r'D:\work\my-repo\'), 'my-repo');
    expect(suggestProjectNameFromPath('/srv/projects/apogeus/'), 'apogeus');
    expect(suggestProjectNameFromPath(r'\\nas\share\Космический проект\'), 'Космический проект');
    expect(suggestProjectNameFromPath(r'D:\'), '');
    expect(suggestProjectNameFromPath('/'), '');
    expect(suggestProjectNameFromPath('   '), '');
  });

  testWidgets('add project picks folder on current PC, suggests name and shows bound machine',
      (tester) async {
    final api = _FakeWorkspaceApi()..currentId = 'laptop';
    addTearDown(api.client.close);

    final queue = <String?>[
      r'D:\work\stellar-ui',
      r'D:\work\next-folder',
      r'D:\work\ignored-for-name',
    ];
    int pickCalls = 0;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectsScreen(
          active: true,
          api: api,
          pickDirectory: ({String? dialogTitle, String? initialDirectory}) async {
            final idx = pickCalls++;
            return idx < queue.length ? queue[idx] : null;
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Добавить проект'));
    await tester.pumpAndSettle();

    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('Выбрать папку')), findsOneWidget);

    // Switch to another machine first, then pick via local Explorer -> must rebind to current PC (laptop)
    await tester.tap(find.descendant(of: dialog, matching: find.byType(DropdownButtonFormField<String>)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Основной ПК (main)').last);
    await tester.pumpAndSettle();

    await tester.tap(find.descendant(of: dialog, matching: find.text('Выбрать папку')));
    await tester.pumpAndSettle();

    expect(pickCalls, 1);
    expect(find.descendant(of: dialog, matching: find.text(r'D:\work\stellar-ui')), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('stellar-ui')), findsOneWidget);
    expect(
      find.descendant(
        of: dialog,
        matching: find.text('Предложено по имени папки — можно изменить'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: dialog,
        matching: find.text('Папка привязана к машине: Ноут (laptop) · это устройство'),
      ),
      findsOneWidget,
    );

    // Picking a second folder while name was only auto-suggested updates the suggested name
    await tester.tap(find.descendant(of: dialog, matching: find.text('Выбрать папку')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: dialog, matching: find.text(r'D:\work\next-folder')), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('next-folder')), findsOneWidget);

    // Manually editing the name protects it from being overwritten on subsequent folder picks
    final nameField = find.descendant(
      of: dialog,
      matching: find.widgetWithText(TextField, 'Название проекта'),
    );
    await tester.enterText(nameField, 'Мой проект');
    await tester.pumpAndSettle();

    await tester.tap(find.descendant(of: dialog, matching: find.text('Выбрать папку')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: dialog, matching: find.text(r'D:\work\ignored-for-name')),
      findsOneWidget,
    );
    expect(find.descendant(of: dialog, matching: find.text('Мой проект')), findsOneWidget);

    await tester.tap(find.descendant(of: dialog, matching: find.text('Добавить')));
    await tester.pumpAndSettle();

    final createdWrite = api.writes.lastWhere((w) => w.path == 'workspace/projects');
    expect(createdWrite.data['name'], 'Мой проект');
    expect(createdWrite.data['path'], r'D:\work\ignored-for-name');
    expect(createdWrite.data['machine_id'], 'laptop');
    expect(createdWrite.data['default_machine'], 'laptop');
  });

  testWidgets('add project supports manual path entry for another machine', (tester) async {
    final api = _FakeWorkspaceApi()..currentId = 'main';
    addTearDown(api.client.close);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectsScreen(
          active: true,
          api: api,
          pickDirectory: ({String? dialogTitle, String? initialDirectory}) async => null,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Добавить проект'));
    await tester.pumpAndSettle();

    final dialog = find.byType(AlertDialog);
    await tester.tap(find.descendant(of: dialog, matching: find.byType(DropdownButtonFormField<String>)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ноут (laptop)').last);
    await tester.pumpAndSettle();

    final pathField = find.descendant(
      of: dialog,
      matching: find.widgetWithText(TextField, 'Путь на другой машине'),
    );
    await tester.enterText(pathField, '/home/dev/remote-repo');
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: dialog,
        matching: find.text('Ручной путь · привязка к машине: Ноут (laptop)'),
      ),
      findsOneWidget,
    );

    final nameField = find.descendant(
      of: dialog,
      matching: find.widgetWithText(TextField, 'Название проекта'),
    );
    await tester.enterText(nameField, 'Remote Repo');
    await tester.pumpAndSettle();

    await tester.tap(find.descendant(of: dialog, matching: find.text('Добавить')));
    await tester.pumpAndSettle();

    final createdWrite = api.writes.lastWhere((w) => w.path == 'workspace/projects');
    expect(createdWrite.data['name'], 'Remote Repo');
    expect(createdWrite.data['path'], '/home/dev/remote-repo');
    expect(createdWrite.data['machine_id'], 'laptop');
    expect(createdWrite.data['default_machine'], 'laptop');
  });

  testWidgets('edit and remove a project folder on its own machine', (tester) async {
    final api = _FakeWorkspaceApi()..currentId = 'laptop';
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:ProjectsScreen(active:true, api:api))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sample App'));
    await tester.pumpAndSettle();
    final menu = find.byTooltip('Действия с папкой');
    await tester.ensureVisible(menu);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Изменить папку'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    final field = find.descendant(of:dialog, matching:find.byType(TextField));
    expect(tester.widget<TextField>(field).controller!.text, api.threads.first['folder_path']);
    await tester.enterText(field, r'D:\example');
    await tester.tap(find.descendant(of:dialog, matching:find.text('Сохранить')));
    await tester.pumpAndSettle();
    expect(api.writes.last.data['machine_id'],'main');
    expect(api.writes.last.data['path'],r'D:\example');
    await tester.ensureVisible(menu);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Удалить привязку'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of:dialog, matching:find.text('Удалить привязку')));
    await tester.pumpAndSettle();
    expect(api.writes.last.data['action'],'unbind');
    expect(api.writes.last.data['expected_path'],r'D:\example');
    expect(find.text('Папки ещё не привязаны.'),findsOneWidget);
  });

  testWidgets('bind folder dialog also supports picking folder on current PC', (tester) async {
    final api = _FakeWorkspaceApi()..currentId = 'laptop';
    api.machines.last['status'] = 'online';
    addTearDown(api.client.close);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProjectsScreen(
          active: true,
          api: api,
          pickDirectory: ({String? dialogTitle, String? initialDirectory}) async =>
              r'C:\projects\sample-app',
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Sample App'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Папка'));
    await tester.pumpAndSettle();

    final dialog = find.byType(AlertDialog);
    await tester.tap(find.descendant(of: dialog, matching: find.text('Выбрать папку')));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: dialog,
        matching: find.text('Папка привязана к машине: Ноут (laptop) · это устройство'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.descendant(of: dialog, matching: find.text('Привязать')));
    await tester.pumpAndSettle();

    final bindWrite = api.writes.lastWhere((w) => w.path == 'workspace/projects');
    expect(bindWrite.data['action'], 'bind');
    expect(bindWrite.data['machine_id'], 'laptop');
    expect(bindWrite.data['path'], r'C:\projects\sample-app');
  });

  testWidgets('add a second folder on the original machine and use it in a chat', (tester) async {
    final api = _FakeWorkspaceApi()..currentId = 'laptop';
    addTearDown(api.client.close);
    final original = api.projects.first['bindings']['main']['path'];
    api.machines.last['status'] = 'online';
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ProjectsScreen(active: true, api: api))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sample App'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Папка'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    final selector = find.descendant(of: dialog, matching: find.byType(DropdownButton<String>));
    expect(tester.widget<DropdownButton<String>>(selector).items!.map((i) => i.value),
        unorderedEquals(['main', 'laptop']));
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Основной ПК (main)').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: dialog, matching: find.byType(TextField)), '/second');
    await tester.pump();
    await tester.tap(find.descendant(of: dialog, matching: find.text('Привязать')));
    await tester.pumpAndSettle();
    final request = api.writes.lastWhere((w) => w.path == 'workspace/projects').data;
    expect(request, containsPair('append', true));
    expect(request['machine_id'], 'main');
    expect(find.text(original), findsWidgets);
    expect(find.text('/second'), findsOneWidget);
    await tester.ensureVisible(find.text('Новый чат'));
    await tester.tap(find.text('Новый чат'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(DropdownButtonFormField<String>, 'Рабочая папка'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('/second').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Проверить вторую папку');
    await tester.tap(find.text('Отправить'));
    await tester.pumpAndSettle();
    expect(api.writes.lastWhere((w) => w.path == 'workspace/threads/start').data['folder_path'], '/second');
  });

  testWidgets('folder picker shows an unavailable machine in both themes and screen sizes', (tester) async {
    final api = _FakeWorkspaceApi();
    addTearDown(api.client.close);
    addTearDown(tester.view.reset);
    final appearance = Appearance();
    final brightness = ValueNotifier(Brightness.light);
    addTearDown(brightness.dispose);
    api.machines.last['label'] = 'Дополнительная рабочая машина с длинным именем';
    await tester.pumpWidget(ValueListenableBuilder<Brightness>(
      valueListenable: brightness,
      builder: (_, mode, home) => MaterialApp(theme: appearance.build(mode), home: home),
      child: Scaffold(body: ProjectsScreen(active: true, api: api)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sample App'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Папка'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    await tester.tap(find.descendant(of: dialog, matching: find.byType(DropdownButton<String>)));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Дополнительная рабочая').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.descendant(of: dialog, matching: find.byType(TextField)), '/offline');
    final submit = find.widgetWithText(FilledButton, 'Привязать');
    for (final mode in Brightness.values) {
      brightness.value = mode;
      for (final size in [const Size(360, 720), const Size(1440, 900)]) {
        for (final scale in size.width < 400 ? [1.0] : [1.0, 1.25, 1.5]) {
          tester.view.devicePixelRatio = scale;
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(Theme.of(tester.element(dialog)).brightness, mode);
          expect(find.text('Машина сейчас недоступна'), findsOneWidget);
          expect(tester.widget<FilledButton>(submit).onPressed, isNull);
          expect(tester.takeException(), isNull);
        }
      }
    }
  });

  testWidgets('on Windows uses native apogeus/files channel instead of buggy file_picker FFI',
      (tester) async {
    if (!Platform.isWindows) return;
    const channel = MethodChannel('apogeus/files');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'pickDirectory') return r'D:\projects\demo';
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final api = _FakeWorkspaceApi()..currentId = 'main';
    addTearDown(api.client.close);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ProjectsScreen(active: true, api: api)),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Добавить проект'));
    await tester.pumpAndSettle();

    final dialog = find.byType(AlertDialog);
    await tester.tap(find.descendant(of: dialog, matching: find.text('Выбрать папку')));
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'pickDirectory');
    expect(find.descendant(of: dialog, matching: find.text(r'D:\projects\demo')), findsOneWidget);
    expect(find.descendant(of: dialog, matching: find.text('demo')), findsOneWidget);
  });
}
