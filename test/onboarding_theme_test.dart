import 'package:apogeus_app/appearance.dart';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/onboarding_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixtures/no_preferences_directory.dart';

class _ThemeApi extends ChatApi {
  @override
  bool get sessionCurrent => true;
  final mint = <String, dynamic>{
    'name': 'Мята',
    'light': {'seed': '#317764'},
    'dark': {'seed': '#67C8AC'},
  };
  final writes = <String>[];
  @override
  Future<Json> get(String path) async {
    expect(path, 'appearance/themes');
    return {'active': {}, 'names': [], 'themes': {}};
  }

  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    writes.add(path);
    if (path == 'appearance/themes/generate') {
      expect(data, {'wish': 'Мятный акцент'});
      return {'theme': mint};
    }
    expect(method, 'PUT');
    expect(data, {'name': 'Мята'});
    return {
      'names': ['Мята'],
      'active': mint
    };
  }
}

void main() {
  testWidgets('theme generation is explicit and preview precedes application',
      (tester) async {
    useInMemoryPreferences();
    final api = _ThemeApi();
    addTearDown(api.client.close);
    addTearDown(() => Appearance.current.value = {});
    var saved = false;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: OnboardingTheme(api: api, onSaved: () => saved = true))));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Мятный акцент');
    await tester.pump();
    expect(api.writes, isEmpty);
    await tester.tap(find.text('Создать тему с ИИ'));
    await tester.pumpAndSettle();
    expect(find.text('Мята'), findsWidgets);
    expect(api.writes, ['appearance/themes/generate']);
    expect(Appearance.current.value['name'], 'Domestic');
    expect(saved, isFalse);
    await tester.tap(find.text('Применить тему'));
    await tester.pumpAndSettle();
    expect(Appearance.current.value, api.mint);
    expect(api.writes, ['appearance/themes/generate']);
    expect(saved, isTrue);
  });
}
