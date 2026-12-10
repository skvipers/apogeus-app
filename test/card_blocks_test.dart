import 'package:apogeus_app/appearance.dart';
import 'package:apogeus_app/interactive_card.dart';
import 'package:apogeus_app/ui_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> payload(String kind) => {
      'type': 'interactive',
      'version': 1,
      'id': 'week',
      'revision': 0,
      'layout': 'list',
      'columns': 1,
      'title': 'Week',
      'intro': 'Daily observations',
      'text': 'Legacy summary including every value',
      'items': [
        {'id': 'more', 'label': 'Details', 'enabled': true}
      ],
      'blocks': [
        {
          'type': 'group',
          'columns': 2,
          'blocks': [
            {
              'type': 'metric',
              'label': 'Today',
              'value': '12.4',
              'tone': 'accent'
            },
            {'type': 'metric', 'label': 'Yesterday', 'value': '8.1'}
          ]
        },
        {
          'type': 'chart',
          'kind': kind,
          'title': 'Net change',
          'unit': 'kg',
          'labels': ['Mon', 'Tue', 'Wed'],
          'series': [
            {
              'label': 'Actual',
              'values': [4, -3, 8],
              'tone': 'accent'
            }
          ]
        },
        {
          'type': 'table',
          'title': 'Samples',
          'columns': ['Item', 'Count'],
          'rows': [
            for (var i = 0; i < 6; i++) ['Item $i', i]
          ]
        },
        {
          'type': 'diagram',
          'title': 'Flow',
          'description': 'The input feeds the output.',
          'elements': [
            {
              'type': 'arrow',
              'x1': 10,
              'y1': 30,
              'x2': 90,
              'y2': 30,
              'tone': 'accent'
            }
          ]
        },
      ]
    };

void main() {
  testWidgets(
      'a composed chat card reflows, recolors and lets the owner inspect actual data',
      (tester) async {
    uiLanguage.value = 'en';
    addTearDown(() => uiLanguage.value = 'ru');
    String? action;
    Future<void> render(
        double width, double scale, Brightness brightness, String kind) async {
      final theme = Appearance.current.build(brightness);
      await tester.pumpWidget(MaterialApp(
          theme: theme,
          home: Scaffold(
              body: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: SingleChildScrollView(
                      child: Align(
                          alignment: Alignment.topLeft,
                          child: SizedBox(
                              width: width,
                              child: InteractiveChatCard(
                                  view:
                                      InteractiveCardView.parse(payload(kind))!,
                                  connected: true,
                                  pending: false,
                                  onChoose: (id) => action = id))))))));
      await tester.pumpAndSettle();
    }

    await render(620, 1, Brightness.light, 'bar');
    expect(find.text('Daily observations'), findsOneWidget);
    expect(find.text('Legacy summary including every value'), findsNothing);
    expect(tester.getTopLeft(find.text('Today')).dy,
        tester.getTopLeft(find.text('Yesterday')).dy);
    final lightInk = tester.widget<Text>(find.text('12.4')).style!.color;
    expect(lightInk,
        Appearance.current.build(Brightness.light).colorScheme.primary);
    expect(find.textContaining('Actual · 4 kg'), findsOneWidget);
    final next = find.byTooltip(uiText('Следующее значение'));
    await tester.ensureVisible(next);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.textContaining('Actual · -3 kg'), findsOneWidget);
    expect(action, isNull);
    expect(find.text('Item 5'), findsNothing);
    final expand = find.text(uiText('Все строки ({0})', [6]));
    await tester.ensureVisible(expand);
    await tester.tap(expand);
    await tester.pumpAndSettle();
    expect(find.text('Item 5'), findsOneWidget);
    expect(find.text('The input feeds the output.'), findsOneWidget);
    await render(265, 1.5, Brightness.dark, 'line');
    expect(tester.getTopLeft(find.text('Yesterday')).dy,
        greaterThan(tester.getTopLeft(find.text('Today')).dy));
    final darkInk = tester.widget<Text>(find.text('12.4')).style!.color;
    expect(
        darkInk, Appearance.current.build(Brightness.dark).colorScheme.primary);
    expect(darkInk, isNot(lightInk));
    final plot = find.byWidgetPredicate((w) =>
        w is GestureDetector && w.onTapUp != null && w.child is CustomPaint);
    await tester.ensureVisible(plot);
    final rect = tester.getRect(plot);
    await tester.tapAt(Offset(rect.right - 4, rect.center.dy));
    await tester.pumpAndSettle();
    expect(find.textContaining('Actual · 8 kg'), findsOneWidget);
    expect(action, isNull);
    await tester.ensureVisible(find.text('Details'));
    await tester.tap(find.text('Details'));
    expect(action, 'more');
    expect(tester.takeException(), isNull);
  });
  test(
      'an unknown visual falls back to the full legacy text and preserves its actions',
      () {
    final raw = payload('bar');
    (raw['blocks'] as List).add({'type': 'future-block'});
    final view = InteractiveCardView.parse(raw)!;
    expect(view.blocks, isEmpty);
    expect(view.text, raw['text']);
    expect(view.items.single.id, 'more');
  });
}
