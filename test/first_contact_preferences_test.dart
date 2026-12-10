import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/first_contact_identity.dart';
import 'package:apogeus_app/first_contact_routine.dart';
import 'package:apogeus_app/ui_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class PreferenceApi extends ChatApi {
  Json stored;
  Json? payload;
  PreferenceApi(this.stored);
  @override
  Future<Json> get(String path) async => {...stored, 'configured': false};
  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    expect(method, 'PATCH');
    expect(data['expected'], stored);
    payload = Json.from(data['fields']);
    return {...payload!, 'configured': true};
  }
}

void main() {
  testWidgets('routine translates all mode choices and saves the selected mode ID', (tester) async {
    final previous = uiLanguage.value;
    uiLanguage.value = 'en';
    addTearDown(() => uiLanguage.value = previous);
    final api = PreferenceApi({'initiative_mode': 'balanced', 'quiet_hours': '22:00-07:00', 'timezone': 'local'});
    addTearDown(api.client.close);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(
      child: FirstContactRoutine(api: api, draft: const {}, onDraft: (_) {}, onComplete: (_) {}),
    ))));
    await tester.pumpAndSettle();
    for (final (label, caption) in [
      ('On request', 'I respond when you address me.'),
      ('Moderate initiative', 'I send reminders and occasionally suggest ideas.'),
      ('Active assistant', 'I regularly analyze available data and suggest the next step.'),
    ]) {
      final tile = find.widgetWithText(RadioListTile<String>, label);
      expect(find.descendant(of: tile, matching: find.text(caption)), findsOneWidget);
    }
    await tester.tap(find.text('Active assistant'));
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.payload?['initiative_mode'], 'active');
  });

  testWidgets('identity restores edited fields and keeps untouched preferences',
      (tester) async {
    final api = PreferenceApi(
        {'owner_name': 'Саша', 'assistant_name': 'Omi', 'address': 'ты'});
    Json? result;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: FirstContactIdentity(
                api: api,
                draft: const {'assistant_name': 'Луна'},
                onDraft: (_) {},
                onComplete: (v) => result = v))));
    await tester.pumpAndSettle();
    expect(find.text('Луна'), findsOneWidget);
    final addressSwitch = tester.getRect(find.byType(SegmentedButton<String>));
    final assistantLabel = tester.getRect(find.text('Имя помощника'));
    expect(assistantLabel.top - addressSwitch.bottom, greaterThanOrEqualTo(16));
    expect(find.text('Как к тебе обращаться?'), findsOneWidget);
    expect(api.payload, isNull);
    await tester.tap(find.text('На вы'));
    await tester.pump();
    expect(find.text('Как к вам обращаться?'), findsOneWidget);
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(result, {
      'owner_name': 'Саша',
      'assistant_name': 'Луна',
      'address': 'вы',
      'configured': true
    });
  });
  testWidgets(
      'routine validates clock fields before saving a real overnight range',
      (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = PreferenceApi({
      'initiative_mode': 'quiet',
      'quiet_hours': '23:00-06:00',
      'timezone': 'UTC'
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: FirstContactRoutine(
                    api: api,
                    draft: const {},
                    onDraft: (_) {},
                    onComplete: (_) {})))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Активный помощник'));
    final hours = find.byKey(const ValueKey('quiet_hours'));
    final zone = find.byKey(const ValueKey('timezone'));
    final zoneLabel = find.text('Часовой пояс');
    final save = find.widgetWithText(FilledButton, 'Сохранить');
    expect(tester.getTopLeft(zoneLabel).dy - tester.getBottomLeft(hours).dy,
        greaterThanOrEqualTo(16));
    expect(tester.getTopLeft(save).dy - tester.getBottomLeft(zone).dy,
        greaterThanOrEqualTo(16));
    await tester.enterText(hours, '29:00-06:00');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(api.payload, isNull);
    expect(find.text('Введите время в формате ЧЧ:ММ-ЧЧ:ММ.'), findsOneWidget);
    expect(tester.getTopLeft(zoneLabel).dy - tester.getBottomLeft(hours).dy,
        greaterThanOrEqualTo(16));
    await tester.enterText(hours, '22:15-07:30');
    await tester.enterText(zone, 'UTC+05:30');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(api.payload, {
      'initiative_mode': 'active',
      'quiet_hours': '22:15-07:30',
      'timezone': 'UTC+05:30'
    });
  });
}
