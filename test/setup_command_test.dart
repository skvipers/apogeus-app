import 'dart:io';
import 'dart:convert';

import 'package:apogeus_app/chat.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'setup_wizard_test.dart' show SetupApi;

void main() {
  testWidgets(
      '/intro opens the introduction locally in an established owner chat',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('apogeus-setup-command-');
    final api = SetupApi()..modelReady = true;
    api.accepted['old'] = {
      'id': 'old',
      'role': 'owner',
      'text': 'Привет',
      'seq': 1,
      'attachments': [],
      'action_ids': [],
      'cards': [],
      'status': 'accepted',
    };
    final draft = TextEditingController();
    try {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
        body: ChatScreen(draft: draft, storageDirectory: dir, api: api),
      )));
      await tester.pumpAndSettle();
      expect(find.text('Добро пожаловать домой.'), findsNothing);
      draft.text = '/intro';
      await tester.pump();
      await tester.tap(find.byTooltip('Отправить'));
      await tester.pumpAndSettle();
      expect(find.text('Добро пожаловать домой.'), findsOneWidget);
      // Session initially said Апогеус, but the chat snapshot carries the live name.
      expect(find.textContaining('Меня зовут Omi.'), findsOneWidget);
      api.ws.controller.add(jsonEncode({
        'cursor': 'renamed',
        'type': 'settings.updated',
        'data': {'effective_assistant_name': 'Лира'}
      }));
      await tester.pumpAndSettle();
      expect(find.text('Лира'), findsOneWidget);
      expect(find.textContaining('Меня зовут Лира.'), findsOneWidget);
      expect(draft.text, isEmpty);
      expect(api.accepted.keys, ['old']);
      expect(api.probes, 0);
    } finally {
      await tester.pumpWidget(const SizedBox());
      draft.dispose();
      dir.deleteSync(recursive: true);
    }
  });
}
