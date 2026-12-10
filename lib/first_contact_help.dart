import 'ui_strings.dart';
import 'package:flutter/material.dart';

import 'chat_api.dart';

const firstContactTypes = {
  'onboarding_step',
  'readiness_report',
  'operator_notice'
};

Future<void> showOperatorHelp(BuildContext context, ChatApi api,
        {String? document}) =>
    Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => _OperatorHelp(api: api, document: document)));

class _OperatorHelp extends StatefulWidget {
  const _OperatorHelp({required this.api, this.document});
  final ChatApi api;
  final String? document;
  @override
  State<_OperatorHelp> createState() => _OperatorHelpState();
}

class _OperatorHelpState extends State<_OperatorHelp> {
  late Future<Json> contents = widget.api.get('owner/first-contact');

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(uiText("Справка Оператора"))),
        body: FutureBuilder<Json>(
            future: contents,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              final raw = snapshot.data?['documents'];
              final docs = raw is List
                  ? raw
                      .whereType<Map>()
                      .where((doc) =>
                          doc['title'] is String &&
                          (doc['title'] as String).trim().isNotEmpty &&
                          doc['text'] is String &&
                          (doc['text'] as String).trim().isNotEmpty)
                      .toList()
                  : const [];
              if (docs.isEmpty) {
                return ListView(padding: const EdgeInsets.all(20), children: [
                  Text(uiText("Правила эксплуатации"),
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                   Text(
                      uiText("Сохранённые сведения можно посмотреть в настройках памяти. Вы выбираете, какие папки и устройства подключить. Знакомство не выдаёт разрешений на действия.")),
                  const SizedBox(height: 16),
                   Text(
                      uiText("Не удалось загрузить документы экземпляра. Проверьте подключение к серверу.")),
                  const SizedBox(height: 8),
                  Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                          onPressed: () => setState(() {
                                contents =
                                    widget.api.get('owner/first-contact');
                              }),
                          child: Text(uiText("Повторить")))),
                ]);
              }
              return ListView(padding: const EdgeInsets.all(12), children: [
                for (final doc in docs)
                  Card(
                      child: ExpansionTile(
                    key: PageStorageKey(doc['id']),
                    initiallyExpanded: doc['id'] == widget.document,
                    title: Text(doc['title']),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Align(
                          alignment: Alignment.centerLeft,
                          child: SelectionArea(child: Text(doc['text'])))
                    ],
                  )),
              ]);
            }),
      );
}

class FirstContactRecord extends StatelessWidget {
  const FirstContactRecord({super.key, required this.card, required this.api});
  final Map card;
  final ChatApi api;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final step = card['step'];
    final checks = card['readiness'];
    final icon = switch (card['type']) {
      'readiness_report' => Icons.fact_check_outlined,
      'operator_notice' => Icons.article_outlined,
      _ => card['status'] == 'skipped'
          ? Icons.skip_next_outlined
          : Icons.check_circle_outline,
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 19, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(
            child: Text(card['title'] as String,
                style: theme.textTheme.titleSmall)),
      ]),
      if (checks is List && checks.isNotEmpty && card['status'] != 'skipped')
        for (final check in checks.whereType<Map>())
          if (check['label'] is String && check['detail'] is String)
            ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(check['label']),
                subtitle: Text(check['detail']),
                leading: Icon(switch (check['status']) {
                  'ready' => Icons.check_circle_outline,
                  'error' => Icons.error_outline,
                  'skipped' => Icons.skip_next_outlined,
                  _ => Icons.pending_outlined,
                })),
      if ((checks is! List || checks.isEmpty || card['status'] == 'skipped') &&
          card['text'] is String &&
          card['text'] != card['title'])
        Padding(
            padding: const EdgeInsets.only(top: 5),
            child: SelectableText(card['text'])),
      if (step == 'act' || step == 'principles') ...[
        const SizedBox(height: 8),
        TextButton(
            onPressed: () => showOperatorHelp(context, api,
                document: step == 'act' ? 'act' : 'principles'),
            child: Text(uiText("Открыть в справке"))),
      ],
    ]);
  }
}
