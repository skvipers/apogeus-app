import 'ui_strings.dart';
import 'dart:convert';
import 'appearance.dart';
import 'package:flutter/material.dart';

import 'chat_api.dart';

Future<Json> confirmModelProbe(
    BuildContext context, ChatApi api, Json result) async {
  if (result['status'] != 'pending') return result;
  final id = result['action_id'];
  if (id == null) {
    throw StateError(uiText("Сервер не передал номер запроса подтверждения."));
  }
  final approved = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text(uiText("Проверить подключение?")),
      content: Text(result['text']?.toString() ?? uiText("Отправить пробный запрос модели?")),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(uiText("Отмена"))),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(uiText("Проверить один раз"))),
      ],
    ),
  );
  final decision = await api.write('actions/$id/decision', {'choice': approved == true ? 'once' : 'cancel'});
  final probe = decision['probe_result'];
  if (probe is Map) return Json.from(probe);
  return {
    'ok': false,
    'error': approved == true ? uiText("Результат проверки доступен в основном чате.") : uiText("Проверка отменена."),
  };
}

enum _ModelsTab {
  connections('Подключения'),
  roles('Роли'),
  agents('Агенты'),
  catalog('Каталог');

  const _ModelsTab(this._label);
  final String _label;
  String get label => uiText(_label);
}

class ModelsSettingsPanel extends StatefulWidget {
  const ModelsSettingsPanel({
    super.key,
    required this.api,
    this.initialData,
  });

  final ChatApi api;
  final Json? initialData;

  @override
  State<ModelsSettingsPanel> createState() => _ModelsSettingsPanelState();
}

class _ModelsSettingsPanelState extends State<ModelsSettingsPanel> {
  _ModelsTab tab = _ModelsTab.connections;
  Json? data;
  String machine = 'main';
  bool loading = false;
  bool busy = false;
  String? error;
  String? notice;
  final Set<String> testingIds = {};
  final Set<String> installingKinds = {};
  final Set<String> authingKinds = {};
  final Map<String, Json> testResults = {};

  @override
  void initState() {
    super.initState();
    if (widget.initialData != null) {
      data = widget.initialData;
    } else {
      load();
    }
  }

  Future<void> load({bool discover = false}) async {
    setState(() {
      if (discover) {
        busy = true;
      } else {
        loading = true;
      }
      error = null;
      if (discover) notice = null;
    });
    try {
      final res = discover
          ? await widget.api.write('models/discover', {})
          : await widget.api.get('models');
      if (mounted) {
        setState(() {
          data = res;
          if (discover) notice = uiText("Окружение просканировано");
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = uiText("Не удалось загрузить модели: {0}", [e]));
      }
    } finally {
      if (mounted) {
        setState(() {
          loading = false;
          busy = false;
        });
      }
    }
  }

  Json? get _remote {
    if (machine == 'main' ||
        (tab != _ModelsTab.connections && tab != _ModelsTab.catalog)) {
      return null;
    }
    return (data?['machines'] as List? ?? [])
        .whereType<Map>()
        .where((m) => m['id'] == machine)
        .map(Json.from)
        .firstOrNull;
  }

  Future<Json> _machineAction(String action, String target) async {
    final args = {'machine_id': machine, 'action': action, 'target': target};
    Json response = await widget.api.write('models/machine-action', args);
    while (response['ticket'] != null && mounted) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) throw StateError(uiText("Настройки закрыты."));
      response = await widget.api.write(
          'models/machine-action', {...args, 'ticket': response['ticket']});
    }
    if (response['failed'] == true) {
      throw StateError(response['text'].toString());
    }
    return Json.from(jsonDecode(response['text'] as String) as Map);
  }

  List<Json> get _catalog =>
      (((_remote == null ? (data?['catalog']) : _remote?['provider_catalog'])
                  as List?) ??
              const [])
          .whereType<Map>()
          .map((e) => Json.from(e))
          .toList();

  Map<String, Json> get _connections {
    final raw = _remote == null
        ? (data?['connections'])
        : _remote?['project_connections'];
    if (raw is! Map) return const {};
    return {
      for (final e in raw.entries)
        if (e.value is Map) '${e.key}': Json.from(e.value as Map),
    };
  }

  Map<String, List<String>> get _roles {
    final raw = data?['roles'];
    if (raw is! Map) return const {};
    return {
      for (final e in raw.entries)
        '${e.key}': ((e.value as List?) ?? const []).map((x) => '$x').toList(),
    };
  }

  Map<String, Json> get _roleMeta {
    final raw = data?['role_meta'];
    if (raw is! Map) return const {};
    return {
      for (final e in raw.entries)
        if (e.value is Map) '${e.key}': Json.from(e.value as Map),
    };
  }

  List<Json> get _agents => ((data?['agents'] as List?) ?? const [])
      .whereType<Map>()
      .map((e) => Json.from(e))
      .toList();

  Future<void> _testConnection(String id) async {
    setState(() {
      testingIds.add(id);
      error = null;
    });
    try {
      var res = _remote == null ? await widget.api.write('models/connections/$id/test', {}) : await _machineAction('test',id);
      if (mounted) {
        if (_remote == null) res = await confirmModelProbe(context, widget.api, res);
        if (mounted) setState(() => testResults[id] = res);
      }
    } catch (e) {
      if (mounted) {
        setState(() => testResults[id] = {'ok': false, 'error': '$e'});
      }
    } finally {
      if (mounted) setState(() => testingIds.remove(id));
    }
  }

  Future<void> _deleteConnection(String id) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(uiText("Удалить подключение «{0}»?", [id])),
        content: Text(uiText("Машина · {0}", [_remote?['label'] ?? uiText('Сервер Apogeus')])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(uiText("Отмена"))),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(uiText("Удалить")),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      var res = _remote == null ? await widget.api.write('models/connections/$id', {}, method:'DELETE')
          : {...?data, ...await widget.api.write('models/machine-connections',{'machine_id':machine,'id':id,'delete':true})};
      if (mounted) {
        setState(() {
          data = res;
          testResults.remove(id);
          notice = uiText("Подключение «{0}» удалено", [id]);
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось удалить «{0}»: {1}", [id, e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _openConnectionDialog(
      {Json? existing, Json? fromCatalog}) async {
    final remote = _remote;
    final res = await showDialog<Json>(
      context: context,
      builder: (_) => _ConnectionEditorDialog(
        catalog: _catalog,
        existing: existing,
        fromCatalog: fromCatalog,
      ),
    );
    if (res == null) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final updated = remote == null
          ? await widget.api.write('models/connections', res)
          : await widget.api.write('models/machine-connections',
              {...res, 'machine_id': remote['id'], 'create': existing == null});
      if (mounted) {
        setState(() {
          data = remote == null ? updated : {...?data, ...updated};
          notice = uiText("Подключение «{0}» сохранено и применено", [res['id']]);
          tab = _ModelsTab.connections;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = uiText("Не удалось сохранить подключение: {0}", [e]));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _saveRoles(Map<String, List<String>> nextRoles) async {
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final res = await widget.api
          .write('models/roles', {'roles': nextRoles}, method: 'PUT');
      if (mounted) {
        setState(() {
          data = res;
          notice = uiText("Роли обновлены без перезапуска");
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось обновить роли: {0}", [e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _editAgent(Json agent) async {
    final name = agent['name'] as String? ?? '';
    final res = await showDialog<({String provider, String model})>(
      context: context,
      builder: (_) => _AgentModelDialog(
        agent: agent,
        connectionIds: _connections.keys.toList(),
      ),
    );
    if (res == null) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final updated = await widget.api.write(
        'models/agents/$name',
        {'provider': res.provider, 'model': res.model},
        method: 'PATCH',
      );
      if (mounted) {
        setState(() {
          data = updated;
          notice = uiText("Настройки агента «{0}» обновлены", [name]);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = uiText("Не удалось обновить агента «{0}»: {1}", [name, e]));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _pill(String text, Color bg, Color fg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          text,
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: fg),
        ),
      );

  ({String label, Color bg, Color fg}) _catalogStatusBadge(
      BuildContext context, String? status) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return switch (status) {
      'ready' => (
          label: uiText("Готов"),
          bg: Colors.green.withOpacity(0.18),
          fg: dark ? Colors.green.shade300 : Colors.green.shade800,
        ),
      'needs_auth' => (
          label: uiText("Нужен вход"),
          bg: Colors.amber.withOpacity(0.20),
          fg: dark ? Colors.amber.shade200 : Colors.amber.shade900,
        ),
      'needs_key' => (
          label: uiText("Нужен ключ"),
          bg: Colors.orange.withOpacity(0.18),
          fg: dark ? Colors.orange.shade200 : Colors.orange.shade900,
        ),
      'installed' => (
          label: uiText("Установлен"),
          bg: cs.secondaryContainer,
          fg: cs.onSecondaryContainer,
        ),
      _ => (
          label: uiText("Не найден"),
          bg: cs.surfaceContainerHighest,
          fg: cs.onSurfaceVariant,
        ),
    };
  }

  Widget _connectionsView(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final conns = _connections.values.toList();
    if (conns.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(
          uiText("Подключений пока нет. Откройте вкладку «Каталог» или нажмите «Подключить модель»."),
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final c in conns)
          Builder(builder: (_) {
            final id = c['id'] as String? ?? '';
            final kind = c['kind'] as String? ?? '';
            final model = (c['model'] as String?) ?? '';
            final caps = ((c['capabilities'] as List?) ?? const [])
                .map((e) => '$e')
                .toList();
            final testing = testingIds.contains(id);
            final testRes = testResults[id];
            final testOk = testRes?['ok'] == true;
            return Card(
              margin: const EdgeInsets.symmetric(vertical: 5),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxWidth < 480;
                    final testBtn = OutlinedButton.icon(
                      onPressed:
                          testing || busy ? null : () => _testConnection(id),
                      icon: testing
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.bolt, size: 16),
                      label: Text(uiText("Тест")),
                    );
                    final editBtn = IconButton(
                      tooltip: uiText("Настроить"),
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.edit_outlined, size: 20),
                      onPressed: busy
                          ? null
                          : () => _openConnectionDialog(existing: c),
                    );
                    final deleteBtn = IconButton(
                      tooltip: uiText("Удалить"),
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.delete_outline,
                          size: 20, color: cs.error),
                      onPressed: busy ? null : () => _deleteConnection(id),
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    id,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  _pill(kind, cs.secondaryContainer,
                                      cs.onSecondaryContainer),
                                  if (!compact && model.isNotEmpty)
                                    Text(
                                      model,
                                      style: TextStyle(
                                        fontFamily: plexMono,
                                        fontSize: 12.5,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (!compact) ...[
                              const SizedBox(width: 8),
                              testBtn,
                              const SizedBox(width: 2),
                            ],
                            editBtn,
                            deleteBtn,
                          ],
                        ),
                        if (compact && model.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            model,
                            style: TextStyle(
                              fontFamily: plexMono,
                              fontSize: 12.5,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (caps.isNotEmpty || compact) ...[
                          const SizedBox(height: 8),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: caps.isEmpty
                                    ? const SizedBox.shrink()
                                    : Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        children: [
                                          for (final cap in caps)
                                            _pill(
                                                cap,
                                                cs.surfaceContainerHighest,
                                                cs.onSurfaceVariant),
                                        ],
                                      ),
                              ),
                              if (compact) ...[
                                const SizedBox(width: 8),
                                testBtn,
                              ],
                            ],
                          ),
                        ],
                        if (testRes != null) ...[
                          const SizedBox(height: 8),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: testOk
                                  ? Colors.green.withOpacity(dark ? 0.16 : 0.12)
                                  : cs.errorContainer.withOpacity(0.6),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  testOk
                                      ? uiText("OK · {0} мс{1}", [testRes['latency_ms'] ?? 0, (testRes['reply'] as String? ?? '').isNotEmpty ? ' · «${testRes['reply']}»' : ''])
                                      : uiText("Ошибка: {0}", [(testRes['error']?.toString().trim().isNotEmpty ?? false) ? testRes['error'] : uiText('Сервер не указал причину сбоя')]),
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: testOk
                                        ? (dark
                                            ? Colors.green.shade300
                                            : Colors.green.shade900)
                                        : cs.onErrorContainer,
                                  ),
                                ),
                                if (!testOk &&
                                    (testRes['needs_auth'] == true ||
                                        '${testRes['error'] ?? ''}'
                                            .toLowerCase()
                                            .contains('authentication')))
                                  FilledButton.tonalIcon(
                                    onPressed: (busy ||
                                            authingKinds.contains(
                                                c['kind'] as String? ?? ''))
                                        ? null
                                        : () async {
                                            final k =
                                                (c['kind'] as String?) ?? '';
                                            await _authCatalogProvider(k, k);
                                            if (mounted && error == null) {
                                              await _testConnection(id);
                                            }
                                          },
                                    icon: authingKinds.contains(
                                            c['kind'] as String? ?? '')
                                        ? const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(
                                                strokeWidth: 2),
                                          )
                                        : const Icon(Icons.login, size: 16),
                                    label: Text(uiText("Войти")),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _rolesView(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final roles = _roles;
    final meta = _roleMeta;
    final allConnIds = _connections.keys.toList();
    final roleOrder = ['dialog', 'routine', 'code', 'agents'];
    final keys = [
      ...roleOrder.where((k) => roles.containsKey(k) || meta.containsKey(k)),
      ...roles.keys.where((k) => !roleOrder.contains(k)),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final roleKey in keys)
          Builder(builder: (_) {
            final assigned = List<String>.from(roles[roleKey] ?? const []);
            final rm = meta[roleKey];
            final title = uiText((rm?['label'] as String?) ?? roleKey);
            final desc = uiText((rm?['description'] as String?) ?? '');
            final availableToAdd = allConnIds
                .where((id) => !assigned.contains(id))
                .toList();

            void updateRole(List<String> updated) {
              final next = Map<String, List<String>>.from(roles);
              next[roleKey] = updated;
              _saveRoles(next);
            }

            return Card(
              margin: const EdgeInsets.symmetric(vertical: 5),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                title,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              _pill(roleKey, cs.surfaceContainerHighest,
                                  cs.onSurfaceVariant),
                            ],
                          ),
                        ),
                        if (availableToAdd.isNotEmpty)
                          PopupMenuButton<String>(
                            enabled: !busy,
                            tooltip: uiText("Добавить подключение в цепочку"),
                            onSelected: (id) => updateRole([...assigned, id]),
                            itemBuilder: (_) => [
                              for (final id in availableToAdd)
                                PopupMenuItem(value: id, child: Text(id)),
                            ],
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 40),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 8),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.add,
                                        size: 16, color: cs.primary),
                                    const SizedBox(width: 4),
                                    Text(uiText("Добавить"),
                                        style: TextStyle(
                                            color: cs.primary,
                                            fontWeight: FontWeight.w600)),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (desc.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(desc,
                          style: TextStyle(
                              fontSize: 12.5, color: cs.onSurfaceVariant)),
                    ],
                    const SizedBox(height: 8),
                    if (assigned.isEmpty)
                      Text(uiText("Не назначено"),
                          style: TextStyle(
                              fontSize: 13, color: cs.onSurfaceVariant))
                    else
                      for (var i = 0; i < assigned.length; i++)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Text(
                                '${i + 1}.',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: i == 0
                                      ? cs.primary
                                      : cs.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      assigned[i],
                                      style: const TextStyle(
                                          fontFamily: plexMono,
                                          fontWeight: FontWeight.w600),
                                    ),
                                    if (i == 0)
                                      _pill(uiText("Основная"), cs.primaryContainer,
                                          cs.onPrimaryContainer)
                                    else
                                      _pill(
                                          'Fallback',
                                          cs.surfaceContainerHighest,
                                          cs.onSurfaceVariant),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: uiText("Выше по приоритету"),
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints(
                                    minWidth: 36, minHeight: 36),
                                padding: EdgeInsets.zero,
                                icon: const Icon(Icons.arrow_upward, size: 16),
                                onPressed: busy || i == 0
                                    ? null
                                    : () {
                                        final next = List<String>.from(assigned);
                                        final tmp = next[i - 1];
                                        next[i - 1] = next[i];
                                        next[i] = tmp;
                                        updateRole(next);
                                      },
                              ),
                              IconButton(
                                tooltip: uiText("Ниже по приоритету"),
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints(
                                    minWidth: 36, minHeight: 36),
                                padding: EdgeInsets.zero,
                                icon:
                                    const Icon(Icons.arrow_downward, size: 16),
                                onPressed: busy || i == assigned.length - 1
                                    ? null
                                    : () {
                                        final next = List<String>.from(assigned);
                                        final tmp = next[i + 1];
                                        next[i + 1] = next[i];
                                        next[i] = tmp;
                                        updateRole(next);
                                      },
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                tooltip: uiText("Убрать из роли"),
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints(
                                    minWidth: 36, minHeight: 36),
                                padding: EdgeInsets.zero,
                                icon: Icon(Icons.close,
                                    size: 16, color: cs.error),
                                onPressed: busy
                                    ? null
                                    : () {
                                        final next = List<String>.from(assigned)
                                          ..removeAt(i);
                                        updateRole(next);
                                      },
                              ),
                            ],
                          ),
                        ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _agentsView(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final agents = _agents;
    if (agents.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(uiText("Агентов пока нет."),
            style: TextStyle(color: cs.onSurfaceVariant)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final a in agents)
          Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 400;
                  final info = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            (a['name'] as String?) ?? '',
                            style: const TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w600),
                          ),
                          if ((a['effective_connection'] as String? ?? '')
                              .isNotEmpty)
                            _pill(
                              a['effective_connection'] as String,
                              cs.secondaryContainer,
                              cs.onSecondaryContainer,
                            ),
                        ],
                      ),
                      if ((a['description'] as String? ?? '').isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          a['description'] as String,
                          style: TextStyle(
                              fontSize: 13, color: cs.onSurfaceVariant),
                        ),
                      ],
                      const SizedBox(height: 3),
                      Text(
                        uiText("Переопределение: {0}{1}", [(a['provider'] as String? ?? '').isNotEmpty ? a['provider'] : uiText('роль Агенты'), (a['model'] as String? ?? '').isNotEmpty ? ' · ${a['model']}' : '']),
                        style: TextStyle(
                            fontSize: 12, color: cs.onSurfaceVariant),
                      ),
                    ],
                  );
                  final editBtn = OutlinedButton(
                    onPressed: busy ? null : () => _editAgent(a),
                    child: Text(uiText("Изменить")),
                  );
                  if (compact) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        info,
                        const SizedBox(height: 8),
                        Align(
                            alignment: Alignment.centerRight, child: editBtn),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(child: info),
                      const SizedBox(width: 12),
                      editBtn,
                    ],
                  );
                },
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _installCatalogProvider(String kind, String label) async {
    setState(() {
      installingKinds.add(kind);
      error = null;
      notice = uiText("Устанавливаю {0} из официального ACP Registry…", [label]);
    });
    try {
      final remote = _remote;
      final res = remote == null ? await widget.api.write('models/catalog/$kind/install', {})
          : {...?data, ...await _machineAction('install',kind)};
      if (remote != null && mounted) await _scanMachine(remote);
      if (mounted) {
        final inst = res['install'] is Map ? res['install'] as Map : const {};
        setState(() {
          if (remote == null) data = res;
          notice = (inst['detail'] as String?) ?? uiText("{0} установлен", [label]);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = uiText("Не удалось установить {0}: {1}", [label, e]));
      }
    } finally {
      if (mounted) {
        setState(() => installingKinds.remove(kind));
      }
    }
  }

  Future<void> _authCatalogProvider(String kind, String label) async {
    setState(() {
      authingKinds.add(kind);
      error = null;
      notice = uiText("Запускаю вход в {0}…", [label]);
    });
    try {
      final remote = _remote;
      final res = remote == null ? await widget.api.write('models/catalog/$kind/auth', {})
          : {...?data, ...await _machineAction('auth',kind)};
      if (remote != null && mounted) await _scanMachine(remote);
      if (mounted) {
        final auth = res['auth'] is Map ? res['auth'] as Map : const {};
        final ok = auth['ok'] == true;
        setState(() {
          if (remote == null) data = res;
          if (ok) {
            notice = (auth['detail'] as String?) ?? uiText("Вход в {0} выполнен", [label]);
          } else {
            error = uiText("Ошибка входа в {0}: {1}", [label, auth['error'] ?? uiText('неизвестно')]);
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = uiText("Не удалось войти в {0}: {1}", [label, e]));
      }
    } finally {
      if (mounted) {
        setState(() => authingKinds.remove(kind));
      }
    }
  }

  Widget _catalogView(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final catalog = _catalog;
    if (catalog.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Text(uiText("Каталог пуст."),
            style: TextStyle(color: cs.onSurfaceVariant)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in catalog)
          Builder(builder: (_) {
            final pKind = (p['kind'] as String?) ?? '';
            final pLabel = (p['label'] as String?) ?? pKind;
            final pStatus = p['status'] as String?;
            final installable = p['installable'] == true;
            final managedInstalled = p['managed_installed'] == true;
            final managedVersion = (p['managed_version'] as String?) ?? '';
            final authSupported = p['auth_supported'] == true;
            final isInstalling = installingKinds.contains(pKind);
            final isAuthing = authingKinds.contains(pKind);
            final badge = _catalogStatusBadge(context, pStatus);
            final detected = ((p['detected_models'] as List?) ?? const [])
                .map((e) => '$e')
                .toList();
            final actions = <Widget>[
              if (installable &&
                  (pStatus == 'missing' || pStatus == 'installed'))
                FilledButton.icon(
                  onPressed: (busy || isInstalling)
                      ? null
                      : () => _installCatalogProvider(pKind, pLabel),
                  icon: isInstalling
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download, size: 16),
                  label: Text(isInstalling ? uiText("Установка…") : uiText("Установить")),
                ),
              if (authSupported &&
                  (pStatus == 'needs_auth' ||
                      (managedInstalled &&
                          pKind == 'antigravity' &&
                          detected.isEmpty)))
                FilledButton.icon(
                  onPressed: (busy || isAuthing)
                      ? null
                      : () => _authCatalogProvider(pKind, pLabel),
                  icon: isAuthing
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.login, size: 16),
                  label: Text(isAuthing ? uiText("Вход…") : uiText("Войти")),
                ),
              FilledButton.tonalIcon(
                onPressed: (busy || isInstalling)
                    ? null
                    : () => _openConnectionDialog(fromCatalog: p),
                icon: const Icon(Icons.add, size: 16),
                label: Text(uiText("Подключить")),
              ),
            ];
            return Card(
              margin: const EdgeInsets.symmetric(vertical: 5),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final inlineActions =
                        constraints.maxWidth >= 560 && actions.length <= 2;
                    final headerWrap = Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          pLabel,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        _pill(badge.label, badge.bg, badge.fg),
                        if (managedInstalled && managedVersion.isNotEmpty)
                          _pill('v$managedVersion', cs.surfaceContainerHighest,
                              cs.onSurfaceVariant),
                      ],
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (inlineActions)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(child: headerWrap),
                              const SizedBox(width: 8),
                              Wrap(spacing: 8, runSpacing: 6, children: actions),
                            ],
                          )
                        else
                          headerWrap,
                        if ((p['detail'] as String? ?? '').isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            p['detail'] as String,
                            style: TextStyle(
                                fontSize: 12.5, color: cs.onSurfaceVariant),
                          ),
                        ],
                        if ((p['hint'] as String? ?? '').isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            p['hint'] as String,
                            style: TextStyle(
                                fontSize: 12, color: cs.onSurfaceVariant),
                          ),
                        ],
                        if (detected.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final m in detected.take(16))
                                _pill(m, cs.surfaceContainerHighest,
                                    cs.onSurfaceVariant),
                            ],
                          ),
                        ],
                        if (!inlineActions) ...[
                          const SizedBox(height: 10),
                          Wrap(spacing: 8, runSpacing: 8, children: actions),
                        ],
                      ],
                    );
                  },
                ),
              ),
            );
          }),
      ],
    );
  }

  Future<void> _scanMachine(Json remote) async {
    final id = remote['id'];
    setState(() {
      busy = true;
      error = null;
      notice = uiText("Ожидаю ответ от {0}…", [remote['label']]);
    });
    try {
      final requested =
          await widget.api.write('models/discover', {'machine_id': id});
      final token = (requested['machines'] as List)
          .firstWhere((m) => m['id'] == id)['scan_requested'];
      final until = DateTime.now().add(const Duration(seconds: 60));
      while (mounted && machine == id && DateTime.now().isBefore(until)) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!mounted || machine != id) return;
        final view = await widget.api.get('models/machines');
        final m = (view['machines'] as List).firstWhere((m) => m['id'] == id);
        if (m['scan_completed'] == token && token != null) {
          setState(() {
            data = {...?data, ...view};
            tab = _ModelsTab.catalog;
            notice = uiText("Поиск на {0} завершён.", [m['label']]);
          });
          return;
        }
      }
      if (mounted && machine == id) {
        setState(() => notice =
            uiText("Машина не ответила. Откройте обновлённое приложение на выбранном ПК."));
      }
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final scoped = tab == _ModelsTab.connections || tab == _ModelsTab.catalog;
    final machines =
        (data?['machines'] as List? ?? []).whereType<Map>().toList();
    final remote = scoped && machine != 'main'
        ? machines.where((m) => m['id'] == machine).firstOrNull
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        if (scoped && machines.isNotEmpty) ...[
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: DropdownButtonFormField<String>(
              isExpanded: true,
              focusColor: Colors.transparent,
              dropdownColor: cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(6),
              decoration: InputDecoration(
                labelText: uiText("Устройство"),
                prefixIcon: const Icon(Icons.devices_outlined),
              ),
              value: remote?['id'] ?? 'main',
              items: [
                if (!machines.any((m) => m['id'] == 'main'))
                   DropdownMenuItem(value: 'main', child: Text(uiText("Сервер Apogeus"))),
                for (final m in machines)
                  DropdownMenuItem(
                      value: m['id'] as String,
                      child: Text(m['id'] == 'main'
                          ? uiText("Сервер Apogeus")
                          : '${m['label'] ?? m['id']}${m['status'] == null ? '' : ' · ${m['status']}'}',
                        maxLines: 1, overflow: TextOverflow.ellipsis))
              ],
              onChanged: busy ||
                      testingIds.isNotEmpty ||
                      installingKinds.isNotEmpty ||
                      authingKinds.isNotEmpty
                  ? null
                  : (v) {
                      if (v != null) {
                        setState(() {
                          machine = v;
                          testResults.clear();
                          error = null;
                          notice = null;
                        });
                      }
                    },
            ),
          ),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: busy ? null : () => _openConnectionDialog(),
              icon: const Icon(Icons.add, size: 18),
              label: Text(uiText("Подключить модель")),
            ),
            OutlinedButton.icon(
              onPressed: busy || loading
                  ? null
                  : () => remote == null
                      ? load(discover: true)
                      : _scanMachine(Json.from(remote)),
              icon: const Icon(Icons.radar, size: 18),
              label:
                  Text(uiText("Сканировать {0}", [remote?['label'] ?? uiText('сервер Apogeus')])),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final t in _ModelsTab.values)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(t.label),
                    selected: tab == t,
                    onSelected: busy ||
                            testingIds.isNotEmpty ||
                            installingKinds.isNotEmpty ||
                            authingKinds.isNotEmpty
                        ? null
                        : (_) => setState(() => tab = t),
                  ),
                ),
            ],
          ),
        ),
        if (loading || busy) ...[
          const SizedBox(height: 8),
          const LinearProgressIndicator(),
        ],
        if (error != null) ...[
          const SizedBox(height: 8),
          Text(error!, style: TextStyle(color: cs.error)),
        ],
        if (notice != null) ...[
          const SizedBox(height: 8),
          Text(notice!, style: TextStyle(color: cs.primary)),
        ],
        const SizedBox(height: 8),
        if (scoped && remote == null)
          Text(uiText("Машина подключений и установки: сервер Apogeus")),
        if (data != null)
          switch (tab) {
            _ModelsTab.connections => _connectionsView(context),
            _ModelsTab.roles => _rolesView(context),
            _ModelsTab.agents => _agentsView(context),
            _ModelsTab.catalog => _catalogView(context),
          },
      ],
    );
  }
}

Future<Json?> chooseSetupConnection(BuildContext context, List<Json> catalog, {Json? initial}) {
  final ready = catalog.where((p) => p['status'] == 'ready' && p['kind'] != 'echo').firstOrNull;
  return showDialog<Json>(
    context: context,
    builder: (_) => _ConnectionEditorDialog(catalog: catalog, fromCatalog: initial ?? ready ?? catalog.firstOrNull),
  );
}

class _ConnectionEditorDialog extends StatefulWidget {
  const _ConnectionEditorDialog({
    required this.catalog,
    this.existing,
    this.fromCatalog,
  });

  final List<Json> catalog;
  final Json? existing;
  final Json? fromCatalog;

  @override
  State<_ConnectionEditorDialog> createState() =>
      _ConnectionEditorDialogState();
}

class _ConnectionEditorDialogState extends State<_ConnectionEditorDialog> {
  static const _fallbackKinds = [
    'codex',
    'antigravity',
    'kimi',
    'claude_code',
    'gemini',
    'opencode',
    'acp',
    'ollama',
    'openai',
    'echo',
  ];

  late String kind;
  late final TextEditingController idCtrl;
  late final TextEditingController modelCtrl;
  late final TextEditingController pathCtrl;
  late final TextEditingController urlCtrl;
  late final TextEditingController maxReqCtrl;
  late final TextEditingController maxUsdCtrl;
  String? dlgError;
  final modelOptions = <String, String>{};
  bool allModels = false;

  List<String> get _availableKinds {
    final out = <String>[];
    void add(String? k) {
      if (k != null && k.isNotEmpty && !out.contains(k)) out.add(k);
    }

    for (final c in widget.catalog) {
      add(c['kind'] as String?);
    }
    for (final k in _fallbackKinds) {
      add(k);
    }
    add(widget.existing?['kind'] as String?);
    add(widget.fromCatalog?['kind'] as String?);
    return out;
  }

  String _kindLabel(String k) {
    for (final c in widget.catalog) {
      if (c['kind'] == k) {
        final lbl = (c['label'] as String? ?? '').trim();
        if (lbl.isNotEmpty && lbl != k) return '$lbl ($k)';
      }
    }
    return k;
  }

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    final cat = widget.fromCatalog;
    final opts = ex?['options'] is Map ? ex!['options'] as Map : const {};
    for (final key in [
      'reasoning_effort',
      'thinking',
      'thought_level',
      'mode'
    ]) {
      final value = ex?[key] ?? opts[key];
      if (value is String) modelOptions[key] = value;
    }
    final kinds = _availableKinds;
    kind = (ex?['kind'] as String?) ??
        (cat?['kind'] as String?) ??
        (kinds.isNotEmpty ? kinds.first : 'codex');
    if (!kinds.contains(kind)) kind = kinds.first;
    idCtrl = TextEditingController(
      text: (ex?['id'] as String?) ?? (cat?['kind'] as String? ?? ''),
    );
    modelCtrl = TextEditingController(
      text:
          (ex?['model'] as String?) ?? (cat?['default_model'] as String? ?? ''),
    );
    pathCtrl = TextEditingController(
      text: (ex?['path'] as String?) ?? (opts['path'] as String?) ?? '',
    );
    urlCtrl = TextEditingController(
      text: (ex?['url'] as String?) ??
          (opts['url'] as String?) ??
          (cat?['default_url'] as String? ?? ''),
    );
    final limits = ex?['limits'] is Map ? ex!['limits'] as Map : const {};
    maxReqCtrl = TextEditingController(
      text: limits['max_requests_per_day'] != null
          ? '${limits['max_requests_per_day']}'
          : '',
    );
    maxUsdCtrl = TextEditingController(
      text: limits['max_usd_per_day'] != null
          ? '${limits['max_usd_per_day']}'
          : '',
    );
  }

  @override
  void dispose() {
    idCtrl.dispose();
    modelCtrl.dispose();
    pathCtrl.dispose();
    urlCtrl.dispose();
    maxReqCtrl.dispose();
    maxUsdCtrl.dispose();
    super.dispose();
  }

  Json? get _catalogEntry {
    for (final c in widget.catalog) {
      if (c['kind'] == kind) return c;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    final kinds = _availableKinds;
    final entry = _catalogEntry;
    final suggested = ((entry?['suggested_models'] as List?) ?? const [])
        .map((e) => '$e')
        .toList();
    final catalogModel = (entry?['models'] as List? ?? [])
        .whereType<Map>()
        .where((m) => m['id'] == modelCtrl.text.trim())
        .firstOrNull;
    final options = (catalogModel?['options'] as List? ?? [])
        .whereType<Map>()
        .where((o) =>
            ['reasoning_effort', 'thought_level', 'thinking', 'mode']
                .contains(o['id']) &&
            o['values'] is List);
    final showPath = const {
      'antigravity',
      'kimi',
      'acp',
      'codex',
      'claude_code',
      'gemini',
      'opencode',
    }.contains(kind);

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(isEdit
          ? uiText("Настроить «{0}»", [widget.existing!['id']])
          : uiText("Подключить модель")),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: idCtrl,
                enabled: !isEdit,
                decoration: InputDecoration(
                  labelText: uiText("ID подключения"),
                  hintText: uiText("Например, main"),
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                value: kind,
                isExpanded: true,
                decoration:
                     InputDecoration(labelText: uiText("Провайдер (kind)")),
                items: [
                  for (final k in kinds)
                    DropdownMenuItem(
                      value: k,
                      child: Text(
                        _kindLabel(k),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  final prevDefault =
                      (_catalogEntry?['default_model'] as String?) ?? '';
                  setState(() {
                    if (widget.existing == null && idCtrl.text == kind) idCtrl.text = v;
                    kind = v;
                    modelOptions.clear();
                    allModels = false;
                    final nextCat = _catalogEntry;
                    final curModel = modelCtrl.text.trim();
                    if (nextCat != null &&
                        (curModel.isEmpty || curModel == prevDefault)) {
                      modelCtrl.text =
                          (nextCat['default_model'] as String?) ?? '';
                    }
                    if (nextCat != null &&
                        v == 'ollama' &&
                        urlCtrl.text.trim().isEmpty) {
                      urlCtrl.text = (nextCat['default_url'] as String?) ??
                          'http://localhost:11434';
                    }
                  });
                },
              ),
              const SizedBox(height: 16),
              TextField(
                controller: modelCtrl,
                onChanged: (_) => setState(modelOptions.clear),
                decoration: InputDecoration(
                  labelText: uiText("Модель"),
                  hintText: uiText("ID модели у провайдера"),
                ),
              ),
              if (suggested.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 8,
                  children: [
                    for (final m in allModels ? suggested : suggested.take(16))
                      ActionChip(
                        label: Text(m, maxLines: 2, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12)),
                        onPressed: () => setState(() {
                          modelCtrl.text = m;
                          modelOptions.clear();
                        }),
                      ),
                  ],
                ),
              ],
              if (suggested.length > 16) ...[
                const SizedBox(height: 8),
                TextButton(
                    onPressed: () => setState(() => allModels = !allModels),
                    child: Text(allModels
                        ? uiText("Свернуть")
                        : uiText("Все модели ({0})", [suggested.length]))),
              ],
              for (final option in options) ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                    key: ValueKey('$kind/${modelCtrl.text}/${option['id']}'),
                    isExpanded: true,
                    decoration: InputDecoration(
                        labelText: option['label'] ?? option['id']),
                    value: (option['values'] as List)
                            .contains(modelOptions[option['id']])
                        ? modelOptions[option['id']]
                        : '',
                    items: [
                      for (final v in {
                        '',
                        ...(option['values'] as List).whereType<String>()
                      })
                        DropdownMenuItem(
                            value: v,
                            child: Text(v.isEmpty ? uiText("По умолчанию") : v))
                    ],
                    onChanged: (v) =>
                        setState(() => modelOptions[option['id']] = v ?? '')),
              ],
              if (showPath || pathCtrl.text.isNotEmpty) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: pathCtrl,
                  decoration: InputDecoration(
                    labelText: kind == 'acp'
                        ? uiText("Путь к программе ACP")
                        : uiText("Путь к программе"),
                    helperMaxLines: 3,
                    helperText: switch (kind) {
                      'acp' => uiText("Укажите путь к исполняемому файлу ACP."),
                      'antigravity' => uiText("По умолчанию используется agy из PATH."),
                      'kimi' => uiText("Можно использовать kimi из PATH или API по ключу."),
                      _ => uiText("Оставьте пустым для поиска программы в PATH."),
                    },
                  ),
                ),
              ],
              if (kind == 'ollama' ||
                  kind == 'kimi' ||
                  urlCtrl.text.isNotEmpty) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: urlCtrl,
                  decoration: InputDecoration(
                    labelText: kind == 'kimi'
                        ? 'URL Moonshot API'
                        : uiText("URL сервера"),
                    helperText: kind == 'kimi' ? uiText("Можно оставить пустым.") : null,
                    hintText: kind == 'kimi'
                        ? 'https://api.moonshot.ai/v1'
                        : 'http://localhost:11434',
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Builder(
                builder: (context) {
                  final stackLimits = MediaQuery.sizeOf(context).width < 460;
                  final reqField = TextField(
                    controller: maxReqCtrl,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: uiText("Лимит запросов/день"),
                      hintText: uiText("опционально"),
                    ),
                  );
                  final usdField = TextField(
                    controller: maxUsdCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: uiText("Лимит USD/день"),
                      hintText: uiText("опционально"),
                    ),
                  );
                  if (stackLimits) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        reqField,
                        const SizedBox(height: 16),
                        usdField,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: reqField),
                      const SizedBox(width: 10),
                      Expanded(child: usdField),
                    ],
                  );
                },
              ),
              if (dlgError != null) ...[
                const SizedBox(height: 12),
                Text(
                  dlgError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(uiText("Отмена")),
        ),
        FilledButton(
          onPressed: () {
            final id = idCtrl.text.trim();
            if (!RegExp(r'^[a-z][a-z0-9_-]{1,31}$').hasMatch(id)) {
              setState(() => dlgError =
                  uiText("ID: латиница в нижнем регистре, цифры, _ или - (2–32 символа)"));
              return;
            }
            final payload = <String, dynamic>{
              if (widget.existing?['kind'] == kind) ...{
                for (final key in [
                  'command',
                  'args',
                  'session_options',
                  'timeout_s',
                  'cooldown_s',
                  'capabilities',
                  'claude_path',
                  'codex_path',
                  'kimi_path',
                  'antigravity_path',
                  'gemini_path',
                  'opencode_path'
                ])
                  if ((widget.existing?[key] ??
                              widget.existing?['options']?[key]) !=
                          null &&
                      key != 'cooldown_s')
                    key: widget.existing?[key] ??
                        widget.existing?['options']?[key],
                if (widget.existing?['options']?['cooldown_s'] != null)
                  'cooldown_s': widget.existing?['options']?['cooldown_s'],
              },
              for (final entry in modelOptions.entries)
                if (entry.value.isNotEmpty) entry.key: entry.value,
              'id': id,
              'kind': kind,
              if (modelCtrl.text.trim().isNotEmpty)
                'model': modelCtrl.text.trim(),
              if (pathCtrl.text.trim().isNotEmpty) 'path': pathCtrl.text.trim(),
              if (urlCtrl.text.trim().isNotEmpty) 'url': urlCtrl.text.trim(),
            };
            final reqLim = int.tryParse(maxReqCtrl.text.trim());
            final usdLim =
                double.tryParse(maxUsdCtrl.text.trim().replaceAll(',', '.'));
            if (reqLim != null || usdLim != null) {
              payload['limits'] = {
                if (reqLim != null && reqLim > 0)
                  'max_requests_per_day': reqLim,
                if (usdLim != null && usdLim > 0) 'max_usd_per_day': usdLim,
              };
            }
            Navigator.pop(context, payload);
          },
          child: Text(uiText("Сохранить")),
        ),
      ],
    );
  }
}

class _AgentModelDialog extends StatefulWidget {
  const _AgentModelDialog({
    required this.agent,
    required this.connectionIds,
  });

  final Json agent;
  final List<String> connectionIds;

  @override
  State<_AgentModelDialog> createState() => _AgentModelDialogState();
}

class _AgentModelDialogState extends State<_AgentModelDialog> {
  late String provider;
  late final TextEditingController modelCtrl;

  @override
  void initState() {
    super.initState();
    provider = (widget.agent['provider'] as String?) ?? '';
    modelCtrl = TextEditingController(
      text: (widget.agent['model'] as String?) ?? '',
    );
  }

  @override
  void dispose() {
    modelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final options = <String>['', ...widget.connectionIds];
    if (!options.contains(provider)) options.add(provider);

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(uiText("Модель агента «{0}»", [widget.agent['name']])),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                value: provider,
                isExpanded: true,
                decoration: InputDecoration(labelText: uiText("Подключение")),
                items: [
                  for (final id in options)
                    DropdownMenuItem(
                      value: id,
                      child: Text(
                        id.isEmpty ? uiText("По умолчанию (роль Агенты)") : id,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => provider = v ?? ''),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: modelCtrl,
                decoration: InputDecoration(
                  labelText: uiText("Переопределение модели (опционально)"),
                  hintText: uiText("Оставьте пустым для модели подключения"),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(uiText("Отмена")),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            (provider: provider, model: modelCtrl.text.trim()),
          ),
          child: Text(uiText("Сохранить")),
        ),
      ],
    );
  }
}
