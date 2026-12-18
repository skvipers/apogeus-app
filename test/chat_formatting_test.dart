import 'dart:io';

import 'package:apogeus_app/app_prefs.dart';
import 'package:apogeus_app/appearance.dart';
import 'package:apogeus_app/chat.dart';
import 'package:apogeus_app/chat_message_text.dart';
import 'package:apogeus_app/chat_source.dart';
import 'package:apogeus_app/ui_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('source badge shows the localized status on hover in both themes', (tester) async {
    final previous = uiLanguage.value;
    addTearDown(() => uiLanguage.value = previous);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    for (final brightness in Brightness.values) {
      for (final scale in [1.0, 1.25, 1.5]) {
        uiLanguage.value = brightness == Brightness.light ? 'ru' : 'en';
        final status = brightness == Brightness.light ? 'Инициатива · Nano Brain' : 'Initiative · Nano Brain';
        const metadata = {'kind': 'initiative', 'module_id': 'nanobrain', 'label': 'Nano Brain'};
        final source = messageSource({'role': 'assistant', 'source': metadata}, 'Omi');
        await tester.pumpWidget(MaterialApp(
          theme: Appearance.current.build(brightness),
          home: Scaffold(body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Center(child: ChatAuthor(source, metadata: metadata)),
          )),
        ));
        await tester.pumpAndSettle();
        expect(find.text('Omi'), findsOneWidget);
        expect(find.text(status, findRichText: true), findsNothing);
        expect(find.byTooltip(status), findsOneWidget);
        await mouse.moveTo(tester.getCenter(find.byIcon(Icons.psychology_outlined)));
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        expect(find.text(status, findRichText: true), findsOneWidget);
        await mouse.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    }
  });

  test('English chat bylines preserve custom module and assistant names', () {
    final previous = uiLanguage.value;
    uiLanguage.value = 'en';
    addTearDown(() => uiLanguage.value = previous);
    ChatSource source(String kind, String id, String label) => messageSource({
      'role': 'assistant', 'text': 'Заметки',
      'source': {'kind': kind, 'module_id': id, 'label': label},
    }, 'Музыка');
    expect(source('module', 'music', 'Музыка').author, 'Music');
    expect(source('module', 'music', 'Готово').author, 'Готово');
    expect(source('module', 'custom', 'Музыка').author, 'Музыка');
    expect(source('initiative', 'music', 'Музыка').author, 'Музыка');
    expect(source('module', 'music', 'Музыка').text, 'Заметки');
  });

  test('native diagnostics follow the interface language and preserve unknown errors', () {
    final previous = uiLanguage.value;
    addTearDown(() => uiLanguage.value = previous);
    final cases = [
      (PlatformException(code: 'mic_not_found'), 'Микрофон не найден', 'No microphone found'),
      (PlatformException(code: 'picker_busy'), 'Окно выбора папки уже открыто', 'The folder picker is already open'),
      (PlatformException(code: 'no_lock_screen'), 'Настройте PIN, графический ключ или биометрию на устройстве', 'Set up a PIN, pattern, or biometric unlock on this device'),
      (PlatformException(code: 'sign_error', message: 'Ключ устройства не найден — привяжите устройство заново'), 'Ключ устройства не найден — привяжите устройство заново', 'Device key not found. Pair this device again.'),
      (PlatformException(code: 'sign_error', message: 'Приватный ключ недоступен'), 'Приватный ключ недоступен', 'The private key is unavailable'),
    ];
    for (final lang in ['ru', 'en']) {
      uiLanguage.value = lang;
      for (final (error, ru, en) in cases) {
        expect(uiError(error), lang == 'en' ? en : ru);
      }
      final unknown = PlatformException(code: 'sign_error', message: 'OS diagnostic');
      expect(uiError(unknown), unknown.toString());
    }
  });

  test('system notes render below the reply in the current locale for old and new messages', () {
    final previous = uiLanguage.value;
    addTearDown(() => uiLanguage.value = previous);
    const fact = 'The owner chose Amber Dial, a dark vintage hi-fi theme for Apogeus.';
    const notes = ['запомнил: $fact', 'Применена тема «Amber Dial».'];
    const raw = 'Done.\n\n(запомнил: $fact)\n(Применена тема «Amber Dial».)';
    for (final language in ['en', 'ru']) {
      uiLanguage.value = language;
      for (final wire in [null, notes]) {
        final result = extractSystemNotes(raw, systemNotes: wire);
        expect(result.text, 'Done.');
        expect(result.notes, language == 'en' ? ['Remembered: $fact', 'Applied theme: Amber Dial.'] : notes);
      }
    }
    uiLanguage.value = 'en';
    expect(extractSystemNotes('(Сохранена тема «Amber {0}».)').notes, ['Saved theme: Amber {0}.']);
    const prose = 'A reply\n(an ordinary aside)';
    expect(extractSystemNotes(prose, systemNotes: []).text, prose);
    const detail = 'Unexpected\nmodule output (with brackets)';
    final result = extractSystemNotes('$prose\n\n($detail)', systemNotes: [detail]);
    expect(result.text, prose);
    expect(result.notes, [detail]);
  });

  test('owner byline follows the interface language for stored and legacy messages', () {
    final previous = uiLanguage.value;
    addTearDown(() => uiLanguage.value = previous);
    for (final role in ['owner', 'user']) {
      final row = {'role': role, 'text': 'Вы'};
      for (final lang in ['en', 'ru']) {
        uiLanguage.value = lang;
        final source = messageSource(row, 'Omi');
        expect(source.author, lang == 'en' ? 'You' : 'Вы');
        expect(source.text, 'Вы');
      }
    }
  });

  testWidgets('phone composer stays compact until the message wraps', (tester) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: Scaffold(body: SizedBox(width: 200, child: ChatDraftField(
        controller: controller, focusNode: focus, readOnly: false))),
    ));
    final field = find.byType(TextField);
    final emptyHeight = tester.getSize(field).height;
    expect(emptyHeight, lessThanOrEqualTo(48));
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(tester.getSize(field).height, emptyHeight);
    await tester.enterText(field, 'Первая строка\nВторая строка');
    await tester.pumpAndSettle();
    expect(tester.getSize(field).height, greaterThan(emptyHeight));
    await tester.enterText(field, '');
    await tester.pumpAndSettle();
    expect(tester.getSize(field).height, emptyHeight);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    focus.dispose();
  });

  test('structured sources override transport, role defaults and text markers', () {
    ChatSource parse(String text, String kind, {Map details = const {}, String role = 'assistant'}) =>
        messageSource({'text': text, 'role': role, 'origin': 'core',
          'source': {'kind': kind, ...details}}, 'Оми');
    expect(parse('[Напоминания] отчёт', 'agent'),
        (text: '[Напоминания] отчёт', author: 'Оми', isAssistant: true, status: null));
    expect(parse('Новость', 'initiative', details: {'label': 'Nano Brain'}),
        (text: 'Новость', author: 'Оми', isAssistant: true, status: 'Инициатива · Nano Brain'));
    expect(parse('[Погода] Дождь', 'module', details: {'label': 'Погода'}),
        (text: 'Дождь', author: 'Погода', isAssistant: false, status: 'Модуль'));
    expect(parse('[Погода](https://example.test)', 'module', details: {'label': 'Погода'}).text,
        '[Погода](https://example.test)');
    expect(parse('Сводка', 'module', details: {'label': ' ', 'module_id': 'daily'}).author, 'daily');
    expect(parse('Сводка', 'module').author, 'Модуль');
    expect(parse('Обновлено', 'system'), (text: 'Обновлено', author: 'Apogeus', isAssistant: false, status: 'Система'));
    expect(parse('[Погода] Мой текст', 'module', role: 'owner'),
        (text: '[Погода] Мой текст', author: 'Вы', isAssistant: false, status: null));
  });

  test('historical reports distinguish known modules from unidentified core traffic and Markdown', () {
    ChatSource legacy(String text, {String origin = 'core', String role = 'assistant'}) =>
        messageSource({'text': text, 'role': role, 'origin': origin}, 'Оми');
    expect(legacy('Перезапуск'), (text: 'Перезапуск', author: 'Apogeus', isAssistant: false, status: null));
    expect(legacy('Перезапуск', role: 'system').status, 'Система');
    expect(legacy('[написал сам] Готово.'), (text: 'Готово.', author: 'Apogeus', isAssistant: false, status: null));
    expect(legacy('[написал сам] [Инициатива] Накопилось'),
        (text: 'Накопилось', author: 'Инициатива', isAssistant: false, status: 'Модуль'));
    expect(legacy('[Nano Brain] Сообщение'),
        (text: 'Сообщение', author: 'Nano Brain', isAssistant: false, status: 'Модуль'));
    for (final body in ['[Любой текст] пример', '[Проекты]', '[Проекты](https://example.test)',
      '[Проекты][url]', '[Проекты] ссылка\n\n[Проекты]: https://example.test']) {
      expect(legacy(body).text, body);
      expect(legacy(body).status, isNull);
    }
    expect(legacy('[Проекты] ответ', origin: 'app'),
        (text: '[Проекты] ответ', author: 'Оми', isAssistant: true, status: null));
  });

  test('formatChatDay formats today, yesterday, current year and past years', () {
    final now = DateTime(2026, 11, 25, 21, 0);
    expect(formatChatDay(DateTime(2026, 11, 25), now), 'Сегодня');
    expect(formatChatDay(DateTime(2026, 11, 24), now), 'Вчера');
    expect(formatChatDay(DateTime(2026, 11, 20), now), '20 ноября');
    expect(formatChatDay(DateTime(2025, 12, 31), now), '31 декабря 2025');
  });

  test('stripSentFileMarkers hides duplicated markers and preserves archived ones', () {
    final withAtt = stripSentFileMarkers(
      'Хороший фильм.\n[отправлен файл poster_card.png]',
      [
        {'id': '1', 'name': 'poster_card.png', 'mime_type': 'image/png'}
      ],
    );
    expect(withAtt.text, 'Хороший фильм.');
    expect(withAtt.archivedFiles, isEmpty);

    final archived = stripSentFileMarkers(
      'Хороший фильм.\n[отправлен файл poster_card.png]',
      const [],
    );
    expect(archived.text, 'Хороший фильм.');
    expect(archived.archivedFiles, ['poster_card.png']);
  });

  test('resolveSendKeyAction handles Enter vs Ctrl+Enter modes', () {
    const enterDown = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.enter,
      logicalKey: LogicalKeyboardKey.enter,
      timeStamp: Duration.zero,
    );
    expect(
      resolveSendKeyAction(
        event: enterDown,
        mode: SendShortcut.enter,
        ctrlPressed: false,
        shiftPressed: false,
        altPressed: false,
      ),
      KeyAction.send,
    );
    expect(
      resolveSendKeyAction(
        event: enterDown,
        mode: SendShortcut.enter,
        ctrlPressed: true,
        shiftPressed: false,
        altPressed: false,
      ),
      KeyAction.insertNewline,
    );
    expect(
      resolveSendKeyAction(
        event: enterDown,
        mode: SendShortcut.ctrlEnter,
        ctrlPressed: false,
        shiftPressed: false,
        altPressed: false,
      ),
      KeyAction.insertNewline,
    );
    expect(
      resolveSendKeyAction(
        event: enterDown,
        mode: SendShortcut.ctrlEnter,
        ctrlPressed: true,
        shiftPressed: false,
        altPressed: false,
      ),
      KeyAction.send,
    );
  });

  test('AppPrefs persists send shortcut and split layout to disk', () async {
    final dir = Directory.systemTemp.createTempSync('apogeus-prefs-');
    try {
      final prefs = AppPrefs();
      await prefs.load(dir);
      expect(prefs.sendShortcut, SendShortcut.enter);
      expect(prefs.splitLayout, isTrue);
      expect(prefs.splitSide, SplitSide.right);
      expect(prefs.showSystemNotes, isTrue);
      await prefs.setSendShortcut(SendShortcut.ctrlEnter, dir);
      await prefs.setSplitLayout(false, dir);
      await prefs.setSplitSide(SplitSide.alternate, dir);
      await prefs.setShowSystemNotes(false, dir);
      final reloaded = AppPrefs();
      await reloaded.load(dir);
      expect(reloaded.sendShortcut, SendShortcut.ctrlEnter);
      expect(reloaded.splitLayout, isFalse);
      expect(reloaded.splitSide, SplitSide.alternate);
      expect(reloaded.showSystemNotes, isFalse);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('extractSystemNotes separates trailing parenthetical notes and strips outer parens', () {
    final single = extractSystemNotes(
      'Привет с телефона! Теперь я и в кармане. :)\n\n(запомнил: У владельца появилось приложение Эйтона на телефоне.)',
    );
    expect(single.text, 'Привет с телефона! Теперь я и в кармане. :)');
    expect(single.notes, ['запомнил: У владельца появилось приложение Эйтона на телефоне.']);

    final multi = extractSystemNotes(
      'Готово!\n\n(запомнил: факт 1 (деталь))\n(предложение №42 в бэклоге: идея)',
    );
    expect(multi.text, 'Готово!');
    expect(multi.notes, [
      'запомнил: факт 1 (деталь)',
      'предложение №42 в бэклоге: идея',
    ]);

    final plain = extractSystemNotes('Обычный ответ (с пояснением в скобках).');
    expect(plain.text, 'Обычный ответ (с пояснением в скобках).');
    expect(plain.notes, isEmpty);
  });

  test('classifyInlineButton picks semantic tones and icons', () {
    expect(classifyInlineButton('Собрать PDF', 'pdf:yes:1').tone,
        InlineButtonTone.primary);
    expect(classifyInlineButton('Выкатить', 'prop:ship:42').tone,
        InlineButtonTone.primary);
    expect(classifyInlineButton('Отклонить', 'prop:drop:42').tone,
        InlineButtonTone.danger);
    expect(classifyInlineButton('Отмена', 'pdf:no:1').tone,
        InlineButtonTone.subtle);
    expect(classifyInlineButton('Проверить погоду', 'cmd:7').icon,
        Icons.bolt_rounded);
  });

  test('resolveRichOnLeft supports right, left, and alternate modes', () {
    expect(resolveRichOnLeft(SplitSide.right, 0), isFalse);
    expect(resolveRichOnLeft(SplitSide.right, 1), isFalse);
    expect(resolveRichOnLeft(SplitSide.left, 0), isTrue);
    expect(resolveRichOnLeft(SplitSide.left, 1), isTrue);
    expect(resolveRichOnLeft(SplitSide.alternate, 0), isFalse);
    expect(resolveRichOnLeft(SplitSide.alternate, 1), isTrue);
    expect(resolveRichOnLeft(SplitSide.alternate, 2), isFalse);
  });
}
