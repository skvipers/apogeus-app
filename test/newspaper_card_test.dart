import 'package:apogeus_app/newspaper_card.dart';
import 'package:apogeus_app/newspaper_strings.dart';
import 'package:apogeus_app/ui_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrapCard(Map<String, dynamic> data, {double width = 700}) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: width,
          child: SingleChildScrollView(
            child: NewspaperCard(data: data),
          ),
        ),
      ),
    ),
  );
}

void main() {
  tearDown(() {
    uiLanguage.value = 'ru';
  });

  testWidgets('NewspaperCard renders masthead, issue and articles in Russian',
      (tester) async {
    uiLanguage.value = 'ru';
    await tester.pumpWidget(_wrapCard({
      'type': 'newspaper',
      'title': 'Apogeus Times',
      'subtitle': 'Личный выпуск новостей',
      'grayscale_photos': true,
      'issue_number': 7,
      'date_label': 'Четверг, 26 ноября 2026',
      'articles': [
        {
          'headline': 'Главная новость дня',
          'summary': 'Короткий лид главной статьи.',
          'source': 'Редакция',
          'url': 'https://example.com/1',
          'image_url': '',
        },
        {
          'headline': 'Вторая колонка',
          'summary': 'Текст второй колонки.',
          'source': 'Хабр',
          'url': '',
          'image_url': '',
        },
      ],
    }));
    await tester.pumpAndSettle();

    expect(find.text('Apogeus Times'), findsOneWidget);
    expect(find.text('ВЫП. №7'), findsOneWidget);
    expect(find.text('ЛИЧНОЕ ИЗДАНИЕ'), findsOneWidget);
    expect(find.text('Личный выпуск новостей'), findsOneWidget);
    expect(find.text('ЧЕТВЕРГ, 26 НОЯБРЯ 2026'), findsOneWidget);
    expect(find.text('APOGEUS TIMES  ·  СТР. 1  ·  №7'), findsOneWidget);
    expect(find.text('Главная новость дня'), findsOneWidget);
    expect(find.text('Вторая колонка'), findsOneWidget);
    expect(find.text('Читать →'), findsNWidgets(2));
    expect(find.text('Оригинал ↗'), findsOneWidget);
  });

  testWidgets(
      'NewspaperCard localizes historic card chrome in English while preserving user articles',
      (tester) async {
    uiLanguage.value = 'en';
    await tester.pumpWidget(_wrapCard({
      'type': 'newspaper',
      'title': 'Apogeus Times',
      'subtitle': 'Личный выпуск новостей',
      'grayscale_photos': true,
      'issue_number': 7,
      'date_label': 'Четверг, 26 ноября 2026',
      'articles': [
        {
          'headline': 'Главная новость дня',
          'summary': 'Короткий лид главной статьи.',
          'source': 'Медуза',
          'url': 'https://example.com/1',
          'image_url': '',
        },
        {
          'headline': 'Вторая колонка',
          'summary': 'Текст второй колонки.',
          'source': 'Хабр',
          'url': '',
          'image_url': '',
        },
      ],
    }));
    await tester.pumpAndSettle();

    expect(find.text('Apogeus Times'), findsOneWidget);
    expect(find.text('ISSUE 7'), findsOneWidget);
    expect(find.text('PERSONAL EDITION'), findsOneWidget);
    expect(find.text('Personal news digest'), findsOneWidget);
    expect(find.text('THURSDAY, NOVEMBER 26, 2026'), findsOneWidget);
    expect(find.text('APOGEUS TIMES  ·  P. 1  ·  NO. 7'), findsOneWidget);
    expect(find.text('Read →'), findsNWidgets(2));
    expect(find.text('Original ↗'), findsOneWidget);

    // No Russian chrome leaks in EN mode.
    expect(find.text('ВЫП. №7'), findsNothing);
    expect(find.text('ЛИЧНОЕ ИЗДАНИЕ'), findsNothing);
    expect(find.text('Личный выпуск новостей'), findsNothing);
    expect(find.text('ЧЕТВЕРГ, 26 НОЯБРЯ 2026'), findsNothing);
    expect(find.text('Читать →'), findsNothing);
    expect(find.text('Оригинал ↗'), findsNothing);

    // Actual user-supplied news articles & source names remain verbatim.
    expect(find.text('Главная новость дня'), findsOneWidget);
    expect(find.text('Вторая колонка'), findsOneWidget);
    expect(find.text('Медуза'), findsOneWidget);
    expect(find.text('Хабр'), findsOneWidget);

    // Reader dialog is localized too.
    await tester.tap(find.text('Read →').first);
    await tester.pumpAndSettle();
    expect(find.text('Read original'), findsOneWidget);
    expect(find.text('Читать оригинал'), findsNothing);
  });

  testWidgets(
      'Special edition, empty fallbacks, briefs column and live language switch',
      (tester) async {
    uiLanguage.value = 'ru';
    final data = <String, dynamic>{
      'type': 'newspaper',
      'title': 'Вечерний Тбилиси',
      'subtitle': '',
      'grayscale_photos': true,
      'issue_number': null,
      'date_label': '',
      'articles': [
        {
          'headline': 'Lead story',
          'summary': 'Short lead text.',
          'source': '',
          'url': 'https://example.com/lead',
          'image_url': '',
        },
        {
          'headline': 'Feature story',
          'summary': 'Feature summary.',
          'category_key': 'tech',
          'source': 'Verge',
          'url': '',
          'image_url': '',
        },
        {
          'headline': 'Brief one',
          'summary': 'Brief one summary.',
          'source': 'Wire',
          'url': '',
          'image_url': '',
        },
        {
          'headline': 'Brief two',
          'summary': 'Brief two summary.',
          'source': 'Desk',
          'url': '',
          'image_url': '',
        },
      ],
    };

    await tester.pumpWidget(_wrapCard(data));
    await tester.pumpAndSettle();

    expect(find.text('Вечерний Тбилиси'), findsOneWidget);
    expect(find.text('СПЕЦВЫПУСК'), findsOneWidget);
    expect(find.text('Все главные новости дня'), findsOneWidget);
    expect(find.text('СВЕЖИЙ ВЫПУСК'), findsOneWidget);
    expect(find.text('ГЛАВНАЯ ТЕМА'), findsOneWidget);
    expect(find.text('ТЕХНОЛОГИИ'), findsOneWidget);
    expect(find.text('КОРОТКО'), findsOneWidget);
    expect(find.text('ВЕЧЕРНИЙ ТБИЛИСИ  ·  СТР. 1  ·  ВЫПУСК'), findsOneWidget);

    // Switch live to English.
    uiLanguage.value = 'en';
    await tester.pumpAndSettle();

    expect(find.text('Вечерний Тбилиси'), findsOneWidget);
    expect(find.text('SPECIAL EDITION'), findsOneWidget);
    expect(find.text("All the day's top news"), findsOneWidget);
    expect(find.text('LATEST ISSUE'), findsOneWidget);
    expect(find.text('TOP STORY'), findsOneWidget);
    expect(find.text('TECH'), findsOneWidget);
    expect(find.text('IN BRIEF'), findsOneWidget);
    expect(find.text('ВЕЧЕРНИЙ ТБИЛИСИ  ·  P. 1  ·  ISSUE'), findsOneWidget);
    expect(find.textContaining('ВЫПУСК'), findsNothing);
  });

  testWidgets('Demo issue (structured and historic) localizes in RU and EN',
      (tester) async {
    final historicDemo = <String, dynamic>{
      'type': 'newspaper',
      'title': 'Apogeus Times',
      'subtitle': 'Личный выпуск новостей',
      'grayscale_photos': true,
      'issue_number': 1,
      'date_iso': '2026-12-07',
      'date_label': 'Понедельник, 7 декабря 2026',
      'articles': [
        {
          'headline': 'Apogeus научился верстать личную газету',
          'summary':
              'Свежие новости и подборки теперь складываются в классическую полосу '
              'с заголовочной шапкой, колонками и чёрно-белым фильтром для фотографий.',
          'source': 'Редакция',
          'url': '',
          'image_url': '',
        },
        {
          'headline': 'Название газеты и фильтр настраиваются',
          'summary':
              'В Настройках → Модули → Газета или через /newspaper title и /newspaper bw '
              'можно сменить шапку и переключить ч/б режим.',
          'source': 'Справка',
          'url': '',
          'image_url': '',
        },
        {
          'headline': 'Как собрать настоящий выпуск',
          'summary':
              'Просто попроси в чате: «Собери газету по главным новостям дня» — '
              'ассистент сам подготовит материалы и оформит номер.',
          'source': 'Совет',
          'url': '',
          'image_url': '',
        },
      ],
    };

    uiLanguage.value = 'en';
    await tester.pumpWidget(_wrapCard(historicDemo));
    await tester.pumpAndSettle();

    expect(find.text('MONDAY, DECEMBER 7, 2026'), findsOneWidget);
    expect(find.text('Apogeus can now lay out a personal newspaper'),
        findsOneWidget);
    expect(find.text('Newspaper title and filter are customizable'),
        findsOneWidget);
    expect(find.text('How to build a real issue'), findsOneWidget);
    expect(find.text('EDITORIAL'), findsOneWidget);
    expect(find.text('GUIDE'), findsOneWidget);
    expect(find.text('TIP'), findsOneWidget);

    uiLanguage.value = 'ru';
    await tester.pumpAndSettle();

    expect(find.text('ПОНЕДЕЛЬНИК, 7 ДЕКАБРЯ 2026'), findsOneWidget);
    expect(find.text('Apogeus научился верстать личную газету'), findsOneWidget);
    expect(find.text('РЕДАКЦИЯ'), findsOneWidget);
    expect(find.text('СПРАВКА'), findsOneWidget);
    expect(find.text('СОВЕТ'), findsOneWidget);
  });

  testWidgets('Custom subtitle and custom category are never translated',
      (tester) async {
    uiLanguage.value = 'en';
    await tester.pumpWidget(_wrapCard({
      'type': 'newspaper',
      'title': 'Утренний вестник',
      'subtitle': 'Новости нашего двора',
      'issue_number': 3,
      'date_iso': '2026-12-07',
      'articles': [
        {
          'headline': 'Открыли новую кофейню',
          'summary': 'Рядом с парком появилась кофейня.',
          'category': 'Городские заметки',
          'source': 'Соседи',
          'url': '',
          'image_url': '',
        },
      ],
    }));
    await tester.pumpAndSettle();

    expect(find.text('Утренний вестник'), findsOneWidget);
    expect(find.text('Новости нашего двора'), findsOneWidget);
    expect(find.text('ГОРОДСКИЕ ЗАМЕТКИ'), findsOneWidget);
    expect(find.text('Открыли новую кофейню'), findsOneWidget);
    expect(find.text('MONDAY, DECEMBER 7, 2026'), findsOneWidget);
    expect(find.text('ISSUE 3'), findsOneWidget);
  });

  test('newspaperDateHeader parses ISO, RU, EN dates and preserves custom text',
      () {
    uiLanguage.value = 'en';
    expect(
      newspaperDateHeader({'date_iso': '2026-11-26'}),
      'THURSDAY, NOVEMBER 26, 2026',
    );
    expect(
      newspaperDateHeader({'date_label': 'Четверг, 26 ноября 2026'}),
      'THURSDAY, NOVEMBER 26, 2026',
    );
    expect(
      newspaperDateHeader({'date_label': 'Special Archive'}),
      'SPECIAL ARCHIVE',
    );

    uiLanguage.value = 'ru';
    expect(
      newspaperDateHeader({'date_iso': '2026-11-26'}),
      'ЧЕТВЕРГ, 26 НОЯБРЯ 2026',
    );
    expect(
      newspaperDateHeader({'date_label': 'Thursday, November 26, 2026'}),
      'ЧЕТВЕРГ, 26 НОЯБРЯ 2026',
    );
  });

  testWidgets(
      'Photo filter toggle, narrow layout and structured demo keys work in RU and EN',
      (tester) async {
    uiLanguage.value = 'en';
    await tester.pumpWidget(_wrapCard(
      {
        'type': 'newspaper',
        'title': 'Apogeus Times',
        'subtitle': 'Личный выпуск новостей',
        'subtitle_key': 'personal_digest',
        'is_demo': true,
        'grayscale_photos': true,
        'issue_number': 4,
        'date_iso': '2026-12-07',
        'articles': [
          {
            'template_id': 'demo_intro',
            'headline': 'Apogeus научился верстать личную газету',
            'summary': 'Fallback summary',
            'source': 'Редакция',
            'source_key': 'editorial',
            'url': '',
            'image_url': 'https://example.com/photo.jpg',
          },
        ],
      },
      width: 360,
    ));
    await tester.pumpAndSettle();

    expect(find.text('ISSUE 4'), findsOneWidget);
    expect(find.text('MONDAY, DECEMBER 7, 2026'), findsOneWidget);
    expect(find.text('PHOTO: B&W'), findsOneWidget);
    expect(find.text('Apogeus can now lay out a personal newspaper'),
        findsOneWidget);
    expect(find.text('EDITORIAL'), findsOneWidget);

    await tester.tap(find.text('PHOTO: B&W'));
    await tester.pumpAndSettle();
    expect(find.text('PHOTO: COLOR'), findsOneWidget);

    uiLanguage.value = 'ru';
    await tester.pumpAndSettle();
    expect(find.text('ВЫП. №4'), findsOneWidget);
    expect(find.text('ФОТО: ЦВЕТ'), findsOneWidget);
    expect(find.text('ПОНЕДЕЛЬНИК, 7 ДЕКАБРЯ 2026'), findsOneWidget);

    await tester.tap(find.text('ФОТО: ЦВЕТ'));
    await tester.pumpAndSettle();
    expect(find.text('ФОТО: Ч/Б'), findsOneWidget);
  });
}
