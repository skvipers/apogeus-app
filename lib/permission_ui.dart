import 'package:flutter/material.dart';
import 'chat_api.dart';
import 'ui_strings.dart';

List<Json> messageApprovals(Json message, Json actions) {
  final result = <Json>[];
  for (final id in (message['action_ids'] as List?) ?? const []) {
    final current = actions[id];
    final action = current is Json && current['message_id'] == message['id']
        ? current
        : message['action_details']?[id];
    if (action is Json &&
        action['message_id'] == message['id'] &&
        action['id'] == id) {
      result.add(action);
    }
  }
  return result;
}

// Keep any surrounding owner-facing explanation. Only remove the terminal
// rendering when its ID and description match the structured action.
bool isPermissionFallback(String text, Json a) {
  final id = a['id'], description = a['description'];
  if (description is! String || description.isEmpty) return false;
  final cleaned = text.trim();
  if (cleaned == description) return true;
  final riskLine = RegExp(r'^Риск: (низкий|средний|высокий|обычное действие)\.$');
  if (cleaned.startsWith('$description\n') &&
      riskLine.hasMatch(cleaned.substring(description.length + 1))) return true;
  final start = 'Нужно подтверждение [$id]: $description\n';
  final end = '/yes $id — выполнить, /no $id — отменить';
  if (!cleaned.startsWith(start) || !cleaned.endsWith(end)) return false;
  return riskLine.hasMatch(
      cleaned.substring(start.length, cleaned.length - end.length).trim());
}

String _date(BuildContext context, dynamic value) {
  final dt = value is int
      ? DateTime.fromMillisecondsSinceEpoch(value * 1000)
      : DateTime.tryParse('$value')?.toLocal();
  if (dt == null) return '';
  final locale = MaterialLocalizations.of(context);
  final day = uiLanguage.value == 'ru'
      ? '${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')}.${dt.year}'
      : locale.formatShortDate(dt);
  return '$day · ${locale.formatTimeOfDay(TimeOfDay.fromDateTime(dt), alwaysUse24HourFormat: true)}';
}

String _risk(Json a) => switch (a['risk']) {
      'high' => uiText('Высокий риск'),
      'medium' => uiText('Средний риск'),
      'low' => uiText('Низкий риск'),
      _ => uiText('Запрос подтверждения'),
    };

class PermissionPrompt extends StatefulWidget {
  const PermissionPrompt(
      {super.key, required this.action, required this.onDecision});
  final Json action;
  final ValueChanged<String>? onDecision;
  @override
  State<PermissionPrompt> createState() => _PermissionPromptState();
}

class _PermissionPromptState extends State<PermissionPrompt> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final a = widget.action;
    final theme = Theme.of(context), colors = theme.colorScheme;
    final pending = a['state'] == 'pending';
    final url = a['url'] as String?;
    final host = url == null ? null : Uri.tryParse(url)?.host;
    final choices = (a['choices'] as List?) ?? const [];
    final expires = _date(context, a['expires_at']);
    final state = switch (a['state']) {
      'approved' => a['choice'] == 'always'
          ? uiText('Разрешение сохранено')
          : uiText('Подтверждено'),
      'expired' => uiText('Срок истёк'),
      'cancelled' => uiText('Отменено'),
      'pending' => uiText('Требуется разрешение'),
      _ => uiText('Ошибка'),
    };
    final icon = switch (a['state']) {
      'approved' => Icons.check_circle_outline,
      'pending' => Icons.shield_outlined,
      'expired' => Icons.schedule,
      'cancelled' => Icons.block_outlined,
      _ => Icons.error_outline,
    };
    final accent = a['state'] == 'failed'
        ? colors.error
        : pending || a['state'] == 'approved'
            ? colors.primary
            : colors.onSurfaceVariant;
    final heading = pending
        ? (host == null ? state : uiText('Получить данные с {0}?', [host]))
        : [state, if (host != null) host].join(' · ');
    final detail = pending || expanded;
    return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(icon, color: accent, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(heading,
                            style: pending
                                ? theme.textTheme.titleSmall
                                : theme.textTheme.bodyMedium)),
                    if (!pending)
                      IconButton(
                          tooltip: uiText(
                              expanded ? 'Скрыть подробности' : 'Подробности'),
                          icon: Icon(
                              expanded ? Icons.expand_less : Icons.expand_more),
                          onPressed: () =>
                              setState(() => expanded = !expanded)),
                  ]),
                  if (detail) ...[
                    const SizedBox(height: 6),
                    Text(a['title'] ?? a['description'] ?? ''),
                    if (url != null)
                      Container(
                          margin: const EdgeInsets.symmetric(vertical: 8),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                              color: colors.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(8)),
                          child: SelectableText('GET $url',
                              textDirection: TextDirection.ltr,
                              style: theme.textTheme.bodySmall)),
                    Wrap(spacing: 12, runSpacing: 4, children: [
                      Text(_risk(a),
                          style: theme.textTheme.labelMedium?.copyWith(
                              color: a['risk'] == 'high'
                                  ? colors.error
                                  : colors.onSurfaceVariant)),
                      if (pending && expires.isNotEmpty)
                        Text(uiText('До {0}', [expires]),
                            style: theme.textTheme.bodySmall),
                    ]),
                    if (pending && choices.contains('always') && url != null)
                      Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                              uiText(url.contains('?')
                                  ? '«Всегда» разрешит менять только значения параметров этого запроса. Отзыв в настройках.'
                                  : '«Всегда» разрешит повторять только этот запрос. Отзыв в настройках.'),
                              style: theme.textTheme.bodySmall
                                  ?.copyWith(color: colors.onSurfaceVariant))),
                  ],
                  if (pending)
                    Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Wrap(spacing: 8, runSpacing: 6, children: [
                          if (choices.contains('once'))
                            FilledButton(
                                onPressed: widget.onDecision == null
                                    ? null
                                    : () => widget.onDecision!('once'),
                                child: Text(uiText(url != null
                                    ? 'Получить один раз'
                                    : 'Разрешить один раз'))),
                          if (choices.contains('always'))
                            OutlinedButton(
                                onPressed: widget.onDecision == null
                                    ? null
                                    : () => widget.onDecision!('always'),
                                child: Text(uiText(url != null
                                    ? 'Всегда для этого API'
                                    : 'Всегда'))),
                          if (choices.contains('cancel'))
                            TextButton(
                                onPressed: widget.onDecision == null
                                    ? null
                                    : () => widget.onDecision!('cancel'),
                                child: Text(uiText('Отмена'))),
                        ])),
                ])));
  }
}

class PermissionsPanel extends StatefulWidget {
  const PermissionsPanel({super.key, required this.api, required this.active});
  final ChatApi api;
  final bool active;
  @override
  State<PermissionsPanel> createState() => _PermissionsPanelState();
}

class _PermissionsPanelState extends State<PermissionsPanel> {
  List<Json> saved = [], history = [];
  bool busy = false;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(PermissionsPanel old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) load();
  }

  Future<void> load({String? revoke}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (revoke != null) {
        await widget.api.write('permissions/$revoke/revoke', {});
        if (!mounted) return;
        setState(() => saved.removeWhere((e) => e['id'] == revoke));
      }
      final data = await widget.api.get('permissions');
      if (!mounted) return;
      setState(() {
        saved = (data['saved'] as List).cast<Json>().toList();
        history = [
          ...(data['history'] as List).cast<Json>(),
          ...(data['revoked'] as List).cast<Json>()
        ]..sort((a, b) => ((b['decided_at'] as int?) ?? 0)
            .compareTo((a['decided_at'] as int?) ?? 0));
      });
    } catch (e) {
      if (mounted) {
        setState(() => error = uiText(
            'Не удалось обновить разрешения. Проверьте подключение и версию сервера.'));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
            child: Text(uiText('Действующие разрешения'),
                style: theme.textTheme.titleMedium)),
        IconButton(
            onPressed: busy ? null : () => load(),
            tooltip: uiText('Обновить'),
            icon: const Icon(Icons.refresh)),
      ]),
      Text(
          uiText(
              'После отзыва помощник снова спросит разрешение перед следующим действием.'),
          style: theme.textTheme.bodySmall),
      if (busy) const LinearProgressIndicator(),
      if (error != null)
        Text(error!, style: TextStyle(color: theme.colorScheme.error)),
      if (!busy && error == null && saved.isEmpty)
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(uiText('Нет сохранённых разрешений'))),
      for (final entry in saved) ...[
        const Divider(height: 24),
        Row(children: [
          Icon(entry['scope'] != null ? Icons.public : Icons.shield_outlined,
              size: 20),
          const SizedBox(width: 8),
          Expanded(
              child: Text(
                  entry['scope'] != null
                      ? uiText('Чтение публичных данных')
                      : entry['description'],
                  style: theme.textTheme.titleSmall)),
          TextButton(
              onPressed: busy ? null : () => load(revoke: entry['id']),
              child: Text(uiText('Отозвать'))),
        ]),
        if (entry['scope'] != null) ...[
          SelectableText(entry['scope'], textDirection: TextDirection.ltr),
          if ((entry['scope'] as String).contains('?'))
            Text(uiText('Значения параметров могут меняться.'),
                style: theme.textTheme.bodySmall),
        ],
        if (entry['kind'] == 'grant')
          Text(uiText('Для всех действий этого типа'),
              style: theme.textTheme.bodySmall),
        if (entry['ts'] != null)
          Text(_date(context, entry['ts']), style: theme.textTheme.bodySmall),
      ],
      const Divider(height: 32),
      Text(uiText('Журнал разрешений'), style: theme.textTheme.titleMedium),
      if (!busy && history.isEmpty && error == null)
        Text(uiText('Пока нет записей')),
      for (final entry in history.take(50)) _PermissionEvent(entry),
    ]);
  }
}

class _PermissionEvent extends StatelessWidget {
  const _PermissionEvent(this.entry);
  final Json entry;
  @override
  Widget build(BuildContext context) {
    final revoked = entry['state'] == 'revoked';
    final label = revoked
        ? uiText('Отозвано')
        : switch (entry['choice']) {
            'always' => uiText('Всегда'),
            'once' => uiText('Один раз'),
            _ => uiText('Подтверждено'),
          };
    final date = _date(context, entry['decided_at']);
    return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(
              revoked
                  ? Icons.remove_circle_outline
                  : Icons.check_circle_outline,
              size: 18,
              color: Theme.of(context).colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text([label, if (date.isNotEmpty) date].join(' · '),
                    style: Theme.of(context).textTheme.labelMedium),
                Text(entry['scope'] ??
                    entry['description'] ??
                    entry['name'] ??
                    ''),
              ])),
        ]));
  }
}
