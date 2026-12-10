import 'dart:io';

import 'package:apogeus_app/app_destination.dart';
import 'package:apogeus_app/app_prefs.dart';
import 'package:apogeus_app/appearance.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('project and proposal status text meets design contrast in both themes',
      () {
    for (final brightness in Brightness.values) {
      for (final tone in StatusTone.values) {
        final pair = tone.colors(brightness);
        final values = [pair.fg.computeLuminance(), pair.bg.computeLuminance()]
          ..sort();
        expect((values.last + .05) / (values.first + .05),
            greaterThanOrEqualTo(4.5));
      }
    }
  });

  testWidgets('mobile overflow follows visible order and marks the active page',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final items = [
      AppDestination.notes,
      AppDestination.chat,
      AppDestination.projects,
      AppDestination.settings,
      AppDestination.calendar
    ];
    var selected = items.first;
    await tester.pumpWidget(MaterialApp(
        home: StatefulBuilder(
      builder: (context, update) => Scaffold(
        body: Text(selected.name),
        bottomNavigationBar: MobileDestinationBar(
            destinations: items,
            selected: selected,
            onSelected: (item) => update(() => selected = item)),
      ),
    )));
    expect(
        tester
            .widgetList<NavigationDestination>(
                find.byType(NavigationDestination))
            .map((item) => item.label),
        ['Заметки', 'Чат', 'Проекты', 'Настройки', 'Ещё']);
    await tester.tap(find.text('Ещё'));
    await tester.pumpAndSettle();
    expect(find.text('Доработки'), findsNothing);
    await tester.tap(find.text('Календарь'));
    await tester.pumpAndSettle();
    expect(find.text('calendar'), findsOneWidget);
    expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        4);
    await tester.tap(find.text('Ещё'));
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(find.byType(ListTile)).selected, isTrue);
    Navigator.pop(tester.element(find.byType(ListTile)));
    await tester.pumpAndSettle();
    expect(selected, AppDestination.calendar);
    await tester.pumpWidget(MaterialApp(
        home: MobileDestinationBar(
            destinations: items.take(4).toList(),
            selected: items.first,
            onSelected: (_) {})));
    expect(find.text('Ещё'), findsNothing);
  });

  test('menu order and visibility persist and reset', () async {
    final dir = Directory.systemTemp.createTempSync('apogeus-menu-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final prefs = AppPrefs();
    expect(prefs.visibleDestinations.map((item) => item.label),
        ['Чат', 'Проекты', 'Заметки', 'Календарь', 'Доработки', 'Настройки']);

    await prefs.moveDestination(AppDestination.notes, -1, dir);
    await prefs.moveDestination(AppDestination.settings, -1, dir);
    await prefs.setDestinationVisible(AppDestination.settings, false, dir);
    final loaded = AppPrefs();
    await loaded.load(dir);
    expect(loaded.visibleDestinations.map((item) => item.name),
        ['chat', 'notes', 'projects', 'calendar', 'settings', 'proposals']);
    for (final item in loaded.visibleDestinations) {
      await loaded.setDestinationVisible(item, false, dir);
    }
    expect(loaded.visibleDestinations, [AppDestination.settings]);
    await loaded.resetMenu(dir);
    expect(loaded.visibleDestinations, AppDestination.values);
  });

  test('restores settings at their saved position in older hidden menus', () async {
    final dir = Directory.systemTemp.createTempSync('apogeus-legacy-menu-');
    addTearDown(() => dir.deleteSync(recursive: true));
    await File('${dir.path}/client_prefs.json').writeAsString(
        '{"menu_order":["notes","settings","chat"],"hidden_destinations":["notes","settings"]}');
    final prefs = AppPrefs();
    await prefs.load(dir);
    expect(prefs.menuOrder[1], AppDestination.settings);
    expect(prefs.visibleDestinations.first, AppDestination.settings);
    expect(prefs.showsDestination(AppDestination.notes), isFalse);
  });
}
