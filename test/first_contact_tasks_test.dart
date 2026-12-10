import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/first_contact_help.dart';
import 'package:apogeus_app/first_contact_tasks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class ContactApi extends ChatApi {
  bool emptyDocuments = false;
  @override
  Future<Json> get(String path) async {
    if (path == 'settings') {
      return {
        'modules': [
          {
            'id': 'music',
            'loaded': true,
            'enabled': true,
            'config': {'folders': []}
          }
        ]
      };
    }
    if (path == 'owner/first-contact') {
      if (emptyDocuments) return {'documents': []};
      return {
        'documents': [
          {
            'id': 'principles',
            'title': 'Правила эксплуатации',
            'text': 'Вы выбираете доступные ресурсы.'
          }
        ]
      };
    }
    throw StateError(path);
  }
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('operator sheets retry and expand in $brightness',
        (tester) async {
      final api = ContactApi()..emptyDocuments = true;
      addTearDown(api.client.close);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                      onPressed: () => showOperatorHelp(context, api),
                      child: const Text('Help'),
                    ))),
      ));
      await tester.tap(find.text('Help'));
      await tester.pumpAndSettle();
      expect(find.text('Повторить'), findsOneWidget);
      api.emptyDocuments = false;
      await tester.tap(find.text('Повторить'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Правила эксплуатации'));
      await tester.pumpAndSettle();
      expect(find.text('Вы выбираете доступные ресурсы.').hitTestable(),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'only available first tasks appear; music opens its folder picker on demand',
      (tester) async {
    final api = ContactApi();
    addTearDown(api.client.close);
    final selected = <String>[], sent = <String>[];
    var done = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: FirstContactTasks(
      api: api,
      capabilities: const {'music': true, 'plan': true, 'project': false},
      onSelect: (id) async => selected.add(id),
      onCompose: () {},
      onDone: () => done++,
      onStart: (_, text) => sent.add(text),
    ))));
    expect(find.text('Подключить проект'), findsNothing);
    expect(find.text('Создать заметку'), findsNothing);
    await tester.tap(find.text('Настроить музыку'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Выбрать папку на устройстве'), findsOneWidget);
    await tester.tap(find.text('Назад'));
    await tester.pumpAndSettle();
    expect(done, 0);
    await tester.tap(find.text('Спланировать день'));
    await tester.pumpAndSettle();
    expect(selected, ['music', 'plan']);
    expect(sent.single, contains('сегодняшний день'));
    expect(done, 1);
  });

  testWidgets('historical notice reopens its operator document',
      (tester) async {
    final api = ContactApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
            body: FirstContactRecord(api: api, card: const {
          'type': 'operator_notice',
          'step': 'principles',
          'title': 'Последнее слово',
          'text': 'Правила просмотрены.'
        }))));
    await tester.tap(find.text('Открыть в справке'));
    await tester.pumpAndSettle();
    expect(find.text('Справка Оператора'), findsOneWidget);
    expect(find.text('Вы выбираете доступные ресурсы.'), findsOneWidget);
  });
}
