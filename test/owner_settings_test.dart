import 'dart:io';

import 'package:apogeus_app/appearance.dart';
import 'package:apogeus_app/chat_store.dart';
import 'package:apogeus_app/music_library.dart';
import 'package:apogeus_app/app_prefs.dart';
import 'package:apogeus_app/app_destination.dart';
import 'package:apogeus_app/ui_strings.dart';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/owner_settings.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixtures/no_preferences_directory.dart';

class SettingsApi extends ChatApi {
  @override
  bool get sessionCurrent => true;
  final settings = <String, dynamic>{
    'revision': 1,
    'assistant_name': 'Omi',
    'effective_assistant_name': 'Omi',
    'style': 'neutral',
    'available_styles': ['neutral', 'brief'],
    'apply_state': 'applied',
    'memory_summary': 'Память пуста',
    'modules': [],
    'system_status': 'online'
  };
  Json? lastWrite;
  Json theme = {};
  @override
  Future<Json> get(String path) async => path == 'appearance/themes'
      ? {'active': theme, 'names': ['Мята'], 'themes': {'Мята': {'name':'Мята','mode':'dark'}}}
      : path == 'appearance' ? theme
      : path == 'devices'
      ? {
          'devices': [
            {'label': 'Телефон', 'current': true}
          ]
        }
      : Map.of(settings);
  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    if (path == 'appearance/themes') {
      expect(method, 'PUT');
      lastWrite = data;
      theme = data['name'] == '' ? {} : {'name': data['name'], 'mode': 'dark'};
      return get(path);
    }
    expect(method, 'PATCH');
    expect(id, isNotEmpty);
    lastWrite = data;
    if (data['revision'] != settings['revision']) {
      throw ApiFailure(409, 'revision_conflict', null);
    }
    settings.addAll(data);
    settings['revision']++;
    settings['apply_state'] = 'pending_restart';
    return Map.of(settings);
  }
}

class PermissionSettingsApi extends SettingsApi {
  @override
  Future<Json> get(String path) async => path == 'permissions'
      ? {'saved': [], 'history': [], 'revoked': []} : super.get(path);
}

class CinemaSettingsApi extends SettingsApi {
  CinemaSettingsApi(bool configured) {
    settings['modules'] = [
      {'id': 'cinema', 'label': 'Cinema', 'tmdb_key_configured': configured}
    ];
  }
  final submitted = <String>[];

  @override
  Future<Json> write(String path, Json data, {String method = 'POST', String? id}) async {
    expect(path, 'modules/cinema/tmdb-key');
    expect(method, 'PUT');
    expect(data.keys, ['key']);
    final key = data['key'] as String;
    submitted.add(key);
    if (key == 'invalid') throw ApiFailure(422, 'invalid_tmdb_key', null);
    return {'tmdb_key_configured': true};
  }
}

class MessengerApi extends SettingsApi {
  @override
  Future<Json> get(String path) async => path == 'settings/messengers'
      ? {'enabled': false, 'active': '', 'has_token': false, 'discord_enabled': false} : super.get(path);
  @override
  Future<Json> write(String path, Json data, {String method = 'POST', String? id}) async {
    if (path.endsWith('/begin')) return {'bot': 'example_bot', 'code': 'fixture'};
    if (path.contains('/discord/')) {
      expect(data['link'], 'https://discord.com/channels/@me/11/12');
      return {'discord_enabled': true, 'active': ''};
    }
    expect(data['code'], 'fixture');
    return {'enabled': true, 'active': '', 'pending_restart': true};
  }
}

void main() {
  for (final width in [380.0, 1300.0]) {
    testWidgets('open permissions from settings at $width', (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = PermissionSettingsApi();
      addTearDown(api.client.close);
      uiLanguage.value = width > 1000 ? 'en' : 'ru';
      addTearDown(() => uiLanguage.value = 'ru');
      await tester.pumpWidget(MaterialApp(
        theme: Appearance.current.build(width > 1000 ? Brightness.dark : Brightness.light),
        home: Scaffold(body: OwnerSettings(active: true, api: api)),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text(uiText('Разрешения')));
      await tester.pumpAndSettle();
      expect(find.text(uiText('Журнал разрешений')), findsOneWidget);
      expect(find.text(uiText('Нет сохранённых разрешений')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  for (final brightness in Brightness.values) {
    for (final width in [380.0, 1400.0]) {
      testWidgets('write-only cinema key at $width in ${brightness.name}', (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        uiLanguage.value = brightness == Brightness.dark ? 'en' : 'ru';
        addTearDown(() => uiLanguage.value = 'ru');
        final previous = width > 1000;
        final api = CinemaSettingsApi(previous);
        addTearDown(api.client.close);
        await tester.pumpWidget(MaterialApp(
          theme: Appearance.current.build(brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(previous ? 1.25 : 1.5)),
            child: child!,
          ),
          home: Scaffold(body: OwnerSettings(active: true, api: api)),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.text(uiText('Модули')).last);
        await tester.pumpAndSettle();

        Future<void> open() async {
          final button = find.byIcon(Icons.tune).last;
          await tester.ensureVisible(button);
          await tester.tap(button);
          await tester.pumpAndSettle();
        }

        await open();
        final field = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
        final save = find.widgetWithText(FilledButton, uiText('Сохранить ключ'));
        expect(tester.widget<TextField>(field).obscureText, isTrue);
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        expect(tester.widget<FilledButton>(save).onPressed, isNull);
        expect(find.text(uiText(previous ? 'Ключ TMDB задан' : 'Ключ TMDB не задан')), findsOneWidget);
        await tester.enterText(field, 'discard');
        await tester.tap(find.text(uiText('Закрыть')).last);
        await tester.pumpAndSettle();
        expect(api.submitted, isEmpty);
        await open();
        await tester.enterText(field, 'invalid');
        await tester.pump();
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(find.text(uiText('Введите ключ API TMDB v3 из 32 шестнадцатеричных символов.')), findsOneWidget);
        final sample = 'a' * 32;
        await tester.enterText(field, sample);
        await tester.pump();
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(api.submitted, ['invalid', sample]);
        expect(find.text(uiText('Ключ TMDB задан')), findsOneWidget);
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        await tester.tap(find.text(uiText('Закрыть')).last);
        await tester.pumpAndSettle();
        await open();
        expect(find.text(uiText('Ключ TMDB задан')), findsOneWidget);
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final (width, config) in [(380.0, null), (1400.0, {'folders': <String>[]})]) {
    testWidgets('music settings stay accessible at width $width through session attachment', (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = SettingsApi();
      addTearDown(api.client.close);
      api.settings['modules'] = [
        {'id': 'music', 'label': 'Музыка', 'tier': 'installed', 'origin': 'release', 'enabled': true, 'config': config},
      ];
      final dir = Directory.systemTemp.createTempSync();
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = ChatStore(dir, Uri.parse('http://localhost/api/v1/'));
      addTearDown(store.close);
      store.select({'conversation_id': 'music-test'});
      final library = MusicLibrary(api, (_) async => false);
      addTearDown(library.dispose);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: OwnerSettings(active: true, api: api))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Модули').last);
      await tester.pumpAndSettle();
      final configure = find.text('Настроить');
      await tester.ensureVisible(configure);
      await tester.tap(configure);
      await tester.pumpAndSettle();
      final folders = find.ancestor(of: find.text('Папки этого устройства'),
          matching: find.byWidgetPredicate((w) => w is OutlinedButton));
      expect(tester.widget<OutlinedButton>(folders).onPressed, isNull);
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('Сохранить')),
          config == null ? findsNothing : findsOneWidget);
      library.attach(store);
      await tester.pumpAndSettle();
      await tester.tap(folders);
      await tester.pumpAndSettle();
      expect(find.text('Музыкальные папки этого устройства'), findsOneWidget);
    });
  }

  testWidgets('language selector fits both themes and desktop text scales', (tester) async {
    addTearDown(() => uiLanguage.value = 'ru');
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final brightness in Brightness.values) {
      for (final scale in [1.0, 1.25, 1.5]) {
        for (final lang in ['ru', 'en']) {
          uiLanguage.value = lang;
          await tester.pumpWidget(MaterialApp(
            theme: Appearance.current.build(brightness),
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: const Scaffold(body: LanguagePicker()),
            ),
          ));
          await tester.pumpAndSettle();
          expect(find.text(lang == 'en' ? 'Interface language' : 'Язык интерфейса'), findsOneWidget);
          final field = tester.widget<InputDecorator>(find.byType(InputDecorator));
          final theme = Theme.of(tester.element(find.byType(LanguagePicker)));
          expect(field.decoration.fillColor, theme.inputDecorationTheme.fillColor);
          expect(field.decoration.enabledBorder, theme.inputDecorationTheme.enabledBorder);
          expect(field.decoration.focusedBorder, theme.inputDecorationTheme.focusedBorder);
          final menu = tester.widget<DropdownButton<String>>(find.byType(DropdownButton<String>));
          expect(menu.dropdownColor, theme.colorScheme.surfaceContainerHigh);
          if (lang == 'ru' && scale == 1.0) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pumpAndSettle();
            expect(tester.widget<InputDecorator>(find.byType(InputDecorator)).isFocused, isTrue);
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pumpAndSettle();
            expect(find.text('English').hitTestable(), findsOneWidget);
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pumpAndSettle();
            FocusManager.instance.primaryFocus?.unfocus();
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull);
        }
      }
    }
  });

  test('language is restored from the device profile and preserves user text', () async {
    final dir = await Directory.systemTemp.createTemp('apogeus-language-');
    addTearDown(() async {
      uiLanguage.value = 'ru';
      await dir.delete(recursive: true);
    });
    final prefs = AppPrefs();
    await prefs.setLanguage('en', dir);
    uiLanguage.value = 'ru';
    await AppPrefs().load(dir);
    expect(AppDestination.projects.label, 'Projects');
    expect(uiText('Ошибка: {0}', ['Пример {0}']), 'Error: Пример {0}');
    await prefs.setLanguage('ru', dir);
    expect(AppDestination.projects.label, 'Проекты');
  });

  testWidgets('switch interface language in settings in both directions', (tester) async {
    addTearDown(() => uiLanguage.value = 'ru');
    final api = SettingsApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: OwnerSettings(active: true, api: api))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Приложение'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Русский'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English').last);
    await tester.pumpAndSettle();
    expect(find.text('Interface language'), findsOneWidget);
    expect(find.text('Models'), findsOneWidget);
    await tester.tap(find.text('English').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Русский').last);
    await tester.pumpAndSettle();
    expect(find.text('Модели'), findsOneWidget);
  });
  testWidgets('wide settings menu keeps the messenger label on one line', (tester) async {
    final font = FontLoader('IBM Plex Sans')
      ..addFont(rootBundle.load('assets/fonts/IBMPlexSans-Regular.ttf'));
    await font.load();
    final api = SettingsApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(fontFamily: 'IBM Plex Sans'),
      home: Scaffold(body: Center(child: SizedBox(width: 680,
        child: OwnerSettings(active: true, api: api)))),
    ));
    await tester.pumpAndSettle();
    const label = 'Мессенджеры';
    final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
    final boxes = paragraph.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: label.length));
    expect(boxes.map((box) => box.top).toSet(), hasLength(1));
  });

  testWidgets('settings show the active section name once at either width',
      (tester) async {
    final api = SettingsApi();
    addTearDown(api.client.close);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 900);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: OwnerSettings(active: true, api: api)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Личность'), findsOneWidget);
    expect(find.descendant(
      of: find.widgetWithText(ListTile, 'Личность'),
      matching: find.byTooltip('Обновить'),
    ), findsOneWidget);
    await tester.tap(find.text('Приложение'));
    await tester.pumpAndSettle();
    expect(find.text('Приложение'), findsOneWidget);
    expect(find.byType(LanguagePicker), findsOneWidget);
    expect(find.byTooltip('Обновить'), findsNothing);

    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    expect(find.text('Приложение'), findsOneWidget);
    expect(find.byType(LanguagePicker), findsOneWidget);
    await tester.tap(find.byTooltip('Все настройки'));
    await tester.pumpAndSettle();
    expect(find.byType(LanguagePicker), findsNothing);
    await tester.tap(find.text('Личность'));
    await tester.pumpAndSettle();
    expect(find.text('Личность'), findsOneWidget);
    expect(find.byTooltip('Обновить'), findsOneWidget);
  });

  testWidgets('Discord pairs through a private message link', (tester) async {
    final api = MessengerApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: OwnerSettings(active: true, api: api))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Мессенджеры'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discord'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'discord token');
    await tester.tap(find.text('Продолжить'));
    await tester.pumpAndSettle();
    expect(find.text('Скопировать код'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'https://discord.com/channels/@me/11/12');
    await tester.tap(find.text('Подключить'));
    await tester.pumpAndSettle();
    expect(find.text('Включится после перезапуска службы'), findsOneWidget);
  });
  testWidgets('connect Telegram in messenger settings', (tester) async {
    final api = MessengerApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: OwnerSettings(active: true, api: api))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Мессенджеры'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'fixture');
    await tester.tap(find.text('Продолжить'));
    await tester.pumpAndSettle();
    expect(find.text('Открыть Telegram'), findsOneWidget);
    await tester.tap(find.text('Подключить'));
    await tester.pumpAndSettle();
    expect(find.text('Включится после перезапуска службы'), findsOneWidget);
  });

  testWidgets('owner selects and resets a saved theme from settings',
      (tester) async {
    useInMemoryPreferences();
    final appearance = Appearance(preferences: AppPrefs());
    final api = SettingsApi();
    addTearDown(api.client.close);
    addTearDown(appearance.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: OwnerSettings(active: true, api: api, appearance: appearance)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Приложение'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Предпросмотр и создание темы с ИИ'));
    await tester.pumpAndSettle();
    expect(find.text('Пожелание к оформлению'), findsOneWidget);
    await tester.tap(find.text('Закрыть'));
    await tester.pumpAndSettle();
    final sync = find.widgetWithText(SwitchListTile, 'Синхронизировать тему с сервером');
    final picker = find.byKey(const ValueKey('app-theme-picker'));
    Future<void> reveal(Finder target) async {
      await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
      await tester.pumpAndSettle();
    }
    Future<void> choose(String name) async {
      await reveal(picker);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }
    expect(tester.widget<SwitchListTile>(sync).value, isFalse);
    await choose('Мята');
    expect(api.lastWrite, isNull);
    expect(appearance.mode, ThemeMode.dark);
    await choose('Стандартная');
    expect(api.lastWrite, isNull);
    expect(appearance.mode, ThemeMode.system);
    api.theme = {'name': 'Мята', 'mode': 'dark'};
    await reveal(sync);
    await tester.tap(sync);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(sync).value, isTrue);
    expect(appearance.mode, ThemeMode.dark);
    await choose('Domestic');
    expect(api.lastWrite, {'name': 'Domestic'});
    await reveal(sync);
    await tester.tap(sync);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(sync).value, isFalse);
  });

  testWidgets('module field shows its optional help on hover', (tester) async {
    final api = SettingsApi();
    addTearDown(api.client.close);
    api.settings['modules'] = [
      {
        'id': 'nanobrain',
        'label': 'Nano Brain',
        'config': {'topic_days': 3, 'enabled': true},
        'config_descriptions': {'topic_days': 'Интервал в днях'},
      }
    ];
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: OwnerSettings(active: true, api: api))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Модули'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();
    final icon = find.descendant(
        of: find.byType(AlertDialog), matching: find.byIcon(Icons.info_outline));
    expect(icon, findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(icon));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Интервал в днях'), findsOneWidget);
    await mouse.removePointer();
  });
  testWidgets('owner edits personality and resolves a revision conflict',
      (tester) async {
    final api = SettingsApi();
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: OwnerSettings(active: true, api: api))));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Луна');
    await tester.tap(find.text('Нейтральный'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Краткий').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(api.lastWrite,
        {'revision': 1, 'assistant_name': 'Луна', 'style': 'brief'});
    expect(find.textContaining('Сейчас в чате: Omi'), findsOneWidget);
    api.settings['revision'] = 3;
    api.settings['assistant_name'] = 'Вега';
    await tester.enterText(find.byType(TextField), 'Оми');
    await tester.pump();
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Загрузить текущую версию'));
    await tester.pumpAndSettle();
    expect(find.text('Вега'), findsOneWidget);
    await tester.tap(find.text('Устройства'));
    await tester.pumpAndSettle();
    expect(find.text('Это устройство'), findsOneWidget);
  });
}
