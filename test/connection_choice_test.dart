import 'dart:io';

import 'package:apogeus_app/appearance.dart';
import 'package:apogeus_app/main.dart';
import 'package:apogeus_app/ui_strings.dart';
import 'package:apogeus_app/windows_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class OfflineSession extends WindowsSession {
  OfflineSession({
    String initialDirectOrigin = WindowsSession.defaultDirectOrigin,
    String initialLocugardOrigin = '',
    String initialIdentity = '',
    bool initialUseLocuGard = false,
  }) {
    directOrigin = initialDirectOrigin;
    locugardOrigin = initialLocugardOrigin;
    identity = initialIdentity;
    useLocuGard = initialUseLocuGard;
  }

  @override
  Future<void> init() async {}

  @override
  bool get hasDeviceId => false;

  @override
  Future<void> saveProfile() async {}
}

class ProbeSession extends OfflineSession {
  ProbeSession() : super(initialDirectOrigin: 'https://owner.example');

  int checks = 0;
  @override
  Future<void> checkDirectServer([String? address]) async {
    expect(address, 'https://edited.example');
    if (++checks == 1) throw const SocketException('refused');
  }
}

Widget _wrapApp(
  Widget home, {
  Brightness brightness = Brightness.light,
}) =>
    MaterialApp(
      theme: Appearance.current.build(brightness),
      home: home,
    );

void main() {
  tearDown(() {
    uiLanguage.value = 'ru';
  });

  for (final brightness in Brightness.values) {
    testWidgets('Direct server probe gives a retry before entering a token, ${brightness.name}', (tester) async {
      final english = brightness == Brightness.dark;
      uiLanguage.value = english ? 'en' : 'ru';
      tester.view.physicalSize = const Size(380, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final session = ProbeSession();
      await tester.pumpWidget(_wrapApp(WindowsLogin(session: session), brightness: brightness));
      await tester.pumpAndSettle();
      final check = find.text(uiText('Проверить сервер'));
      expect(check, findsNothing);
      await tester.tap(find.byKey(const ValueKey('login_server_settings_button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('server_settings_server_field')), 'https://edited.example');
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(find.textContaining(english ? 'Check the HTTPS address' : 'Проверьте его HTTPS-адрес'), findsOneWidget);
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(find.textContaining(english ? 'Enter your token' : 'Канал владельца отвечает'), findsOneWidget);
      expect(find.textContaining(english ? 'Check the HTTPS address' : 'Проверьте его HTTPS-адрес'), findsNothing);
      expect(session.ready, isFalse);
      expect(session.token, isNull);
      await tester.tap(find.text(uiText('Отмена')));
      await tester.pumpAndSettle();
      expect(session.directOrigin, 'https://owner.example');
    });
  }

  testWidgets(
      'Direct login keeps the chosen target in settings and clears token on target change',
      (tester) async {
    final session = OfflineSession();
    await tester.pumpWidget(_wrapApp(WindowsLogin(session: session)));
    await tester.pumpAndSettle();

    // Only the token field is editable on the main login screen.
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Токен владельца'), findsOneWidget);
    expect(find.text('http://127.0.0.1:8766'), findsNothing);
    expect(find.text('Сервер не настроен'), findsNothing);
    expect(find.byKey(const ValueKey('login_server_settings_button')),
        findsOneWidget);

    // Type a partial token.
    await tester.enterText(find.byType(TextField), 'partial-token');
    await tester.pump();
    expect(find.text('partial-token'), findsOneWidget);

    // Open server settings and cancel -> token stays intact.
    await tester.tap(find.byKey(const ValueKey('login_server_settings_button')));
    await tester.pumpAndSettle();
    expect(find.text('Настройки сервера'), findsOneWidget);
    expect(find.text('http://127.0.0.1:8766'), findsWidgets);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(find.text('partial-token'), findsOneWidget);

    // Open server settings, submit invalid address -> error shown, retry succeeds and clears token.
    await tester.tap(find.byKey(const ValueKey('login_server_settings_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('server_settings_server_field')),
        'http://192.0.2.2:8766');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'Для другого компьютера укажите адрес HTTPS. HTTP доступен на этом устройстве.'),
        findsOneWidget);

    await tester.enterText(
        find.byKey(const ValueKey('server_settings_server_field')),
        'https://apogeus.example:8766');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    expect(find.text('https://apogeus.example:8766'), findsNothing);
    expect(find.text('partial-token'), findsNothing);
    expect(session.directOrigin, 'https://apogeus.example:8766');
  });

  testWidgets(
      'LocuGard with missing addresses prompts settings flow before login and hides configured targets',
      (tester) async {
    final session = OfflineSession();
    await tester.pumpWidget(_wrapApp(WindowsLogin(session: session)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('LocuGard'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(ActionChip, 'Сервер не настроен'), findsOneWidget);
    expect(find.text('Подключить через браузер (LocuGard)'), findsNothing);

    await tester.tap(find.text('Сервер не настроен'));
    await tester.pumpAndSettle();

    expect(find.text('Серверы LocuGard'), findsOneWidget);
    expect(find.byKey(const ValueKey('server_settings_server_field')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('server_settings_identity_field')),
        findsOneWidget);

    // Invalid input shows validation error and keeps dialog open.
    await tester.enterText(
        find.byKey(const ValueKey('server_settings_server_field')),
        'http://invalid');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'Введите HTTPS-адрес сервера без пути, например https://server.example:8443.'),
        findsOneWidget);

    // Retry with valid HTTPS addresses.
    await tester.enterText(
        find.byKey(const ValueKey('server_settings_server_field')),
        'https://apogeus.example:8766');
    await tester.enterText(
        find.byKey(const ValueKey('server_settings_identity_field')),
        'https://id.example:8443');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    expect(find.text('https://apogeus.example:8766'), findsNothing);
    expect(find.text('https://id.example:8443'), findsNothing);
    expect(find.text('Сервер не настроен'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('login_server_settings_button')));
    await tester.pumpAndSettle();
    expect(find.text('https://apogeus.example:8766'), findsWidgets);
    expect(find.text('https://id.example:8443'), findsWidgets);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(find.text('Подключить через браузер (LocuGard)'), findsOneWidget);

    // Switching back to Direct works.
    await tester.tap(find.text('Напрямую'));
    await tester.pumpAndSettle();
    expect(find.text('Токен владельца'), findsOneWidget);
  });

  testWidgets('English localization works for settings flow and dialog',
      (tester) async {
    uiLanguage.value = 'en';
    final session = OfflineSession(initialUseLocuGard: true);
    await tester.pumpWidget(_wrapApp(WindowsLogin(session: session)));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(ActionChip, 'Server not configured'), findsOneWidget);

    await tester.tap(find.text('Server not configured'));
    await tester.pumpAndSettle();
    expect(find.text('LocuGard servers'), findsOneWidget);
    expect(find.text('Server address'), findsOneWidget);
    expect(find.text('Identity server'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
  });

  for (final brightness in [Brightness.light, Brightness.dark]) {
    testWidgets('Desktop keyboard navigation at 100%, 125%, 150% in ${brightness.name}',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      final session = OfflineSession(initialUseLocuGard: true);
      await tester.pumpWidget(
        _wrapApp(WindowsLogin(session: session), brightness: brightness),
      );
      for (final scale in [1.0, 1.25, 1.5]) {
        tester.view.devicePixelRatio = scale;
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('login_server_settings_button')).hitTestable());
        await tester.pumpAndSettle();
        final fields = find.descendant(
          of: find.byType(AlertDialog), matching: find.byType(EditableText),
        );
        expect(fields, findsNWidgets(2));
        await tester.tap(fields.first);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(tester.widget<EditableText>(fields.last).focusNode.hasFocus, isTrue);
        await tester.tap(find.text('Отмена'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
    testWidgets(
        'Small screen layout and settings dialog render without overflow in ${brightness.name} theme',
        (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final session = OfflineSession(
        initialUseLocuGard: true,
        initialLocugardOrigin: 'https://apogeus.example:8766',
        initialIdentity: 'https://id.example:8443',
      );
      await tester.pumpWidget(
        _wrapApp(WindowsLogin(session: session), brightness: brightness),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      await tester
          .tap(find.byKey(const ValueKey('login_server_settings_button')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
