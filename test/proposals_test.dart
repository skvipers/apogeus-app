import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/proposals.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeProposalsApi extends ChatApi {
  final List<Json> items = [
    {
      'id': 12,
      'ts': 1793800000,
      'title': 'Улучшить управление proposals',
      'text': 'Сделать полноценный экран доработок с фильтром и просмотром diff.',
      'source': 'owner',
      'status': 'ready',
      'base': 'v0.10.1',
      'build': 'abc12345',
      'summary': 'Добавлен экран доработок и API.',
      'tests': 'OK',
      'minutes': 2.5,
      'cost_usd': 0.25,
      'has_diff': true,
    },
    {
      'id': 11,
      'ts': 1793700000,
      'title': 'Старая отклонённая идея',
      'text': 'Не актуально.',
      'source': 'assistant',
      'status': 'rejected',
      'has_diff': false,
    },
  ];
  final List<({String method, String path, Json data})> writes = [];

  Json _view() => {
        'proposals': items.map((e) => Map<String, dynamic>.from(e)).toList(),
        'meta': {
          'prod_tag': 'v0.10.1',
          'busy_id': null,
          'deploy_in_progress': false,
          'dev_problem': null,
          'runners': [
            {'id': 'claude_code', 'kind': 'claude_code', 'model': 'sonnet'},
            {'id': 'codex', 'kind': 'codex', 'model': 'gpt-5'},
          ],
        },
      };

  @override
  Future<Json> get(String path) async {
    if (path == 'proposals') return _view();
    if (path == 'proposals/12/diff') {
      return {
        'id': 12,
        'diff': 'diff --git a/lib/proposals.dart b/lib/proposals.dart\n@@ -1 +1 @@\n-old\n+new\n',
        'truncated': false,
      };
    }
    throw ApiFailure(404, 'not_found', null);
  }

  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    writes.add((method: method, path: path, data: Map.of(data)));
    if (method == 'POST' && path == 'proposals') {
      final created = <String, dynamic>{
        'id': 13,
        'ts': 1793900000,
        'title': data['title'],
        'text': data['text'],
        'source': 'owner',
        'status': 'new',
        'has_diff': false,
      };
      items.insert(0, created);
      return {'item': created, ..._view()};
    }
    if (method == 'POST' && path == 'proposals/12/action') {
      final action = data['action'];
      if (action == 'ship') {
        items.firstWhere((e) => e['id'] == 12)['status'] = 'shipping';
      }
      return {
        'message': 'Выкатываю №12.',
        'item': items.firstWhere((e) => e['id'] == 12),
        ..._view(),
      };
    }
    throw ApiFailure(404, 'not_found', null);
  }
}

void main() {
  testWidgets('proposals screen loads, shows diff, creates and ships proposal',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final api = FakeProposalsApi();
    addTearDown(api.client.close);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: ProposalsScreen(active: true, api: api)),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Улучшить управление proposals'), findsOneWidget);
    expect(find.text('Старая отклонённая идея'), findsNothing);

    await tester.tap(find.text('Новая идея'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), 'Тест идея');
    await tester.enterText(find.byType(TextField).at(2), 'Подробности');
    await tester.tap(find.text('Создать'));
    await tester.pumpAndSettle();
    expect(api.writes.last.path, 'proposals');
    expect(find.text('Тест идея'), findsWidgets);

    await tester.tap(find.text('Улучшить управление proposals'));
    await tester.pumpAndSettle();

    expect(find.text('Показать Diff'), findsOneWidget);
    await tester.tap(find.text('Показать Diff'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Diff ('), findsOneWidget);

    await tester.tap(find.text('Выкатить в prod'));
    await tester.pumpAndSettle();
    expect(find.text('Выкатить №12 в prod?'), findsOneWidget);
    await tester.tap(find.text('Выкатить в prod').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.writes.last.path, 'proposals/12/action');
    expect(api.writes.last.data['action'], 'ship');
    expect(api.writes.last.data['build'], 'abc12345');
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });
}
