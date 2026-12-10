import 'dart:io';

import 'package:apogeus_app/appearance.dart';
import 'package:apogeus_app/setup_wizard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'setup_wizard_test.dart' show SetupApi, press;

void main() {
  for (final width in [390.0, 800.0]) {
    testWidgets('model form and advanced fields stay separated at width $width',
        (tester) async {
      tester.view.physicalSize = Size(width, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = SetupApi();
      final dir = Directory.systemTemp.createTempSync('apogeus-model-layout-');
      try {
        await tester.pumpWidget(MaterialApp(
            theme: Appearance.current.build(Brightness.light),
            home: Scaffold(
                body: ListView(children: [
              SetupWizard(
                  api: api,
                  session: await api.get('session'),
                  directory: dir,
                  hasConversation: false,
                  onStart: (_, __) {})
            ]))));
        await tester.pumpAndSettle();
        Finder field(String label) => find.byWidgetPredicate(
            (w) => w is InputDecorator && w.decoration.labelText == label);
        void expectGap(Finder above, Finder below, double minimum) {
          expect(tester.getRect(below).top - tester.getRect(above).bottom,
              greaterThanOrEqualTo(minimum));
        }

        expectGap(field('Провайдер'), field('Модель'), 16);
        expectGap(
            field('Модель'),
            find.widgetWithText(TextButton, 'Путь и параметры подключения'),
            12);
        await press(tester, 'Путь и параметры подключения');
        expectGap(field('ID подключения'), field('Провайдер (kind)'), 16);
        expectGap(
            field('Провайдер (kind)'),
            find.descendant(
                of: find.byType(AlertDialog), matching: field('Модель')),
            16);
        await press(tester, 'Отмена');
        await press(tester, 'Подключить и проверить');
        expect(find.textContaining('codex login'), findsOneWidget);
        await press(tester, 'Повторить проверку');
        expectGap(field('Подключение'),
            find.widgetWithText(FilledButton, 'Использовать эту модель'), 16);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox());
        api.client.close();
        dir.deleteSync(recursive: true);
      }
    });
  }
}
