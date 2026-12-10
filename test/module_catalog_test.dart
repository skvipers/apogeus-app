import 'dart:io';

import 'package:apogeus_app/appearance.dart';
import 'package:apogeus_app/chat_store.dart';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/module_catalog.dart';
import 'package:apogeus_app/ui_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class CatalogApi extends ChatApi {
  List<String> sources = ['https://github.com/skvipers/apogeus-modules'];
  final digest = List.filled(64, 'b').join();
  @override
  Future<Json> get(String path) async {
    expect(path, 'modules/catalog');
    return {
      'sources': sources,
      'unavailable': [],
      'entries': [
        {
          'source': sources.last,
          'id': 'probe',
          'sha256': digest,
          'version': '2'
        }
      ]
    };
  }

  @override
  Future<Json> write(String path, Json body,
      {String method = 'POST', String? id}) async {
    if (path == 'modules/catalog/sources') {
      expect(method, 'PUT');
      expect(body['previous'], sources);
      sources = List<String>.from(body['sources']);
      return {'sources': sources};
    }
    expect(path, 'modules/catalog/install');
    expect(body, {'source': sources.last, 'id': 'probe', 'sha256': digest});
    return {
      'modules': [
        {
          'id': 'probe',
          'tier': 'installed',
          'enabled': true,
          'catalog_package': body
        }
      ]
    };
  }
}

void main() {
  test('module events refresh the existing chat command menu', () {
    final directory = Directory.systemTemp.createTempSync('apogeus-menu-');
    try {
      final store = ChatStore(directory, Uri.parse('https://example.test'));
      try {
        store.select({
          'instance_id': 'instance',
          'account_id': 'owner',
          'device_id': 'device',
          'commands': []
        });
        final commands = [
          {'name': 'watched', 'description': 'Watched films'}
        ];
        store.event({
          'cursor': '1',
          'type': 'modules.updated',
          'data': {'commands': commands}
        });
        expect(store.current!['session']['commands'], commands);
        store.event({
          'cursor': '2',
          'type': 'modules.updated',
          'data': {'commands': []}
        });
        expect(store.current!['session']['commands'], isEmpty);
      } finally {
        store.close();
      }
    } finally {
      directory.deleteSync(recursive: true);
    }
  });
  for (final dark in [true, false]) {
    for (final width in [380.0, 1280.0]) {
      testWidgets('source selection and installation, dark=$dark width=$width',
          (tester) async {
        tester.view.physicalSize = Size(width, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final previous = uiLanguage.value;
        uiLanguage.value = dark ? 'en' : 'ru';
        addTearDown(() => uiLanguage.value = previous);
        final api = CatalogApi();
        addTearDown(api.client.close);
        List<Json> result = [];
        await tester.pumpWidget(MaterialApp(
          theme: Appearance.current
              .build(dark ? Brightness.dark : Brightness.light),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(width < 400 ? 1.25 : 1.5)),
            child: child!,
          ),
          home: Scaffold(
              body: ModuleCatalog(
                  api: api,
                  installed: const [],
                  onInstalled: (rows) => result = rows)),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.text(uiText('Источники каталога')));
        await tester.pumpAndSettle();
        const extra = 'https://catalog.example/modules.json';
        await tester.enterText(
            find.byType(TextField), '${api.sources.single}\n$extra');
        await tester.tap(find.text(uiText('Сохранить')));
        await tester.pumpAndSettle();
        expect(find.text(extra), findsOneWidget);
        await tester.tap(find.text(uiText('Установить и включить')));
        await tester.pumpAndSettle();
        expect(result.single['enabled'], true);
        expect(find.text(uiText('Установлено')), findsOneWidget);
      });
    }
  }
}
