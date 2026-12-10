import 'dart:io';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/chat_store.dart';
import 'package:apogeus_app/music_library.dart';
import 'package:apogeus_app/onboarding_modules.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class LibraryApi extends ChatApi {
  bool enabled = true, loaded = true;
  String? saved;
  Json? generic, savedFields;

  @override
  Future<Json> get(String path) async => {
        'modules': [
          if (generic != null) generic,
          {
            'id': 'music',
            'enabled': enabled,
            'loaded': loaded,
            'config': {
              'folders': [if (saved != null) saved]
            }
          },
        ],
      };

  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    if (path == 'modules/demo/config') {
      expect(method, 'PATCH');
      savedFields = Json.from(data['fields']);
      return {};
    }
    expect(path, 'modules/music/folders');
    if (data['path'] == '/bad') {
      throw ApiFailure(422, 'music_folder_unreadable', null);
    }
    saved = data['path'];
    return {'folder': saved};
  }
}

class OfflineLibrary extends MusicLibrary {
  OfflineLibrary(ChatApi api) : super(api, (_) async => false);
  @override
  void refresh() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('disabled and unloaded music do not open a step', (tester) async {
    for (final (enabled, loaded) in [(false, true), (true, false)]) {
      final api = LibraryApi()
        ..enabled = enabled
        ..loaded = loaded;
      var completed = 0;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: OnboardingModules(
                  key: UniqueKey(), api: api, onComplete: () => completed++))));
      await tester.pumpAndSettle();
      expect(find.text('Музыка'), findsNothing);
      expect(completed, 1);
    }
  });

  testWidgets('server path correction persists and a reopened step reads it',
      (tester) async {
    final api = LibraryApi();
    var completed = 0;
    Widget step() => MaterialApp(
        home: Scaffold(
            body: OnboardingModules(
                key: UniqueKey(), api: api, onComplete: () => completed++)));
    await tester.pumpWidget(step());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сервер'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '/bad');
    await tester.pump();
    await tester.tap(find.text('Подключить папку сервера'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Сервер не смог открыть папку'), findsOneWidget);
    expect(completed, 0);
    await tester.enterText(find.byType(TextField), '/albums');
    await tester.pump();
    await tester.tap(find.text('Подключить папку сервера'));
    await tester.pumpAndSettle();
    expect(find.text('На сервере: /albums'), findsOneWidget);
    await tester.pumpWidget(step());
    await tester.pumpAndSettle();
    expect(find.text('На сервере: /albums'), findsOneWidget);
    await tester.tap(find.text('Продолжить'));
    expect(completed, 1);
  });

  testWidgets(
      'manifest fields render without a custom renderer; done steps resume',
      (tester) async {
    final api = LibraryApi()
      ..generic = {
        'id': 'demo',
        'label': 'Демо',
        'enabled': true,
        'loaded': true,
        'config': {'week': 7, 'notify': false, 'hidden': 'unchanged'},
        'config_descriptions': {'week': 'Дней', 'notify': 'Уведомления'},
        'onboarding_fields': ['week', 'notify'],
      };
    final done = <String>{'music'};
    var finished = false;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: OnboardingModules(
                api: api,
                completed: done,
                onModuleDone: done.add,
                onComplete: () => finished = true))));
    await tester.pumpAndSettle();
    expect(find.text('Демо'), findsOneWidget);
    expect(find.text('hidden'), findsNothing);
    await tester.enterText(find.byType(TextFormField), '5');
    await tester.tap(find.text('Уведомления'));
    await tester.pump();
    await tester.tap(find.text('Сохранить и продолжить'));
    await tester.pumpAndSettle();
    expect(api.savedFields, {'week': 5, 'notify': true});
    expect(done, {'music', 'demo'});
    expect(finished, true);
  });

  testWidgets('skipping music leaves the library untouched', (tester) async {
    final api = LibraryApi();
    var completed = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: OnboardingModules(api: api, onComplete: () => completed++))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Пропустить музыку'));
    expect(completed, 1);
    expect(api.saved, isNull);
  });

  test('native device selection saves the real directory in the account store',
      () async {
    final dir = Directory.systemTemp.createTempSync('music-source-');
    final music = Directory('${dir.path}/tracks')..createSync();
    final api = LibraryApi();
    final source = OfflineLibrary(api);
    const picker = MethodChannel('apogeus/files');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(picker, (call) async {
      expect(call.method, 'pickDirectory');
      return music.path;
    });
    final store = ChatStore(dir, api.base)
      ..select({'account_id': 'test', 'device_id': 'test'});
    try {
      source.attach(store);
      final expected = await music.resolveSymbolicLinks();
      expect(await source.pickFolder(), expected);
      expect(await source.pickFolder(), expected);
      expect(source.folders.single['path'], expected);
      expect(api.saved, isNull);
      store.close();
      final reopened = ChatStore(dir, api.base);
      try {
        expect(reopened.current!['musicFolders'].single['path'], expected);
      } finally {
        reopened.close();
      }
    } finally {
      source.dispose();
      messenger.setMockMethodCallHandler(picker, null);
      dir.deleteSync(recursive: true);
    }
  }, skip: !Platform.isWindows);
}
