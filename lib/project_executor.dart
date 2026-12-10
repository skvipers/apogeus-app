import 'ui_strings.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'chat_api.dart';

/// Pulls work only for the authenticated desktop. One journal per run makes
/// response loss recoverable without starting the same edit a second time.
class ProjectExecutor {
  ProjectExecutor(this.api, this.allow,
      {this.stateDirectory, this.runtimeDirectory, this.allowModelAction});
  final Directory? stateDirectory;
  final Directory? runtimeDirectory;
  final Future<bool> Function(String description)? allowModelAction;

  Directory get runtime =>
      runtimeDirectory ??
      Directory(path.join(
          path.dirname(Platform.resolvedExecutable), 'data', 'providers'));
  bool get fullRuntime =>
      File(path.join(runtime.path, 'python.exe')).existsSync();

  Future<Json> _worker(Json job, {bool run = false}) async {
    final dir = stateDirectory ??
        Directory(path.join(
            (await getApplicationSupportDirectory()).path, 'project-executor'));
    final home = path.join(
        dir.path, 'models', base64Url.encode(utf8.encode(api.base.origin)));
    final child = await Process.start(path.join(runtime.path, 'python.exe'),
        [path.join(runtime.path, 'desktop_models.py'), home],
        workingDirectory: runtime.path);
    if (run) {
      process = child;
      if (cancelled) await _stop(child);
    }
    try {
      final stdout = child.stdout.transform(utf8.decoder).join();
      final stderr = child.stderr.drain<void>();
      child.stdin.add(utf8.encode(jsonEncode({...job, 'binaries': binaries})));
      await child.stdin.close();
      final rc = await child.exitCode.timeout(Duration(minutes: run ? 16 : 8),
          onTimeout: () async {
        await _stop(child);
        return -1;
      });
      await stderr;
      final output = await stdout;
      if (rc != 0) {
        throw StateError(uiText("Исполнитель моделей завершился с кодом {0}.", [rc]));
      }
      final res = Json.from(jsonDecode(output) as Map);
      if (res['failed'] == true) throw StateError(res['text'].toString());
      return res;
    } finally {
      if (identical(process, child)) process = null;
    }
  }

  final ChatApi api;
  final Future<bool> Function(String project, String folder, bool readOnly)
      allow;
  bool polling = false;
  String? executing;
  bool inspecting = false;
  bool cancelled = false;
  Process? process;
  DateTime nextDiscovery = DateTime(0);
  String? executable;

  final binaries = <String, String>{};
  List<Json>? pendingCatalog;
  String scanId = '';

  static Future<File> _overrideFile(String kind) async => File(path.join(
      (await getApplicationSupportDirectory()).path,
      'project-executor',
      '$kind-path.txt'));

  static Future<void> setExecutable(String kind, String filename) async {
    final expected = kind == 'codex' ? 'codex.exe' : 'claude.exe';
    if (path.basename(filename).toLowerCase() != expected ||
        !path.isAbsolute(filename) ||
        !await File(filename).exists()) {
      throw FormatException(uiText("Выберите установленный {0}.", [expected]));
    }
    final f = await _overrideFile(kind);
    await f.parent.create(recursive: true);
    await f.writeAsString(filename, flush: true);
  }

  static Future<Set<String>> _candidates(String kind) async {
    final env = Platform.environment;
    final home = env['USERPROFILE'] ?? '';
    final codex = kind == 'codex';
    final name = codex ? 'codex.exe' : 'claude.exe';
    final dirs = (env['PATH'] ?? '')
        .split(';')
        .map((d) => d.trim().replaceAll('"', ''))
        .where(path.isAbsolute)
        .toSet();
    String? override;
    try {
      final f = await _overrideFile(kind);
      if (await f.exists()) override = (await f.readAsString()).trim();
    } catch (_) {/* Headless desktop or first launch. */}
    final result = <String>{
      if (override != null && path.isAbsolute(override)) override,
      path.join(home, '.local', 'bin', name),
      if (codex)
        path.join(env['CODEX_HOME'] ?? path.join(home, '.codex'), 'bin', name),
      for (final d in dirs) path.join(d, name),
    };
    if (codex) {
      for (final prefix in {path.join(env['APPDATA'] ?? '', 'npm'), ...dirs}) {
        final pkg = path.join(prefix, 'node_modules', '@openai', 'codex');
        for (final arch in [
          'x86_64-pc-windows-msvc',
          'aarch64-pc-windows-msvc'
        ]) {
          final platform = arch.startsWith('aarch64') ? 'arm64' : 'x64';
          for (final vendor in [
            path.join(pkg, 'vendor'),
            path.join(pkg, 'node_modules', '@openai', 'codex-win32-$platform',
                'vendor'),
            path.join(prefix, 'node_modules', '@openai',
                'codex-win32-$platform', 'vendor')
          ]) {
            result.add(path.join(vendor, arch, 'bin', name));
            result.add(path.join(vendor, arch, 'codex', name));
          }
        }
      }
    }
    return result;
  }

  static Future<List<String>> _codexModels() async {
    final env = Platform.environment;
    final f = File(path.join(
        env['CODEX_HOME'] ?? path.join(env['USERPROFILE'] ?? '', '.codex'),
        'models_cache.json'));
    try {
      final data = jsonDecode(await f.readAsString());
      final rows = data is List ? data : data['models'];
      return [
        for (final m in (rows as List).whereType<Map>())
          if (m['visibility'] != 'hide' && (m['slug'] ?? m['id']) is String)
            (m['slug'] ?? m['id']) as String
      ].take(100).toList();
    } catch (_) {
      return [];
    }
  }

  Future<Json> _probe(String kind) async {
    binaries.remove(kind);
    final models = kind == 'codex'
        ? await _codexModels()
        : <String>['sonnet', 'opus', 'haiku'];
    var status = 'missing',
        detail = uiText('CLI не найден в каталогах установки и PATH.');
    for (final exe in await _candidates(kind)) {
      try {
        if (!await File(exe).exists()) continue;
        final r = await Process.run(
                exe,
                kind == 'codex'
                    ? ['login', 'status']
                    : ['auth', 'status', '--json'],
                stdoutEncoding: const Utf8Codec(allowMalformed: true),
                stderrEncoding: const Utf8Codec(allowMalformed: true))
            .timeout(const Duration(seconds: 8));
        final loggedIn = kind == 'codex'
            ? r.exitCode == 0
            : r.exitCode == 0 &&
                jsonDecode(r.stdout.toString())['loggedIn'] == true;
        status = loggedIn ? 'ready' : 'needs_auth';
        detail = loggedIn
            ? uiText("CLI найден, вход выполнен.")
            : uiText("CLI найден. Выполните {0} на этом ПК.", [kind == 'codex' ? 'codex login' : 'claude auth login']);
        if (loggedIn) {
          binaries[kind] = exe;
          break;
        }
      } catch (_) {
        status = 'error';
        detail = uiText("CLI найден, но не удалось проверить вход.");
      }
    }
    return {
      'kind': kind,
      'status': status,
      'detail': detail,
      'suggested_models': models
    };
  }

  Future<void> poll(String machine) async {
    if (polling || machine == 'main' || !Platform.isWindows) return;
    polling = true;
    try {
      if (DateTime.now().isAfter(nextDiscovery)) {
        nextDiscovery = DateTime.now().add(const Duration(minutes: 1));
        pendingCatalog =
            await Future.wait(['codex', 'claude_code'].map(_probe));
        if (fullRuntime) {
          final result =
              await _worker({'action': 'discover', 'scan': scanId.isNotEmpty});
          final probes = {for (final p in pendingCatalog!) p['kind']: p};
          pendingCatalog = [
            for (final entry in result['catalog'] as List)
              {
                ...Json.from(entry as Map),
                if (probes[entry['kind']] != null) ...probes[entry['kind']]!
              }
          ];
        }
        executable = binaries['codex'];
      }
      final response = await api.write('workspace/executor/exchange', {
        'machine': machine,
        'ready': executable != null,
        'protocol': fullRuntime ? 3 : 2,
        if (pendingCatalog != null) 'catalog': pendingCatalog,
        if (scanId.isNotEmpty) 'scanned': scanId
      });
      pendingCatalog = null;
      scanId = response['scan_id']?.toString() ?? '';
      if (response['scan'] == true) nextDiscovery = DateTime(0);
      final run = response['job'];
      if (run is Map && executing == run['run_id'] && run['cancel'] == true) {
        cancelled = true;
        final child = process;
        if (child != null) await _stop(child);
      }
      final view = response['inspection'];
      if (view is Map &&
          !inspecting &&
          RegExp(r'^(view|model)_[a-f0-9]+$').hasMatch('${view['run_id']}')) {
        inspecting = true;
        unawaited(_work(machine, Json.from(view))
            .catchError((Object _) {})
            .whenComplete(() => inspecting = false));
      }
      if (executing != null || run is! Map) return;
      final job = run;
      final id = job['run_id'] as String;
      if (!RegExp(r'^run_[a-f0-9]+$').hasMatch(id)) return;
      executing = id;
      cancelled = job['cancel'] == true;
      unawaited(_work(machine, Json.from(job))
          .catchError((Object _) {})
          .whenComplete(() => executing = null));
    } finally {
      polling = false;
    }
  }

  Future<void> _work(String machine, Json job) async {
    final id = job['run_id'] as String;
    final root = stateDirectory ??
        Directory(path.join(
            (await getApplicationSupportDirectory()).path, 'project-executor'));
    await root.create(recursive: true);
    final state = File(path.join(root.path, '$id.json'));
    final lock = await File(path.join(root.path, '$id.lock'))
        .open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.exclusive);
      Future<void> save(Json data) async {
        final tmp = File('${state.path}.tmp');
        await tmp.writeAsString(jsonEncode(data), flush: true);
        await tmp.rename(state.path);
      }

      Json result;
      if (await state.exists()) {
        result = Json.from(jsonDecode(await state.readAsString()) as Map);
        if (result['acknowledged'] == true) return;
        if (result['started'] == true) {
          result = {
            'failed': true,
            'text':
                uiText('Приложение было закрыто во время запуска. Проверьте изменения.')
          };
        }
      } else {
        await save({'started': true});
        try {
          if (job['cancel'] == true) throw StateError(uiText("Запуск остановлен."));
          if (job.containsKey('action')) {
            final action = job['action'];
            final spec = job['connection'] as Map? ?? {};
            if (!['test', 'install', 'auth'].contains(action)) {
              throw StateError(uiText("Неизвестная операция."));
            }
            if (action != 'test' ||
                spec.keys.any((key) =>
                    key == 'path' ||
                    key.toString().endsWith('_path') ||
                    key == 'command' ||
                    key == 'args')) {
              final description =
                  '${job['target']} · $action\n${jsonEncode(spec)}';
              if (await allowModelAction?.call(description) != true) {
                throw StateError(uiText("Действие отклонено."));
              }
            }
            result = {'text': jsonEncode(await _worker(job))};
            nextDiscovery = DateTime(0);
          } else {
            final folder =
                await Directory(job['folder'] as String).resolveSymbolicLinks();
            final scope = base64Url.encode(utf8.encode(jsonEncode([
              api.base.origin,
              machine,
              job['project_id'],
              folder,
              job.containsKey('op') ? 'read' : 'develop',
              if (!job.containsKey('op')) ...[
                job['provider'] ?? 'codex',
                job['model'] ?? '',
                if (job['connection'] != null) job['connection']
              ]
            ])));
            final grantDir = Directory(path.join(root.path, 'permissions'));
            await grantDir.create(recursive: true);
            final grants = File(path.join(grantDir.path,
                job.containsKey('op') ? 'browse.json' : 'develop.json'));
            final allowed = await grants.exists()
                ? List<String>.from(
                    jsonDecode(await grants.readAsString()) as List)
                : <String>[];
            if (!allowed.contains(scope)) {
              if (!await allow(
                  [
                    job['project_id'],
                    if (job['connection'] != null) jsonEncode(job['connection'])
                  ].join('\n'),
                  folder,
                  job.containsKey('op'))) {
                throw StateError(uiText("Доступ к папке отклонён."));
              }
              allowed.add(scope);
              final tmp = File('${grants.path}.tmp');
              await tmp.writeAsString(jsonEncode(allowed), flush: true);
              await tmp.rename(grants.path);
            }
            if (!job.containsKey('op') && cancelled) {
              throw StateError(uiText("Запуск остановлен."));
            }
            if (job.containsKey('op')) {
              result = await _inspect(job, folder);
            } else {
              final before = await _dirtyState(folder);
              final text = fullRuntime && job['connection'] is Map
                  ? (await _worker({...job, 'action': 'run', 'folder': folder},
                      run: true))['text'] as String
                  : await _run(job, folder);
              final after = await _dirtyState(folder);
              result = {
                'text': text,
                'changed_files': {...before.keys, ...after.keys}
                    .where((k) => before[k] != after[k])
                    .take(60)
                    .toList()
              };
            }
          }
        } catch (e) {
          result = {'failed': true, 'text': uiText('Ошибка исполнителя: {0}', [e])};
        }
        await save(result);
      }
      final reply = await api.write('workspace/executor/exchange', {
        'machine': machine,
        'ready': executable != null,
        'protocol': fullRuntime ? 3 : 2,
        'result': {...result, 'run_id': id}
      });
      if (reply['ack'] == id) await save({'acknowledged': true});
    } finally {
      await lock.close();
    }
  }

  Future<Json> _inspect(Json job, String folder) async {
    final rel = job['relative'] as String;
    if (path.isAbsolute(rel) ||
        path.split(rel).any((s) => s.startsWith('.') || s.contains(':'))) {
      throw StateError(uiText("Недоступный путь."));
    }
    final target = path.join(folder, rel);
    final resolved = await File(target).resolveSymbolicLinks();
    if (!path.equals(resolved, folder) && !path.isWithin(folder, resolved)) {
      throw StateError(uiText("Путь вне проекта."));
    }
    if (job['op'] == 'list') {
      final entries = <Json>[];
      await for (final item in Directory(resolved).list(followLinks: false)) {
        final name = path.basename(item.path);
        if (item is Link || name.startsWith('.')) continue;
        entries.add({'name': name, 'dir': item is Directory});
        if (entries.length >= 400) break;
      }
      entries.sort((a, b) => a['dir'] == b['dir']
          ? (a['name'] as String).compareTo(b['name'])
          : a['dir']
              ? -1
              : 1);
      return {'entries': entries};
    }
    if (job['op'] == 'read') {
      final file = File(resolved);
      if (await file.length() > 256000) {
        throw StateError(uiText("Файл слишком большой."));
      }
      return {'text': await file.readAsString()};
    }
    if (job['op'] != 'diff') throw StateError(uiText("Неизвестная операция."));
    final git = _git;
    if (git == null) throw StateError(uiText("Git недоступен."));
    final output = StringBuffer();
    for (final command in [
      ['status', '--short', '--branch'],
      ['diff', '--no-ext-diff', '--no-textconv'],
      ['diff', '--cached', '--no-ext-diff', '--no-textconv'],
    ]) {
      final result = await Process.run(
          git.path,
          [
            '--no-pager',
            '--no-optional-locks',
            '-c',
            'core.fsmonitor=false',
            '-C',
            folder,
            ...command
          ],
          stdoutEncoding: const Utf8Codec(allowMalformed: true));
      final text =
          (result.exitCode == 0 ? result.stdout : result.stderr).toString();
      output.write(text.length > 64000 ? text.substring(0, 64000) : text);
    }
    return {'text': output.toString()};
  }

  File? get _git => (Platform.environment['PATH'] ?? '')
      .split(';')
      .where(path.isAbsolute)
      .map((d) => File(path.join(d, 'git.exe')))
      .where((f) => f.existsSync())
      .firstOrNull;

  Future<Map<String, String>> _dirtyState(String folder) async {
    final git = _git;
    final state = <String, String>{};
    if (git == null) return state;
    final r = await Process.run(
        git.path,
        [
          '--no-optional-locks',
          '-c',
          'core.fsmonitor=false',
          '-C',
          folder,
          'status',
          '--porcelain=v1',
          '--no-renames',
          '-z',
          '--untracked-files=all'
        ],
        stdoutEncoding: const Utf8Codec(allowMalformed: true));
    if (r.exitCode != 0) return state;
    for (final record in r.stdout
        .toString()
        .split(String.fromCharCode(0))
        .where((v) => v.length > 3)
        .take(500)) {
      final name = record.substring(3);
      final meta = await File(path.join(folder, name)).stat();
      state[name] =
          '${record.substring(0, 2)}:${meta.modified.microsecondsSinceEpoch}:${meta.size}';
    }
    return state;
  }

  Future<void> _stop(Process child) async {
    final system = Platform.environment['SystemRoot'];
    if (system != null) {
      await Process.run(path.join(system, 'System32', 'taskkill.exe'),
          ['/PID', '${child.pid}', '/T', '/F']);
    }
    child.kill();
  }

  Future<String> _run(Json job, String folder) async {
    final kind = job['provider'] ?? 'codex';
    final model = job['model']?.toString() ?? '';
    final exe = binaries[kind];
    if (exe == null) {
      throw StateError(
          uiText("Подключение {0} недоступно. Проверьте вход на машине проекта.", [kind]));
    }
    final output = await Directory.systemTemp.createTemp('apogeus-turn-');
    try {
      final last = File(path.join(output.path, 'reply.txt'));
      final effort = job['effort'];
      final env = Platform.environment;
      final proc = await Process.start(
          exe,
          kind == 'claude_code'
              ? [
                  '-p',
                  '--output-format',
                  'text',
                  '--permission-mode',
                  'dontAsk',
                  '--strict-mcp-config',
                  '--disable-slash-commands',
                  '--setting-sources',
                  'user',
                  '--settings',
                  '{"disableAllHooks":true}',
                  '--no-session-persistence',
                  '--tools',
                  'Read,Glob,Grep,Edit,Write',
                  '--allowedTools',
                  'Read,Glob,Grep,Edit,Write',
                  if (model.isNotEmpty) ...['--model', model]
                ]
              : [
                  'exec',
                  if (model.isNotEmpty) ...['-m', model],
                  '--ignore-user-config',
                  '--ephemeral',
                  '--skip-git-repo-check',
                  '--sandbox',
                  'workspace-write',
                  '-c',
                  'windows.sandbox="elevated"',
                  '-c',
                  'approval_policy="never"',
                  '-c',
                  'features.apps=false',
                  '-c',
                  'features.plugins=false',
                  '-c',
                  'web_search="disabled"',
                  if (['low', 'medium', 'high', 'xhigh'].contains(effort)) ...[
                    '-c',
                    'model_reasoning_effort="$effort"'
                  ],
                  '-C',
                  folder,
                  '-o',
                  last.path,
                  if (job['task'] == '/review') ...[
                    'review',
                    '--uncommitted'
                  ] else
                    '-'
                ],
          workingDirectory: folder,
          includeParentEnvironment: false,
          environment: {
            for (final k in [
              'PATH',
              'SystemRoot',
              'COMSPEC',
              'PATHEXT',
              'USERPROFILE',
              'APPDATA',
              'LOCALAPPDATA',
              'TEMP',
              'TMP',
              'CODEX_HOME'
            ])
              if (env[k] != null) k: env[k]!
          });
      process = proc;
      if (cancelled) await _stop(proc);
      final claudeText = StringBuffer();
      final streams = Future.wait([
        proc.stdout
            .transform(const Utf8Decoder(allowMalformed: true))
            .forEach((chunk) {
          if (kind == 'claude_code' && claudeText.length < 32000) {
            claudeText.write(chunk);
          }
        }),
        proc.stderr.drain<void>()
      ]);
      if (kind == 'claude_code' || job['task'] != '/review') {
        proc.stdin.add(utf8.encode(job['prompt'] as String));
      }
      await proc.stdin.close();
      final rc = await proc.exitCode.timeout(const Duration(minutes: 15),
          onTimeout: () async {
        await _stop(proc);
        return -1;
      });
      await streams.timeout(const Duration(seconds: 5));
      if (rc != 0) throw StateError(uiText("{0} завершился с кодом {1}.", [kind, rc]));
      return kind == 'claude_code'
          ? claudeText.toString().trim()
          : await last.readAsString();
    } finally {
      process = null;
      await output.delete(recursive: true);
    }
  }
}
