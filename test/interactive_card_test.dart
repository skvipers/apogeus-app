import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:apogeus_app/appearance.dart';
import 'package:apogeus_app/chat.dart';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/interactive_card.dart';
import 'package:apogeus_app/ui_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'chat_reliability_test.dart' show FakeApi;

Json checklist(int revision) => {
      'type': 'interactive',
      'version': 1,
      'id': 'weekend',
      'revision': revision,
      'layout': 'list',
      'columns': 1,
      'title': 'Weekend',
      'text': 'Packing list',
      'items': [
        {
          'id': 'tea',
          'label': revision == 0 ? 'Pack tea' : '✓ Packed tea $revision',
          'enabled': true
        }
      ],
      'fallback':
          'Weekend\nPacking list\n${revision == 0 ? "Pack tea" : "✓ Packed tea $revision"}',
    };

Json board() => {
      'type': 'interactive',
      'version': 1,
      'id': 'game',
      'revision': 3,
      'layout': 'grid',
      'columns': 3,
      'title': 'Крестики-нолики',
      'text': 'Выберите клетку',
      'items': [
        for (var i = 0; i < 9; i++)
          {
            'id': 'cell$i',
            'label': i == 0
                ? 'X'
                : i == 4
                    ? 'O'
                    : '',
            'enabled': i != 0 && i != 4
          }
      ],
    };

Json row(Json card) => {
      'id': 'reply-1',
      'seq': 2,
      'role': 'assistant',
      'status': 'complete',
      'origin': 'core',
      'text': 'For tomorrow.\n\n${card['fallback']}',
      'cards': [card],
      'attachments': [],
      'action_ids': [],
    };

class CardApi extends FakeApi {
  @override
  bool get sessionCurrent => true;
  CardApi() {
    accepted['q'] = {
      'id': 'q',
      'seq': 1,
      'role': 'owner',
      'status': 'complete',
      'origin': 'app',
      'text': 'Make a checklist',
      'attachments': [],
      'action_ids': []
    };
    accepted['reply-1'] = row(checklist(0));
  }
  final requests = <({Json data, String? id})>[];
  Completer<Json> ack = Completer<Json>();
  int reads = 0;

  @override
  Future<Json> get(String path) async {
    if (path == 'session') return {...await super.get(path), 'role': 'owner'};
    if (path == 'messages/reply-1') {
      reads++;
      return {'message': accepted['reply-1']};
    }
    return super.get(path);
  }

  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) {
    expect(path, 'messages/reply-1/card-action');
    expect(method, 'POST');
    requests.add((data: data, id: id));
    return ack.future;
  }
}

void main() {
  test(
      'invalid or unknown version falls back to text; only the full fallback suffix is removed',
      () {
    final list = checklist(0);
    final view = InteractiveCardView.parse(list)!;
    expect(view.removeFallback(list['fallback']), '');
    expect(view.removeFallback('Summary\n\n${list['fallback']}'), 'Summary');
    expect(
        view.removeFallback('Summary\n\n${list['fallback']}…'), endsWith('…'));
    for (final fields in [
      {'version': 2},
      {'columns': 99},
      {'items': 'command'},
      {'revision': -1},
      {
        'items': [...list['items'], ...list['items']]
      },
      {
        'items': [
          {'id': 'a', 'label': 'Open', 'enabled': 'yes'}
        ]
      },
    ]) {
      expect(InteractiveCardView.parse({...list, ...fields}), isNull);
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets('inline card answer is sent independently of chat, $brightness', (tester) async {
      final dir = Directory.systemTemp.createTempSync('card-input-');
      final draft = TextEditingController(text: 'Unsent chat draft');
      final api = CardApi();
      final initial = {...checklist(0), 'input': {'label': 'Signal code', 'max_length': 12}};
      api.accepted['reply-1'] = row(initial);
      try {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(400, 800);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(MaterialApp(theme: Appearance.current.build(brightness),
          home: Scaffold(body: ChatScreen(draft: draft, api: api, storageDirectory: dir))));
        await tester.pump(); await tester.pump();
        final field = find.descendant(of: find.byType(InteractiveChatCard), matching: find.byType(TextField));
        expect(tester.widget<TextField>(field).decoration!.labelText, 'Signal code');
        await tester.ensureVisible(field);
        await tester.enterText(field, 'North');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(api.requests.single.data, {'card_id':'weekend','revision':0,'value':'North'});
        expect(draft.text, 'Unsent chat draft');
        api.ack.complete({'message':row(checklist(1))});
        await tester.pump(); await tester.pump();
        expect(field, findsNothing);
        expect(find.text('✓ Packed tea 1'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox());
        draft.dispose(); api.client.close(); dir.deleteSync(recursive: true);
      }
    });
  }

  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 1.25, 1.5]) {
      testWidgets(
          'board supports keyboard and labeled cells, $brightness at $scale',
          (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(scale == 1.5 ? 320 : 1000, 720);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final previous = uiLanguage.value;
        uiLanguage.value = brightness == Brightness.dark ? 'ru' : 'en';
        addTearDown(() => uiLanguage.value = previous);
        final semantics = tester.ensureSemantics();
        final taps = <String>[];
        await tester.pumpWidget(MaterialApp(
          theme: Appearance.current.build(brightness),
          home: Scaffold(
              body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: InteractiveChatCard(
                view: InteractiveCardView.parse(board())!,
                connected: true,
                pending: false,
                onChoose: taps.add),
          )),
        ));
        expect(
            find.bySemanticsLabel(uiText('Строка {0}, столбец {1}. {2}',
                [1, 2, uiText('Пустая клетка')])),
            findsOneWidget);
        expect(
            tester
                .widget<TextButton>(find.byKey(const ValueKey('cell0')))
                .onPressed,
            isNull);
        final cell = tester.getSize(find.byKey(const ValueKey('cell1')));
        expect(cell.width, closeTo(cell.height, 0.01));
        expect(cell.width, inInclusiveRange(48.0, 76.0));
        expect(tester.getSize(find.byType(Table)).width,
            closeTo(cell.width * 3, 0.01));
        expect(find.text('·'), findsNothing);
        expect(find.text('X'), findsOneWidget);
        expect(find.text('O'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(taps, ['cell1']);
        semantics.dispose();
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
      'empty boards keep square targets and named grid choices can wrap',
      (tester) async {
    Future<void> render(List<String> labels) async {
      final raw = {
        ...board(),
        'title': 'Custom layout',
        'items': [
          for (var i = 0; i < labels.length; i++)
            {'id': '$i', 'enabled': true, 'label': labels[i]},
        ]
      };
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Center(
        child: SizedBox(
            width: 742,
            child: InteractiveChatCard(
              view: InteractiveCardView.parse(raw)!,
              connected: true,
              pending: false,
              onChoose: (_) {},
            )),
      ))));
    }

    await render(List.filled(9, ''));
    expect(tester.getSize(find.byType(Table)), const Size(228, 228));
    expect(find.text('·'), findsNothing);
    await render(['First option', 'Second option', 'Third option']);
    expect(tester.getSize(find.byType(Table)).width, 742);
    expect(
        find.widgetWithText(OutlinedButton, 'Second option'), findsOneWidget);
  });

  testWidgets('unsupported card version is only the message text',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('apogeus-unknown-card-');
    final api = CardApi(), draft = TextEditingController();
    final unsupported = {
      ...checklist(0),
      'version': 2,
      'fallback': 'Try [choice](https://example.test/)'
    };
    api.accepted['reply-1'] = row(unsupported);
    try {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body:
                  ChatScreen(draft: draft, api: api, storageDirectory: dir))));
      await tester.pump();
      expect(find.byType(InteractiveChatCard), findsNothing);
      expect(find.text('For tomorrow.\n\n${unsupported['fallback']}'),
          findsOneWidget);
      expect(api.requests, isEmpty);
    } finally {
      await tester.pumpWidget(const SizedBox());
      draft.dispose();
      api.client.close();
      dir.deleteSync(recursive: true);
    }
  });

  testWidgets(
      'chat persists authoritative moves; stale HTTP and events cannot revert a card',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('apogeus-interactive-');
    final api = CardApi(), draft = TextEditingController();
    Future<void> open() async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body:
                  ChatScreen(draft: draft, api: api, storageDirectory: dir))));
      await tester.pump();
      await tester.pump();
    }

    Future<void> send(int revision) async {
      api.accepted['reply-1'] = row(checklist(revision));
      api.ws.controller.add(jsonEncode({
        'cursor': 'cursor-$revision',
        'type': 'message.updated',
        'data': api.accepted['reply-1']
      }));
      await tester.pump();
    }

    try {
      await open();
      expect(find.text('Pack tea'), findsOneWidget);
      expect(find.textContaining('For tomorrow.\n\nWeekend'), findsNothing);
      await tester.tap(find.text('Pack tea'));
      await tester.tap(find.text('Pack tea'));
      await tester.pump();
      expect(api.requests.single.data,
          {'card_id': 'weekend', 'revision': 0, 'item_id': 'tea'});
      expect(api.requests.single.id, isNotEmpty);
      expect(find.byType(LinearProgressIndicator), findsWidgets);
      await send(2);
      api.ack.complete({'message': row(checklist(1))});
      await tester.pump();
      expect(find.text('✓ Packed tea 2'), findsOneWidget);
      await send(1);
      expect(find.text('✓ Packed tea 2'), findsOneWidget);
      api.ack = Completer<Json>();
      await tester.tap(find.text('✓ Packed tea 2'));
      api.accepted['reply-1'] = row(checklist(4));
      api.ack.completeError(ApiFailure(409, 'card_stale', null));
      await tester.pump();
      expect(api.reads, 1);
      expect(find.text('✓ Packed tea 4'), findsOneWidget);
      api.ack = Completer<Json>();
      await tester.tap(find.text('✓ Packed tea 4'));
      api.ack.completeError(ApiFailure(503, 'continuation_failed', null));
      await tester.pump();
      final retryKey = api.requests.last.id;
      expect(find.text('✓ Packed tea 4'), findsOneWidget);
      api.ack = Completer<Json>();
      await tester.tap(find.text('✓ Packed tea 4'));
      expect(api.requests.last.id, retryKey);
      api.ack.complete({'message': row(checklist(5))});
      await tester.pump();
      expect(find.text('✓ Packed tea 5'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      api.available = false;
      await open();
      expect(find.text('✓ Packed tea 5'), findsOneWidget);
      final button =
          tester.widget<OutlinedButton>(find.byKey(const ValueKey('tea')));
      expect(button.onPressed, isNull);
      expect(
          find.text(
              uiText('Действия карточки доступны при подключении к серверу.')),
          findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox());
      draft.dispose();
      api.client.close();
      dir.deleteSync(recursive: true);
    }
  });
}
