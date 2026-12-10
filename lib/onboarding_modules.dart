import 'ui_strings.dart';
import 'package:flutter/material.dart';

import 'chat_api.dart';
import 'music_library.dart';

typedef _ModuleStep = Widget Function(
    ChatApi api, Json module, VoidCallback next);

/// Register an optional step by release module ID. The server reports which
/// modules actually loaded and which ones the owner has enabled.
final _steps = <String, _ModuleStep>{
  'music': (api, module, next) =>
      MusicFoldersSetup(api: api, module: module, next: next),
};

class OnboardingModules extends StatefulWidget {
  const OnboardingModules(
      {super.key,
      required this.api,
      required this.onComplete,
      this.completed = const {},
      this.onModuleDone});
  final ChatApi api;
  final VoidCallback onComplete;
  final Set<String> completed;
  final ValueChanged<String>? onModuleDone;

  @override
  State<OnboardingModules> createState() => _OnboardingModulesState();
}

class _OnboardingModulesState extends State<OnboardingModules> {
  List<Json>? modules;
  int index = 0;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      modules = null;
      failed = false;
    });
    try {
      final settings = await widget.api.get('settings');
      final active = (settings['modules'] as List? ?? const [])
          .whereType<Map>()
          .where((m) =>
              m['enabled'] == true &&
              m['loaded'] == true &&
              !widget.completed.contains(m['id']) &&
              (_steps.containsKey(m['id']) ||
                  (m['onboarding_fields'] is List &&
                      (m['onboarding_fields'] as List).isNotEmpty)))
          .map(Json.from)
          .toList();
      if (!mounted) return;
      setState(() => modules = active);
      if (active.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onComplete();
        });
      }
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  void next() {
    widget.onModuleDone?.call(modules![index]['id'] as String);
    if (index + 1 == modules!.length) {
      widget.onComplete();
    } else {
      setState(() => index++);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (failed) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(uiText("Не удалось получить список модулей с сервера.")),
        TextButton(onPressed: load, child: Text(uiText("Повторить"))),
      ]);
    }
    final rows = modules;
    if (rows == null) return const LinearProgressIndicator();
    if (rows.isEmpty) return const SizedBox.shrink();
    final module = rows[index];
    final renderer = _steps[module['id']];
    return renderer?.call(widget.api, module, next) ??
        _ConfigStep(
            key: ValueKey(module['id']),
            api: widget.api,
            module: module,
            next: next);
  }
}

class _ConfigStep extends StatefulWidget {
  const _ConfigStep(
      {super.key, required this.api, required this.module, required this.next});
  final ChatApi api;
  final Json module;
  final VoidCallback next;

  @override
  State<_ConfigStep> createState() => _ConfigStepState();
}

class _ConfigStepState extends State<_ConfigStep> {
  late final config = Json.from(widget.module['config']);
  late final fields = List<String>.from(widget.module['onboarding_fields']);
  final edits = <String, dynamic>{};
  final form = GlobalKey<FormState>();
  bool busy = false;
  String? error;

  Future<void> save() async {
    if (!form.currentState!.validate()) return;
    if (edits.isEmpty) {
      widget.next();
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.api.write(
          'modules/${widget.module['id']}/config',
          {
            'fields': {
              for (final entry in edits.entries)
                entry.key: config[entry.key] is int
                    ? int.parse(entry.value as String)
                    : entry.value
            }
          },
          method: 'PATCH');
      if (mounted) widget.next();
    } catch (e) {
      if (mounted) {
        setState(() => error = e is ApiFailure && e.code == 'module_unavailable'
            ? uiText("Модуль выключен. Пропустите этот шаг.")
            : uiText("Сохранить настройки не удалось. Проверьте значения и повторите."));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Form(
      key: form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.module['label'] ?? widget.module['id'],
              style: Theme.of(context).textTheme.titleMedium),
          for (final key in fields)
            if (config[key] is bool)
              SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title:
                      Text(widget.module['config_descriptions']?[key] ?? key),
                  value: edits[key] ?? config[key],
                  onChanged:
                      busy ? null : (v) => setState(() => edits[key] = v))
            else
              TextFormField(
                  enabled: !busy,
                  initialValue: '${config[key]}',
                  decoration: InputDecoration(
                      labelText:
                          widget.module['config_descriptions']?[key] ?? key),
                  keyboardType: config[key] is int
                      ? const TextInputType.numberWithOptions(signed: true)
                      : TextInputType.text,
                  validator: (v) =>
                      config[key] is int && int.tryParse(v ?? '') == null
                          ? uiText("Введите целое число")
                          : null,
                  onChanged: (v) => edits[key] = v),
          if (error != null)
            Text(error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          Wrap(spacing: 8, children: [
            FilledButton(
                onPressed: busy ? null : save,
                child: Text(uiText("Сохранить и продолжить"))),
            TextButton(
                onPressed: busy ? null : widget.next,
                child: Text(uiText("Пропустить модуль"))),
          ]),
        ],
      ));
}

class MusicFoldersSetup extends StatefulWidget {
  const MusicFoldersSetup(
      {super.key, required this.api, required this.module, required this.next});
  final ChatApi api;
  final Json module;
  final VoidCallback next;

  @override
  State<MusicFoldersSetup> createState() => _MusicFoldersSetupState();
}

class _MusicFoldersSetupState extends State<MusicFoldersSetup> {
  final path = TextEditingController();
  bool server = false, busy = false;
  final added = <({bool server, String path})>{};
  String? errorKey;
  MusicLibrary? get library {
    final lib = MusicLibrary.current;
    return identical(lib?.api, widget.api) && lib?.store?.active != null
        ? lib
        : null;
  }

  @override
  void dispose() {
    path.dispose();
    super.dispose();
  }

  Future<void> addFolder() async {
    if (busy) return;
    setState(() {
      busy = true;
      errorKey = null;
    });
    try {
      final String? chosen;
      if (server) {
        final response = await widget.api
            .write('modules/music/folders', {'path': path.text.trim()});
        chosen = response['folder'] as String;
      } else {
        final source = library;
        if (source == null) throw StateError('disconnected');
        chosen = await source.pickFolder();
      }
      if (mounted && chosen != null) {
        setState(() => added.add((server: server, path: chosen!)));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          errorKey = switch (e) {
            ApiFailure(
              code: 'music_folder_unreadable' || 'music_invalid_folders'
            ) =>
              "Сервер не смог открыть папку. Проверьте полный путь и право службы на чтение.",
            ApiFailure(code: 'music_unavailable') =>
              "Модуль музыки выключен. Этот шаг можно пропустить.",
            ApiFailure(status: 404) =>
              "Обновите сервер Apogeus для подключения его папки из мастера.",
            _ => server
                ? "Не удалось сохранить папку. Проверьте соединение и повторите."
                : "Не удалось открыть папку этого устройства. Проверьте доступ приложения и повторите.",
          };
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: uiLanguage,
        builder: (context, _) {
          final local = library?.folders ?? [];
          final remote = (widget.module['config']?['folders'] as List? ?? [])
              .whereType<String>();
          final existing = {
            for (final folder in local)
              (server: false, path: folder['path'].toString()),
            for (final folder in remote) (server: true, path: folder),
            ...added,
          };
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(uiText("Музыка"), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(uiText("Подключите папку с треками MP3, FLAC, Ogg или WAV.")),
            if (existing.isNotEmpty) const SizedBox(height: 8),
            for (final location in existing)
              Text(location.server
                  ? uiText("На сервере: {0}", [location.path])
                  : uiText("На этом устройстве: {0}", [location.path])),
            if (added.isNotEmpty)
              Text(uiText("Папка сохранена для музыкального плеера.")),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(uiText("Это устройство"))),
                ButtonSegment(value: true, label: Text(uiText("Сервер"))),
              ],
              selected: {server},
              onSelectionChanged: busy
                  ? null
                  : (v) => setState(() {
                        server = v.single;
                        errorKey = null;
                      }),
            ),
            const SizedBox(height: 12),
            if (server)
              TextField(
                  controller: path,
                  enabled: !busy,
                  decoration: InputDecoration(
                      labelText: uiText("Полный путь на сервере")),
                  onChanged: (_) => setState(() {}))
            else
              Text(uiText(
                  "Другие ваши устройства увидят треки, пока это приложение подключено.")),
            if (errorKey != null) ...[
              const SizedBox(height: 8),
              Text(uiText(errorKey!),
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(
                onPressed: busy || (server && path.text.trim().isEmpty)
                    ? null
                    : addFolder,
                icon: const Icon(Icons.folder_open),
                label: Text(server
                    ? uiText("Подключить папку сервера")
                    : uiText("Выбрать папку на устройстве")),
              ),
              TextButton(
                  onPressed: busy ? null : widget.next,
                  child: Text(existing.isEmpty
                      ? uiText("Пропустить музыку")
                      : uiText("Продолжить"))),
            ]),
          ]);
        },
      );
}
