import 'dart:io';
import 'package:apogeus_app/appearance.dart';
import 'package:apogeus_app/chat.dart';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/permission_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'chat_reliability_test.dart' show FakeApi;

const url = 'https://data.example.org/0/public/OHLC?pair=XBTUSD&interval=60';
const description = 'Получить публичные данные для карточки «Курс»\nGET $url';
final action = <String, dynamic>{
  'id': '123456',
  'message_id': 'r',
  'title': 'Курс',
  'description': description,
  'url': url,
  'scope': 'GET https://data.example.org/0/public/OHLC?interval=…&pair=…',
  'state': 'pending',
  'risk': 'high',
  'choices': ['once', 'always', 'cancel'],
  'expires_at': '2027-01-21T11:00:00.000+00:00'
};
const fallback =
    'Нужно подтверждение [123456]: $description\nРиск: высокий.\n/yes 123456 — выполнить, /no 123456 — отменить';

class PermissionApi extends FakeApi {
  String? revoked;
  @override
  Future<Json> get(String path) async {
    if (path == 'permissions') {
      return {
        'saved': ifSaved(),
        'history': [action],
        'revoked': ifRevoked(),
      };
    }
    return super.get(path);
  }

  List<Json> ifSaved() => [
        if (revoked == null) {...action, 'id': 'saved', 'ts': 1700000000}
      ];
  List<Json> ifRevoked() => [
        if (revoked != null)
          {...action, 'state': 'revoked', 'decided_at': 1700000001}
      ];
  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    revoked = path;
    return {};
  }
}

void main() {
  test('fallback only disappears with its own complete structured request', () {
    expect(isPermissionFallback(fallback, action), isTrue);
    expect(isPermissionFallback('Context\n$fallback', action), isFalse);
    expect(isPermissionFallback(fallback, {...action, 'id': '2'}), isFalse);
    expect(
        messageApprovals({
          'id': 'different',
          'action_ids': ['123456']
        }, {
          '123456': action
        }),
        isEmpty);
  });
  for (final theme in Brightness.values) {
    testWidgets('permission prompt and history, $theme', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(340, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final api = PermissionApi();
      addTearDown(api.client.close);
      String? picked;
      Future<void> show(Widget child) async {
        await tester.pumpWidget(MaterialApp(
            theme: Appearance.current.build(theme),
            home: Scaffold(
                body: ListView(
                    padding: const EdgeInsets.all(14), children: [child]))));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await show(
          PermissionPrompt(action: action, onDecision: (v) => picked = v));
      expect(find.text('GET $url'), findsOneWidget);
      await tester.tap(find.text('Всегда для этого API'));
      expect(picked, 'always');
      await show(PermissionPrompt(
          action: {...action, 'state': 'approved', 'choice': 'always'},
          onDecision: null));
      expect(
          find.text('Разрешение сохранено · data.example.org'), findsOneWidget);
      expect(find.text('GET $url'), findsNothing);
      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pumpAndSettle();
      expect(find.text('GET $url'), findsOneWidget);
      await show(PermissionPrompt(action: {
        ...action,
        'choices': const ['once', 'cancel']
      }, onDecision: null));
      expect(find.text('Всегда для этого API'), findsNothing);
      await show(PermissionsPanel(api: api, active: true));
      await tester.tap(find.text('Отозвать'));
      await tester.pumpAndSettle();
      expect(api.revoked, 'permissions/saved/revoke');
      expect(find.textContaining('Отозвано'), findsOneWidget);
      expect(find.text('Нет сохранённых разрешений'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
      'actual chat displays the stored decision without terminal commands',
      (tester) async {
    final api = PermissionApi();
    final dir = Directory.systemTemp.createTempSync('permission-test-');
    final draft = TextEditingController();
    api.accepted['r'] = {
      'id': 'r',
      'seq': 1,
      'role': 'assistant',
      'origin': 'core',
      'status': 'complete',
      'text': fallback,
      'action_ids': ['123456'],
      'action_details': {
        '123456': {...action, 'state': 'approved', 'choice': 'always'}
      },
      'attachments': [],
      'cards': []
    };
    try {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body:
                  ChatScreen(draft: draft, api: api, storageDirectory: dir))));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('/yes', findRichText: true), findsNothing);
      expect(
          find.text('Разрешение сохранено · data.example.org'), findsOneWidget);
      expect(find.textContaining('GET https://', findRichText: true),
          findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox());
      api.client.close();
      draft.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
