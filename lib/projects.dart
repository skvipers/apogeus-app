import 'ui_strings.dart';
import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'appearance.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'chat_api.dart';
import 'chat_message_text.dart';
import 'chat_source.dart';
import 'project_executor.dart';
import 'project_files.dart';
import 'notes.dart';
import 'windows_session.dart';

const _filesChannel = MethodChannel('apogeus/files');

typedef DirectoryPicker = Future<String?> Function({
  String? dialogTitle,
  String? initialDirectory,
});

String suggestProjectNameFromPath(String rawPath) {
  var p = rawPath.trim();
  if (p.isEmpty) return '';
  p = p.replaceAll(RegExp(r'[\\/]+$'), '');
  if (p.isEmpty || RegExp(r'^[a-zA-Z]:$').hasMatch(p)) return '';
  final parts = p.split(RegExp(r'[\\/]+')).where((s) => s.isNotEmpty).toList();
  if (parts.isEmpty) return '';
  final last = parts.last.trim();
  if (RegExp(r'^[a-zA-Z]:$').hasMatch(last)) return '';
  return last;
}

String _machineDisplayLabel(Json m, {bool isCurrent = false}) {
  final id = '${m['id'] ?? ''}'.trim();
  final label = (m['label'] as String?)?.trim() ?? '';
  final base = label.isNotEmpty
      ? (id.isNotEmpty && label.toLowerCase() != id.toLowerCase()
          ? '$label ($id)'
          : label)
      : id;
  if (isCurrent) {
    return uiText("{0} · это устройство", [base]);
  }
  return base;
}

String _machineSummaryById(
  List<Json> machines,
  String machineId, {
  String? currentMachineId,
  String localHostname = '',
}) {
  final id = machineId.trim();
  final isCurrent =
      currentMachineId != null && currentMachineId.isNotEmpty && id == currentMachineId;
  for (final m in machines) {
    if ('${m['id'] ?? ''}' == id) {
      return _machineDisplayLabel(m, isCurrent: isCurrent);
    }
  }
  if (isCurrent && localHostname.isNotEmpty && localHostname.toLowerCase() != id.toLowerCase()) {
    return uiText("{0} ({1}) · это устройство", [localHostname, id]);
  }
  return isCurrent ? uiText("{0} · это устройство", [id]) : id;
}

enum _WorkspaceSection { projects, machines }

List<String> _bindingPaths(dynamic binding) {
  if (binding is! Map) return binding is String ? [binding] : [];
  return [
    if (binding['path'] is String) binding['path'] as String,
    ...(binding['additional_paths'] as List? ?? const []).whereType<String>(),
  ];
}

String _threadStatusLabel(String? s) => switch (s) {
      'running' => uiText("Выполняется"),
      'waiting_decision' => uiText("Ждёт решения"),
      'settled' => uiText("Завершён"),
      'archived' => uiText("Архив"),
      _ => uiText("Активен"),
    };

String _machineStatusLabel(String? s) => switch (s) {
      'online' => uiText("В сети"),
      'offline' => uiText("Офлайн"),
      _ => uiText("Неизвестно"),
    };

String _runStatusLabel(String? s) => switch (s) {
      'running' => uiText("В работе"),
      'done' || 'ok' || 'completed' => uiText("Готово"),
      'failed' || 'error' => uiText("Ошибка"),
      'interrupted' => uiText("Прерван"),
      _ => s ?? '—',
    };

String _clientOrigin() =>
    !kIsWeb && (Platform.isAndroid || Platform.isIOS) ? 'phone' : 'pc';

bool _isDesktopClient() =>
    !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

String _localHostname() {
  if (!_isDesktopClient()) return '';
  try {
    return Platform.localHostname.trim();
  } catch (_) {
    return '';
  }
}

String _localOsName() {
  if (!_isDesktopClient()) return '';
  try {
    return Platform.operatingSystem.trim();
  } catch (_) {
    return '';
  }
}

DirectoryPicker? get _platformDirectoryPicker {
  if (!_isDesktopClient()) return null;
  if (Platform.isWindows) {
    return ({String? dialogTitle, String? initialDirectory}) =>
        _filesChannel.invokeMethod<String>('pickDirectory', {
          if (dialogTitle != null && dialogTitle.isNotEmpty)
            'dialogTitle': dialogTitle,
          if (initialDirectory != null && initialDirectory.isNotEmpty)
            'initialDirectory': initialDirectory,
        });
  }
  return ({String? dialogTitle, String? initialDirectory}) =>
      FilePicker.platform.getDirectoryPath(
        dialogTitle: dialogTitle,
        initialDirectory: initialDirectory,
        lockParentWindow: true,
      );
}

Future<bool> connectFirstProject(BuildContext context, ChatApi api) async {
  final workspace = await api.get('workspace');
  final machines = (workspace['machines'] as List).whereType<Map>().map(Json.from).toList();
  // The workspace response is scoped to the authenticated device.
  final current = machines.where((machine) => machine['is_current'] == true).firstOrNull;
  if (!context.mounted) return false;
  final payload = await showDialog<Json>(
    context: context,
    builder: (_) => _ProjectCreateDialog(
      machines: machines,
      currentMachineId: _isDesktopClient() ? (current?['id'] as String?) : null,
      localHostname: _localHostname(),
      pickDirectory: _platformDirectoryPicker,
    ),
  );
  if (payload == null) return false;
  await api.write('workspace/projects', payload);
  return true;
}

class ProjectsScreen extends StatefulWidget {
  const ProjectsScreen({
    super.key,
    required this.active,
    this.api,
    this.pickDirectory,
  });

  final bool active;
  final ChatApi? api;
  final DirectoryPicker? pickDirectory;

  @override
  State<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends State<ProjectsScreen> {
  late final ChatApi api = widget.api ?? ChatApi();
  _WorkspaceSection section = _WorkspaceSection.projects;

  List<Json> machines = const [];
  List<Json> projects = const [];
  List<Json> threads = const [];
  List<Json> locks = const [];
  List<String> modelIds = const [];

  String? selectedProjectId;
  String? selectedThreadId;
  String? draftProjectId;
  Json? threadDetail;
  Json? resumeInfo;

  // Pending confirmation returned by /run or /transfer (202 + action_id)
  ({String actionId, String text, bool canAlways})? pendingAction;

  bool loading = false;
  bool busy = false;
  String? error;
  String? notice;
  Timer? _pollTimer;
  Timer? _executorTimer;
  late final _executor = ProjectExecutor(api, (project, folder, readOnly) async {
    if (!mounted) return false;
    return await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(readOnly ? uiText("Разрешить просмотр файлов с других устройств?") : uiText("Разрешить работу агента на этом ПК?")),
      content: Text(uiText("Проект {0}\n{1}\n{2}", [project, folder, readOnly ? uiText('Просмотр файлов и изменений Git.') : uiText('Агент сможет читать и изменять файлы в папке проекта.')])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(uiText("Отмена"))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(uiText("Разрешить для папки"))),
      ],
    )) ?? false;
  }, allowModelAction: (description) async {
    if (!mounted) return false;
    return await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(uiText("Выполнить на этом ПК?")), content: Text(description),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx,false), child: Text(uiText("Отмена"))),
        FilledButton(onPressed: () => Navigator.pop(ctx,true), child: Text(uiText("Выполнить")))])) ?? false;
  });
  Timer? _announceTimer;
  String? _announcedMachineId;
  String? _announceError;
  final String _hostName = _localHostname();
  final String _osName = _localOsName();

  late final _messageFocus = FocusNode(onKeyEvent: (_, event) =>
      handleChatSendKey(event, _msgCtrl, () {
        final id = selectedThreadId;
        if (id != null && !busy) _sendThreadMessage(id);
      }));
  final TextEditingController _msgCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _startAnnounce();
    if (widget.active) {
      load();
    }
  }

  @override
  void didUpdateWidget(ProjectsScreen old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) {
      load();
    } else if (!widget.active && old.active) {
      _pollTimer?.cancel();
      _pollTimer = null;

    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _announceTimer?.cancel();
    _executorTimer?.cancel();
    _messageFocus.dispose();
    _msgCtrl.dispose();
    if (widget.api == null) api.client.close();
    super.dispose();
  }

  void _startAnnounce() {
    _announceTimer?.cancel();
    if (!_isDesktopClient() || _hostName.isEmpty) return;
    _announceSelf();
    _announceTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (mounted) _announceSelf();
    });
  }

  Future<void> _announceSelf() async {
    if (!_isDesktopClient() || _hostName.isEmpty) return;
    if (!kDebugMode && !WindowsSession.current.ready) return;
    try {
      final res = await api.write('workspace/machines/announce', {
        'hostname': _hostName,
        'os': _osName,
      });
      if (mounted) {
        setState(() {
          _announcedMachineId = res['machine']?['id'] as String?;
          if (widget.api == null && Platform.isWindows && _announcedMachineId != 'main') {
            _executorTimer ??= Timer.periodic(const Duration(seconds: 4), (_) {
              final mid = _announcedMachineId;
              if (mid != null) unawaited(_executor.poll(mid).catchError((Object _) {}));
            });
          }
          _announceError = null;
          _applySnapshot(res);
        });
      }
    } catch (e) {
      if (mounted) setState(() => _announceError = uiText("Устройство не зарегистрировано: {0}", [e]));
    }
  }

  void _applySnapshot(Json data) {
    machines = ((data['machines'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Json.from(e))
        .toList();
    projects = ((data['projects'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Json.from(e))
        .toList();
    threads = ((data['threads'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Json.from(e))
        .toList();
    locks = ((data['locks'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Json.from(e))
        .toList();

    if (selectedProjectId != null &&
        !projects.any((p) => p['id'] == selectedProjectId)) {
      selectedProjectId = null;
      selectedThreadId = null;
      threadDetail = null;
    }
    if (selectedThreadId != null) {
      final updated = threads.cast<Json?>().firstWhere(
            (t) => t?['id'] == selectedThreadId,
            orElse: () => null,
          );
      if (updated != null) {
        threadDetail = updated;
      }
    }
    _schedulePollIfNeeded();
  }

  void _schedulePollIfNeeded() {
    _pollTimer?.cancel();
    final hasRunning =
        locks.isNotEmpty || threads.any((t) => t['status'] == 'running');
    if (widget.active && hasRunning) {
      _pollTimer = Timer(const Duration(seconds: 6), () {
        if (mounted && widget.active && !busy) load(silent: true);
      });
    }
  }

  Future<void> load({bool silent = false}) async {
    if (!kDebugMode && !WindowsSession.current.ready) {
      setState(() => error = uiText("Нет подключения"));
      return;
    }
    if (!silent) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      final wsPath = _hostName.isNotEmpty
          ? 'workspace?hostname=${Uri.encodeQueryComponent(_hostName)}'
          : 'workspace';
      final snap = await api.get(wsPath);
      List<String> loadedModels = modelIds;
      if (!silent || modelIds.isEmpty) {
        try {
          final mView = await api.get('models');
          final conns = mView['connections'];
          if (conns is Map) {
            loadedModels = [
                for (final entry in conns.entries)
                  if (entry.value is Map &&
                      (entry.value['capabilities'] as List? ?? const []).contains('code_agent'))
                    entry.key.toString(),
              ]..sort();
          }
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        modelIds = loadedModels;
        _applySnapshot(snap);
      });
      if (selectedThreadId != null) {
        await _refreshThread(selectedThreadId!, silent: true);
      }
    } catch (e) {
      if (mounted && !silent) {
        setState(() => error = uiText("Не удалось загрузить проекты: {0}", [e]));
      }
    } finally {
      if (mounted && !silent) setState(() => loading = false);
    }
  }

  Future<void> _refreshThread(String threadId, {bool silent = false}) async {
    try {
      final t = await api.get('workspace/threads/$threadId');
      if (mounted) {
        setState(() => threadDetail = t);
      }
    } catch (e) {
      if (mounted && !silent) {
        setState(() => error = uiText("Не удалось загрузить чат: {0}", [e]));
      }
    }
  }

  Future<void> _openThread(String threadId, {String? projectId}) async {
    setState(() {
      selectedThreadId = threadId;
      if (projectId != null) selectedProjectId = projectId;
      error = null;
      notice = null;
      pendingAction = null;
    });
    try {
      final res = await api.write(
        'workspace/threads/$threadId/open',
        {'origin': _clientOrigin()},
      );
      if (!mounted) return;
      setState(() {
        _applySnapshot(res);
        if (res['thread'] is Map) {
          threadDetail = Json.from(res['thread'] as Map);
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() => error = uiText("Не удалось открыть чат: {0}", [e]));
      }
    }
  }

  Future<void> _resumeProject(String projectId) async {
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final res = await api.get('workspace/projects/$projectId/resume');
      if (!mounted) return;
      final rec = res['most_unfinished'] ?? res['most_recent'];
      setState(() {
        resumeInfo = res;
        if (rec is Map && rec['id'] is String) {
          notice = uiText("Рекомендуемый чат: «{0}»", [rec['title'] ?? rec['id']]);
        } else {
          notice = uiText("Активных чатов пока нет — можно создать первый.");
        }
      });
      if (rec is Map && rec['id'] is String) {
        await _openThread(rec['id'] as String, projectId: projectId);
      }
    } catch (e) {
      if (mounted) {
        setState(() => error = uiText("Не удалось получить сводку: {0}", [e]));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  DirectoryPicker? get _effectiveDirectoryPicker => widget.pickDirectory ?? _platformDirectoryPicker;

  String? _resolveCurrentMachineId() {
    if (!_isDesktopClient() && widget.pickDirectory == null) return null;
    return _announcedMachineId;
  }

  Future<void> _createProject() async {
    final payload = await showDialog<Json>(
      context: context,
      builder: (_) => _ProjectCreateDialog(
        machines: machines,
        currentMachineId: _resolveCurrentMachineId(),
        localHostname: _hostName,
        pickDirectory: _effectiveDirectoryPicker,
      ),
    );
    if (payload == null) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final res = await api.write('workspace/projects', payload);
      if (!mounted) return;
      final proj = res['project'];
      setState(() {
        _applySnapshot(res);
        if (proj is Map && proj['id'] is String) {
          selectedProjectId = proj['id'] as String;
          selectedThreadId = null;
          threadDetail = null;
          notice = uiText("Проект «{0}» создан", [proj['name'] ?? proj['id']]);
        }
      });
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось создать проект: {0}", [e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _bindFolder(Json project,
      {String? machine, String? originalPath}) async {
    final choices = machines
        .where((m) => machine == null || m['id'] == machine)
        .toList();
    if (choices.isEmpty) {
      setState(() => notice =
          uiText("Для привязки папки нужна зарегистрированная машина."));
      return;
    }
    final local = _resolveCurrentMachineId();
    final payload = await showDialog<Json>(
      context: context,
      builder: (_) => _BindFolderDialog(
        projectId: project['id'] as String,
        projectName: (project['name'] as String?) ?? (project['id'] as String),
        machines: choices,
        currentMachineId: choices.any((m) => m['id'] == local) ? local : null,
        editingMachine: machine,
        originalPath: originalPath,
        localHostname: _hostName,
        pickDirectory: _effectiveDirectoryPicker,
      ),
    );
    if (payload == null) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final res = await api.write('workspace/projects', payload);
      if (!mounted) return;
      setState(() {
        _applySnapshot(res);
        notice = machine == null ? uiText("Папка привязана") : uiText("Папка проекта изменена");
      });
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось привязать папку: {0}", [e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _unbindFolder(
      Json project, String machine, String folder) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: Text(uiText("Удалить привязку папки?")),
                content: Text(
                    uiText("{0}\n\nФайлы останутся на диске. Чаты на этой машине сохранят историю. Для продолжения работы потребуется выбрать папку.", [folder])),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(uiText("Отмена"))),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(uiText("Удалить привязку")))
                ]));
    if (confirmed != true || !mounted) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final result = await api.write('workspace/projects', {
        'project_id': project['id'],
        'action': 'unbind',
        'machine_id': machine,
        'expected_path': folder
      });
      if (mounted) {
        setState(() {
          _applySnapshot(result);
          notice = uiText("Привязка удалена");
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось удалить привязку: {0}", [e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _editProjectPlan(Json project) async {
    final payload = await showDialog<Json>(
      context: context,
      builder: (_) => _ProjectPlanDialog(project: project),
    );
    if (payload == null) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final res = await api.write('workspace/projects', payload);
      if (!mounted) return;
      setState(() {
        _applySnapshot(res);
        notice = uiText("План проекта обновлён");
      });
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось обновить план проекта: {0}", [e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _resolveDecision(String projectId, String decisionId) async {
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final res = await api.write('workspace/projects', {
        'project_id': projectId,
        'action': 'notes',
        'resolve_decision': decisionId,
      });
      if (!mounted) return;
      setState(() {
        _applySnapshot(res);
        notice = uiText("Решение закрыто");
      });
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось закрыть решение: {0}", [e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _upsertMachine([Json? existing]) async {
    final payload = await showDialog<Json>(
      context: context,
      builder: (_) => _MachineEditorDialog(existing: existing),
    );
    if (payload == null) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final res = await api.write('workspace/machines', payload);
      if (!mounted) return;
      final m = res['machine'];
      setState(() {
        _applySnapshot(res);
        final st = m is Map ? _machineStatusLabel(m['status'] as String?) : '';
        final det = m is Map ? ((m['status_detail'] as String?) ?? '') : '';
        final suffix = det.isNotEmpty ? ' · $det' : '';
        notice = uiText("Машина «{0}»: {1}{2}", [m is Map ? (m['label'] ?? payload['id']) : payload['id'], st, suffix]);
      });
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось сохранить машину: {0}", [e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _deleteMachine(Json machine) async {
    final mid = '${machine['id'] ?? ''}';
    final label = (machine['label'] as String?) ?? mid;
    final attachedCount = threads
        .where((t) => t['machine_id'] == mid && t['status'] != 'archived')
        .length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(uiText("Удалить машину «{0}»?", [label])),
        content: Text(
          attachedCount > 0
              ? uiText("К этой машине привязаны активные чаты ({0}). При удалении они перейдут в архив, а привязки папок этой машины у проектов будут очищены.", [attachedCount])
              : uiText("Машина «{0}» ({1}) и её привязки папок будут удалены.", [label, mid]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(uiText("Отмена")),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(uiText("Удалить")),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final res = await api.write(
        'workspace/machines/$mid/delete',
        {'force': attachedCount > 0},
      );
      if (!mounted) return;
      setState(() {
        _applySnapshot(res);
        notice = uiText("Машина «{0}» удалена", [label]);
      });
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось удалить машину: {0}", [e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _checkMachine(String machineId) async {
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final res = await api.write('workspace/machines/$machineId/check', {});
      if (!mounted) return;
      final m = res['machine'];
      setState(() {
        _applySnapshot(res);
        final st = m is Map ? _machineStatusLabel(m['status'] as String?) : '';
        final det = m is Map ? ((m['status_detail'] as String?) ?? '') : '';
        notice = det.isNotEmpty
            ? uiText("Машина «{0}»: {1} ({2})", [machineId, st, det])
            : uiText("Машина «{0}»: {1}", [machineId, st]);
      });
    } catch (e) {
      if (mounted) setState(() => error = uiText("Ошибка проверки машины: {0}", [e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _applyTurnResult(Json response) {
    final id = response['action_id'];
    final text = response['text'] as String?;
    if (id is String && id.isNotEmpty) {
      pendingAction = (actionId: id, text: text ?? uiText("Подтвердите запуск"), canAlways: response['can_always'] == true);
    } else if (response['status'] == 'failed') {
      error = text;
    } else {
      notice = text;
    }
  }

  Map<String,String> _commands(Json thread) => {
    '/model': uiText("Модель чата"),
    if(thread['effort_available']==true) '/review':uiText("Codex · проверить незакоммиченные изменения"),
    if (thread['effort_available'] == true) '/effort': uiText("Усилие рассуждения"),
    '/files': uiText("Файлы проекта"), '/diff': uiText("Изменения Git"),
    if (thread['can_stop'] == true) '/stop': uiText("Остановить задачу"),
  };

  Future<void> _command(String command, Json thread) async {
    final tid = thread['id'] as String;
    if(command == '/review'){
      _msgCtrl.text=command;
      await _sendThreadMessage(tid);
      return;
    }
    try {
      if (command == '/files' || command == '/diff') {
        await showDialog(context: context, builder: (_) => ProjectFiles(api, tid, diff:command=='/diff'));
      } else if (command == '/model') {
        await _changeThreadModel(thread);
      } else {
        String? effort;
        if (command == '/effort') {
          effort = await showDialog<String>(context: context, builder: (ctx) => SimpleDialog(
            title: Text(uiText("Усилие рассуждения")), children: [
              for (final e in ['', 'low','medium','high','xhigh'])
                SimpleDialogOption(onPressed: ()=>Navigator.pop(ctx,e),
                  child: Text(e.isEmpty ? uiText("По умолчанию") : e)),
            ],
          ));
          if (effort == null) return;
        }
        final res = await api.write('workspace/threads/$tid/control',
          {if (command == '/stop') 'stop':true else 'effort':effort});
        if (mounted && selectedThreadId == tid) setState(() { _applySnapshot(res); threadDetail=Json.from(res['thread']); });
      }
    } catch (e) {
      if (mounted) setState(()=>error='$e');
    }
  }

  bool _canSendTurn(Json thread) =>
      thread['executor_connected'] != false && thread['machine_status'] != 'offline';

  Future<void> _sendThreadMessage(String threadId) async {
    final text = _msgCtrl.text.trim();
    final selected = threadDetail;
    if (text != '/review' && selected != null && _commands(selected).containsKey(text)) {
      _msgCtrl.clear();
      await _command(text, selected);
      return;
    }
    if (selected != null && !_canSendTurn(selected)) return;
    if (text.isEmpty || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final res = await api.write('workspace/threads/$threadId/message', {
        'role': 'owner',
        'text': text,
        'origin': _clientOrigin(),
      });
      if (!mounted) return;
      _msgCtrl.clear();
      setState(() {
        _applySnapshot(res);
        _applyTurnResult(res);
        if (res['thread'] is Map) {
          threadDetail = Json.from(res['thread'] as Map);
        }
      });
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось отправить сообщение: {0}", [e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _changeThreadModel(Json thread) async {
    final current = (thread['model_id'] as String?) ?? '';
    final project = projects.firstWhere((p) => p['id'] == thread['project_id']);
    final chosen = await showDialog<
        ({String machine, String model, String folder, bool makeDefault})>(
      context: context,
      builder: (_) => _ModelPickerDialog(
          thread: thread,
          machines: machines,
          serverModels: modelIds,
          currentModel: current,
          bindings: project['bindings'] as Map? ?? {}),
    );
    if (chosen == null) return;
    if (chosen.machine != thread['machine_id']) {
      await _transferThread(thread,
          machine: chosen.machine,
          model: chosen.model,
          folder: chosen.folder,
          makeDefault: chosen.makeDefault);
      return;
    }
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final res = await api.write(
        'workspace/threads/${thread['id']}/model',
        {'model_id': chosen.model.isEmpty ? 'auto' : chosen.model},
      );
      if (!mounted) return;
      setState(() {
        _applySnapshot(res);
        if (res['thread'] is Map) {
          threadDetail = Json.from(res['thread'] as Map);
        }
        notice =
            uiText("Модель чата: {0}", [chosen.model.isEmpty ? uiText("по умолчанию") : chosen.model]);
      });
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось сменить модель: {0}", [e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _transferThread(Json thread,
      {required String machine,
      required String model,
      required String folder,
      required bool makeDefault}) async {
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final res = await api.write(
        'workspace/threads/${thread['id']}/transfer',
        {
          'machine_id': machine,
          'folder': folder,
          'model_id': model,
          'make_default': makeDefault
        },
      );
      if (!mounted) return;
      setState(() {
        _applySnapshot(res);
        final aid = res['action_id'] as String?;
        final txt = (res['text'] as String?) ?? uiText("Подтвердите перенос чата");
        if (aid != null && aid.isNotEmpty) {
          pendingAction =
              (actionId: aid, text: txt, canAlways: res['can_always'] == true);
        } else {
          notice = txt;
        }
      });
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось перенести чат: {0}", [e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _runThreadTask(Json thread) async {
    final req = await showDialog<({String task, String modelId})>(
      context: context,
      builder: (_) => _RunTaskDialog(
        defaultModel: (thread['model_id'] as String?) ?? '',
        modelIds: thread['machine_id'] == 'main' ? modelIds : List<String>.from(thread['executor_models'] ?? []),
      ),
    );
    if (req == null) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final res = await api.write(
        'workspace/threads/${thread['id']}/run',
        {
          'task': req.task,
          'origin': _clientOrigin(),
          if (req.modelId.isNotEmpty) 'model_id': req.modelId,
        },
      );
      if (!mounted) return;
      setState(() {
        _applySnapshot(res);
        final aid = res['action_id'] as String?;
        final txt = (res['text'] as String?) ?? uiText("Подтвердите запуск задачи");
        if (aid != null && aid.isNotEmpty) {
          pendingAction = (actionId: aid, text: txt, canAlways: res['can_always'] == true);
        } else {
          notice = txt;
        }
      });
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось запустить задачу: {0}", [e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _decidePendingAction(String choice) async {
    final act = pendingAction;
    if (act == null || busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await api.write(
        'actions/${act.actionId}/decision',
        {'choice': choice},
      );
      if (!mounted) return;
      setState(() {
        pendingAction = null;
        notice = choice == 'cancel' ? uiText("Действие отменено") : uiText("Подтверждено");
      });
      await load(silent: true);
    } catch (e) {
      if (mounted) setState(() => error = uiText("Не удалось выполнить решение: {0}", [e]));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _pill(String text, Color bg, Color fg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: fg,
          ),
        ),
      );

  ({Color bg, Color fg}) _machineColors(BuildContext context, String? status) {
    final cs = Theme.of(context).colorScheme;
    final brightness = Theme.of(context).brightness;
    return switch (status) {
      'online' => StatusTone.success.colors(brightness),
      'offline' => (bg: cs.errorContainer, fg: cs.onErrorContainer),
      _ => (bg: cs.surfaceContainerHighest, fg: cs.onSurfaceVariant),
    };
  }

  ({Color bg, Color fg}) _threadColors(BuildContext context, String? status) {
    final cs = Theme.of(context).colorScheme;
    final brightness = Theme.of(context).brightness;
    return switch (status) {
      'running' => (bg: cs.primaryContainer, fg: cs.onPrimaryContainer),
      'waiting_decision' => StatusTone.warning.colors(brightness),
      'settled' => StatusTone.success.colors(brightness),
      _ => (bg: cs.surfaceContainerHighest, fg: cs.onSurfaceVariant),
    };
  }

  Widget _runBadge(BuildContext context, String? status) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final colors = switch (status) {
      'done' || 'ok' || 'completed' => StatusTone.success.colors(theme.brightness),
      'interrupted' => StatusTone.warning.colors(theme.brightness),
      'running' => (bg: cs.primaryContainer, fg: cs.onPrimaryContainer),
      'failed' || 'error' => (bg: cs.errorContainer, fg: cs.onErrorContainer),
      _ => (bg: cs.secondaryContainer, fg: cs.onSecondaryContainer),
    };
    return _pill(_runStatusLabel(status), colors.bg, colors.fg);
  }

  Widget _buildBanners(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_announceError != null)
          Text(_announceError!, style: TextStyle(color: cs.error)),
        if (loading || busy) const LinearProgressIndicator(),
        if (error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: cs.errorContainer.withOpacity(0.65),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      error!,
                      style:
                          TextStyle(fontSize: 13, color: cs.onErrorContainer),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, size: 16),
                    onPressed: () => setState(() => error = null),
                  ),
                ],
              ),
            ),
          ),
        if (notice != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withOpacity(0.55),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      notice!,
                      style:
                          TextStyle(fontSize: 13, color: cs.onPrimaryContainer),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close, size: 16),
                    onPressed: () => setState(() => notice = null),
                  ),
                ],
              ),
            ),
          ),
        if (pendingAction case final act?)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Card(
              color: cs.secondaryContainer.withOpacity(0.5),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.shield_outlined,
                            size: 18, color: cs.primary),
                        const SizedBox(width: 8),
                         Expanded(
                          child: Text(
                            uiText("Требуется подтверждение"),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(act.text, style: const TextStyle(fontSize: 13)),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed:
                              busy ? null : () => _decidePendingAction('once'),
                          icon: const Icon(Icons.check, size: 16),
                          label: Text(uiText("Подтвердить")),
                        ),
                        if (act.canAlways)
                          OutlinedButton(
                            onPressed: busy ? null : () => _decidePendingAction('always'),
                            child: Text(uiText("Разрешить для этой папки и модели")),
                          ),
                        OutlinedButton(
                          onPressed: busy
                              ? null
                              : () => _decidePendingAction('cancel'),
                          child: Text(uiText("Отмена")),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _workspaceToolbar(BuildContext context, {required bool wide}) {
    final theme = Theme.of(context);
    final showProjects = section == _WorkspaceSection.projects;
    final accent = theme.filledButtonTheme.style?.backgroundColor?.resolve({});
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        if (locks.isNotEmpty)
          Tooltip(
            message: uiText("Активные блокировки папок"),
            child: Text('${locks.length}',
                style: theme.textTheme.labelMedium
                    ?.copyWith(fontFamily: plexMono)),
          ),
        if (locks.isNotEmpty) const SizedBox(width: 4),
        if (locks.isNotEmpty) const Icon(Icons.lock_outline, size: 16),
        IconButton(
          tooltip: uiText("Обновить"),
          onPressed: loading || busy ? null : () => load(),
          icon: const Icon(Icons.refresh),
        ),
        const SizedBox(width: 8),
        Flexible(
            child: FilledButton.icon(
          onPressed: busy
              ? null
              : showProjects
                  ? _createProject
                  : () => _upsertMachine(),
          icon: const Icon(Icons.add, size: 20),
          label: Text(showProjects ? uiText("Добавить проект") : uiText("Добавить машину")),
        )),
      ],
    );
    final tabs = DefaultTabController(
      key: ValueKey(section),
      length: 2,
      initialIndex: section.index,
      child: TabBar(
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        indicatorColor: accent,
        dividerHeight: wide ? 0 : null,
        labelColor: theme.colorScheme.onSurface,
        unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
        labelPadding: const EdgeInsets.symmetric(horizontal: 12),
        onTap: (index) {
          final next = _WorkspaceSection.values[index];
          if (next != section) setState(() => section = next);
        },
        tabs: [
          Tab(text: uiText("Проекты ({0})", [projects.length])),
          Tab(text: uiText("Машины ({0})", [machines.length])),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: wide
          ? [
              Row(children: [
                Expanded(child: tabs),
                const SizedBox(width: 8),
                actions
              ]),
              const Divider(height: 1),
            ]
          : [actions, tabs],
    );
  }

  Widget _catalog(BuildContext context, {required bool wide}) => Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Text(uiText("Каталог проектов"),
                    style: Theme.of(context).textTheme.titleSmall),
              ),
              const Divider(height: 1),
            ],
            Expanded(child: _buildProjectsList(context, wide: wide)),
          ],
        ),
      );

  Widget _buildProjectsList(BuildContext context, {required bool wide}) {
    final cs = Theme.of(context).colorScheme;
    if (projects.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            loading
                ? uiText("Загрузка проектов…")
                : uiText("Проектов пока нет. Нажмите «Добавить проект», чтобы создать первый."),
            textAlign: TextAlign.center,
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
        ),
      );
    }
    return ListView.separated(
      primary: false,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
      itemCount: projects.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        final p = projects[index];
        final pid = '${p['id'] ?? ''}';
        final name = (p['name'] as String?) ?? pid;
        final goal = (p['goal'] as String?)?.trim() ?? '';
        final bindings = (p['bindings'] as Map?) ?? const {};
        final activeCount = (p['active_threads'] as int?) ?? 0;
        final totalCount = (p['thread_count'] as int?) ?? 0;
        final openDec = ((p['open_decisions'] as List?) ?? const [])
            .where((d) => d is Map && d['resolved'] != true)
            .length;
        final isSelected = wide && pid == selectedProjectId;
        final hasLock = locks.any((l) => l['project_id'] == pid);

        return Card(
          margin: EdgeInsets.zero,
          color: isSelected ? cs.surfaceContainerHigh : null,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(6),
            side:
                BorderSide(color: isSelected ? cs.primary : cs.outlineVariant),
          ),
          child: InkWell(
            onTap: () => _selectProject(pid),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.folder_outlined, size: 18, color: cs.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          name,
                          style: Theme.of(context).textTheme.titleMedium,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (hasLock)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Icon(Icons.lock_clock,
                              size: 16, color: cs.tertiary),
                        ),
                      if (!wide)
                        Icon(Icons.chevron_right,
                            size: 20, color: cs.onSurfaceVariant),
                    ],
                  ),
                  if (goal.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      goal,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      Text(
                          uiText("Чатов: {0}/{1} · Папок: {2}", [activeCount, totalCount, bindings.values.expand(_bindingPaths).length]),
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant)),
                      if (openDec > 0)
                        _pill(uiText("Решений: {0}", [openDec]), cs.tertiaryContainer,
                            cs.onTertiaryContainer),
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

  Widget _buildMachinesList(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (machines.isEmpty) {
      return Center(
          child: Text(loading ? uiText("Загрузка машин…") : uiText("Машин пока нет.")));
    }
    return ListView.separated(
      primary: false,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
      itemCount: machines.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        final m = machines[index];
        final mid = '${m['id'] ?? ''}';
        final label = (m['label'] as String?) ?? mid;
        final status = m['status'] as String?;
        final kind = (m['kind'] as String?) ?? 'remote';
        final isServer =
            m['is_server'] == true || mid == 'main' || kind == 'local';
        final host = (m['host'] as String?) ?? '';
        final hostname = (m['hostname'] as String?) ?? '';
        final isThisDevice = mid == _announcedMachineId;
        final detail = (m['status_detail'] as String?) ?? '';
        final colors = _machineColors(context, status);
        return Card(
          key: ValueKey(mid),
          margin: EdgeInsets.zero,
          shape: isThisDevice
              ? RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: cs.primary.withOpacity(0.65)),
                )
              : null,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isThisDevice
                          ? Icons.laptop_windows_outlined
                          : (isServer
                              ? Icons.computer_outlined
                              : Icons.dns_outlined),
                      size: 18,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            label,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (isThisDevice)
                            _pill(uiText("Это устройство"), cs.primaryContainer,
                                cs.onPrimaryContainer),
                          if (isServer)
                            _pill(uiText("Сервер"), cs.secondaryContainer,
                                cs.onSecondaryContainer),
                          _pill(mid, cs.surfaceContainerHighest,
                              cs.onSurfaceVariant),
                          _pill(_machineStatusLabel(status), colors.bg,
                              colors.fg),
                        ],
                      ),
                    ),
                  ],
                ),
                if (hostname.isNotEmpty ||
                    host.isNotEmpty ||
                    detail.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (hostname.isNotEmpty) hostname,
                      if (host.isNotEmpty) host,
                      if (detail.isNotEmpty) detail,
                    ].join(' · '),
                    style: TextStyle(
                      fontFamily: host.isNotEmpty ? plexMono : null,
                      fontSize: 12,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (!isServer)
                      OutlinedButton.icon(
                        onPressed: busy ? null : () => _checkMachine(mid),
                        icon: const Icon(Icons.network_check, size: 16),
                        label: Text(uiText("Проверить")),
                      ),
                    TextButton.icon(
                      onPressed: busy ? null : () => _upsertMachine(m),
                      icon: const Icon(Icons.edit_outlined, size: 16),
                      label: Text(isServer ? uiText("Переименовать") : uiText("Изменить")),
                    ),
                    if (!isServer)
                      TextButton.icon(
                        style: TextButton.styleFrom(foregroundColor: cs.error),
                        onPressed: busy ? null : () => _deleteMachine(m),
                        icon: const Icon(Icons.delete_outline, size: 16),
                        label: Text(uiText("Удалить")),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildProjectDetail(BuildContext context, Json project,
      {required bool wide}) {
    final cs = Theme.of(context).colorScheme;
    final pid = '${project['id'] ?? ''}';
    final name = (project['name'] as String?) ?? pid;
    final goal = (project['goal'] as String?)?.trim() ?? '';
    final nextStep = project['next_step'];
    final nextStepText =
        nextStep is Map ? (nextStep['text'] as String? ?? '') : '';
    final bindings = (project['bindings'] as Map?) ?? const {};
    final folders = [
      for (final entry in bindings.entries)
        for (final path in _bindingPaths(entry.value))
          (machine: entry.key as String, path: path),
    ];
    final openDecisions = ((project['open_decisions'] as List?) ?? const [])
        .whereType<Map>()
        .where((d) => d['resolved'] != true)
        .toList();
    final projThreads = threads.where((t) => t['project_id'] == pid).toList();

    final theme = Theme.of(context);
    final projectContext = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (goal.isNotEmpty || nextStepText.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(bottom: 16),
            color: cs.surface,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (goal.isNotEmpty) ...[
                    Text(uiText("Цель"),
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurfaceVariant)),
                    const SizedBox(height: 2),
                    Text(goal),
                  ],
                  if (goal.isNotEmpty && nextStepText.isNotEmpty)
                    const SizedBox(height: 10),
                  if (nextStepText.isNotEmpty) ...[
                    Text(uiText("Следующий шаг"),
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: cs.primary)),
                    const SizedBox(height: 2),
                    Text(nextStepText),
                  ],
                ],
              ),
            ),
          ),
        ListTile(
          leading: const Icon(Icons.edit_note),
          title: Text(uiText("План проекта")),
          onTap: busy ? null : () => _editProjectPlan(project),
        ),
        Text(uiText("Привязки папок ({0})", [folders.length]),
            style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 6),
        if (bindings.isEmpty)
          Text(uiText("Папки ещё не привязаны."),
              style: TextStyle(color: cs.onSurfaceVariant))
        else
          Card(
            margin: EdgeInsets.zero,
            color: cs.surface,
            child: Column(
              children: [
                for (final folder in folders)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.folder_copy_outlined, size: 18),
                    title: Text(
                        _machineSummaryById(
                          machines,
                          folder.machine,
                          currentMachineId: _resolveCurrentMachineId(),
                          localHostname: _hostName,
                        ),
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    trailing: PopupMenuButton<String>(tooltip:uiText("Действия с папкой"),enabled:!busy,
                      itemBuilder: (_) =>  [
                        PopupMenuItem(value:'edit',child:Text(uiText("Изменить папку"))),
                        PopupMenuItem(value:'remove',child:Text(uiText("Удалить привязку")))],
                      onSelected:(action) {
                        if(action=='edit') {
                          _bindFolder(project, machine: folder.machine, originalPath: folder.path);
                        } else {
                          _unbindFolder(project, folder.machine, folder.path);
                        }
                      }),
                    subtitle: Text(
                      folder.path,
                      style:
                          const TextStyle(fontFamily: plexMono, fontSize: 12),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        if (openDecisions.isNotEmpty) ...[
          Text(uiText("Открытые решения ({0})", [openDecisions.length]),
              style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 6),
          for (final d in openDecisions)
            Card(
              margin: const EdgeInsets.only(bottom: 6),
              child: ListTile(
                dense: true,
                leading: Icon(Icons.help_outline, size: 18, color: cs.tertiary),
                title: Text('${d['text'] ?? ''}'),
                subtitle: TextButton(
                  onPressed: () => showProjectNotes(context, api, project, decision: d['id'] as String),
                  child: Text(uiText("Связать с заметкой")),
                ),
                trailing: TextButton(
                  onPressed: busy
                      ? null
                      : () => _resolveDecision(pid, '${d['id'] ?? ''}'),
                  child: Text(uiText("Решено")),
                ),
              ),
            ),
          const SizedBox(height: 8),
        ],
      ],
    );
    final conversations = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(uiText("Чаты проекта ({0})", [projThreads.length]),
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        if (projThreads.isEmpty)
          Text(uiText("Чатов пока нет — нажмите «Новый чат»."),
              style: TextStyle(color: cs.onSurfaceVariant))
        else
          for (final t in projThreads) _buildThreadCard(context, t),
      ],
    );

    return LayoutBuilder(builder: (context, constraints) {
      final split = constraints.maxWidth >= 740;
      return ListView(
        primary: false,
        padding: EdgeInsets.all(wide ? 20 : 16),
        children: [
          if (wide) ...[
            Row(children: [
              Icon(Icons.folder_outlined, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(child: Text(name, style: theme.textTheme.headlineSmall)),
            ]),
            const SizedBox(height: 12),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: busy || bindings.isEmpty ? null : () => setState(() => draftProjectId = pid),
                icon: const Icon(Icons.add_comment_outlined, size: 18),
                label: Text(uiText("Новый чат")),
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : () => _resumeProject(pid),
                icon: const Icon(Icons.play_circle_outline, size: 18),
                label: Text(uiText("Где остановились?")),
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : () => _bindFolder(project),
                icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                label: Text(uiText("Папка")),
              ),
              OutlinedButton.icon(
                onPressed: busy ? null : () => showProjectNotes(context, api, project),
                icon: const Icon(Icons.note_alt_outlined, size: 18),
                label: Text(uiText("Заметки")),
              ),
            ],
          ),
          const Divider(height: 32),
          if (split)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: conversations),
                const SizedBox(width: 20),
                Expanded(flex: 2, child: projectContext),
              ],
            )
          else ...[
            conversations,
            const Divider(height: 32),
            projectContext,
          ],
        ],
      );
    });
  }

  Widget _buildThreadCard(BuildContext context, Json t) {
    final cs = Theme.of(context).colorScheme;
    final tid = '${t['id'] ?? ''}';
    final title = (t['title'] as String?) ?? tid;
    final status = t['status'] as String?;
    final machLabel =
        (t['machine_label'] as String?) ?? (t['machine_id'] as String?) ?? '';
    final machStatus = t['machine_status'] as String?;
    final modelId = (t['model_id'] as String?) ?? '';
    final lockedOther = t['locked_by_other'] == true;
    final runs = (t['runs'] as List?) ?? const [];
    final msgs = (t['messages'] as List?) ?? const [];
    final tColors = _threadColors(context, status);
    final mColors = _machineColors(context, machStatus);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: cs.surface,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openThread(tid, projectId: t['project_id'] as String?),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  Icon(Icons.chevron_right,
                      size: 20, color: cs.onSurfaceVariant),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  _pill(_threadStatusLabel(status), tColors.bg, tColors.fg),
                  if (machLabel.isNotEmpty)
                    _pill('$machLabel · ${_machineStatusLabel(machStatus)}',
                        mColors.bg, mColors.fg),
                  if (modelId.isNotEmpty)
                    _pill(modelId, cs.secondaryContainer,
                        cs.onSecondaryContainer),
                  if (lockedOther)
                    _pill(
                        uiText("Папка занята"), cs.errorContainer, cs.onErrorContainer),
                  _pill(uiText("Сообщ.: {0} · Запусков: {1}", [msgs.length, runs.length]),
                      cs.surfaceContainerHighest, cs.onSurfaceVariant),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _threadMessage(String tid, Map msg) {
    final source = messageSource(msg, uiText("Ассистент"));
    final origin = msg['origin'];
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                ChatAuthor(source, metadata: msg['source']),
                if (origin is String && origin.isNotEmpty && origin != 'core')
                  Text('· $origin', style: Theme.of(context).textTheme.labelSmall),
              ]),
            ),
            IconButton(
              tooltip: uiText("Копировать текст"),
              icon: const Icon(Icons.copy_outlined, size: 16),
              onPressed: () => Clipboard.setData(ClipboardData(text: source.text)),
            ),
          ]),
          const SizedBox(height: 4),
          ChatMessageText(source.text,
            useChatMarkers: msg['role'] == 'assistant' || msg['role'] == 'system',
            openProjectFile: (name) => showDialog(
              context: context, builder: (_) => ProjectFiles(api, tid, initialFile: name)),
          ),
        ]),
      ),
    );
  }

  Widget _buildThreadWorkspace(BuildContext context, Json thread,
      {required bool wide}) {
    final cs = Theme.of(context).colorScheme;
    final tid = '${thread['id'] ?? ''}';
    final title = (thread['title'] as String?) ?? tid;
    final status = thread['status'] as String?;
    final machLabel = (thread['machine_label'] as String?) ??
        (thread['machine_id'] as String?) ??
        '';
    final machStatus = thread['machine_status'] as String?;
    final folder = (thread['folder_path'] as String?) ?? '';
    final modelId = (thread['model_id'] as String?) ?? '';
    final lockedOther = thread['locked_by_other'] == true;
    final lock = thread['folder_lock'];
    final msgs =
        ((thread['messages'] as List?) ?? const []).whereType<Map>().toList();
    final runs = ((thread['runs'] as List?) ?? const [])
        .whereType<Map>()
        .toList()
        .reversed
        .toList();
    final tColors = _threadColors(context, status);
    final mColors = _machineColors(context, machStatus);
    final machineOffline = machStatus == 'offline';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Row(
              children: [
                TextButton.icon(
                  onPressed: () => setState(() {
                    selectedThreadId = null;
                    threadDetail = null;
                    pendingAction = null;
                  }),
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: Text((thread['project_name'] as String?) ?? uiText("Проект")),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: uiText("Обновить чат"),
                  onPressed: () => _refreshThread(tid),
                  icon: const Icon(Icons.refresh, size: 20),
                ),
              ],
            ),
          ),
        if (!_canSendTurn(thread))
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(machineOffline ? uiText("Машина «{0}» не в сети", [machLabel])
                : uiText("На машине «{0}» нет исполнителя разработки", [machLabel])),
          ),
        if (wide) const Divider(height: 1),
        Expanded(
          child: ListView(
            primary: false,
            padding:
                EdgeInsets.fromLTRB(wide ? 20 : 16, 16, wide ? 20 : 16, 16),
            children: [
              Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          _pill(_threadStatusLabel(status), tColors.bg,
                              tColors.fg),
                          if (machLabel.isNotEmpty)
                            _pill(
                                '$machLabel · ${_machineStatusLabel(machStatus)}',
                                mColors.bg,
                                mColors.fg),
                          _pill(
                            uiText("Модель: {0}", [modelId.isEmpty ? uiText("по умолчанию") : modelId]),
                            cs.secondaryContainer,
                            cs.onSecondaryContainer,
                          ),
                        ],
                      ),
                      if (folder.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          folder,
                          style: TextStyle(
                            fontFamily: plexMono,
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                      if (lockedOther && lock is Map) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: cs.errorContainer.withOpacity(0.55),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            uiText("Папка сейчас занята чатом «{0}». Запись заблокирована до завершения.", [lock['thread_title'] ?? lock['thread_id']]),
                            style: TextStyle(
                                fontSize: 12.5, color: cs.onErrorContainer),
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(onPressed:()=>_command('/files',thread),
                            icon:const Icon(Icons.folder_open),label: Text(uiText("Файлы и изменения"))),
                          if (thread['effort_available']==true) OutlinedButton(
                            onPressed:status=='running'?null:()=>_command('/effort',thread),
                            child:Text('Effort · ${(thread['effort'] ?? '').isEmpty ? uiText('по умолчанию') : thread['effort']}')),
                          if (_commands(thread).containsKey('/stop')) OutlinedButton(
                            onPressed:()=>_command('/stop',thread), child: Text(uiText("Остановить"))),
                          FilledButton.icon(
                            onPressed: busy || machineOffline || lockedOther
                                ? null
                                : () => _runThreadTask(thread),
                            icon:
                                const Icon(Icons.play_arrow_rounded, size: 18),
                            label: Text(uiText("Запустить задачу")),
                          ),
                          OutlinedButton.icon(
                            onPressed:
                                busy ? null : () => _changeThreadModel(thread),
                            icon: const Icon(Icons.hub_outlined, size: 17),
                            label: Text(uiText("Машина и модель")),
                          ),
                        ],
                      ),
                      if (runs.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text(uiText("Запуски ({0})", [runs.length]),
                            style: Theme.of(context).textTheme.titleSmall),
                        const SizedBox(height: 6),
                        for (final r in runs.take(8))
                          Card(
                            margin: const EdgeInsets.only(bottom: 6),
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      _runBadge(
                                          context, r['status'] as String?),
                                      if ((r['model_id'] as String? ?? '')
                                          .isNotEmpty)
                                        _pill(
                                          r['model_id'] as String,
                                          cs.surfaceContainerHighest,
                                          cs.onSurfaceVariant,
                                        ),
                                      if((r['effort'] ?? '') != '') Text('Effort · ${r['effort']}'),
                                      Text(
                                        '${r['task'] ?? ''}',
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600),
                                      ),
                                    ],
                                  ),
                                  if ((r['summary'] as String? ?? '')
                                      .isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      r['summary'] as String,
                                      style: TextStyle(
                                          fontSize: 13,
                                          color: cs.onSurfaceVariant),
                                    ),
                                  ],
                                  if (r['changed_files'] is List &&
                                      (r['changed_files'] as List)
                                          .isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      children: [
                                        for (final f
                                            in (r['changed_files'] as List)
                                                .take(12))
                                          _pill(
                                            '$f',
                                            cs.surfaceContainerHighest,
                                            cs.onSurfaceVariant,
                                          ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                      ],
                      const SizedBox(height: 16),
                      Text(uiText("Сообщения чата ({0})", [msgs.length]),
                          style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 6),
                      if (msgs.isEmpty)
                        Text(uiText("Сообщений пока нет."),
                            style: TextStyle(color: cs.onSurfaceVariant))
                      else
                        for (final msg in msgs) _threadMessage(tid, msg),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        ValueListenableBuilder<TextEditingValue>(valueListenable: _msgCtrl, builder: (_,v,child) {
          if (!v.text.startsWith('/')) return const SizedBox.shrink();
          return Wrap(children: [
            for(final e in _commands(thread).entries.where((e)=>e.key.startsWith(v.text)))
              ActionChip(label:Text('${e.key} · ${e.value}'), onPressed: (){
                _msgCtrl.clear(); _command(e.key,thread);
              }),
          ]);
        }),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Row(
            children: [
              Expanded(
                child: ChatDraftField(controller: _msgCtrl, focusNode: _messageFocus, readOnly: busy),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                style: Theme.of(context).filledButtonTheme.style,
                tooltip: uiText("Отправить в чат проекта"),
                onPressed: busy || !_canSendTurn(thread) ? null : () => _sendThreadMessage(tid),
                icon: const Icon(Icons.send, size: 18),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _selectProject(String id) => setState(() {
        selectedProjectId = id;
        selectedThreadId = null;
        threadDetail = null;
        resumeInfo = null;
        pendingAction = null;
      });

  Widget _projectPanel(Widget child) =>
      Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: child);

  Widget _workspaceOverview(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      primary: false,
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(uiText("Рабочее пространство"), style: theme.textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(
                  loading && projects.isEmpty && machines.isEmpty
                      ? uiText("Загрузка рабочего пространства…")
                      : uiText("Проекты: {0} · Машины: {1}", [projects.length, machines.length]),
                ),
              ],
            ),
          ),
        ),
        for (final project in projects.take(3))
          Card(
            margin: const EdgeInsets.only(top: 12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${project['name'] ?? project['id']}',
                      style: theme.textTheme.titleMedium),
                  if (project['goal'] case final String goal
                      when goal.trim().isNotEmpty)
                    Text(goal, maxLines: 3, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.arrow_forward, size: 18),
                    onPressed: () => _selectProject('${project['id']}'),
                    label: Text(uiText("Открыть проект")),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) =>
            _buildWorkspace(context, wide: constraints.maxWidth >= 820),
      );

  Widget _buildWorkspace(BuildContext context, {required bool wide}) {
    final selectedProject = selectedProjectId == null
        ? null
        : projects.cast<Json?>().firstWhere(
              (p) => p?['id'] == selectedProjectId,
              orElse: () => null,
            );
    final activeThread = threadDetail ??
        (selectedThreadId == null
            ? null
            : threads.cast<Json?>().firstWhere(
                  (t) => t?['id'] == selectedThreadId,
                  orElse: () => null,
                ));

    if (selectedProject != null && draftProjectId == selectedProject['id']) {
      return _NewThreadComposer(
        key: ValueKey(draftProjectId),
        project: selectedProject,
        machines: machines,
        serverModels: modelIds,
        api: api,
        onCancel: () => setState(() => draftProjectId = null),
        onCreated: (snapshot) {
          final thread = Json.from(snapshot['thread'] as Map);
          setState(() {
            _applySnapshot(snapshot);
            draftProjectId = null;
            selectedThreadId = thread['id'] as String;
            threadDetail = thread;
            _msgCtrl.clear();
            error = null;
            notice = null;
            _applyTurnResult(snapshot);
          });
        },
      );
    }

    final inThread = activeThread != null;
    final inProject = selectedProject != null;
    final showMachines = section == _WorkspaceSection.machines;
    if (wide || showMachines || (!inThread && !inProject)) {
      final catalog = _catalog(context, wide: wide);
      return Column(
        children: [
          _buildBanners(context),
          Expanded(
            child: Padding(
              padding:
                  EdgeInsets.fromLTRB(wide ? 24 : 12, 12, wide ? 24 : 12, 12),
              child: Column(
                children: [
                  _workspaceToolbar(context, wide: wide),
                  const SizedBox(height: 12),
                  Expanded(
                    child: showMachines
                        ? _projectPanel(_buildMachinesList(context))
                        : !wide
                            ? catalog
                            : Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  SizedBox(
                                    width: 280,
                                    child: catalog,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: inThread
                                        ? _projectPanel(_buildThreadWorkspace(
                                            context, activeThread, wide: true))
                                        : inProject
                                            ? _projectPanel(_buildProjectDetail(
                                                context, selectedProject,
                                                wide: true))
                                            : _workspaceOverview(context),
                                  ),
                                ],
                              ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    final barTitle = inThread
        ? ((activeThread['title'] as String?) ?? '${activeThread['id']}')
        : ((selectedProject!['name'] as String?) ?? '${selectedProject['id']}');

    return PopScope(
      canPop: !widget.active,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        setState(() {
          if (inThread) {
            selectedThreadId = null;
            threadDetail = null;
            pendingAction = null;
          } else {
            selectedProjectId = null;
            resumeInfo = null;
            pendingAction = null;
          }
        });
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
            child: Row(
              children: [
                IconButton(
                  tooltip: uiText("Назад"),
                  onPressed: () => setState(() {
                    if (inThread) {
                      selectedThreadId = null;
                      threadDetail = null;
                      pendingAction = null;
                    } else {
                      selectedProjectId = null;
                      resumeInfo = null;
                      pendingAction = null;
                    }
                  }),
                  icon: const Icon(Icons.arrow_back),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    barTitle,
                    style: Theme.of(context).textTheme.titleLarge,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: uiText("Обновить"),
                  onPressed: loading || busy
                      ? null
                      : () => inThread
                          ? _refreshThread('${activeThread['id']}')
                          : load(),
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          _buildBanners(context),
          Expanded(
            child: inThread
                ? _buildThreadWorkspace(context, activeThread, wide: false)
                : _buildProjectDetail(context, selectedProject!, wide: false),
          ),
        ],
      ),
    );
  }
}

class _ProjectCreateDialog extends StatefulWidget {
  const _ProjectCreateDialog({
    required this.machines,
    this.currentMachineId,
    this.localHostname = '',
    this.pickDirectory,
  });

  final List<Json> machines;
  final String? currentMachineId;
  final String localHostname;
  final DirectoryPicker? pickDirectory;

  @override
  State<_ProjectCreateDialog> createState() => _ProjectCreateDialogState();
}

class _ProjectCreateDialogState extends State<_ProjectCreateDialog> {
  final nameCtrl = TextEditingController();
  final pathCtrl = TextEditingController();
  final goalCtrl = TextEditingController();
  late String machineId;

  bool _picking = false;
  bool _pickedLocally = false;
  bool _nameAutoSuggested = false;
  String _lastSuggestedName = '';
  String _lastPickedPath = '';
  String? _pickerError;

  @override
  void initState() {
    super.initState();
    final cur = widget.currentMachineId?.trim() ?? '';
    if (cur.isNotEmpty) {
      machineId = cur;
    } else if (widget.machines.isNotEmpty) {
      machineId = '${widget.machines.first['id'] ?? 'main'}';
    } else {
      machineId = 'main';
    }
  }

  @override
  void dispose() {
    nameCtrl.dispose();
    pathCtrl.dispose();
    goalCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFolder() async {
    final picker = widget.pickDirectory;
    if (picker == null || widget.currentMachineId == null || _picking) return;
    setState(() {
      _picking = true;
      _pickerError = null;
    });
    String? initialDir;
    final curPath = pathCtrl.text.trim();
    if (curPath.isNotEmpty &&
        (widget.currentMachineId == null ||
            machineId == widget.currentMachineId)) {
      try {
        if (Directory(curPath).existsSync()) {
          initialDir = curPath;
        }
      } catch (_) {}
    }
    try {
      final picked = await picker(
        dialogTitle: uiText("Выберите папку проекта"),
        initialDirectory: initialDir,
      );
      if (!mounted || picked == null) return;
      final cleanPath = picked.trim();
      if (cleanPath.isEmpty) return;
      final suggested = suggestProjectNameFromPath(cleanPath);
      setState(() {
        pathCtrl.text = cleanPath;
        _lastPickedPath = cleanPath;
        _pickedLocally = true;
        _pickerError = null;
        final curMachine = widget.currentMachineId?.trim() ?? '';
        if (curMachine.isNotEmpty) {
          machineId = curMachine;
        }
        final currentName = nameCtrl.text.trim();
        if (suggested.isNotEmpty &&
            (currentName.isEmpty || currentName == _lastSuggestedName)) {
          nameCtrl.text = suggested;
          _lastSuggestedName = suggested;
          _nameAutoSuggested = true;
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() => _pickerError = uiText("Не удалось открыть проводник: {0}", [uiError(e)]));
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final curMachine = widget.currentMachineId?.trim() ?? '';
    final ids = <String>[
      for (final m in widget.machines)
        if ('${m['id'] ?? ''}'.trim().isNotEmpty) '${m['id']}'.trim(),
    ];
    if (curMachine.isNotEmpty && !ids.contains(curMachine)) {
      ids.insert(0, curMachine);
    }
    if (!ids.contains(machineId)) ids.insert(0, machineId);

    final hasLocalPicker = widget.pickDirectory != null && curMachine.isNotEmpty;
    final isRemoteMachine =
        curMachine.isNotEmpty && machineId != curMachine;
    final selectedSummary = _machineSummaryById(
      widget.machines,
      machineId,
      currentMachineId: curMachine.isNotEmpty ? curMachine : null,
      localHostname: widget.localHostname,
    );
    final currentSummary = curMachine.isNotEmpty
        ? _machineSummaryById(
            widget.machines,
            curMachine,
            currentMachineId: curMachine,
            localHostname: widget.localHostname,
          )
        : (widget.localHostname.isNotEmpty
            ? widget.localHostname
            : uiText("текущий компьютер"));
    final hasPath = pathCtrl.text.trim().isNotEmpty;

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(uiText("Добавить проект")),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hasLocalPicker) ...[
                FilledButton.tonalIcon(
                  onPressed: _picking ? null : _pickFolder,
                  icon: const Icon(Icons.folder_open_outlined, size: 18),
                  label: Text(
                    _picking ? uiText("Открываем проводник…") : uiText("Выбрать папку"),
                  ),
                ),
                if (_pickerError != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _pickerError!,
                    style: TextStyle(fontSize: 12, color: cs.error),
                  ),
                ],
                const SizedBox(height: 10),
              ],
              TextField(
                controller: pathCtrl,
                decoration: InputDecoration(
                  labelText: isRemoteMachine
                      ? uiText("Путь на другой машине")
                      : uiText("Путь к папке (опционально)"),
                  hintText: isRemoteMachine
                      ? uiText("Введите вручную: D:\\work\\repo или /work/repo")
                      : r'D:\work\repo',
                ),
                onChanged: (v) {
                  setState(() {
                    if (_pickedLocally && v.trim() != _lastPickedPath) {
                      _pickedLocally = false;
                    }
                  });
                },
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: machineId,
                isExpanded: true,
                decoration: InputDecoration(labelText: uiText("Машина")),
                items: [
                  for (final id in ids)
                    DropdownMenuItem(
                      value: id,
                      child: Text(
                        _machineSummaryById(
                          widget.machines,
                          id,
                          currentMachineId:
                              curMachine.isNotEmpty ? curMachine : null,
                          localHostname: widget.localHostname,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() {
                  machineId = v ?? machineId;
                  if (curMachine.isNotEmpty && machineId != curMachine) {
                    _pickedLocally = false;
                  }
                }),
              ),
              const SizedBox(height: 8),
              if (_pickedLocally && hasPath)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer.withOpacity(0.45),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.laptop_windows_outlined,
                          size: 16, color: cs.onPrimaryContainer),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          uiText("Папка привязана к машине: {0}", [selectedSummary]),
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onPrimaryContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else if (hasPath)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withOpacity(0.65),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        isRemoteMachine
                            ? Icons.dns_outlined
                            : Icons.computer_outlined,
                        size: 16,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          isRemoteMachine
                              ? uiText("Ручной путь · привязка к машине: {0}", [selectedSummary])
                              : uiText("Привязка к машине: {0}", [selectedSummary]),
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else if (hasLocalPicker)
                Text(
                  isRemoteMachine
                      ? uiText("Для другой машины введите путь вручную. Кнопка «Выбрать папку» откроет проводник на «{0}».", [currentSummary])
                      : uiText("«Выбрать папку» откроет проводник на этом компьютере ({0}). Для другой машины выберите её выше и введите путь вручную.", [currentSummary]),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              const SizedBox(height: 10),
              TextField(
                controller: nameCtrl,
                autofocus: !hasLocalPicker,
                decoration: InputDecoration(
                  labelText: uiText("Название проекта"),
                  hintText: uiText("например: Apogeus"),
                  helperText: _nameAutoSuggested
                      ? uiText("Предложено по имени папки — можно изменить")
                      : null,
                ),
                onChanged: (v) {
                  setState(() {
                    if (_nameAutoSuggested &&
                        v.trim() != _lastSuggestedName) {
                      _nameAutoSuggested = false;
                    }
                  });
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: goalCtrl,
                minLines: 2,
                maxLines: 4,
                decoration: InputDecoration(
                  labelText: uiText("Цель (опционально)"),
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
          onPressed: nameCtrl.text.trim().isEmpty
              ? null
              : () {
                  final n = nameCtrl.text.trim();
                  if (n.isEmpty) return;
                  Navigator.pop<Json>(context, {
                    'name': n,
                    if (pathCtrl.text.trim().isNotEmpty)
                      'path': pathCtrl.text.trim(),
                    'machine_id': machineId,
                    'default_machine': machineId,
                    if (goalCtrl.text.trim().isNotEmpty)
                      'goal': goalCtrl.text.trim(),
                  });
                },
          child: Text(uiText("Добавить")),
        ),
      ],
    );
  }
}

class _BindFolderDialog extends StatefulWidget {
  const _BindFolderDialog({
    required this.projectId,
    required this.projectName,
    required this.machines,
    this.currentMachineId,
    this.editingMachine,
    this.originalPath,
    this.localHostname = '',
    this.pickDirectory,
  });

  final String projectId;
  final String projectName;
  final List<Json> machines;
  final String? currentMachineId;
  final String? editingMachine;
  final String? originalPath;
  final String localHostname;
  final DirectoryPicker? pickDirectory;

  @override
  State<_BindFolderDialog> createState() => _BindFolderDialogState();
}

class _BindFolderDialogState extends State<_BindFolderDialog> {
  final pathCtrl = TextEditingController();
  late String machineId;
  bool _picking = false;
  bool _pickedLocally = false;
  String _lastPickedPath = '';
  String? _pickerError;

  @override
  void initState() {
    super.initState();
    final cur = widget.currentMachineId?.trim() ?? '';
    pathCtrl.text = widget.originalPath ?? '';
    if (widget.editingMachine != null) {
      machineId=widget.editingMachine!;
    } else if (cur.isNotEmpty) {
      machineId = cur;
    } else if (widget.machines.isNotEmpty) {
      machineId = '${widget.machines.first['id'] ?? 'main'}';
    } else {
      machineId = 'main';
    }
  }

  @override
  void dispose() {
    pathCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickFolder() async {
    final picker = widget.pickDirectory;
    if (picker == null || widget.currentMachineId == null || _picking) return;
    setState(() {
      _picking = true;
      _pickerError = null;
    });
    String? initialDir;
    final curPath = pathCtrl.text.trim();
    if (curPath.isNotEmpty &&
        (widget.currentMachineId == null ||
            machineId == widget.currentMachineId)) {
      try {
        if (Directory(curPath).existsSync()) {
          initialDir = curPath;
        }
      } catch (_) {}
    }
    try {
      final picked = await picker(
        dialogTitle: uiText("Выберите папку проекта"),
        initialDirectory: initialDir,
      );
      if (!mounted || picked == null) return;
      final cleanPath = picked.trim();
      if (cleanPath.isEmpty) return;
      setState(() {
        pathCtrl.text = cleanPath;
        _lastPickedPath = cleanPath;
        _pickedLocally = true;
        _pickerError = null;
        final curMachine = widget.currentMachineId?.trim() ?? '';
        if (curMachine.isNotEmpty) {
          machineId = curMachine;
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() => _pickerError = uiText("Не удалось открыть проводник: {0}", [uiError(e)]));
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final curMachine = widget.currentMachineId?.trim() ?? '';
    final unavailable = widget.editingMachine == null &&
        !widget.machines.any((m) => m['id'] == machineId && m['status'] == 'online');
    final hasLocalPicker = widget.pickDirectory != null && curMachine.isNotEmpty &&
        widget.machines.any((m) => m['id'] == curMachine && m['status'] == 'online') &&
        (widget.editingMachine == null || machineId == curMachine);
    final isRemoteMachine =
        curMachine.isNotEmpty && machineId != curMachine;
    final selectedSummary = _machineSummaryById(
      widget.machines,
      machineId,
      currentMachineId: curMachine.isNotEmpty ? curMachine : null,
      localHostname: widget.localHostname,
    );
    final hasPath = pathCtrl.text.trim().isNotEmpty;

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text('${widget.editingMachine == null ? uiText('Привязать папку') : uiText('Изменить папку')} · ${widget.projectName}'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hasLocalPicker) ...[
                FilledButton.tonalIcon(
                  onPressed: _picking ? null : _pickFolder,
                  icon: const Icon(Icons.folder_open_outlined, size: 18),
                  label: Text(
                    _picking ? uiText("Открываем проводник…") : uiText("Выбрать папку"),
                  ),
                ),
                if (_pickerError != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _pickerError!,
                    style: TextStyle(fontSize: 12, color: cs.error),
                  ),
                ],
                const SizedBox(height: 10),
              ],
              DropdownButtonFormField<String>(
                value: machineId,
                isExpanded: true,
                decoration: InputDecoration(labelText: uiText("Машина"),
                    helperText: unavailable ? uiText("Машина сейчас недоступна") : null),
                items: [
                  for (final m in widget.machines)
                    DropdownMenuItem(
                      value: m['id'] as String,
                      child: Text(
                        [
                          _machineDisplayLabel(m, isCurrent: m['id'] == curMachine),
                          if (m['status'] != 'online') _machineStatusLabel(m['status'] as String?),
                        ].join(' · '),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: widget.editingMachine != null ? null : (v) => setState(() {
                  machineId = v ?? machineId;
                  if (curMachine.isNotEmpty && machineId != curMachine) {
                    _pickedLocally = false;
                  }
                }),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: pathCtrl,
                autofocus: !hasLocalPicker,
                decoration: InputDecoration(
                  labelText:
                      isRemoteMachine ? uiText("Путь на другой машине") : uiText("Путь к папке"),
                  hintText: uiText("D:\\work\\repo или /work/repo"),
                ),
                onChanged: (v) {
                  setState(() {
                    if (_pickedLocally && v.trim() != _lastPickedPath) {
                      _pickedLocally = false;
                    }
                  });
                },
              ),
              if (hasPath) ...[
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: _pickedLocally
                        ? cs.primaryContainer.withOpacity(0.45)
                        : cs.surfaceContainerHighest.withOpacity(0.65),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _pickedLocally
                            ? Icons.laptop_windows_outlined
                            : (isRemoteMachine
                                ? Icons.dns_outlined
                                : Icons.computer_outlined),
                        size: 16,
                        color: _pickedLocally
                            ? cs.onPrimaryContainer
                            : cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _pickedLocally
                              ? uiText("Папка привязана к машине: {0}", [selectedSummary])
                              : (isRemoteMachine
                                  ? uiText("Ручной путь · привязка к машине: {0}", [selectedSummary])
                                  : uiText("Привязка к машине: {0}", [selectedSummary])),
                          style: TextStyle(
                            fontSize: 12,
                            color: _pickedLocally
                                ? cs.onPrimaryContainer
                                : cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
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
          onPressed: pathCtrl.text.trim().isEmpty || unavailable
              ? null
              : () {
                  final p = pathCtrl.text.trim();
                  if (p.isEmpty) return;
                  Navigator.pop<Json>(context, {
                    'project_id': widget.projectId,
                    'action': 'bind',
                    if (widget.editingMachine == null) 'append': true,
                    'expected_path':widget.originalPath ?? '',
                    'machine_id': machineId,
                    'path': p,
                  });
                },
          child: Text(widget.editingMachine == null ? uiText("Привязать") : uiText("Сохранить")),
        ),
      ],
    );
  }
}

class _ProjectPlanDialog extends StatefulWidget {
  const _ProjectPlanDialog({required this.project});
  final Json project;

  @override
  State<_ProjectPlanDialog> createState() => _ProjectPlanDialogState();
}

class _ProjectPlanDialogState extends State<_ProjectPlanDialog> {
  late final TextEditingController goalCtrl;
  late final TextEditingController nextCtrl;
  final decisionCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    goalCtrl =
        TextEditingController(text: (widget.project['goal'] as String?) ?? '');
    final ns = widget.project['next_step'];
    nextCtrl = TextEditingController(
      text: ns is Map ? (ns['text'] as String? ?? '') : '',
    );
  }

  @override
  void dispose() {
    goalCtrl.dispose();
    nextCtrl.dispose();
    decisionCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(uiText("План проекта")),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: goalCtrl,
                minLines: 2,
                maxLines: 4,
                decoration: InputDecoration(labelText: uiText("Цель проекта")),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: nextCtrl,
                minLines: 1,
                maxLines: 3,
                decoration: InputDecoration(labelText: uiText("Следующий шаг")),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: decisionCtrl,
                minLines: 1,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: uiText("Добавить открытое решение (опционально)"),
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
            Navigator.pop<Json>(context, {
              'project_id': widget.project['id'],
              'action': 'notes',
              'goal': goalCtrl.text.trim(),
              'next_step': nextCtrl.text.trim(),
              if (decisionCtrl.text.trim().isNotEmpty)
                'add_decision': decisionCtrl.text.trim(),
            });
          },
          child: Text(uiText("Сохранить")),
        ),
      ],
    );
  }
}

class _MachineEditorDialog extends StatefulWidget {
  const _MachineEditorDialog({this.existing});
  final Json? existing;

  @override
  State<_MachineEditorDialog> createState() => _MachineEditorDialogState();
}

class _MachineEditorDialogState extends State<_MachineEditorDialog> {
  late final TextEditingController idCtrl;
  late final TextEditingController labelCtrl;
  late final TextEditingController hostCtrl;
  late final bool isServer;
  bool idTouched = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    final mid = (e?['id'] as String?) ?? '';
    isServer = e?['is_server'] == true || mid == 'main' || e?['kind'] == 'local';
    idCtrl = TextEditingController(text: mid);
    labelCtrl = TextEditingController(text: (e?['label'] as String?) ?? '');
    hostCtrl = TextEditingController(text: (e?['host'] as String?) ?? '');
    idTouched = e != null;
  }

  @override
  void dispose() {
    idCtrl.dispose();
    labelCtrl.dispose();
    hostCtrl.dispose();
    super.dispose();
  }

  String _slugFromLabel(String raw) {
    final s = raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    return s.length >= 2 ? s : '';
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(
        isServer
            ? uiText("Сервер Apogeus ({0})", [idCtrl.text])
            : (isEdit ? uiText("Машина «{0}»", [idCtrl.text]) : uiText("Добавить машину")),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: labelCtrl,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: uiText("Название"),
                  hintText: uiText("например: Ноутбук, Домашний сервер"),
                ),
                onChanged: (v) {
                  if (!isEdit && !idTouched) {
                    final slug = _slugFromLabel(v);
                    if (slug.isNotEmpty) {
                      idCtrl.text = slug;
                    }
                  }
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: idCtrl,
                enabled: !isEdit,
                decoration: InputDecoration(
                  labelText: uiText("ID машины (латиницей)"),
                  hintText: uiText("например: laptop, vps"),
                ),
                onChanged: (_) => idTouched = true,
              ),
              if (!isServer) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: hostCtrl,
                  decoration: InputDecoration(
                    labelText: uiText("Адрес (host, host:port или URL)"),
                    hintText: uiText("например: 192.168.1.50:22 или laptop.local"),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  uiText("Статус определяется автоматически: по открытому приложению на этой машине или по сети."),
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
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
            final id = idCtrl.text.trim().toLowerCase();
            if (id.length < 2) return;
            Navigator.pop<Json>(context, {
              'id': id,
              if (labelCtrl.text.trim().isNotEmpty)
                'label': labelCtrl.text.trim(),
              if (!isServer) 'host': hostCtrl.text.trim(),
            });
          },
          child: Text(uiText("Сохранить")),
        ),
      ],
    );
  }
}

class _NewThreadComposer extends StatefulWidget {
  const _NewThreadComposer(
      {super.key,
      required this.project,
      required this.api,
      required this.machines,
      required this.serverModels,
      required this.onCancel,
      required this.onCreated});

  final Json project;
  final ChatApi api;
  final List<Json> machines;
  final List<String> serverModels;
  final VoidCallback onCancel;
  final ValueChanged<Json> onCreated;

  @override
  State<_NewThreadComposer> createState() => _NewThreadComposerState();
}

class _NewThreadComposerState extends State<_NewThreadComposer> {
  final controller = TextEditingController();
  late final draftFocus = FocusNode(
      onKeyEvent: (_, event) => handleChatSendKey(event, controller, send));
  Json? pending;
  String? keyForSend;
  late final bindings = widget.project['bindings'] as Map? ?? {};
  late String machine = bindings.containsKey(widget.project['default_machine'])
      ? widget.project['default_machine'] as String
      : bindings.keys.first as String;
  String? folder;
  String model = '';
  bool sending = false;
  String? failure;

  @override
  void dispose() {
    draftFocus.dispose();
    controller.dispose();
    super.dispose();
  }

  Future<void> send() async {
    if (sending || controller.text.trim().isEmpty) return;
    // A lost response may follow a successful create. Replay the exact request.
    pending ??= {
      'project_id': widget.project['id'],
      'text': controller.text.trim(),
      'origin': _clientOrigin(),
      'machine_id': machine,
      if (folder != null) 'folder_path': folder,
      if (model.isNotEmpty) 'model_id': model,
    };
    keyForSend ??= widget.api.key();
    setState(() {
      sending = true;
      failure = null;
    });
    try {
      final snapshot = await widget.api
          .write('workspace/threads/start', pending!, id: keyForSend);
      if (mounted) widget.onCreated(snapshot);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        sending = false;
        failure = uiText("Не удалось открыть чат: {0}", [e]);
        if (e is ApiFailure && e.status >= 400 && e.status < 500) {
          pending = null;
          keyForSend = null;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (bindings.isEmpty) {
      return Center(
          child: TextButton(
              onPressed: widget.onCancel,
              child: Text(uiText("Выбрать папку в проекте"))));
    }
    final target = widget.machines.where((m) => m['id'] == machine).firstOrNull;
    final options = {
      '',
      ...(machine == 'main'
          ? widget.serverModels
          : List<String>.from(target?['executor_models'] ?? []))
    };
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !sending) widget.onCancel();
      },
      child: ListView(padding: const EdgeInsets.all(16), children: [
        Row(children: [
          IconButton(
              tooltip: uiText("К проекту"),
              onPressed: sending ? null : widget.onCancel,
              icon: const Icon(Icons.arrow_back)),
          Expanded(
              child: Text(uiText("Новый чат · {0}", [widget.project['name']]),
                  style: Theme.of(context).textTheme.titleLarge)),
        ]),
        DropdownButtonFormField<String>(
            value: machine,
            isExpanded: true,
            decoration: InputDecoration(labelText: uiText("Машина проекта")),
            items: [
              for (final id in bindings.keys.whereType<String>())
                DropdownMenuItem(
                    value: id,
                    child: Text(_machineSummaryById(widget.machines, id)))
            ],
            onChanged: pending != null
                ? null
                : (v) {
                    if (v != null) {
                      setState(() {
                        machine = v;
                        folder = null;
                        model = '';
                      });
                    }
                  }),
        if (_bindingPaths(bindings[machine]).length > 1)
          DropdownButtonFormField<String>(
            key: ValueKey('folder-$machine'),
            value: folder ?? bindings[machine]['path'],
            isExpanded: true,
            decoration: InputDecoration(labelText: uiText("Рабочая папка")),
            items: [for (final path in _bindingPaths(bindings[machine]))
              DropdownMenuItem(value: path, child: Text(path, overflow: TextOverflow.ellipsis))],
            onChanged: pending != null ? null : (v) => setState(() => folder = v),
          ),
        DropdownButtonFormField<String>(
            key: ValueKey(machine),
            value: options.contains(model) ? model : '',
            isExpanded: true,
            decoration: InputDecoration(labelText: uiText("Подключение модели")),
            items: [
              for (final id in options)
                DropdownMenuItem(
                    value: id, child: Text(id.isEmpty ? uiText("По умолчанию") : id))
            ],
            onChanged: pending != null
                ? null
                : (v) => setState(() => model = v ?? '')),
        const SizedBox(height: 16),
        TextField(
            controller: controller,
            focusNode: draftFocus,
            autofocus: true,
            readOnly: pending != null,
            minLines: 2,
            maxLines: 8,
            maxLength: 8000,
            decoration: InputDecoration(
                border: const OutlineInputBorder(),
                hintText: uiText("Первое сообщение в чат проекта…"))),
        if (failure != null)
          Text(failure!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
        Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: sending ? null : send,
              icon: const Icon(Icons.send),
              label: Text(failure == null ? uiText("Отправить") : uiText("Повторить")),
            )),
      ]),
    );
  }
}

class _RunTaskDialog extends StatefulWidget {
  const _RunTaskDialog({
    required this.defaultModel,
    required this.modelIds,
  });

  final String defaultModel;
  final List<String> modelIds;

  @override
  State<_RunTaskDialog> createState() => _RunTaskDialogState();
}

class _RunTaskDialogState extends State<_RunTaskDialog> {
  final taskCtrl = TextEditingController();
  late String modelId;

  @override
  void initState() {
    super.initState();
    modelId = widget.defaultModel;
  }

  @override
  void dispose() {
    taskCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final modelOptions = ['', ...widget.modelIds];
    if (!modelOptions.contains(modelId)) modelOptions.add(modelId);
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(uiText("Запустить задачу")),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: taskCtrl,
                autofocus: true,
                minLines: 3,
                maxLines: 6,
                decoration: InputDecoration(
                  labelText: uiText("Что нужно сделать"),
                  hintText: uiText("Опишите задачу для агента в папке проекта…"),
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: modelId,
                isExpanded: true,
                decoration: InputDecoration(labelText: uiText("Модель")),
                items: [
                  for (final id in modelOptions)
                    DropdownMenuItem(
                      value: id,
                      child: Text(
                        id.isEmpty ? uiText("По умолчанию") : id,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => modelId = v ?? ''),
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
        FilledButton.icon(
          onPressed: () {
            final t = taskCtrl.text.trim();
            if (t.isEmpty) return;
            Navigator.pop(context, (task: t, modelId: modelId));
          },
          icon: const Icon(Icons.play_arrow_rounded, size: 18),
          label: Text(uiText("Запустить")),
        ),
      ],
    );
  }
}

class _ModelPickerDialog extends StatefulWidget {
  const _ModelPickerDialog(
      {required this.thread,
      required this.machines,
      required this.serverModels,
      required this.currentModel,
      required this.bindings});
  final Json thread;
  final List<Json> machines;
  final List<String> serverModels;
  final String currentModel;
  final Map bindings;
  @override
  State<_ModelPickerDialog> createState() => _ModelPickerDialogState();
}

class _ModelPickerDialogState extends State<_ModelPickerDialog> {
  bool makeDefault = false;
  late String machine = widget.thread['machine_id'] as String;
  late String selected = widget.currentModel;
  late final folder =
      TextEditingController(text: widget.thread['folder_path'] as String?);
  @override
  void dispose() {
    folder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final move = machine != widget.thread['machine_id'];
    final target = widget.machines.where((m) => m['id'] == machine).firstOrNull;
    final options = {
      '',
      ...(machine == 'main'
          ? widget.serverModels
          : List<String>.from(target?['executor_models'] ?? [])),
      if (!move) widget.currentModel
    };
    return AlertDialog(
        title: Text(uiText("Машина и модель чата")),
        content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
              value: machine,
              isExpanded: true,
              decoration: InputDecoration(labelText: uiText("Машина проекта")),
              items: [
                for (final m in widget.machines)
                  DropdownMenuItem(
                      value: m['id'] as String,
                      child: Text(m['label'] ?? m['id']))
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  machine = v;
                  selected = machine == widget.thread['machine_id']
                      ? widget.currentModel
                      : '';
                  folder.text = widget.bindings[machine]?['path'] ??
                      widget.thread['folder_path'] ??
                      '';
                });
              }),
          DropdownButtonFormField<String>(
              key: ValueKey(machine),
              value: selected,
              isExpanded: true,
              decoration:
                   InputDecoration(labelText: uiText("Подключение модели")),
              items: [
                for (final id in options)
                  DropdownMenuItem(
                      value: id, child: Text(id.isEmpty ? uiText("По умолчанию") : id))
              ],
              onChanged: (v) => setState(() => selected = v ?? '')),
          if (move)
            TextField(
                controller: folder,
                readOnly: widget.bindings[machine] != null,
                decoration: InputDecoration(
                    labelText: uiText("Папка на выбранной машине"))),
          if (move)
             Text(
                uiText("История чата сохранится. Агент продолжит работу в папке на выбранной машине.")),
          if (move)
            CheckboxListTile(
                value: makeDefault,
                contentPadding: EdgeInsets.zero,
                title:
                    Text(uiText("Открывать новые чаты проекта на этой машине")),
                onChanged: (v) => setState(() => makeDefault = v ?? false)),
        ])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(uiText("Отмена"))),
          FilledButton(
              onPressed: () => Navigator.pop(context, (
                    machine: machine,
                    model: selected,
                    folder: folder.text.trim(),
                    makeDefault: makeDefault
                  )),
              child: Text(uiText("Сохранить")))
        ]);
  }
}
