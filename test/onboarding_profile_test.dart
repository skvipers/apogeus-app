import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/onboarding_profile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _ProfileApi extends ChatApi {
  final stored = {'name': '', 'birthday': '', 'about': ''};
  int saves = 0;
  @override
  Future<Json> get(String path) async {
    expect(path, 'owner/profile');
    return Map.of(stored);
  }

  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    expect(path, 'owner/profile');
    expect(method, 'PATCH');
    expect(data['expected'], stored);
    stored.addAll(Map<String, String>.from(data['fields']));
    saves++;
    return Map.of(stored);
  }
}

void main() {
  testWidgets(
      'Сохраняет личные поля по выбору, проверяет дату, подставляет прежние значения',
      (tester) async {
    final api = _ProfileApi();
    String? greeting;
    Future<void> start() async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ListView(children: [
        OnboardingProfile(
            key: UniqueKey(),
            api: api,
            onSaved: (prompt, name) {
              expect(prompt, contains('интересов'));
              greeting = name;
            })
      ]))));
      await tester.pumpAndSettle();
    }

    await start();
    await tester.enterText(find.byType(TextField).at(0), 'Лена');
    await tester.enterText(find.byType(TextField).at(1), '31.04');
    await tester.tap(find.text('Продолжить'));
    await tester.pumpAndSettle();
    expect(find.textContaining('существующую дату'), findsOneWidget);
    expect(api.saves, 0);
    await tester.enterText(find.byType(TextField).at(1), '29.2');
    await tester.enterText(find.byType(TextField).at(2), 'Гитара');
    await tester.tap(find.text('Продолжить'));
    await tester.pumpAndSettle();
    expect(
        api.stored, {'name': 'Лена', 'birthday': '29.02', 'about': 'Гитара'});
    expect(greeting, 'Лена');
    await start();
    expect(find.text('Гитара'), findsOneWidget);
    await tester.tap(find.text('Продолжить'));
    await tester.pumpAndSettle();
    expect(api.saves, 1);
  });
}
