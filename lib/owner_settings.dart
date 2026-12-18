import 'ui_strings.dart';
import 'permission_ui.dart';
import 'appearance.dart';
import 'dart:convert';
import 'dart:async';
import 'music_library.dart';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app_prefs.dart';
import 'chat_api.dart';
import 'first_contact_help.dart';
import 'first_contact_identity.dart';
import 'first_contact_routine.dart';
import 'models_settings.dart';
import 'module_catalog.dart';
import 'messenger_settings.dart';
import 'onboarding_personality.dart';
import 'onboarding_profile.dart';
import 'onboarding_theme.dart';
import 'updater.dart';
import 'windows_session.dart';

class OwnerSettings extends StatefulWidget {
  const OwnerSettings({super.key, required this.active, this.api, this.appearance});
  final bool active;
  final ChatApi? api;
  final Appearance? appearance;
  @override
  State<OwnerSettings> createState() => _OwnerSettingsState();
}

class _OwnerSettingsState extends State<OwnerSettings> {
  static const sections = [
    'Личность',
    'Память',
    'Модули',
    'Модели',
    'Система',
    'Устройства',
    'Приложение',
    'Мессенджеры',
    'Разрешения',
  ];
  static const sectionIcons = [
    Icons.face_outlined,
    Icons.psychology_outlined,
    Icons.extension_outlined,
    Icons.hub_outlined,
    Icons.monitor_heart_outlined,
    Icons.devices_outlined,
    Icons.tune_outlined,
    Icons.forum_outlined,
    Icons.shield_outlined,
  ];
  late final api = widget.api ?? ChatApi();
  late final appearance = widget.appearance ?? Appearance.current;
  final name = TextEditingController();
  final quietHours = TextEditingController();
  final memoryFilter = TextEditingController();
  Json? settings;
  List<dynamic>? devices;
  int section = 0, generation = 0;
  String memoryLayer = 'profile';
  bool detail = false,
      loading = false,
      saving = false,
      conflict = false,
      memoryBusy = false,
      moduleBusy = false;
  String? style, error, saved, requestBody, requestKey;
  List<String>? themes;
  bool themeBusy = false;
  Timer? moduleRefresh;
  String? themeError;

  bool get dirty =>
      settings != null &&
      (name.text != settings!['assistant_name'] ||
          style != settings!['style'] ||
          (settings!.containsKey('quiet_hours') &&
              quietHours.text.trim() != (settings!['quiet_hours'] ?? '')));
  @override
  void initState() {
    super.initState();
    AppPrefs.current.load();
    AppPrefs.current.addListener(_onPrefs);
    AppUpdater.current.addListener(_onPrefs);
    if (widget.active) load();
  }

  void _onPrefs() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(OwnerSettings old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) {
      if (section == 6) {
        loadThemes();
      } else if (!saving && !dirty) {
        load();
      }
    }
  }

  @override
  void dispose() {
    moduleRefresh?.cancel();
    AppPrefs.current.removeListener(_onPrefs);
    AppUpdater.current.removeListener(_onPrefs);
    name.dispose();
    quietHours.dispose();
    memoryFilter.dispose();
    if (widget.api == null) api.client.close();
    super.dispose();
  }

  void apply(Json data) {
    settings = data;
    _refreshStoppingModules((data['modules'] as List?) ?? const []);
    name.text = data['assistant_name'];
    style = data['style'];
    if (data['quiet_hours'] is String) {
      quietHours.text = data['quiet_hours'] as String;
    }
    conflict = false;
    requestBody = null;
    requestKey = null;
  }

  Future<void> load() async {
    final id = ++generation;
    if (!kDebugMode && !WindowsSession.current.ready) {
      setState(() => error = uiText("Нет подключения"));
      return;
    }
    setState(() {
      loading = true;
      error = null;
      saved = null;
    });
    try {
      if (section == 5) {
        final result = await api.get('devices');
        if (mounted && id == generation) {
          setState(() => devices = result['devices']);
        }
      } else {
        final result = await api.get('settings');
        if (mounted && id == generation) setState(() => apply(result));
      }
    } catch (e) {
      if (mounted && id == generation) {
        setState(() => error = uiText("Не удалось загрузить данные: {0}", [e]));
      }
    } finally {
      if (mounted && id == generation) setState(() => loading = false);
    }
  }

  Future<void> save() async {
    final data = <String, dynamic>{
      'revision': settings!['revision'],
      if (name.text != settings!['assistant_name']) 'assistant_name': name.text,
      if (style != settings!['style']) 'style': style,
      if (settings!.containsKey('quiet_hours') &&
          quietHours.text.trim() != (settings!['quiet_hours'] ?? ''))
        'quiet_hours': quietHours.text.trim(),
    };
    final body = jsonEncode(data);
    if (requestBody != body) {
      requestBody = body;
      requestKey = api.key();
    }
    setState(() {
      saving = true;
      error = null;
      saved = null;
    });
    try {
      final updated =
          await api.write('settings', data, method: 'PATCH', id: requestKey);
      if (mounted) {
        setState(() {
          apply(updated);
          saved = uiText("Сохранено");
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          conflict = e is ApiFailure && e.code == 'revision_conflict';
          error = conflict
              ? uiText("Настройки изменились на другом устройстве. Загрузите текущую версию.")
              : uiText("Не удалось сохранить: {0}", [e]);
        });
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void select(int i) {
    setState(() {
      section = i;
      detail = true;
      error = null;
      saved = null;
    });
    // Keep an edited personality form when browsing independent sections.
    if (i == 3 || i == 6 || i == 7 || i == 8) {
      generation++;
      loading = false;
      if (i == 6) loadThemes();
      return;
    }
    if (i == 5 || !dirty) {
      load();
    } else {
      generation++;
      loading = false;
    }
  }

  Future<void> loadThemes([String? selected]) async {
    if (themeBusy) return;
    setState(() {
      themeBusy = true;
      themeError = null;
    });
    try {
      final result = selected == null
          ? await appearance.themes(api)
          : await appearance.select(api, selected);
      if (mounted) setState(() => themes = result);
    } catch (e) {
      if (mounted) {
        setState(() => themeError = selected == null
            ? uiText("Не удалось загрузить список тем.")
            : uiText("Не удалось применить тему."));
        if (selected != null) appearance.sync(api);
      }
    } finally {
      if (mounted) setState(() => themeBusy = false);
    }
  }

  Future<void> _openEditor(String title, Widget Function(VoidCallback) editor) async {
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: editor(() => Navigator.pop(dialog)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: Text(uiText("Закрыть"))),
        ],
      ),
    );
  }

  Future<void> _openThemeStudio() async {
    await _openEditor(uiText("Оформление приложения"),
        (close) => OnboardingTheme(api: api, appearance: appearance, onSaved: close));
    if (mounted) await loadThemes();
  }

  Future<void> _shareTheme(String name) async {
    setState(() {
      themeBusy = true;
      themeError = null;
    });
    try {
      await api.write('messages', {'text': '/theme export $name'});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(uiText("Файл темы «{0}» появится в вашем чате.", [name]))),
        );
      }
    } catch (e) {
      if (mounted) setState(() => themeError = uiText("Не удалось запросить файл темы."));
    } finally {
      if (mounted) setState(() => themeBusy = false);
    }
  }

  Widget _preferenceLink(String title, Widget Function(VoidCallback) editor) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      trailing: const Icon(Icons.chevron_right),
      enabled: !dirty && !saving && !loading,
      onTap: () async {
        await _openEditor(title, editor);
        if (mounted) await load();
      },
    );
  }

  Widget _themePicker() => ListenableBuilder(
        listenable: appearance,
        builder: (context, _) {
          final current = appearance.value['name'] as String? ?? '';
          final names = {'', ...?themes, if (current.isNotEmpty) current};
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InputDecorator(
                decoration: InputDecoration(labelText: uiText("Тема приложения")),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    key: const ValueKey('app-theme-picker'),
                    value: current,
                    isDense: true,
                    isExpanded: true,
                    onChanged: themeBusy || themes == null
                        ? null
                        : (name) {
                            if (name != null && name != current) loadThemes(name);
                          },
                    items: [
                      for (final name in names)
                        DropdownMenuItem(
                          value: name,
                          child: Text(name.isEmpty ? uiText("Стандартная") : name,
                              overflow: TextOverflow.ellipsis),
                        ),
                    ],
                  ),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(uiText("Синхронизировать тему с сервером")),
                subtitle: Text(uiText("При включении это устройство примет тему сервера.")),
                value: appearance.syncEnabled,
                onChanged: themeBusy ? null : (enabled) async {
                  await appearance.setSyncEnabled(api, enabled);
                  if (mounted) await loadThemes();
                },
              ),
              if (themeBusy) const LinearProgressIndicator(),
              if (themes?.isNotEmpty == true)
                PopupMenuButton<String>(
                  enabled: !themeBusy,
                  tooltip: uiText("Выбрать тему для отправки в свой чат"),
                  onSelected: _shareTheme,
                  itemBuilder: (_) => [
                    for (final name in themes!)
                      PopupMenuItem(value: name, child: Text(name)),
                  ],
                  child:  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.share_outlined),
                    title: Text(uiText("Поделиться темой")),
                  ),
                ),
              TextButton(
                onPressed: themeBusy ? null : _openThemeStudio,
                child: Text(uiText("Предпросмотр и создание темы с ИИ")),
              ),
              if (themeError != null) ...[
                const SizedBox(height: 8),
                Text(themeError!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),
                TextButton(
                  onPressed: () => loadThemes(),
                  child: Text(uiText("Обновить список тем")),
                ),
              ],
            ],
          );
        },
      );

  void _editMenu() {
    final prefs = AppPrefs.current;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(uiText("Пункты меню")),
        content: SizedBox(
          width: 420,
          child: ListenableBuilder(
            listenable: prefs,
            builder: (context, _) {
              final items = prefs.menuOrder;
              return SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var index = 0; index < items.length; index++)
                      Row(
                        children: [
                          Checkbox(
                            semanticLabel: items[index].label,
                            value: prefs.showsDestination(items[index]),
                            onChanged: !items[index].canHide
                                ? null
                                : (value) => prefs.setDestinationVisible(
                                    items[index], value == true),
                          ),
                          Expanded(child: Text(items[index].label)),
                          IconButton(
                            tooltip: uiText("Выше: {0}", [items[index].label]),
                            icon: const Icon(Icons.arrow_upward),
                            onPressed: index == 0
                                ? null
                                : () => prefs.moveDestination(items[index], -1),
                          ),
                          IconButton(
                            tooltip: uiText("Ниже: {0}", [items[index].label]),
                            icon: const Icon(Icons.arrow_downward),
                            onPressed: index == items.length - 1
                                ? null
                                : () => prefs.moveDestination(items[index], 1),
                          ),
                        ],
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => prefs.resetMenu(),
            child: Text(uiText("По умолчанию")),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(uiText("Готово")),
          ),
        ],
      ),
    );
  }

  String _moduleLabel(Json m) {
    final name = (m['label'] ?? m['id'] ?? uiText('Модуль')).toString();
    return m['origin'] == 'release' ? uiText(name) : name;
  }

  String _moduleTooltip(Json m) {
    final parts = <String>[];
    final desc = (m['description'] as String?)?.trim() ?? '';
    if (desc.isNotEmpty) parts.add(m['origin'] == 'release' ? uiText(desc) : desc);
    final tier = (m['tier'] as String?) ?? '';
    final origin = (m['origin'] as String?) ?? '';
    final license = (m['license'] as String?) ?? '';
    final tierRu = switch (tier) {
      'system' => uiText("Системный"),
      'custom' => uiText("Самописный"),
      'installed' => uiText("Подключаемый"),
      _ => tier,
    };
    if (tierRu.isNotEmpty) {
      final metaBits = <String>[tierRu];
      if (origin.isNotEmpty) metaBits.add(uiText("источник: {0}", [origin]));
      if (license.isNotEmpty) metaBits.add(uiText("лицензия: {0}", [license]));
      parts.add(metaBits.join(' · '));
    }
    if (m['forked_from'] is Map && (m['forked_from'] as Map).isNotEmpty) {
      final ff = m['forked_from'] as Map;
      final src = ff['id'] ?? ff['origin'] ?? '';
      if ('$src'.isNotEmpty) parts.add(uiText("Форк от: {0}", [src]));
    }
    final cmds = (m['commands'] as List?)?.cast<String>() ?? const [];
    if (cmds.isNotEmpty) {
      parts.add(uiText("Команды: {0}", [cmds.map((c) => '/$c').join(', ')]));
    }
    final dirs = (m['directives'] as List?)?.cast<String>() ?? const [];
    if (dirs.isNotEmpty) {
      parts.add(uiText("Директивы: {0}", [dirs.map((d) => '@$d').join(', ')]));
    }
    final jobs = (m['jobs'] as List?) ?? const [];
    if (jobs.isNotEmpty) {
      final jobStr = jobs.map((j) {
        final sec = j['every_s'] as int? ?? 0;
        final interval = sec >= 3600
            ? uiText("{0} ч", [(sec / 3600).toStringAsFixed(sec % 3600 == 0 ? 0 : 1)])
            : sec >= 60
                ? uiText("{0} мин", [sec ~/ 60])
                : uiText("{0} с", [sec]);
        return uiText("{0} (каждые {1})", [j['name'], interval]);
      }).join(', ');
      parts.add(uiText("Задачи: {0}", [jobStr]));
    }
    final missing = m['missing_contracts'];
    if (missing is Map && missing.isNotEmpty) {
      parts.add(uiText("Не хватает контрактов: {0}", [missing.keys.join(', ')]));
    }
    return parts.isEmpty ? (m['id'] as String? ?? uiText("Модуль")) : parts.join('\n');
  }

  String _formatEpoch(dynamic ts) {
    if (ts is! num || ts <= 0) return '—';
    final dt =
        DateTime.fromMillisecondsSinceEpoch((ts * 1000).round(), isUtc: true)
            .toLocal();
    final diff = DateTime.now().difference(dt);
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    if (diff.inSeconds.abs() < 90) {
      return uiText("{0}:{1}:{2} ({3} с назад)", [hh, mm, ss, diff.inSeconds.abs()]);
    }
    if (diff.inMinutes.abs() < 60) {
      return uiText("{0}:{1} ({2} мин назад)", [hh, mm, diff.inMinutes.abs()]);
    }
    return '${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')} $hh:$mm';
  }

  Future<void> _addMemoryEntry() async {
    final layer = memoryLayer == 'journal' ? 'world' : memoryLayer;
    final ctrl = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(layer == 'profile'
            ? uiText("Добавить в «Профиль»")
            : uiText("Добавить в «Мир»")),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 3,
          decoration: InputDecoration(hintText: uiText("Короткий факт…")),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c), child: Text(uiText("Отмена"))),
          FilledButton(
              onPressed: () => Navigator.pop(c, ctrl.text.trim()),
              child: Text(uiText("Добавить"))),
        ],
      ),
    );
    ctrl.dispose();
    if (text == null || text.isEmpty) return;
    setState(() {
      memoryBusy = true;
      error = null;
    });
    try {
      final res =
          await api.write('memory', {'layer': layer, 'text': text});
      if (mounted && settings != null && res['memory'] != null) {
        setState(() => settings!['memory'] = res['memory']);
      }
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось добавить запись: {0}", [e]));
    } finally {
      if (mounted) setState(() => memoryBusy = false);
    }
  }

  Future<void> _deleteMemoryEntry(String layer, String text) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(uiText("Удалить запись из памяти?")),
        content: Text(text),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(uiText("Отмена"))),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(uiText("Удалить"))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      memoryBusy = true;
      error = null;
    });
    try {
      final res =
          await api.write('memory/delete', {'layer': layer, 'text': text});
      if (mounted && settings != null && res['memory'] != null) {
        setState(() => settings!['memory'] = res['memory']);
      }
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось удалить запись: {0}", [e]));
    } finally {
      if (mounted) setState(() => memoryBusy = false);
    }
  }

  Widget _memorySection(Json s) {
    final mem = s['memory'];
    if (mem is! Map) {
      return Text(s['memory_summary'] ?? '');
    }
    final profile = (mem['profile'] as List?) ?? const [];
    final world = (mem['world'] as List?) ?? const [];
    final journal = (mem['journal'] as List?) ?? const [];
    final current = switch (memoryLayer) {
      'world' => world,
      'journal' => journal.reversed.toList(),
      _ => profile,
    };
    final q = memoryFilter.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? current
        : current
            .where((e) =>
                (e['text'] as String? ?? '').toLowerCase().contains(q) ||
                (e['date'] as String? ?? '').toLowerCase().contains(q))
            .toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SegmentedButton<String>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8),
          ),
          segments: [
            ButtonSegment(
                value: 'profile',
                label: Text(uiText("Профиль ({0})", [profile.length]),
                    maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis)),
            ButtonSegment(
                value: 'world',
                label: Text(uiText("Мир ({0})", [world.length]),
                    maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis)),
            ButtonSegment(
                value: 'journal',
                label: Text(uiText("Журнал ({0})", [journal.length]),
                    maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis)),
          ],
          selected: {memoryLayer},
          onSelectionChanged: (v) => setState(() => memoryLayer = v.first),
        ),
        if (memoryLayer != 'journal')
          FilledButton.tonalIcon(
            onPressed: memoryBusy ? null : _addMemoryEntry,
            icon: const Icon(Icons.add, size: 18),
            label: Text(uiText("Добавить")),
          ),
      ]),
      const SizedBox(height: 12),
      TextField(
        controller: memoryFilter,
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search),
          hintText: uiText("Поиск по записям…"),
          isDense: true,
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 8),
      if (filtered.isEmpty)
         Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(uiText("Записей нет")),
        )
      else
        for (final entry in filtered)
          Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: ListTile(
              dense: true,
              title: Text(entry['text'] as String? ?? ''),
              subtitle: (entry['date'] as String? ?? '').isNotEmpty
                  ? Text(entry['date'] as String)
                  : null,
              trailing: IconButton(
                tooltip: uiText("Удалить запись"),
                icon: const Icon(Icons.delete_outline, size: 20),
                onPressed: memoryBusy
                    ? null
                    : () => _deleteMemoryEntry(
                        memoryLayer, entry['text'] as String? ?? ''),
              ),
            ),
          ),
    ]);
  }

  void _updateModules(List rows) {
    if (!mounted || settings == null) return;
    setState(() => settings!['modules'] = rows);
    _refreshStoppingModules(rows);
  }

  void _refreshStoppingModules(List rows) {
    moduleRefresh?.cancel();
    if (rows.any((m) => m['stopping'] == true)) {
      moduleRefresh = Timer(const Duration(seconds: 1), () async {
        if (!mounted) return;
        if (moduleBusy) {
          _refreshStoppingModules(rows);
          return;
        }
        try {
          final result = await api.get('settings');
          if (mounted && !moduleBusy) _updateModules(result['modules'] as List);
        } catch (e) {
          if (mounted) setState(() => error = uiError(e));
        }
      });
    }
  }

  Future<void> _toggleModule(String id, bool enabled) async {
    setState(() {
      moduleBusy = true;
      error = null;
    });
    try {
      final res =
          await api.write('modules/$id/enabled', {'enabled': enabled});
      if (mounted && res['modules'] is List) _updateModules(res['modules'] as List);
    } catch (e) {
      if (mounted) {
        setState(() => error = uiText("Не удалось переключить модуль: {0}", [moduleCatalogError(e)]));
      }
    } finally {
      if (mounted) setState(() => moduleBusy = false);
    }
  }

  Future<void> _editModuleConfig(Json m) async {
    final id = m['id'] as String;
    final label = _moduleLabel(m);
    final original = Map<String, dynamic>.from(m['config'] as Map? ?? const {});
    final descriptions = m['config_descriptions'];
    String? description(String key) {
      final value = descriptions is Map ? descriptions[key] : null;
      if (value is! String || value.trim().isEmpty) return null;
      return m['origin'] == 'release' ? uiText(value.trim()) : value.trim();
    }

    Widget fieldTitle(String key, String help) => Row(
          children: [
            Flexible(child: Text(id == 'atmosphere' && key == 'allow_context' ? help : key)),
            Tooltip(
              message: help,
              triggerMode: TooltipTriggerMode.tap,
              child: const Padding(
                padding: EdgeInsets.all(6),
                child: Icon(Icons.info_outline, size: 18),
              ),
            ),
          ],
        );
    final controllers = <String, TextEditingController>{};
    final boolValues = <String, bool>{};
    final listKeys = <String>{};
    final jsonKeys = <String>{};
    for (final entry in original.entries) {
      final v = entry.value;
      if (v is bool) {
        boolValues[entry.key] = v;
      } else if (v is List && v.every((e) => e is String)) {
        listKeys.add(entry.key);
        controllers[entry.key] = TextEditingController(text: v.join('\n'));
      } else if (v is Map || v is List) {
        jsonKeys.add(entry.key);
        controllers[entry.key] =
            TextEditingController(text: const JsonEncoder.withIndent('  ').convert(v));
      } else {
        controllers[entry.key] = TextEditingController(text: '${v ?? ''}');
      }
    }
    String? dialogError;
    final updated = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setDlg) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text(uiText("Настройки: {0}", [label])),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (id == 'cinema' && m['tmdb_key_configured'] is bool)
                  _CinemaKeyField(
                    api: api,
                    configured: m['tmdb_key_configured'] as bool,
                    onSaved: () {
                      if (!mounted) return;
                      setState(() {
                        for (final row in settings?['modules'] ?? const []) {
                          if (row['id'] == 'cinema') row['tmdb_key_configured'] = true;
                        }
                      });
                    },
                  ),
                if (id == 'music')
                  ValueListenableBuilder<MusicLibrary?>(
                    valueListenable: MusicLibrary.attached,
                    builder: (_, library, __) => OutlinedButton.icon(
                      icon: const Icon(Icons.folder_open),
                      label: Text(uiText("Папки этого устройства")),
                      onPressed: library == null ? null : () => library.settings(c),
                    ),
                  ),
                for (final entry in original.entries)
                  if (boolValues.containsKey(entry.key))
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: description(entry.key) == null
                          ? Text(entry.key)
                          : fieldTitle(entry.key, description(entry.key)!),
                      value: boolValues[entry.key]!,
                      onChanged: (v) => setDlg(() => boolValues[entry.key] = v),
                    )
                  else ...[
                    if (description(entry.key) case final help?)
                      fieldTitle(entry.key, help),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextField(
                        controller: controllers[entry.key],
                        maxLines: listKeys.contains(entry.key) ||
                                jsonKeys.contains(entry.key)
                            ? 4
                            : 1,
                        decoration: InputDecoration(
                          labelText: description(entry.key) == null ? entry.key : null,
                          helperText: listKeys.contains(entry.key)
                              ? uiText("По одному значению на строку")
                              : jsonKeys.contains(entry.key)
                                  ? 'JSON'
                                  : null,
                        ),
                      ),
                    ),
                  ],
                if (dialogError != null)
                  Text(dialogError!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c),
                child: Text(original.isEmpty ? uiText("Закрыть") : uiText("Отмена"))),
            if (original.isNotEmpty) FilledButton(
              onPressed: () {
                try {
                  final next = <String, dynamic>{};
                  for (final entry in original.entries) {
                    final k = entry.key;
                    final orig = entry.value;
                    if (boolValues.containsKey(k)) {
                      next[k] = boolValues[k];
                    } else if (listKeys.contains(k)) {
                      next[k] = controllers[k]!
                          .text
                          .split('\n')
                          .map((s) => s.trim())
                          .where((s) => s.isNotEmpty)
                          .toList();
                    } else if (jsonKeys.contains(k)) {
                      next[k] = jsonDecode(controllers[k]!.text);
                    } else if (orig is int) {
                      next[k] = int.parse(controllers[k]!.text.trim());
                    } else if (orig is double) {
                      next[k] = double.parse(controllers[k]!.text.trim());
                    } else {
                      next[k] = controllers[k]!.text.trim();
                    }
                  }
                  Navigator.pop(c, next);
                } catch (e) {
                  setDlg(() => dialogError = uiText("Неверный формат значения: {0}", [e]));
                }
              },
              child: Text(uiText("Сохранить")),
            ),
          ],
        ),
      ),
    );
    for (final ctrl in controllers.values) {
      ctrl.dispose();
    }
    if (updated == null) return;
    setState(() {
      moduleBusy = true;
      error = null;
    });
    try {
      final res = await api.write('modules/$id/config', {'config': updated});
      if (mounted && settings != null && res['modules'] != null) {
        setState(() {
          settings!['modules'] = res['modules'];
          saved = uiText("Настройки модуля «{0}» сохранены", [label]);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = uiText("Не удалось сохранить настройки модуля: {0}", [e]));
      }
    } finally {
      if (mounted) setState(() => moduleBusy = false);
    }
  }

  Future<void> _forkModule(Json m) async {
    final id = m['id'] as String? ?? '';
    final label = _moduleLabel(m);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(uiText("Сделать «{0}» самописным?", [label])),
        content: Text(
          uiText("Модуль будет скопирован в папку самописных модулей инстанса. Ассистент сможет дорабатывать его напрямую, но автоматические обновления этого модуля из релизов Apogeus отключатся. Потребуется перезапуск."),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(uiText("Отмена")),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(uiText("Форкнуть")),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      moduleBusy = true;
      error = null;
      saved = null;
    });
    try {
      final res = await api.write('modules/$id/fork', {});
      if (mounted && settings != null && res['modules'] != null) {
        setState(() {
          settings!['modules'] = res['modules'];
          saved =
              uiText("Модуль «{0}» переведён в самописные (применится после перезапуска)", [label]);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = uiText("Не удалось форкнуть модуль: {0}", [e]));
      }
    } finally {
      if (mounted) setState(() => moduleBusy = false);
    }
  }

  void _showModuleInfo(Json m) {
    final label = _moduleLabel(m);
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text(label),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(child: Text(_moduleTooltip(m))),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(c),
            child: Text(uiText("Понятно")),
          ),
        ],
      ),
    );
  }

  Widget _moduleCard(Json m, ColorScheme scheme) {
    final id = m['id'] as String? ?? '';
    final status = m['status'] as String?;
    final enabled = m['live_switch'] == true ? m['loaded'] == true : m['enabled'] == true;
    final pendingRestart = m['pending_restart'] == true;
    final forkable = m['forkable'] == true;
    final missing = m['missing_contracts'];
    final hasMissing = missing is Map && missing.isNotEmpty;
    final statusLabel = switch (status) {
      'active' => enabled ? uiText("Активен") : uiText("Отключён"),
      'experimental' => enabled ? uiText("Эксперимент") : uiText("Отключён"),
      'deprecated' => uiText("Устарел"),
      _ => enabled ? uiText("Включён") : uiText("Выключен"),
    };
    final subParts = <String>[m["stopping"] == true ? uiText("Останавливается") : statusLabel];
    if (pendingRestart) subParts.add(uiText("применится после перезапуска"));
    if (hasMissing) subParts.add(uiText("не хватает контрактов"));
    final cfg = m['config'];
    final hasDedicatedSettings = id == 'music' || (id == 'cinema' && m['tmdb_key_configured'] is bool);
    final hasConfig = hasDedicatedSettings || (cfg is Map && cfg.isNotEmpty);
    final configure = OutlinedButton.icon(
      onPressed: moduleBusy ? null : () => _editModuleConfig(m),
      icon: const Icon(Icons.tune, size: 16),
      label: Text(uiText("Настроить")),
    );
    final titleRow = Row(children: [
      Flexible(
        child: Text(
          _moduleLabel(m),
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
      ),
      const SizedBox(width: 4),
      IconButton(
        tooltip: _moduleTooltip(m),
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
        padding: EdgeInsets.zero,
        icon: Icon(Icons.info_outline, size: 18, color: scheme.onSurfaceVariant),
        onPressed: () => _showModuleInfo(m),
      ),
      if (hasMissing) ...[
        const SizedBox(width: 2),
        Tooltip(
          message: uiText("Не хватает контрактов: {0}", [missing.keys.join(', ')]),
          child: Icon(Icons.warning_amber_rounded,
              size: 18, color: scheme.error),
        ),
      ],
    ]);
    final toggle = status != 'deprecated' && m['can_disable'] != false
        ? Switch(
            value: enabled,
            onChanged: moduleBusy || m["stopping"] == true ? null : (v) => _toggleModule(id, v),
          )
        : null;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 460;
            final hasSecondary = forkable || hasConfig;
            if (!compact) {
              return Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        titleRow,
                        Text(
                          subParts.join(' · '),
                          style: TextStyle(
                              fontSize: 13, color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  if (forkable)
                    IconButton(
                      tooltip: uiText("Перевести в самописные (форк)"),
                      icon: const Icon(Icons.call_split, size: 20),
                      onPressed: moduleBusy ? null : () => _forkModule(m),
                    ),
                  if (hasDedicatedSettings) configure
                  else if (hasConfig) IconButton(
                      tooltip: uiText("Настроить модуль"),
                      icon: const Icon(Icons.tune, size: 20),
                      onPressed: moduleBusy ? null : () => _editModuleConfig(m),
                    ),
                  if (toggle != null) toggle,
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          titleRow,
                          Text(
                            subParts.join(' · '),
                            style: TextStyle(
                                fontSize: 13, color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    if (toggle != null) toggle,
                  ],
                ),
                if (hasSecondary) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (hasConfig) configure,
                      if (forkable)
                        TextButton.icon(
                          onPressed: moduleBusy ? null : () => _forkModule(m),
                          icon: const Icon(Icons.call_split, size: 16),
                          label: Text(uiText("Форкнуть")),
                        ),
                    ],
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _modulesSection(Json s) {
    final mods = ((s['modules'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Json.from(e))
        .toList();
    if (mods.isEmpty && s["module_catalog"] != true) return Text(uiText("Модулей нет"));
    final scheme = Theme.of(context).colorScheme;
    final hasTiers = mods.any((m) => m['tier'] is String);
    final groups = hasTiers
        ? <({String title, String hint, List<Json> items})>[
            (
              title: uiText("Системные"),
              hint: uiText("Встроенные модули ядра"),
              items: mods.where((m) => m['tier'] == 'system').toList(),
            ),
            (
              title: uiText("Подключаемые"),
              hint: uiText("Готовые модули из релизов и плагинов"),
              items: mods
                  .where((m) => m['tier'] != 'system' && m['tier'] != 'custom')
                  .toList(),
            ),
            (
              title: uiText("Самописные"),
              hint: uiText("Созданы или форкнуты локально — ассистент может их менять"),
              items: mods.where((m) => m['tier'] == 'custom').toList(),
            ),
          ]
        : <({String title, String hint, List<Json> items})>[
            (title: '', hint: '', items: mods),
          ];

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 8),
      if (saved != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(saved!, style: TextStyle(color: scheme.primary)),
        ),
      if (s['module_catalog'] == true)
        OutlinedButton.icon(
          icon: const Icon(Icons.extension_outlined),
          label: Text(uiText('Каталог модулей')),
          onPressed: moduleBusy ? null : () => showDialog<void>(
            context: context,
            builder: (_) => ModuleCatalog(api: api, installed: mods, onInstalled: (rows) {
              if (mounted && settings != null) setState(() => settings!['modules'] = rows);
            }),
          ),
        ),
      for (final g in groups)
        if (g.items.isNotEmpty) ...[
          if (g.title.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              '${g.title} (${g.items.length})',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
            if (g.hint.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                g.hint,
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 6),
          ],
          for (final m in g.items) _moduleCard(m, scheme),
        ],
    ]);
  }

  Widget _systemSection(Json s) {
    final sys = s['system'];
    if (sys is! Map) {
      return ListTile(
          title: Text(uiText("Состояние системы")),
          subtitle: Text(s['system_status'] == 'online'
              ? uiText("В сети")
              : '${s['system_status']}'));
    }
    final modErrors = (sys['module_errors'] as List?) ?? const [];
    final recentErrors = (sys['recent_errors'] as List?) ?? const [];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 8),
      Card(
        child: Column(children: [
          ListTile(
            leading: Icon(
              sys['status'] == 'online'
                  ? Icons.check_circle_outline
                  : Icons.warning_amber_outlined,
            ),
            title: Text(uiText("Состояние ядра")),
            subtitle: Text(
              '${sys['status'] == 'online' ? uiText('В сети') : sys['status']}'
              '${sys['version'] != null ? ' · v${sys['version']}' : ''}'
              '${sys['release'] != null ? ' (${sys['release']})' : ''}',
            ),
            trailing: sys['pid'] != null ? Text('PID ${sys['pid']}') : null,
          ),
          ListTile(
            leading: const Icon(Icons.favorite_outline),
            title: Text(uiText("Последний тик (heartbeat)")),
            subtitle: Text(_formatEpoch(sys['loop_ts'])),
          ),
          ListTile(
            leading: const Icon(Icons.memory_outlined),
            title: Text(uiText("Провайдер модели")),
            subtitle: Text(
              '${sys['provider'] ?? '—'}'
              '${sys['provider_ready'] == true ? ' · ${uiText('готов')}' : ''}',
            ),
          ),
          ListTile(
            leading: const Icon(Icons.send_outlined),
            title: Text(uiText("Telegram-канал")),
            subtitle: Text(
              sys['telegram_enabled'] == true
                  ? uiText("Включён · последний poll: {0}", [_formatEpoch(sys['telegram_poll_ok_at'])])
                  : uiText("Отключён"),
            ),
          ),
          if (sys['paused'] == true)
             ListTile(
              leading: const Icon(Icons.pause_circle_outline),
              title: Text(uiText("Пауза активна")),
              subtitle: Text(uiText("Инициативные сообщения приостановлены")),
            ),
        ]),
      ),
      if (modErrors.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(uiText("Ошибки модулей ({0})", [modErrors.length]),
            style: Theme.of(context).textTheme.titleSmall),
        for (final e in modErrors)
          ListTile(
            dense: true,
            leading: Icon(Icons.error_outline,
                color: Theme.of(context).colorScheme.error),
            title: Text('$e'),
          ),
      ],
      if (recentErrors.isNotEmpty) ...[
        const SizedBox(height: 12),
        Text(uiText("Последние записи errors.log"),
            style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              recentErrors.join('\n'),
              style: const TextStyle(fontFamily: plexMono, fontSize: 12),
            ),
          ),
        ),
      ],
    ]);
  }

  bool get _isMobilePlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  List<Widget> _desktopOnlyAppPrefs() => [
        Text(uiText("Отправка сообщения"),
            style: Theme.of(context).textTheme.titleSmall),
        RadioListTile<SendShortcut>(
          contentPadding: EdgeInsets.zero,
          value: SendShortcut.enter,
          groupValue: AppPrefs.current.sendShortcut,
          title: Text(uiText("Enter — отправить")),
          subtitle: Text(uiText("Ctrl+Enter (или Shift+Enter) — перенос строки")),
          onChanged: (v) {
            if (v != null) AppPrefs.current.setSendShortcut(v);
          },
        ),
        RadioListTile<SendShortcut>(
          contentPadding: EdgeInsets.zero,
          value: SendShortcut.ctrlEnter,
          groupValue: AppPrefs.current.sendShortcut,
          title: Text(uiText("Ctrl+Enter — отправить")),
          subtitle: Text(uiText("Enter — перенос строки")),
          onChanged: (v) {
            if (v != null) AppPrefs.current.setSendShortcut(v);
          },
        ),
        const Divider(height: 24),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(uiText("Двухколончатый режим на широком экране")),
          subtitle: Text(uiText("Ответ ассистента и карточки/медиа рядом")),
          value: AppPrefs.current.splitLayout,
          onChanged: (v) => AppPrefs.current.setSplitLayout(v),
        ),
        if (AppPrefs.current.splitLayout) ...[
          const SizedBox(height: 4),
          Text(uiText("Расположение карточек и медиа"),
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          SegmentedButton<SplitSide>(
            showSelectedIcon: false,
            segments:  [
              ButtonSegment(value: SplitSide.right, label: Text(uiText("Справа"))),
              ButtonSegment(value: SplitSide.left, label: Text(uiText("Слева"))),
              ButtonSegment(
                  value: SplitSide.alternate, label: Text(uiText("Чередовать"))),
            ],
            selected: {AppPrefs.current.splitSide},
            onSelectionChanged: (v) => AppPrefs.current.setSplitSide(v.first),
          ),
        ],
      ];

  Widget panel() {
    final s = settings;
    final cs = Theme.of(context).colorScheme;
    final narrowScreen = MediaQuery.sizeOf(context).width < 600;
    final collapseDesktopPrefs = _isMobilePlatform || narrowScreen;
    final bodyChildren = <Widget>[
      if (section == 8)
        PermissionsPanel(api: api, active: widget.active)
      else if (section == 7)
        MessengerSettingsPanel(api: api)
      else if (section == 3)
        ModelsSettingsPanel(api: api)
      else if (section == 6) ...[
        const LanguagePicker(),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.menu_book_outlined),
          title: Text(uiText("Справка Оператора")),
          onTap: () => showOperatorHelp(context, api),
        ),
        const SizedBox(height: 8),
        _themePicker(),
        const SizedBox(height: 16),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.menu_outlined),
          title: Text(uiText("Пункты меню")),
          trailing: const Icon(Icons.chevron_right),
          onTap: _editMenu,
        ),
        const Divider(height: 24),
        Text(uiText("Оформление чата"), style: Theme.of(context).textTheme.titleSmall),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(uiText("Показывать системные приписки")),
          subtitle: Text(
              uiText("Скрываемый блок под сообщением (запомнил, предложения, файлы)")),
          value: AppPrefs.current.showSystemNotes,
          onChanged: (v) => AppPrefs.current.setShowSystemNotes(v),
        ),
        if (!collapseDesktopPrefs) ...[
          const Divider(height: 24),
          ..._desktopOnlyAppPrefs(),
        ] else ...[
          const SizedBox(height: 4),
          Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: ExpansionTile(
              shape: const Border(),
              collapsedShape: const Border(),
              tilePadding: const EdgeInsets.symmetric(horizontal: 14),
              childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              title: Text(uiText("Для клавиатуры и широких экранов")),
              children: _desktopOnlyAppPrefs(),
            ),
          ),
        ],
        const Divider(height: 32),
        Text(uiText("Обновления"), style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        Text(uiText("Текущая версия: {0}", [currentVersionLabel])),
        const SizedBox(height: 8),
        if (AppUpdater.current.available case final upd?) ...[
          Text(uiText("Доступна версия {0}", [upd.label]),
              style: Theme.of(context).textTheme.titleSmall),
          if (upd.notes.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(upd.notes),
          ],
          if (AppUpdater.current.error != null) ...[
            const SizedBox(height: 6),
            Text(AppUpdater.current.error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            FilledButton.icon(
              onPressed: AppUpdater.current.downloading
                  ? null
                  : () => AppUpdater.current.launchUpdate(),
              icon: const Icon(Icons.system_update_alt),
              label: Text(AppUpdater.current.downloading
                  ? (AppUpdater.current.downloadProgress != null
                      ? uiText("Скачивание {0}%…", [(AppUpdater.current.downloadProgress! * 100).round()])
                      : uiText("Скачивание…"))
                  : uiText("Обновить")),
            ),
            OutlinedButton(
              onPressed: AppUpdater.current.checking ||
                      AppUpdater.current.downloading
                  ? null
                  : () => AppUpdater.current.check(api.base, manual: true),
              child: Text(uiText("Проверить ещё раз")),
            ),
          ]),
        ] else ...[
          if (AppUpdater.current.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(AppUpdater.current.error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            )
          else if (AppUpdater.current.checkedOnce &&
              !AppUpdater.current.checking)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(AppUpdater.current.releasePublished
                  ? uiText("Установлена актуальная версия.")
                  : uiText("Для этого устройства выпуск пока не опубликован.")),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              onPressed: AppUpdater.current.checking
                  ? null
                  : () => AppUpdater.current.check(api.base, manual: true),
              child: Text(AppUpdater.current.checking
                  ? uiText("Проверка…")
                  : uiText("Проверить обновления")),
            ),
          ),
        ],
      ] else ...[
        if (loading) const LinearProgressIndicator(),
        if (error != null)
          Text(error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        if (conflict && section == 0)
          TextButton(
              onPressed: loading ? null : load,
              child: Text(uiText("Загрузить текущую версию"))),
        if (section == 5) ...[
          const SizedBox(height: 6),
          for (final device in devices ?? [])
            Builder(builder: (_) {
              final label = '${device['label'] ?? uiText('Устройство')}';
              final isCurrent = device['current'] == true;
              final devId = '${device['device_id'] ?? ''}';
              final isPhone = label.toLowerCase().contains('android') ||
                  label.toLowerCase().contains('телефон') ||
                  label.toLowerCase().contains('galaxy') ||
                  label.toLowerCase().contains('iphone') ||
                  label.toLowerCase().contains('pixel');
              return Card(
                margin: const EdgeInsets.symmetric(vertical: 4),
                child: ListTile(
                  leading: Icon(
                    isPhone
                        ? Icons.phone_android_outlined
                        : Icons.computer_outlined,
                    color: isCurrent ? cs.primary : cs.onSurfaceVariant,
                  ),
                  title: Text(label),
                  subtitle: Text(isCurrent ? uiText("Это устройство") : devId),
                  trailing: isCurrent
                      ? Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: cs.primaryContainer,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            uiText("Активно"),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                        )
                      : null,
                ),
              );
            }),
          if (devices?.isEmpty == true)  Text(uiText("Устройств нет")),
        ] else if (s != null)
          switch (section) {
            0 => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                TextField(
                    controller: name,
                    enabled: !loading && !saving,
                    decoration: InputDecoration(
                      labelText: uiText("Имя ассистента"),
                      helperText: uiText("Используется в чате и системных сообщениях."),
                      helperMaxLines: 2,
                    ),
                    onChanged: (_) => setState(() => saved = null)),
                const SizedBox(height: 8),
                LayoutBuilder(builder: (context, constraints) {
                  final styleField = DropdownButtonFormField<String>(
                      value: style,
                      isExpanded: true,
                      decoration:
                           InputDecoration(labelText: uiText("Стиль ответов")),
                      items: [
                        for (final v in s['available_styles'])
                          DropdownMenuItem<String>(
                              value: v,
                              child: Text({
                                    'neutral': uiText("Нейтральный"),
                                    'brief': uiText("Краткий"),
                                    'friendly': uiText("Дружелюбный"),
                                    'formal': uiText("Формальный"),
                                  }[v] ??
                                  v))
                      ],
                      onChanged: saving || loading
                          ? null
                          : (v) => setState(() {
                                style = v;
                                saved = null;
                              }));
                  final quietHoursField = s.containsKey('quiet_hours')
                      ? TextField(
                          controller: quietHours,
                          enabled: !loading && !saving,
                          decoration: InputDecoration(
                            labelText: uiText("Тихие часы (инициатива)"),
                            hintText: '01:00-10:00',
                            helperText:
                                uiText("Формат ЧЧ:ММ-ЧЧ:ММ; модули наследуют это значение по умолчанию"),
                            helperMaxLines: 2,
                          ),
                          onChanged: (_) => setState(() => saved = null),
                        )
                      : null;
                  if (quietHoursField == null) return styleField;
                  if (constraints.maxWidth >= 520) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: styleField),
                        const SizedBox(width: 12),
                        Expanded(child: quietHoursField),
                      ],
                    );
                  }
                  return Column(children: [
                    styleField,
                    const SizedBox(height: 8),
                    quietHoursField,
                  ]);
                }),
                const SizedBox(height: 16),
                FilledButton(
                    onPressed: dirty &&
                            name.text.trim().isNotEmpty &&
                            !loading &&
                            !saving &&
                            !conflict
                        ? save
                        : null,
                    child: Text(saving ? uiText("Сохранение…") : uiText("Сохранить"))),
                if (saved != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(saved!, style: TextStyle(color: cs.primary)),
                  ),
                if (s['apply_state'] == 'pending_restart')
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                        uiText("Имя вступит в силу после перезапуска. Сейчас в чате: {0}.", [s['effective_assistant_name']])),
                  ),
                _preferenceLink(uiText("Имена и обращение"), (close) => FirstContactIdentity(
                  api: api, draft: const {}, onDraft: (_) {}, onComplete: (_) => close(),
                )),
                _preferenceLink(uiText("День рождения и интересы"), (close) => OnboardingProfile(
                  api: api, showName: false, onSaved: (_, __) => close(),
                )),
                _preferenceLink(uiText("Характер и пробный диалог"), (close) => OnboardingPersonality(
                  api: api, assistantName: s['effective_assistant_name'] ?? name.text,
                  draft: const {}, onDraft: (_) {}, onContinue: close,
                )),
                _preferenceLink(uiText("Инициатива и распорядок"), (close) => FirstContactRoutine(
                  api: api, draft: const {}, onDraft: (_) {}, onComplete: (_) => close(),
                )),
              ]),
            1 => _memorySection(s),
            2 => _modulesSection(s),
            _ => _systemSection(s),
          }
      ]
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: bodyChildren,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) =>
            _buildSettings(context, wide: constraints.maxWidth >= 680),
      );

  Widget _buildSettings(BuildContext context, {required bool wide}) {
    final cs = Theme.of(context).colorScheme;
    final refresh = section == 3 || section == 6 || section == 7 || section == 8
        ? null
        : IconButton(
            tooltip: uiText("Обновить"),
            onPressed: loading || saving || (section != 5 && dirty && !conflict)
                ? null
                : load,
            icon: const Icon(Icons.refresh),
          );
    final menu = ListView(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      children: [
        for (final i in const [0, 1, 2, 3, 7, 8, 4, 5, 6])
          ListTile(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            leading: Icon(sectionIcons[i], size: 22),
            title: Text(uiText(sections[i])),
            selected: wide && section == i,
            selectedTileColor: cs.secondaryContainer.withOpacity(0.55),
            onTap: saving ? null : () => select(i),
            trailing: wide
                ? (section == i ? refresh : null)
                : const Icon(Icons.chevron_right),
          ),
      ],
    );
    if (wide) {
      return Row(children: [
        SizedBox(
          width: 232,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 0, 16),
            child: Card(margin: EdgeInsets.zero, child: menu),
          ),
        ),
        Expanded(child: panel())
      ]);
    }
    if (!detail) return menu;
    return PopScope(
        canPop: !widget.active,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) setState(() => detail = false);
        },
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
            child: Row(
              children: [
                IconButton(
                  tooltip: uiText("Все настройки"),
                  onPressed: () => setState(() => detail = false),
                  icon: const Icon(Icons.arrow_back),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    uiText(sections[section]),
                    style: Theme.of(context).textTheme.titleLarge,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (refresh != null) refresh,
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(child: panel())
        ]));
  }
}

class _CinemaKeyField extends StatefulWidget {
  const _CinemaKeyField({required this.api, required this.configured, required this.onSaved});
  final ChatApi api;
  final bool configured;
  final VoidCallback onSaved;

  @override
  State<_CinemaKeyField> createState() => _CinemaKeyFieldState();
}

class _CinemaKeyFieldState extends State<_CinemaKeyField> {
  final input = TextEditingController();
  late bool configured = widget.configured;
  bool saving = false;
  String? error;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final key = input.text.trim();
    if (key.isEmpty || saving) return;
    final onSaved = widget.onSaved;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final result = await widget.api.write('modules/cinema/tmdb-key', {'key': key}, method: 'PUT');
      if (result['tmdb_key_configured'] != true) throw const FormatException();
      onSaved();
      if (!mounted) return;
      input.clear();
      setState(() => configured = true);
    } catch (e) {
      if (mounted) {
        setState(() => error = e is ApiFailure && e.code == 'invalid_tmdb_key'
            ? 'Введите ключ API TMDB v3 из 32 шестнадцатеричных символов.'
            : 'Не удалось сохранить ключ TMDB. Попробуйте ещё раз.');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(configured ? uiText('Ключ TMDB задан') : uiText('Ключ TMDB не задан')),
          const SizedBox(height: 12),
          TextField(
            controller: input,
            enabled: !saving,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            onChanged: (_) => setState(() => error = null),
            onSubmitted: (_) => save(),
            decoration: InputDecoration(
              labelText: uiText('Ключ API TMDB (v3)'),
              errorText: error == null ? null : uiText(error!),
              errorMaxLines: 3,
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: saving || input.text.trim().isEmpty ? null : save,
            child: Text(uiText('Сохранить ключ')),
          ),
        ],
      );
}
