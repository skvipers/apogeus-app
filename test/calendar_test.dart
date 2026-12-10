import 'package:apogeus_app/app_prefs.dart';
import 'package:apogeus_app/calendar.dart';
import 'package:apogeus_app/chat_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _CalendarApi extends ChatApi {
  final requests = <Uri>[];

  @override
  Future<Json> get(String path) async {
    final request = Uri.parse(path);
    requests.add(request);
    final today = DateTime.now().toIso8601String().split('T').first;
    return {
      'calendars': [
        {'id': 'test:personal', 'name': 'Личный', 'color': '#285E78'},
        {'id': 'test:reminders', 'name': 'Напоминания', 'color': '#C08426'},
      ],
      'events': [
        {
          'id': '1',
          'calendar_id': 'test:personal',
          'title': 'Встреча в офисе',
          'start': today,
          'all_day': true,
        },
        {
          'id': '2',
          'calendar_id': 'test:reminders',
          'title': 'Отправить отчёт',
          'start': '${today}T09:30',
          'all_day': false,
        },
      ],
    };
  }
}

void main() {
  testWidgets('calendar filters both the month and the selected day',
      (tester) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() {
      AppPrefs.current.setCalendarVisible('test:reminders', true);
    });
    final api = _CalendarApi();
    addTearDown(api.client.close);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: CalendarScreen(active: true, api: api)),
    ));
    await tester.pumpAndSettle();
    final range = api.requests.single.queryParameters;
    final from = DateTime.parse('${range['from']}T00:00:00Z');
    final to = DateTime.parse('${range['to']}T00:00:00Z');
    expect(from.weekday, DateTime.monday);
    expect(to.difference(from).inDays, 41);
    expect(find.text('Отправить отчёт'), findsWidgets);

    await tester.tap(find.widgetWithText(CheckboxListTile, 'Напоминания'));
    await tester.pumpAndSettle();
    expect(find.text('Отправить отчёт'), findsNothing);
    expect(find.text('Встреча в офисе'), findsWidgets);

    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Календари'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<CheckboxListTile>(
            find.widgetWithText(CheckboxListTile, 'Напоминания'),
          )
          .value,
      isFalse,
    );
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Напоминания'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(CheckboxListTile).first)).pop();
    await tester.pumpAndSettle();
    expect(find.text('Отправить отчёт'), findsOneWidget);
    await tester.tap(find.byTooltip('Следующий месяц'));
    await tester.pumpAndSettle();
    expect(api.requests.last.queryParameters, isNot(range));
    expect(tester.takeException(), isNull);
  });
}
