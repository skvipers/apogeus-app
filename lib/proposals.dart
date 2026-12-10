import 'ui_strings.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'appearance.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'chat_api.dart';
import 'windows_session.dart';

enum _ProposalFilter {
  open('Открытые'),
  ready('Готовые'),
  fresh('Новые'),
  failed('Ошибки'),
  deployed('Выкаченные'),
  rejected('Отклонённые'),
  all('Все');

  const _ProposalFilter(this._label);
  final String _label;
  String get label => uiText(_label);
}

class ProposalsScreen extends StatefulWidget {
  const ProposalsScreen({super.key, required this.active, this.api});
  final bool active;
  final ChatApi? api;

  @override
  State<ProposalsScreen> createState() => _ProposalsScreenState();
}

class _ProposalsScreenState extends State<ProposalsScreen> {
  static const _openStatuses = {
    'new',
    'building',
    'ready',
    'failed',
    'shipping',
  };

  late final api = widget.api ?? ChatApi();
  final search = TextEditingController();
  List<Json> proposals = const [];
  Json meta = const {};
  _ProposalFilter filter = _ProposalFilter.open;
  int? selectedId;
  bool detail = false;
  bool loading = false;
  bool busyAction = false;
  String? error;
  String? bannerMessage;
  String? selectedRunner;
  final Map<int, String> diffCache = {};
  final Set<int> diffLoading = {};
  final Map<int, String> diffError = {};
  int generation = 0;
  Timer? pollTimer;

  @override
  void initState() {
    super.initState();
    if (widget.active) load();
  }

  @override
  void didUpdateWidget(ProposalsScreen old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) {
      load();
    } else if (!widget.active && old.active) {
      pollTimer?.cancel();
      pollTimer = null;
    }
  }

  @override
  void dispose() {
    pollTimer?.cancel();
    search.dispose();
    if (widget.api == null) api.client.close();
    super.dispose();
  }

  void _schedulePoll() {
    pollTimer?.cancel();
    pollTimer = null;
    if (!widget.active) return;
    final activeWork = meta['busy_id'] != null ||
        meta['deploy_in_progress'] == true ||
        proposals.any((p) =>
            p['status'] == 'building' ||
            p['status'] == 'shipping' ||
            p['queued'] != null ||
            p['ship_queued'] != null);
    if (activeWork) {
      pollTimer = Timer(const Duration(seconds: 8), () {
        if (mounted && widget.active && !loading && !busyAction) {
          load(silent: true);
        }
      });
    }
  }

  void _applyPayload(Json data) {
    final raw = (data['proposals'] as List?) ?? const [];
    proposals = raw.whereType<Map>().map((e) => Json.from(e)).toList();
    meta = data['meta'] is Map ? Json.from(data['meta'] as Map) : const {};
    if (selectedId != null && !proposals.any((p) => p['id'] == selectedId)) {
      selectedId = null;
      detail = false;
    }
    _schedulePoll();
  }

  Future<void> load({bool silent = false}) async {
    final id = ++generation;
    if (!kDebugMode && !WindowsSession.current.ready) {
      if (!silent) setState(() => error = uiText("Нет подключения"));
      return;
    }
    if (!silent) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      final result = await api.get('proposals');
      if (mounted && id == generation) {
        setState(() {
          _applyPayload(result);
          error = null;
        });
      }
    } catch (e) {
      if (mounted && id == generation && !silent) {
        setState(() => error = uiText("Не удалось загрузить доработки: {0}", [e]));
      }
    } finally {
      if (mounted && id == generation && !silent) {
        setState(() => loading = false);
      }
    }
  }

  Future<void> _loadDiff(int pid, {bool force = false}) async {
    if (!force && diffCache.containsKey(pid)) return;
    setState(() {
      diffLoading.add(pid);
      diffError.remove(pid);
    });
    try {
      final res = await api.get('proposals/$pid/diff');
      if (mounted) {
        setState(() {
          diffCache[pid] = (res['diff'] as String?) ?? '';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => diffError[pid] = uiText("Diff недоступен: {0}", [e]));
      }
    } finally {
      if (mounted) {
        setState(() => diffLoading.remove(pid));
      }
    }
  }

  Future<void> _createProposal() async {
    final res = await showDialog<({String title, String text})>(
      context: context,
      builder: (_) =>  _ProposalEditorDialog(
        heading: uiText("Новая доработка"),
        submitLabel: uiText("Создать"),
      ),
    );
    if (res == null) return;
    setState(() {
      busyAction = true;
      error = null;
      bannerMessage = null;
    });
    try {
      final created = await api.write('proposals', {
        'title': res.title,
        'text': res.text,
      });
      if (mounted) {
        setState(() {
          _applyPayload(created);
          final item = created['item'];
          if (item is Map && item['id'] is int) {
            selectedId = item['id'] as int;
            detail = true;
            bannerMessage = uiText("Создана доработка №{0}", [item['id']]);
          }
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось создать: {0}", [e]));
    } finally {
      if (mounted) setState(() => busyAction = false);
    }
  }

  Future<void> _editProposal(Json p) async {
    final pid = p['id'] as int;
    final res = await showDialog<({String title, String text})>(
      context: context,
      builder: (_) => _ProposalEditorDialog(
        heading: uiText("Редактировать №{0}", [pid]),
        submitLabel: uiText("Сохранить"),
        initialTitle: (p['title'] as String?) ?? '',
        initialText: (p['text'] as String?) ?? '',
      ),
    );
    if (res == null) return;
    setState(() {
      busyAction = true;
      error = null;
      bannerMessage = null;
    });
    try {
      final updated = await api.write(
        'proposals/$pid',
        {'title': res.title, 'text': res.text},
        method: 'PATCH',
      );
      if (mounted) {
        setState(() {
          _applyPayload(updated);
          bannerMessage = uiText("Изменения сохранены");
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось сохранить: {0}", [e]));
    } finally {
      if (mounted) setState(() => busyAction = false);
    }
  }

  Future<void> _confirmAndShip(Json p) async {
    final pid = p['id'] as int;
    final title = (p['title'] as String?) ?? '';
    final summary = (p['summary'] as String?)?.trim() ?? '';
    final base = (p['base'] as String?) ?? '';
    final prod = (meta['prod_tag'] as String?) ?? '';
    final rebaseNote =
        base.isNotEmpty && prod.isNotEmpty && base != prod
            ? uiText("Патч собран от {0}, в prod сейчас {1} — перед выкаткой выполнится перенос и прогон тестов.", [base, prod])
            : null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text(uiText("Выкатить №{0} в prod?", [pid])),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
                if (summary.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(summary),
                ],
                if (rebaseNote != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    rebaseNote,
                    style: TextStyle(
                      color: Theme.of(c).colorScheme.primary,
                      fontSize: 13,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                 Text(
                  uiText("Будет создан новый релизный тег, запущены тесты и перезапущен prod-инстанс."),
                  style: const TextStyle(fontSize: 13),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(uiText("Отмена")),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(c, true),
            icon: const Icon(Icons.rocket_launch_outlined, size: 18),
            label: Text(uiText("Выкатить в prod")),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _runAction(pid, 'ship', extra: {
        if (p['build'] is String) 'build': p['build'],
      });
    }
  }

  Future<void> _runAction(int pid, String action, {Json? extra}) async {
    setState(() {
      busyAction = true;
      error = null;
      bannerMessage = null;
    });
    try {
      final res = await api.write('proposals/$pid/action', {
        'action': action,
        ...?extra,
      });
      if (mounted) {
        setState(() {
          _applyPayload(res);
          diffCache.remove(pid);
          final msg = (res['message'] as String?)?.trim();
          if (msg != null && msg.isNotEmpty) bannerMessage = msg;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = uiText("Ошибка действия ({0}): {1}", [action, e]));
    } finally {
      if (mounted) setState(() => busyAction = false);
    }
  }

  List<Json> _filtered() {
    final q = search.text.trim().toLowerCase();
    return proposals.where((p) {
      final st = (p['status'] as String?) ?? 'new';
      final matchesFilter = switch (filter) {
        _ProposalFilter.open => _openStatuses.contains(st),
        _ProposalFilter.ready => st == 'ready',
        _ProposalFilter.fresh => st == 'new',
        _ProposalFilter.failed => st == 'failed',
        _ProposalFilter.deployed => st == 'deployed',
        _ProposalFilter.rejected => st == 'rejected',
        _ProposalFilter.all => true,
      };
      if (!matchesFilter) return false;
      if (q.isEmpty) return true;
      final hay = [
        '${p['id']}',
        '№${p['id']}',
        (p['title'] as String?) ?? '',
        (p['text'] as String?) ?? '',
        (p['summary'] as String?) ?? '',
        (p['tag'] as String?) ?? '',
        (p['source'] as String?) ?? '',
      ].join(' ').toLowerCase();
      return hay.contains(q);
    }).toList();
  }

  int _countFor(_ProposalFilter f) {
    return proposals.where((p) {
      final st = (p['status'] as String?) ?? 'new';
      return switch (f) {
        _ProposalFilter.open => _openStatuses.contains(st),
        _ProposalFilter.ready => st == 'ready',
        _ProposalFilter.fresh => st == 'new',
        _ProposalFilter.failed => st == 'failed',
        _ProposalFilter.deployed => st == 'deployed',
        _ProposalFilter.rejected => st == 'rejected',
        _ProposalFilter.all => true,
      };
    }).length;
  }

  ({String label, Color bg, Color fg}) _statusBadge(
      BuildContext context, Json p) {
    final cs = Theme.of(context).colorScheme;
    final st = (p['status'] as String?) ?? 'new';
    final queued = p['queued'] != null;
    final shipQueued = p['ship_queued'] != null;
    final success = StatusTone.success.colors(Theme.of(context).brightness);
    if (st == 'ready' && shipQueued) {
      return (
        label: uiText("В очереди на выкатку"),
        bg: cs.tertiaryContainer,
        fg: cs.onTertiaryContainer,
      );
    }
    if ((st == 'new' || st == 'failed') && queued) {
      return (
        label: uiText("В очереди"),
        bg: cs.secondaryContainer,
        fg: cs.onSecondaryContainer,
      );
    }
    return switch (st) {
      'ready' => (
          label: uiText("Готово"),
          bg: success.bg,
          fg: success.fg,
        ),
      'building' => (
          label: uiText("В разработке"),
          bg: cs.primaryContainer,
          fg: cs.onPrimaryContainer,
        ),
      'shipping' => (
          label: uiText("Выкатывается"),
          bg: cs.tertiaryContainer,
          fg: cs.onTertiaryContainer,
        ),
      'deployed' => (
          label: uiText("Выкачено"),
          bg: success.bg,
          fg: success.fg,
        ),
      'failed' => (
          label: uiText("Не вышло"),
          bg: cs.errorContainer,
          fg: cs.onErrorContainer,
        ),
      'rejected' => (
          label: uiText("Отклонено"),
          bg: cs.surfaceContainerHighest,
          fg: cs.onSurfaceVariant,
        ),
      _ => (
          label: uiText("Новое"),
          bg: cs.secondaryContainer,
          fg: cs.onSecondaryContainer,
        ),
    };
  }

  String _sourceLabel(String? src) => switch (src) {
        'owner' => uiText("Ты"),
        'assistant' => uiText("Ассистент"),
        'external' => uiText("Внешний патч"),
        null || '' => uiText("Неизвестно"),
        _ => uiText("Модуль: {0}", [src]),
      };

  String _formatTs(dynamic ts) {
    if (ts is! num || ts <= 0) return '';
    final dt =
        DateTime.fromMillisecondsSinceEpoch((ts * 1000).round(), isUtc: true)
            .toLocal();
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$d.$m.${dt.year} $hh:$mm';
  }

  Widget _pill(String text, Color bg, Color fg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: fg,
          ),
        ),
      );

  Widget _buildHeader(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final busyId = meta['busy_id'];
    final deployInProgress = meta['deploy_in_progress'] == true;
    final devProblem = meta['dev_problem'] as String?;
    final prodTag = meta['prod_tag'] as String?;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 520;
              return Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: narrow ? constraints.maxWidth : 260,
                    child: TextField(
                      controller: search,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        isDense: true,
                        prefixIcon: const Icon(Icons.search, size: 18),
                        hintText: uiText("Поиск по №, названию, тегу…"),
                        border: const OutlineInputBorder(),
                        suffixIcon: search.text.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.clear, size: 16),
                                onPressed: () {
                                  search.clear();
                                  setState(() {});
                                },
                              ),
                      ),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: busyAction ? null : _createProposal,
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(uiText("Новая идея")),
                  ),
                  IconButton(
                    onPressed: loading ? null : () => load(),
                    icon: const Icon(Icons.refresh),
                    tooltip: uiText("Обновить список"),
                  ),
                  if (prodTag != null && prodTag.isNotEmpty)
                    _pill(
                      'prod: $prodTag',
                      cs.surfaceContainerHighest,
                      cs.onSurfaceVariant,
                    ),
                  if (busyId != null)
                    _pill(
                      uiText("В работе №{0}", [busyId]),
                      cs.primaryContainer,
                      cs.onPrimaryContainer,
                    ),
                  if (deployInProgress)
                    _pill(
                      uiText("Идёт выкатка…"),
                      cs.tertiaryContainer,
                      cs.onTertiaryContainer,
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final f in _ProposalFilter.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text('${f.label} (${_countFor(f)})'),
                      selected: filter == f,
                      onSelected: (_) => setState(() => filter = f),
                    ),
                  ),
              ],
            ),
          ),
          if (devProblem != null && devProblem.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: cs.errorContainer.withOpacity(0.55),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                uiText("Разработка недоступна: {0}", [devProblem]),
                style: TextStyle(fontSize: 13, color: cs.onErrorContainer),
              ),
            ),
          ],
          if (error != null) ...[
            const SizedBox(height: 8),
            Text(error!, style: TextStyle(color: cs.error)),
          ],
          if (bannerMessage != null) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withOpacity(0.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      bannerMessage!,
                      style: TextStyle(
                        fontSize: 13,
                        color: cs.onPrimaryContainer,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 16),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() => bannerMessage = null),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildList(BuildContext context, List<Json> items) {
    final cs = Theme.of(context).colorScheme;
    if (loading && proposals.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            proposals.isEmpty
                ? uiText("Бэклог пуст. Нажмите «Новая идея», чтобы добавить доработку.")
                : uiText("Ничего не найдено по текущему фильтру."),
            style: TextStyle(color: cs.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        final p = items[index];
        final pid = p['id'] as int;
        final isSelected = pid == selectedId;
        final badge = _statusBadge(context, p);
        final tag = (p['tag'] as String?) ?? '';
        final cost = p['cost_usd'];
        final minutes = p['minutes'];
        final isExternal = p['external'] != null;

        return Material(
          color: isSelected
              ? cs.secondaryContainer.withOpacity(0.55)
              : cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() {
              selectedId = pid;
              detail = true;
            }),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '№$pid',
                        style: TextStyle(
                          fontFamily: plexMono,
                          fontWeight: FontWeight.w600,
                          color: cs.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _pill(badge.label, badge.bg, badge.fg),
                      if (isExternal) ...[
                        const SizedBox(width: 6),
                        _pill(
                          uiText("Внешний"),
                          cs.surfaceContainerHighest,
                          cs.onSurfaceVariant,
                        ),
                      ],
                      const SizedBox(width: 8),
                      if (tag.isNotEmpty)
                        Expanded(
                          child: Text(
                            tag,
                            textAlign: TextAlign.end,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontFamily: plexMono,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    (p['title'] as String?) ?? '',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 10,
                    runSpacing: 2,
                    children: [
                      Text(
                        _sourceLabel(p['source'] as String?),
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      if (p['ts'] != null)
                        Text(
                          _formatTs(p['ts']),
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      if (cost is num && cost > 0)
                        Text(
                          '\$${cost.toStringAsFixed(2)}',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      if (minutes is num && minutes > 0)
                        Text(
                          uiText("{0} мин", [minutes.toStringAsFixed(1)]),
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDiffViewer(BuildContext context, int pid, String diffText) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final lines = diffText.split('\n');
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 420),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withOpacity(0.5),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              children: [
                Text(
                  uiText("Diff ({0} строк)", [lines.length]),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: diffText));
                    setState(() => bannerMessage = uiText("Diff №{0} скопирован", [pid]));
                  },
                  icon: const Icon(Icons.copy, size: 15),
                  label: Text(uiText("Копировать")),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(8),
              child: SelectableText.rich(
                TextSpan(
                  style: const TextStyle(
                    fontFamily: plexMono,
                    fontSize: 12,
                    height: 1.35,
                  ),
                  children: [
                    for (final line in lines)
                      TextSpan(
                        text: '$line\n',
                        style: _diffLineStyle(line, cs, dark),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  TextStyle _diffLineStyle(String line, ColorScheme cs, bool dark) {
    if (line.startsWith('diff --git') ||
        line.startsWith('+++') ||
        line.startsWith('---')) {
      return TextStyle(fontWeight: FontWeight.w700, color: cs.onSurface);
    }
    if (line.startsWith('@@')) {
      return TextStyle(
        color: cs.primary,
        backgroundColor: cs.primaryContainer.withOpacity(0.35),
      );
    }
    if (line.startsWith('+')) {
      return TextStyle(
        color: dark ? Colors.green.shade300 : Colors.green.shade900,
        backgroundColor: Colors.green.withOpacity(dark ? 0.14 : 0.12),
      );
    }
    if (line.startsWith('-')) {
      return TextStyle(
        color: dark ? Colors.red.shade300 : Colors.red.shade900,
        backgroundColor: Colors.red.withOpacity(dark ? 0.14 : 0.12),
      );
    }
    return TextStyle(color: cs.onSurfaceVariant);
  }

  Widget _sectionBox(BuildContext context, String title, Widget child) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );
  }

  Widget _buildDetail(BuildContext context, Json p, {required bool narrow}) {
    final cs = Theme.of(context).colorScheme;
    final pid = p['id'] as int;
    final status = (p['status'] as String?) ?? 'new';
    final badge = _statusBadge(context, p);
    final isExternal = p['external'] != null;
    final externalPhase = p['external_phase'] as String?;
    final hasDiff = p['has_diff'] == true;
    final runners = ((meta['runners'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Json.from(e))
        .toList();
    final canImprove = !isExternal && (status == 'new' || status == 'failed');
    final canVerify = isExternal && externalPhase == 'awaiting_tests';
    final canShip = status == 'ready';
    final canEdit = status == 'new' || status == 'failed' || status == 'rejected';
    final canDrop = status != 'building' &&
        status != 'shipping' &&
        status != 'deployed' &&
        status != 'rejected';
    final canReopen = status == 'rejected';

    final check = p['check'] is Map ? Json.from(p['check'] as Map) : null;
    final diffText = diffCache[pid];

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (narrow)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextButton.icon(
                onPressed: () => setState(() => detail = false),
                icon: const Icon(Icons.arrow_back, size: 18),
                label: Text(uiText("К списку")),
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                uiText("Запись №{0}", [pid]),
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: cs.primary, fontFamily: plexMono),
              ),
              _pill(badge.label, badge.bg, badge.fg),
              if (p['tag'] is String && (p['tag'] as String).isNotEmpty)
                _pill(p['tag'] as String, cs.surfaceContainerHighest,
                    cs.onSurface),
              if (p['base'] is String && (p['base'] as String).isNotEmpty)
                _pill(uiText("база: {0}", [p['base']]), cs.surfaceContainerHighest,
                    cs.onSurfaceVariant),
            ],
          ),
          const SizedBox(height: 8),
          SelectableText(
            (p['title'] as String?) ?? '',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            uiText("Источник: {0}{1}", [_sourceLabel(p['source'] as String?), p['ts'] != null ? '  ·  ${_formatTs(p['ts'])}' : '']),
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (canImprove) ...[
                FilledButton.icon(
                  onPressed: busyAction
                      ? null
                      : () => _runAction(pid, 'improve', extra: {
                            if (selectedRunner != null) 'via': selectedRunner,
                          }),
                  icon: Icon(
                    status == 'failed'
                        ? Icons.replay
                        : Icons.play_arrow_outlined,
                    size: 18,
                  ),
                  label: Text(status == 'failed'
                      ? uiText("Повторить разработку")
                      : uiText("Запустить разработку")),
                ),
                if (runners.length > 1)
                  DropdownButton<String?>(
                    value: runners.any((r) => r['id'] == selectedRunner)
                        ? selectedRunner
                        : null,
                    hint: Text(uiText("Раннер: авто")),
                    items: [
                       DropdownMenuItem<String?>(
                        value: null,
                        child: Text(uiText("Раннер: авто")),
                      ),
                      for (final r in runners)
                        DropdownMenuItem<String?>(
                          value: r['id'] as String?,
                          child: Text(
                            '${r['id']}${r['model'] != null && (r['model'] as String).isNotEmpty ? ' (${r['model']})' : ''}',
                          ),
                        ),
                    ],
                    onChanged: busyAction
                        ? null
                        : (v) => setState(() => selectedRunner = v),
                  ),
              ],
              if (canVerify)
                FilledButton.icon(
                  onPressed:
                      busyAction ? null : () => _runAction(pid, 'verify'),
                  icon: const Icon(Icons.verified_outlined, size: 18),
                  label: Text(uiText("Проверить тесты")),
                ),
              if (canShip)
                FilledButton.icon(
                  onPressed: busyAction ? null : () => _confirmAndShip(p),
                  icon: const Icon(Icons.rocket_launch_outlined, size: 18),
                  label: Text(uiText("Выкатить в prod")),
                ),
              if (hasDiff)
                OutlinedButton.icon(
                  onPressed: diffLoading.contains(pid)
                      ? null
                      : () => _loadDiff(pid, force: diffText != null),
                  icon: diffLoading.contains(pid)
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.difference_outlined, size: 18),
                  label: Text(diffText == null ? uiText("Показать Diff") : uiText("Обновить Diff")),
                ),
              if (canEdit)
                OutlinedButton.icon(
                  onPressed: busyAction ? null : () => _editProposal(p),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: Text(uiText("Редактировать")),
                ),
              if (canReopen)
                OutlinedButton.icon(
                  onPressed:
                      busyAction ? null : () => _runAction(pid, 'reopen'),
                  icon: const Icon(Icons.restore, size: 18),
                  label: Text(uiText("Вернуть в бэклог")),
                ),
              if (canDrop)
                TextButton.icon(
                  onPressed: busyAction ? null : () => _runAction(pid, 'drop'),
                  icon: Icon(Icons.close, size: 18, color: cs.error),
                  label: Text(uiText("Отклонить"), style: TextStyle(color: cs.error)),
                ),
            ],
          ),
          if (status == 'building' || status == 'shipping') ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(),
          ],
          _sectionBox(
            context,
            uiText("Описание"),
            SelectableText((p['text'] as String?) ?? ''),
          ),
          if (p['summary'] is String && (p['summary'] as String).trim().isNotEmpty)
            _sectionBox(
              context,
              uiText("Итог агента"),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SelectableText((p['summary'] as String).trim()),
              ),
            ),
          if (p['error'] is String && (p['error'] as String).trim().isNotEmpty)
            _sectionBox(
              context,
              uiText("Ошибка"),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.errorContainer.withOpacity(0.55),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SelectableText(
                  (p['error'] as String).trim(),
                  style: TextStyle(color: cs.onErrorContainer),
                ),
              ),
            ),
          if (p['tests'] != null ||
              p['runner'] != null ||
              p['cost_usd'] != null ||
              p['minutes'] != null ||
              p['build'] != null)
            _sectionBox(
              context,
              uiText("Сборка и метрики"),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (p['tests'] is String)
                    _pill(
                      uiText("Тесты: {0}", [p['tests']]),
                      p['tests'] == 'OK'
                          ? StatusTone.success.colors(Theme.of(context).brightness).bg
                          : cs.errorContainer,
                      p['tests'] == 'OK'
                          ? StatusTone.success.colors(Theme.of(context).brightness).fg
                          : cs.onErrorContainer,
                    ),
                  if (p['runner'] is String &&
                      (p['runner'] as String).isNotEmpty)
                    _pill(uiText("Раннер: {0}", [p['runner']]),
                        cs.surfaceContainerHighest, cs.onSurfaceVariant),
                  if (p['minutes'] is num)
                    _pill(
                        uiText("Время: {0} мин", [(p['minutes'] as num).toStringAsFixed(1)]),
                        cs.surfaceContainerHighest,
                        cs.onSurfaceVariant),
                  if (p['cost_usd'] is num)
                    _pill(
                      uiText("Расход: \${0}{1}", [(p['cost_usd'] as num).toStringAsFixed(3), p['at_limit'] == true ? ' (${uiText('лимит!')})' : '']),
                      p['at_limit'] == true
                          ? cs.errorContainer
                          : cs.surfaceContainerHighest,
                      p['at_limit'] == true
                          ? cs.onErrorContainer
                          : cs.onSurfaceVariant,
                    ),
                  if (p['build'] is String)
                    _pill(uiText("Сборка: {0}", [p['build']]), cs.surfaceContainerHighest,
                        cs.onSurfaceVariant),
                ],
              ),
            ),
          if (check != null)
            _sectionBox(
              context,
              uiText("Проверка после выкатки"),
              Text(
                '${check['file']}: «${check['pattern']}» — '
                '${check['result'] == 'seen' ? uiText('сработало') : check['result'] == 'missing' ? uiText('эффекта не видно') : uiText('ожидание')}',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          if (p['commits'] is String && (p['commits'] as String).trim().isNotEmpty)
            _sectionBox(
              context,
              uiText("Коммиты"),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withOpacity(0.45),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SelectableText(
                  (p['commits'] as String).trim(),
                  style: const TextStyle(fontFamily: plexMono, fontSize: 12),
                ),
              ),
            ),
          if (p['diffstat'] is String &&
              (p['diffstat'] as String).trim().isNotEmpty)
            _sectionBox(
              context,
              uiText("Изменения (diffstat)"),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withOpacity(0.45),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SelectableText(
                  (p['diffstat'] as String).trim(),
                  style: const TextStyle(fontFamily: plexMono, fontSize: 12),
                ),
              ),
            ),
          if (diffError[pid] != null)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(diffError[pid]!, style: TextStyle(color: cs.error)),
            ),
          if (diffText != null)
            _sectionBox(
              context,
              uiText("Полный Diff"),
              _buildDiffViewer(context, pid, diffText),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final recordSurface = Theme.of(context).colorScheme.surfaceContainerLow;
    final items = _filtered();
    final selected = selectedId == null
        ? null
        : proposals.cast<Json?>().firstWhere(
              (p) => p?['id'] == selectedId,
              orElse: () => null,
            );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 820;
        if (!wide && detail && selected != null) {
          return ColoredBox(
            color: recordSurface,
            child: _buildDetail(context, selected, narrow: true),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context),
            const Divider(height: 1),
            Expanded(
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: 304,
                          child: _buildList(context, items),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(
                          child: selected == null
                              ? Center(
                                  child: Text(
                                    uiText("Выберите доработку слева"),
                                    style: TextStyle(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                                  ),
                                )
                              : ColoredBox(
                                  color: recordSurface,
                                  child: _buildDetail(context, selected,
                                      narrow: false),
                                ),
                        ),
                      ],
                    )
                  : _buildList(context, items),
            ),
          ],
        );
      },
    );
  }
}

class _ProposalEditorDialog extends StatefulWidget {
  const _ProposalEditorDialog({
    required this.heading,
    required this.submitLabel,
    this.initialTitle = '',
    this.initialText = '',
  });
  final String heading;
  final String submitLabel;
  final String initialTitle;
  final String initialText;

  @override
  State<_ProposalEditorDialog> createState() => _ProposalEditorDialogState();
}

class _ProposalEditorDialogState extends State<_ProposalEditorDialog> {
  late final titleCtrl = TextEditingController(text: widget.initialTitle);
  late final textCtrl = TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    titleCtrl.dispose();
    textCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text(widget.heading),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: uiText("Название"),
                    hintText: uiText("Короткий заголовок идеи"),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: textCtrl,
                  minLines: 4,
                  maxLines: 10,
                  decoration: InputDecoration(
                    labelText: uiText("Описание"),
                    hintText: uiText("Что и зачем нужно сделать…"),
                    alignLabelWithHint: true,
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
            onPressed: () {
              final t = titleCtrl.text.trim();
              final body = textCtrl.text.trim();
              if (t.isEmpty || body.isEmpty) return;
              Navigator.pop(context, (title: t, text: body));
            },
            child: Text(widget.submitLabel),
          ),
        ],
      );
}
