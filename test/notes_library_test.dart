import 'dart:convert';
import 'dart:typed_data';

import 'package:apogeus_app/attachment_preview.dart';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/notes_library.dart';
import 'package:apogeus_app/notes.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';

class LibraryApi extends ChatApi {
  final requests = <Uri>[];
  final original = <String, dynamic>{
    'id': 1,
    'title': 'Рабочая запись',
    'text': 'Описание заметки',
    'tags': ['Проект'],
    'artifact_ids': <int>[],
    'related_note_ids': [2],
    'revision': 7,
  };
  final related = <String, dynamic>{
    'id': 2,
    'title': 'План проекта',
    'text': 'Текст',
  };
  final image = <String, dynamic>{
    'id': 'artifact-image',
    'kind': 'image',
    'title': 'График',
    'size': 2048,
  };
  final file = <String, dynamic>{
    'id': 'artifact-file',
    'kind': 'file',
    'title': 'Ведомость',
    'name': 'ведомость.MD',
    'mime_type': 'application/octet-stream',
    'size': 512,
  };
  Json? patch;
  bool deleted = false;
  final reads = <String>[];
  @override
  Future<Uint8List> attachmentBytes(Json item) async {
    reads.add(item['id'] as String);
    if (item['kind'] == 'image') {
      return base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jacsAAAAASUVORK5CYII=');
    }
    return Uint8List.fromList(
        utf8.encode('# План работ\n\n- Проверка таблицы'));
  }

  @override
  Future<Json> get(String path) async {
    final uri = Uri.parse(path);
    requests.add(uri);
    switch (uri.path) {
      case 'notes':
        return {
          'notes': [if (!deleted) original, related]
        };
      case 'workspace':
        return {'projects': [{'id': 'p_stable', 'name': 'Мой проект'}]};
      case 'notes/1':
        return original;
      case 'notes/2':
        return related;
      case 'artifacts/artifact-image':
        return image;
      case 'artifacts/artifact-file':
        return file;
      case 'artifacts':
        final kind = uri.queryParameters['kind'];
        final next = uri.queryParameters['offset'];
        return {
          'artifacts': next != null
              ? [file]
              : kind == 'file'
                  ? [file]
                  : [image],
          if (kind == 'all' && next == null) 'next_offset': 25,
        };
      default:
        throw StateError(path);
    }
  }

  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    if (path == 'notes/1/delete') {
      expect(data, {'revision': 7});
      return {'action_id': '123456'};
    }
    if (path == 'actions/123456/decision') {
      expect(data, {'choice': 'once'});
      deleted = true;
      return {'state': 'approved'};
    }
    if (path == 'notes') {
      expect(method, 'POST');
      patch = Map.of(data);
      return {...data, 'id': 3};
    }
    expect(path, 'notes/1');
    expect(method, 'PATCH');
    patch = Map.of(data);
    if (data.containsKey('tags')) expect(data['tags'], 'Проект');
    original.addAll(data);
    original['tags'] = ['Проект'];
    return original;
  }
}

void main() {
  testWidgets('deleting from the editor requires confirmation and refreshes the library', (tester) async {
    tester.view.physicalSize = const Size(1250, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = LibraryApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: NotesScreen(active: true, api: api))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Редактировать заметку'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Удалить заметку'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(api.deleted, false);
    await tester.tap(find.byTooltip('Удалить заметку'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Удалить'));
    await tester.pumpAndSettle();
    expect(api.deleted, true);
    expect(find.text('Рабочая запись'), findsNothing);
    expect(find.text('Заметка «Рабочая запись» удалена.'), findsOneWidget);
  });

  testWidgets('a note created from a decision goes into the shared library', (tester) async {
    final api = LibraryApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
      body: TextButton(
        onPressed: () => showProjectNotes(context, api, {'id': 'p_stable'}, decision: 'dec_test'),
        child: const Text('Открыть решение')),
    ))));
    await tester.tap(find.text('Открыть решение'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Создать заметку'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Заголовок'), 'Решение');
    await tester.enterText(find.widgetWithText(TextField, 'Текст заметки'), 'Обсудить');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(api.patch!['project_ids'], ['p_stable']);
    expect(api.patch!['decision_ids'], ['dec_test']);
  });

  testWidgets('a project decision links an existing note without copying it', (tester) async {
    final api = LibraryApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
      body: TextButton(
        onPressed: () => showProjectNotes(context, api, {'id': 'p_stable'}, decision: 'dec_test'),
        child: const Text('Открыть решение')),
    ))));
    await tester.tap(find.text('Открыть решение'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Привязать существующую'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Рабочая запись'));
    await tester.pumpAndSettle();
    expect(api.patch, {'project_ids': ['p_stable'], 'decision_ids': ['dec_test'], 'revision': 7});
    expect(find.text('Рабочая запись'), findsOneWidget);
  });

  testWidgets('desktop editor shows live preview and saves with Ctrl+S',
      (tester) async {
    tester.view.physicalSize = const Size(1250, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = LibraryApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: NotesScreen(active: true, api: api)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Редактировать заметку'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextField, 'Текст заметки');
    await tester.enterText(field, '## Изменённый текст');
    await tester.pumpAndSettle();
    expect(field, findsOneWidget);
    expect(find.text('Изменённый текст', findRichText: true), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(api.patch!['text'], '## Изменённый текст');
  });

  testWidgets(
      'phone editor formats text, previews it and protects unsaved changes',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = LibraryApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: NotesScreen(active: true, api: api)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Рабочая запись'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Редактировать заметку'));
    await tester.pumpAndSettle();
    final field = find.widgetWithText(TextField, 'Текст заметки');
    final controller = tester.widget<TextField>(field).controller!;
    await tester.enterText(field, 'Обновление');
    await tester.pump(const Duration(milliseconds: 600));
    controller.selection =
        TextSelection(baseOffset: 0, extentOffset: controller.text.length);
    await tester.tap(find.byTooltip('Полужирный'));
    await tester.pumpAndSettle();
    expect(controller.text, '**Обновление**');
    await tester.tap(find.byTooltip('Предпросмотр'));
    await tester.pumpAndSettle();
    expect(find.text('Обновление', findRichText: true), findsOneWidget);
    await tester.tap(find.byTooltip('Закрыть'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Продолжить редактирование'));
    await tester.pumpAndSettle();
    expect(api.patch, isNull);
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(api.patch!['revision'], 7);
    expect(api.patch!['text'], '**Обновление**');
    expect(api.patch!.containsKey('related_note_ids'), isFalse);
    expect(find.text('Обновление', findRichText: true), findsOneWidget);
  });

  testWidgets(
      'notes and artifact tabs search separately, paginate and preserve links',
      (tester) async {
    tester.view.physicalSize = const Size(1250, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = LibraryApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: NotesScreen(active: true, api: api)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Рабочая запись'), findsNWidgets(2));
    expect(find.text('График'), findsNothing);
    expect(api.requests.any((r) => r.path == 'artifacts'), isFalse);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Артефакты'));
    await tester.pumpAndSettle();
    expect(find.text('Рабочая запись'), findsNothing);
    expect(
        api.requests.where((r) => r.path == 'artifacts').last.queryParameters,
        {'kind': 'all'});
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.text('Загрузить ещё'));
    await tester.pumpAndSettle();
    expect(api.requests.last.queryParameters['offset'], '25');
    expect(find.text('Ведомость'), findsOneWidget);

    await tester.tap(find.text('Изображения'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'график');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
    expect(
        api.requests.where((r) => r.path == 'artifacts').last.queryParameters,
        {'kind': 'image', 'q': 'график'});
    expect(find.text('Рабочая запись'), findsNothing);

    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.widgetWithText(ChoiceChip, 'Заметки'));
    await tester.pumpAndSettle();

    expect(find.text('Связанные заметки'), findsOneWidget);
    await tester.tap(find.byTooltip('Изменить связи'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Мой проект'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'График'));
    await tester.tap(find.text('Сохранить связи'));
    await tester.pumpAndSettle();
    expect(api.patch!['revision'], 7);
    expect(api.patch!['artifact_ids'], ['artifact-image']);
    expect(api.patch!['project_ids'], ['p_stable']);
    expect(api.patch!.containsKey('related_note_ids'), isFalse);
    expect(find.text('Связанные артефакты'), findsOneWidget);
  });

  testWidgets('phone opens Markdown in place and returns to filtered files',
      (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = LibraryApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: NotesScreen(active: true, api: api))));
    await tester.pumpAndSettle();
    expect(find.text('Рабочая запись'), findsOneWidget);
    final tab = find.widgetWithText(ChoiceChip, 'Файлы');
    await tester.ensureVisible(tab);
    await tester.tap(tab);
    await tester.pumpAndSettle();
    expect(api.reads, isEmpty);
    await tester.tap(find.text('Ведомость'));
    await tester.pumpAndSettle();
    expect(find.byType(DocumentMarkdown), findsOneWidget);
    expect(find.text('План работ', findRichText: true), findsOneWidget);
    expect(api.reads, ['artifact-file']);
    await tester.tap(find.text('К списку'));
    await tester.pumpAndSettle();
    expect(find.text('Ведомость'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('resized search keeps focus and leaves room for results',
      (tester) async {
    tester.view.physicalSize = const Size(768, 550);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = LibraryApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!),
      home: Scaffold(body: NotesScreen(active: true, api: api)),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'Рабочая');
    tester.view.physicalSize = const Size(360, 300);
    await tester.pumpAndSettle();
    final search = tester.widget<TextField>(find.byType(TextField));
    expect(search.focusNode!.hasFocus, isTrue);
    expect(search.controller!.text, 'Рабочая');
    await tester.tap(find.text('Рабочая запись'));
    await tester.pumpAndSettle();
    expect(find.text('К списку'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
