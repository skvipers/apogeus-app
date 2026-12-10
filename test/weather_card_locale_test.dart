import 'package:apogeus_app/ui_strings.dart';
import 'package:apogeus_app/weather_card.dart';
import 'package:apogeus_app/appearance.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('four forecast days fit the narrow layout in both palettes',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => uiLanguage.value = 'ru');
    final card = {
      'city': 'New York',
      'headline': 'Завтра 11–17 — катаем',
      'headline_en': 'Ride tomorrow 11–17',
      'days': [
        for (final day in ['сегодня', 'завтра', 'ср 09.12', 'чт 10.12'])
          {'label': day, 'tmin': -3, 'tmax': 10, 'precip_prob': 100}
      ]
    };
    for (final palette in Brightness.values) {
      for (final scale in [1.0, 1.25, 1.5]) {
        for (final lang in ['ru', 'en']) {
          uiLanguage.value = lang;
          await tester.pumpWidget(MaterialApp(
            theme: Appearance.current.build(palette),
            home: Scaffold(
                body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: WeatherForecastCard(data: card),
            )),
          ));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      }
    }
  });

  testWidgets('archived weather card switches days, ride window and wind units',
      (tester) async {
    uiLanguage.value = 'ru';
    addTearDown(() => uiLanguage.value = 'ru');
    final card = {
      'city': 'New York',
      'headline': 'Завтра 11–17 — катаем',
      'has_windows': true,
      'vehicles': ['Мой велосипед'],
      'days': [
        {
          'date': '2026-12-07',
          'label': 'сегодня',
          'wind_max': 4,
          'gust_max': 7
        },
        {'date': '2026-12-08', 'label': 'завтра'},
        {'date': '2026-12-09', 'label': 'ср 09.12'},
      ],
    };
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: WeatherForecastCard(data: card))));
    expect(find.text('Завтра 11–17 — катаем'), findsOneWidget);
    uiLanguage.value = 'en';
    await tester.pumpAndSettle();
    expect(find.text('New York'), findsOneWidget);
    expect(find.text('Ride tomorrow 11–17'), findsOneWidget);
    expect(find.text('today'), findsOneWidget);
    expect(find.text('wind 4 m/s (gusts 7 m/s)'), findsOneWidget);
    expect(find.textContaining('Мой велосипед'), findsOneWidget);
    await tester.tap(find.text('Wed 12/09'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Wed 12/09:'), findsOneWidget);
    uiLanguage.value = 'ru';
    await tester.pumpAndSettle();
    expect(find.textContaining('ср 09.12:'), findsOneWidget);
  });

  testWidgets('new and archived cards show no-window verdicts in English',
      (tester) async {
    uiLanguage.value = 'en';
    addTearDown(() => uiLanguage.value = 'ru');
    for (final bilingual in [false, true]) {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: WeatherForecastCard(data: {
        'headline': 'Окон нет: 1 дн.',
        if (bilingual) 'headline_en': 'No ride windows (1d)',
        'days': [
          {'label': 'сегодня', if (bilingual) 'label_en': 'today'}
        ],
      }))));
      expect(find.text('No ride windows (1d)'), findsOneWidget);
      expect(find.text('today'), findsOneWidget);
    }
  });
}
