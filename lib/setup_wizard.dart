import 'ui_strings.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'chat_api.dart';
import 'models_settings.dart';
import 'appearance.dart';
import 'omi_avatar.dart';
import 'first_contact_identity.dart';
import 'first_contact_routine.dart';
import 'first_contact_tasks.dart';
import 'onboarding_personality.dart';

enum _Step {
  model,
  welcome,
  identity,
  personality,
  routine,
  principles,
  readiness,
  firstTask
}

/// The checkpoint belongs to a specific instance and owner on this device.
class SetupWizard extends StatefulWidget {
  const SetupWizard({
    super.key,
    required this.api,
    required this.session,
    required this.hasConversation,
    required this.onStart,
    this.openRequested = false,
    this.onCompose,
    this.directory,
  });
  final ChatApi api;
  final Json session;
  final bool hasConversation;
  final bool openRequested;
  final void Function(String requestKey, String text) onStart;
  final VoidCallback? onCompose;
  final Directory? directory;
  @override
  State<SetupWizard> createState() => _SetupWizardState();
}

String setupRemedy(Object cause, {String kind = '', bool auth = false}) {
  final s = cause.toString().toLowerCase();
  if (cause is FileSystemException) {
    return uiText("Не удалось сохранить шаг. Проверьте свободное место и доступ приложения к своей папке.");
  }
  if (cause is ApiFailure && (cause.status == 401 || cause.status == 403)) {
    return uiText("Сессия владельца недоступна. На верхней панели выберите «Выйти и сменить подключение» и войдите с действующими данными владельца.");
  }
  if (auth ||
      RegExp(r'401|403|auth|login|api.key|вход|авторизац').hasMatch(s)) {
    return switch (kind) {
      'codex' =>
        uiText("На сервере Apogeus выполните codex login под пользователем службы, затем повторите проверку."),
      'openai' =>
        uiText("Проверьте OPENAI_API_KEY в secrets/openai.env дома экземпляра и перезапустите Apogeus."),
      'claude_code' =>
        uiText("Откройте Claude Code под пользователем службы Apogeus и выполните /login."),
      _ =>
        uiText("Войдите в выбранный провайдер под пользователем службы Apogeus, затем повторите проверку."),
    };
  }
  if (RegExp(r'429|quota|limit|квот').hasMatch(s)) {
    return uiText("Провайдер исчерпал лимит. Выберите другое подключение или повторите после сброса лимита.");
  }
  if (RegExp(r'404|model.*not found|model.*unavailable|модел.*не найден')
      .hasMatch(s)) {
    return uiText("Провайдер не нашёл модель. Выберите доступную модель или добавьте подключение с её точным именем.");
  }
  if (RegExp(r'не найден|not found|no such file|winerror 2\b').hasMatch(s)) {
    if (kind == 'codex') {
      return uiText("Установите Codex CLI на сервер Apogeus, выполните codex login под пользователем службы и повторите проверку.");
    }
    return uiText("Установите {0} на сервере Apogeus или укажите путь к установленной программе в новом подключении.", [kind]);
  }
  if (cause is TimeoutException ||
      RegExp(r'timeout|timed out|таймаут').hasMatch(s)) {
    return uiText("Ответ не пришёл вовремя. Проверьте связь с сервером и повторите проверку.");
  }
  if (kind == 'ollama') {
    return uiText("Запустите Ollama на сервере Apogeus и проверьте наличие модели командой ollama list.");
  }
  if (kind.isEmpty) {
    return uiText("Проверьте доступ к сети сервера, запуск Apogeus и канала владельца. Затем повторите проверку.");
  }
  return uiText("Проверьте имя модели, сеть и вход в {0} на сервере Apogeus, затем повторите проверку.", [kind]);
}

class _SetupWizardState extends State<SetupWizard>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  _Step step = _Step.model;
  bool hidden = false;
  bool initialized = false;
  bool replay = false;
  bool dismissed = false;
  bool taskPending = false;
  bool savingPreferences = false;
  bool contactLoaded = false;
  String modelName = '';
  String runKey = '';
  String assistantName = '';
  String address = '';
  Json identityDraft = {}, routineDraft = {}, personalityDraft = {};
  Json contact = {};
  _Step afterModel = _Step.welcome;
  final header = GlobalKey();
  bool revealHeader = true;
  bool revealScheduled = false;
  _Step? lastVisibleStep;

  void showHeaderAfterLayout() {
    if (!revealHeader || revealScheduled) return;
    revealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      revealScheduled = false;
      final ctx = header.currentContext;
      if (!mounted || !revealHeader || ctx == null) return;
      final scroll = Scrollable.maybeOf(ctx)?.position;
      if (scroll != null &&
          scroll.axisDirection == AxisDirection.up &&
          !scroll.isScrollingNotifier.value) {
        scroll.ensureVisible(ctx.findRenderObject()!, alignment: 1);
      }
    });
  }

  String addKind = '';
  String candidateId = '';
  bool adding = false;
  final modelInput = TextEditingController();
  File? checkpoint;
  Json view = {};
  String selected = '';
  String tested = '';
  bool busy = false;
  bool authenticationRequired = false;
  String? problem;
  @override
  void dispose() {
    modelInput.dispose();
    super.dispose();
  }

  Map get connections => view['connections'] as Map? ?? {};
  List<Json> get catalog =>
      (view['catalog'] as List? ?? []).whereType<Map>().map(Json.from).toList();
  List get dialogRole => view['roles']?['dialog'] as List? ?? [];
  Json get connection => Json.from(connections[selected] as Map? ?? {});
  Json get provider =>
      catalog.where((p) => p['kind'] == connection['kind']).firstOrNull ?? {};
  String get fingerprint => sha256
      .convert(utf8.encode(jsonEncode([
        selected,
        connection['kind'],
        connection['model'],
        connection['options']
      ])))
      .toString();

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(covariant SetupWizard oldWidget) {
    super.didUpdateWidget(oldWidget);
    final live = widget.session['assistant_name'];
    if (live is String &&
        live.isNotEmpty &&
        live != oldWidget.session['assistant_name']) {
      assistantName = live;
    }
  }

  Json readCheckpoint() {
    final file = checkpoint!;
    if (file.existsSync()) {
      try {
        final raw = jsonDecode(file.readAsStringSync());
        if (raw is Map) return Json.from(raw);
      } on FormatException {/* The server can restore confirmed steps. */}
    }
    return {};
  }

  void writeCheckpoint(Json data) {
    final file = checkpoint!;
    final tmp = File('${file.path}.${widget.api.key()}.tmp');
    tmp.writeAsStringSync(jsonEncode(data), flush: true);
    tmp.renameSync(file.path);
  }

  void save({bool done = false, _Step? next}) => writeCheckpoint({
        'scenario': 'first_contact',
        'version': 1,
        'selected': selected,
        'model_name': modelName,
        'tested': tested,
        'done': done,
        'task_pending': !done && taskPending,
        'dismissed': dismissed,
        'step': (next ?? step).name,
        'run_key': runKey,
        'replay': replay,
        'after_model': afterModel.name,
        'assistant_name': assistantName,
        'address': address,
        if (!done) 'identity_draft': identityDraft,
        if (!done) 'routine_draft': routineDraft,
        if (!done) 'personality_draft': personalityDraft,
        'adding': adding,
        'add_kind': addKind,
        'add_model': modelInput.text,
        'candidate': candidateId
      });

  void saveDraft() {
    if (!mounted || checkpoint == null) return;
    try {
      save();
    } on FileSystemException catch (error) {
      setState(() => problem = setupRemedy(error));
    }
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy || !mounted) return;
    setState(() {
      busy = true;
      problem = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(() => problem = contactError(e));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String contactError(Object e) {
    if (e is ApiFailure && e.code == 'model_check_required') {
      tested = '';
      return uiText("Подключение основной модели изменилось. Повторите пробный запрос.");
    }
    if (e is ApiFailure && e.code == 'preferences_not_saved') {
      return uiText("Сервер пока не подтвердил настройки этого шага. Сохраните их и повторите.");
    }
    if (e is ApiFailure &&
        e.status == 404 &&
        (!contactLoaded || step != _Step.model)) {
      return uiText("Обновите Apogeus на сервере и повторите подключение к знакомству.");
    }
    return setupRemedy(e,
        kind: step == _Step.model ? connection['kind'] ?? '' : '');
  }

  _Step restoreStep(Object? value) => switch (value) {
        'profile' => _Step.identity,
        'theme' || 'modules' => _Step.routine,
        'firstAction' => _Step.firstTask,
        _ =>
          _Step.values.where((s) => s.name == value).firstOrNull ?? _Step.model,
      };

  List<Map> get report =>
      (contact['readiness'] as List? ?? []).whereType<Map>().toList();
  bool get modelReady =>
      report.any((r) => r['id'] == 'model' && r['status'] == 'ready');

  _Step serverStep() {
    final steps = contact['steps'] as Map? ?? {};
    if (steps.containsKey('readiness') || steps['welcome'] == 'skipped') {
      return _Step.firstTask;
    }
    if (steps.containsKey('principles')) return _Step.readiness;
    if (steps.containsKey('routine')) return _Step.principles;
    if (steps.containsKey('identity')) return _Step.routine;
    if (steps.containsKey('welcome')) return _Step.identity;
    return modelReady ? _Step.welcome : _Step.model;
  }

  Future<void> load() => run(() async {
        final session = widget.session;
        if (session['role'] != 'owner') {
          hidden = true;
          return;
        }
        final dir = widget.directory ?? await getApplicationSupportDirectory();
        if (!mounted) return;
        dir.createSync(recursive: true);
        final id = sha256.convert(utf8.encode(jsonEncode([
          widget.api.base.origin,
          session['instance_id'],
          session['account_id']
        ])));
        checkpoint = File('${dir.path}/setup-$id.json');
        Json saved = readCheckpoint();
        if (!widget.openRequested &&
            (saved['done'] == true || saved['dismissed'] == true)) {
          hidden = true;
          return;
        }
        final restart = saved['done'] == true;
        if (restart) saved = {};
        if (saved.containsKey('step')) step = restoreStep(saved['step']);
        // Opening ordinary history offline should never cover its cached messages.
        try {
          contact = await widget.api.get('owner/first-contact');
          if (contact['steps'] is! Map || contact['readiness'] is! List) {
            throw const FormatException('first contact');
          }
        } catch (e) {
          if (!widget.openRequested &&
              saved.isEmpty &&
              widget.hasConversation) {
            hidden = true;
            return;
          }
          rethrow;
        }
        if (!mounted) return;
        contactLoaded = true;
        final serverDone = ['completed', 'skipped'].contains(contact['state']);
        final versioned =
            saved['scenario'] == 'first_contact' && saved['version'] == 1;
        final resuming = versioned &&
            saved['done'] != true &&
            (!serverDone ||
                saved['replay'] == true ||
                saved['task_pending'] == true);
        if (!widget.openRequested &&
            ((serverDone && !resuming) ||
                (saved.isEmpty &&
                    widget.hasConversation &&
                    contact['state'] != 'active'))) {
          hidden = true;
          return;
        }
        replay = (resuming && saved['replay'] == true) ||
            (widget.openRequested && (restart || (serverDone && !resuming)));
        if (serverDone && !resuming) saved = {};
        taskPending = saved['task_pending'] == true;
        runKey = (saved['run_key'] as String? ?? '').isNotEmpty
            ? saved['run_key'] as String
            : widget.api.key();
        step = saved.isEmpty
            ? (replay
                ? (modelReady ? _Step.welcome : _Step.model)
                : serverStep())
            : restoreStep(saved['step']);
        if (!replay &&
            contact['state'] == 'active' &&
            serverStep().index > step.index &&
            !(step == _Step.model &&
                saved['after_model'] == _Step.readiness.name)) {
          step = serverStep();
        }
        afterModel = restoreStep(saved['after_model'] ?? 'welcome');
        modelName = saved['model_name'] as String? ?? '';
        assistantName = [
              widget.session['assistant_name'],
              saved['assistant_name']
            ]
                .whereType<String>()
                .where((s) => s.trim().isNotEmpty)
                .firstOrNull ??
            'Omi';
        address = saved['address'] as String? ?? '';
        identityDraft = Json.from(saved['identity_draft'] as Map? ?? {});
        routineDraft = Json.from(saved['routine_draft'] as Map? ?? {});
        personalityDraft = Json.from(saved['personality_draft'] as Map? ?? {});
        if (saved.isNotEmpty &&
            !versioned &&
            identityDraft.isEmpty &&
            (saved['owner_name'] as String? ?? '').isNotEmpty) {
          identityDraft['owner_name'] = saved['owner_name'];
        }
        adding = saved['adding'] == true;
        addKind = saved['add_kind'] as String? ?? '';
        modelInput.text = saved['add_model'] as String? ?? '';
        candidateId = saved['candidate'] as String? ?? '';
        selected = saved['selected'] as String? ?? '';
        tested = saved['tested'] as String? ?? '';
        initialized = true;
        if (step == _Step.welcome && !modelReady) {
          step = _Step.model;
        }
        save();
        if (step == _Step.model) await loadModels();
      });

  Future<void> loadModels() async {
    final next = await widget.api.get('models');
    if (!mounted) return;
    view = next;
    final available = catalog.where((p) => p['kind'] != 'echo').toList();
    if (available.isNotEmpty && !available.any((p) => p['kind'] == addKind)) {
      chooseProvider(
          available.where((p) => p['status'] == 'ready').firstOrNull ??
              available.first);
    }
    selected = connections.containsKey(selected)
        ? selected
        : (dialogRole.firstOrNull ?? '');
    if (!adding &&
        selected == dialogRole.firstOrNull &&
        connection.isNotEmpty &&
        connection['kind'] != 'echo') {
      tested = '';
      await checkSelectedModel();
    }
  }

  Future<void> select(String id) => run(() async {
        selected = id;
        adding = false;
        authenticationRequired = false;
        tested = '';
        save();
      });

  Future<void> advancedConnection() async {
    final candidate = catalog.where((p) => p['kind'] == addKind).firstOrNull;
    final spec = await chooseSetupConnection(context, catalog,
        initial: candidate == null
            ? null
            : {...candidate, 'default_model': modelInput.text.trim()});
    if (!mounted || spec == null) return;
    if (connections.containsKey(spec['id'])) {
      setState(() => problem =
          uiText("Это имя подключения уже занято. Выберите подключение из списка или укажите новое имя."));
      return;
    }
    await run(() async {
      view = await widget.api.write('models/connections', spec);
      if (!mounted) return;
      selected = spec['id'];
      adding = false;
      authenticationRequired = false;
      tested = '';
      save();
    });
  }

  void chooseProvider(Json provider) {
    addKind = provider['kind'];
    modelInput.text = (provider['default_model'] ?? '').toString();
    candidateId = 'chat_${widget.api.key().substring(0, 12)}';
  }

  Future<void> addAndTest() => run(() async {
        if (addKind.isEmpty) return;
        if (candidateId.isEmpty) {
          candidateId = 'chat_${widget.api.key().substring(0, 12)}';
        }
        save();
        view = await widget.api.write('models/connections', {
          'id': candidateId,
          'kind': addKind,
          if (modelInput.text.trim().isNotEmpty)
            'model': modelInput.text.trim(),
        });
        if (!mounted) return;
        selected = candidateId;
        candidateId = '';
        adding = false;
        tested = '';
        save();
        await probe();
      });

  Future<void> probe() async {
    var result =
        await widget.api.write('models/connections/$selected/test', {});
    if (!mounted) return;
    result = await confirmModelProbe(context, widget.api, result);
    if (!mounted) return;
    authenticationRequired = result['needs_auth'] == true;
    if (result['ok'] != true ||
        (result['reply'] as String? ?? '').trim().isEmpty) {
      problem = result['ok'] == true
          ? uiText("Провайдер вернул пустой ответ. Повторите проверку или выберите другую модель.")
          : setupRemedy(result['error'] ?? '',
              kind: connection['kind'] ?? '',
              auth: result['needs_auth'] == true);
      return;
    }
    modelName = [result['model'], connection['model'], connection['kind']]
            .whereType<String>()
            .where((s) => s.trim().isNotEmpty)
            .firstOrNull ??
        selected;
    tested = fingerprint;
    save();
  }

  Future<void> checkSelectedModel() async {
    await probe();
    if (mounted &&
        problem == null &&
        tested == fingerprint &&
        selected == dialogRole.firstOrNull) {
      await finishModel();
    }
  }

  Future<void> finishModel() async {
    final latest = await widget.api.get('models');
    if (!mounted) return;
    view = latest;
    if (!connections.containsKey(selected) || tested != fingerprint) {
      tested = '';
      problem = uiText("Подключение изменилось. Выберите его и повторите проверку.");
      selected = connections.containsKey(selected)
          ? selected
          : (dialogRole.firstOrNull ?? '');
      save();
      return;
    }
    if (dialogRole.firstOrNull != selected) {
      await widget.api.write(
          'models/roles',
          {
            'roles': {
              'dialog': [
                selected,
                ...dialogRole.where((id) =>
                    id != selected &&
                    !(dialogRole.length == 1 &&
                        id == 'default' &&
                        connections[id]?['kind'] == 'echo'))
              ]
            }
          },
          method: 'PUT');
    }
    if (!mounted) return;
    await record('model', 'completed');
    advance(afterModel);
  }

  Future<void> record(String id, String status) async {
    final key = sha256.convert(utf8.encode('$runKey/$id/$status')).toString();
    final result = await widget.api.write(
        'owner/first-contact/step', {'step': id, 'status': status},
        id: key);
    if (!mounted) return;
    if (result['steps']?[id] != status ||
        (id == 'first_task' && result['act'] is! Map)) {
      throw const FormatException('unconfirmed step');
    }
    contact = result;
  }

  Future<void> confirm(String id, String status, _Step next) => run(() async {
        await record(id, status);
        advance(next);
      });

  void advance(_Step next) {
    if (!mounted) return;
    try {
      save(next: next);
      setState(() {
        step = next;
        revealHeader = true;
        problem = null;
      });
    } on FileSystemException catch (error) {
      setState(() => problem = setupRemedy(error));
    }
  }

  void hide({required bool done}) {
    try {
      if (!done) dismissed = true;
      if (!initialized && !done) {
        writeCheckpoint({...readCheckpoint(), 'dismissed': true});
      } else {
        save(done: done);
      }
      if (mounted) setState(() => hidden = true);
    } on FileSystemException catch (error) {
      dismissed = false;
      if (mounted) setState(() => problem = setupRemedy(error));
    }
  }

  Future<void> checkAgain() => run(() async {
        final latest = await widget.api.get('owner/first-contact');
        if (mounted) contact = latest;
      });

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (hidden || (!initialized && problem == null)) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final formal = address != 'ты';
    final stageNumber = switch (step) {
      _Step.identity || _Step.personality => 1,
      _Step.routine => 2,
      _Step.principles => 3,
      _Step.readiness => 4,
      _ => null,
    };
    final (label, title, icon) = switch (step) {
      _Step.model => (
          'PRECHECK',
          uiText("Подключение модели"),
          Icons.settings_input_component_outlined
        ),
      _Step.welcome => (
          'FIRST CONTACT',
          uiText("Добро пожаловать домой."),
          Icons.home_outlined
        ),
      _Step.identity => (
          'INITIAL SETUP / 01',
          uiText("Знакомство с Оператором"),
          Icons.badge_outlined
        ),
      _Step.personality => (
          'INITIAL SETUP / 01',
          uiText("Характер помощника"),
          Icons.tune
        ),
      _Step.routine => (
          'INITIAL SETUP / 02',
          uiText("Рабочий распорядок"),
          Icons.schedule
        ),
      _Step.principles => (
          'INITIAL SETUP / 03',
          formal ? uiText("Последнее слово — за вами.") : uiText("Последнее слово — за тобой."),
          Icons.policy_outlined
        ),
      _Step.readiness => (
          'SYSTEM READINESS REPORT',
          uiText("Проверка готовности"),
          Icons.fact_check_outlined
        ),
      _Step.firstTask => (
          'FIRST DAY',
          uiText("С чего начнём?"),
          Icons.chat_bubble_outline
        ),
    };
    if (lastVisibleStep != step) {
      lastVisibleStep = step;
      showHeaderAfterLayout();
    }
    return Listener(
      onPointerSignal: (_) => revealHeader = false,
      onPointerPanZoomStart: (_) => revealHeader = false,
      onPointerDown: (_) => revealHeader = false,
      child: NotificationListener<SizeChangedLayoutNotification>(
          onNotification: (_) {
            showHeaderAfterLayout();
            return false;
          },
          child: SizeChangedLayoutNotifier(
              child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                      constraints: BoxConstraints(
                          maxWidth: stageNumber != null ? 744 : 560),
                      child: Card(
                          margin: const EdgeInsets.symmetric(vertical: 8),
                          color: scheme.surfaceContainerLow,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: BorderSide(color: scheme.outlineVariant)),
                          child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                              child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Row(key: header, children: [
                                      if (step == _Step.welcome)
                                        const OmiAvatar(height: 48)
                                      else
                                        Icon(icon,
                                            size: 19, color: scheme.primary),
                                      const SizedBox(width: 8),
                                      Expanded(
                                          child: Text(label,
                                              style: theme.textTheme.labelSmall
                                                  ?.copyWith(
                                                      fontFamily: plexMono,
                                                      letterSpacing: 1.2,
                                                      color: scheme
                                                          .onSurfaceVariant))),
                                      if (stageNumber != null) ...[
                                        const SizedBox(width: 8),
                                        Semantics(
                                          label: uiText("Шаг {0} из 4", [stageNumber]),
                                          excludeSemantics: true,
                                          child: Text('0$stageNumber / 04',
                                              style:
                                                  theme.textTheme.labelSmall),
                                        ),
                                      ],
                                      IconButton(
                                          tooltip:
                                              uiText("Свернуть знакомство · /intro"),
                                          icon:
                                              const Icon(Icons.close, size: 18),
                                          onPressed: busy ||
                                                  savingPreferences ||
                                                  checkpoint == null
                                              ? null
                                              : () => hide(done: false)),
                                    ]),
                                    if (stageNumber != null) ...[
                                      Row(children: [
                                        for (var index = 1;
                                            index <= 4;
                                            index++) ...[
                                          if (index > 1)
                                            const SizedBox(width: 4),
                                          Expanded(
                                              child: Container(
                                                  height: 3,
                                                  color: index <= stageNumber
                                                      ? theme
                                                              .filledButtonTheme
                                                              .style
                                                              ?.backgroundColor
                                                              ?.resolve({}) ??
                                                          scheme.primary
                                                      : scheme.outlineVariant)),
                                        ],
                                      ]),
                                      const SizedBox(height: 16),
                                    ],
                                    Text(title,
                                        style: theme.textTheme.titleLarge),
                                    const SizedBox(height: 8),
                                    if (contactLoaded)
                                      AbsorbPointer(
                                          absorbing: busy || savingPreferences,
                                          child: ExcludeFocus(
                                              excluding:
                                                  busy || savingPreferences,
                                              child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment
                                                          .stretch,
                                                  children:
                                                      controls(context)))),
                                    if (busy)
                                      const Padding(
                                          padding: EdgeInsets.only(top: 12),
                                          child: LinearProgressIndicator()),
                                    if (problem != null) ...[
                                      const SizedBox(height: 12),
                                      Text(problem!,
                                          style:
                                              TextStyle(color: scheme.error)),
                                      if (!contactLoaded) ...[
                                        const SizedBox(height: 8),
                                        TextButton(
                                            onPressed: busy ? null : load,
                                            child: Text(
                                                uiText("Повторить подключение"))),
                                      ],
                                    ],
                                  ]))))))),
    );
  }

  List<Widget> controls(BuildContext context) => switch (step) {
        _Step.model => modelControls(context),
        _Step.welcome => [
            Text(
                uiText("Меня зовут {0}. Настроим несколько вещей, а остальное выясним по ходу знакомства.", [assistantName])),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton(
                  onPressed: () =>
                      confirm('welcome', 'completed', _Step.identity),
                  child: Text(uiText("Познакомимся"))),
              TextButton(
                  onPressed: () =>
                      confirm('welcome', 'skipped', _Step.firstTask),
                  child: Text(uiText("Начать без настройки"))),
            ]),
          ],
        _Step.identity => [
            FirstContactIdentity(
                api: widget.api,
                draft: identityDraft,
                onPersonality: () => advance(_Step.personality),
                onSkip: () => confirm('identity', 'skipped', _Step.routine),
                onSaving: (value) => setState(() => savingPreferences = value),
                onDraft: (draft) {
                  identityDraft = draft;
                  saveDraft();
                },
                onComplete: (fields) {
                  assistantName =
                      fields['assistant_name'] as String? ?? assistantName;
                  address = fields['address'] as String? ?? address;
                  confirm('identity', 'completed', _Step.routine);
                }),
            const Divider(height: 32),
            Text(
                uiText("Заводские настройки не являются обязательствами на всю жизнь."),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontStyle: FontStyle.italic,
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 12),
            Text('HELION DOMESTIC SYSTEMS',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontFamily: plexMono,
                    letterSpacing: 0.6,
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ],
        _Step.personality => [
            OnboardingPersonality(
                api: widget.api,
                assistantName: assistantName,
                initialAddress: identityDraft['address'] as String?,
                draft: personalityDraft,
                onDraft: (draft) {
                  personalityDraft = draft;
                  saveDraft();
                },
                onApplied: (style) {
                  address = style['address'];
                  identityDraft = {...identityDraft, 'address': address};
                },
                onContinue: () {
                  personalityDraft = {};
                  advance(_Step.identity);
                }),
          ],
        _Step.routine => [
            FirstContactRoutine(
                api: widget.api,
                draft: routineDraft,
                onSkip: () => confirm('routine', 'skipped', _Step.principles),
                onSaving: (value) => setState(() => savingPreferences = value),
                onDraft: (draft) {
                  routineDraft = draft;
                  saveDraft();
                },
                onComplete: (_) =>
                    confirm('routine', 'completed', _Step.principles)),
          ],
        _Step.principles => [
             ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.memory),
                title: Text(uiText("Память")),
                subtitle: Text(
                    uiText("Сохранённые сведения можно посмотреть в настройках, в разделе «Память»."))),
             ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.folder_outlined),
                title: Text(uiText("Доступ")),
                subtitle: Text(
                    uiText("Я работаю только с подключёнными источниками и в пределах выданных разрешений."))),
             ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.lock_outline),
                title: Text(uiText("Действия")),
                subtitle: Text(
                    uiText("Запуск программ, отправка и публикация проходят по действующим правилам подтверждения."))),
            const Divider(height: 24),
             Text(
                uiText("Кнопка ниже подтверждает знакомство с правилами. Разрешения выдаются отдельно.")),
            const SizedBox(height: 12),
            OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                spacing: 12,
                overflowSpacing: 8,
                children: [
                  FilledButton(
                      onPressed: () =>
                          confirm('principles', 'completed', _Step.readiness),
                      child: Text(uiText("Понятно, продолжим"))),
                  TextButton(
                      onPressed: () =>
                          confirm('principles', 'skipped', _Step.readiness),
                      child: Text(uiText("Пропустить шаг"))),
                ]),
          ],
        _Step.readiness => [
            for (final row in report)
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                      switch (row['status']) {
                        'ready' => Icons.check_circle_outline,
                        'error' => Icons.error_outline,
                        'skipped' => Icons.remove_circle_outline,
                        _ => Icons.pending_outlined,
                      },
                      color: row['status'] == 'error'
                          ? Theme.of(context).colorScheme.error
                          : null),
                  title: Text('${row['label']}'),
                  subtitle: Text([
                    switch (row['status']) {
                      'ready' => uiText("Готово"),
                      'skipped' => uiText("Пропущено"),
                      'error' => uiText("Ошибка"),
                      _ => uiText("Требует настройки")
                    },
                    if (row['detail'] case final String detail
                        when detail.isNotEmpty)
                      detail
                  ].join(' · '))),
            if (report.isNotEmpty) const Divider(height: 24),
            Wrap(spacing: 12, runSpacing: 8, children: [
              if (!modelReady)
                OutlinedButton(
                    onPressed: () => run(() async {
                          afterModel = _Step.readiness;
                          advance(_Step.model);
                          await loadModels();
                        }),
                    child: Text(uiText("Настроить модель"))),
              TextButton(
                  onPressed: checkAgain,
                  child: Text(uiText("Обновить проверку"))),
            ]),
            const SizedBox(height: 12),
            Align(
                alignment: Alignment.centerLeft,
                child: FilledButton(
                    onPressed: () => confirm(
                        'readiness',
                        report.any((r) =>
                                    ['core', 'model', 'memory']
                                        .contains(r['id']) &&
                                    r['status'] != 'ready') ||
                                report.isEmpty
                            ? 'skipped'
                            : 'completed',
                        _Step.firstTask),
                    child: Text(uiText("Перейти к первой задаче")))),
          ],
        _Step.firstTask => [
            FirstContactTasks(
                api: widget.api,
                capabilities: Json.from(contact['capabilities'] as Map? ?? {}),
                onSelect: (action) async {
                  taskPending = true;
                  save();
                  await record(
                      'first_task', action == 'chat' ? 'skipped' : 'completed');
                },
                onStart: (_, text) => widget.onStart(
                    sha256.convert(utf8.encode('$runKey/plan')).toString(),
                    text),
                onCompose: () => widget.onCompose?.call(),
                onDone: () => hide(done: true)),
          ],
      };

  List<Widget> modelControls(BuildContext context) {
    final verified = selected.isNotEmpty && tested == fingerprint;
    final bootstrap = connection['kind'] == 'echo';
    final candidates = catalog.where((p) => p['kind'] != 'echo').toList();
    final editor =
        (bootstrap || adding || connection.isEmpty) && candidates.isNotEmpty;
    final showConnectionPicker = connections.length != 1 || !bootstrap;
    final canAuthenticate = provider['auth_supported'] == true &&
        (authenticationRequired || provider['status'] == 'needs_auth');
    final canInstall = provider['installable'] == true &&
        (provider['installed'] != true || provider['status'] == 'installed');
    return [
      Text(verified
          ? uiText("«{0}» ответила на пробный запрос.", [modelName.isEmpty ? connection['model'] ?? selected : modelName])
          : uiText("Выберите модель для основного чата. Проверка отправит ей короткий запрос.")),
      if (view.isNotEmpty) ...[
        const SizedBox(height: 16),
        if (showConnectionPicker)
          DropdownButtonFormField<String>(
            decoration: InputDecoration(labelText: uiText("Подключение")),
            value: connections.containsKey(selected) ? selected : null,
            isExpanded: true,
            items: [
              for (final e in connections.entries)
                DropdownMenuItem(
                    value: e.key as String,
                    child: Text(
                        '${e.key} · ${e.value['model'] == '' ? e.value['kind'] : e.value['model']}',
                        overflow: TextOverflow.ellipsis))
            ],
            onChanged: busy
                ? null
                : (id) {
                    if (id != null) select(id);
                  },
          ),
        if (!verified) ...[
          if (!editor && provider['detail'] is String)
            Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(provider['detail'])),
          if (editor) ...[
            if (showConnectionPicker) const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              decoration: InputDecoration(labelText: uiText("Провайдер")),
              isExpanded: true,
              value: addKind.isEmpty ? null : addKind,
              items: [
                for (final p in candidates)
                  DropdownMenuItem(
                      value: p['kind'] as String,
                      child: Text(p['label'] ?? p['kind'],
                          overflow: TextOverflow.ellipsis))
              ],
              onChanged: busy
                  ? null
                  : (kind) {
                      if (kind == null) return;
                      setState(() => chooseProvider(
                          candidates.firstWhere((p) => p['kind'] == kind)));
                      saveDraft();
                    },
            ),
            const SizedBox(height: 16),
            TextField(
                controller: modelInput,
                enabled: !busy,
                onChanged: (_) => saveDraft(),
                decoration: InputDecoration(labelText: uiText("Модель"))),
            const SizedBox(height: 12),
            TextButton(
                onPressed: busy ? null : advancedConnection,
                child: Text(uiText("Путь и параметры подключения"))),
          ] else if (!bootstrap) ...[
            const SizedBox(height: 12),
            TextButton.icon(
                onPressed: busy
                    ? null
                    : () => setState(() {
                          adding = true;
                          save();
                        }),
                icon: const Icon(Icons.add),
                label: Text(uiText("Добавить подключение"))),
          ],
          if (canAuthenticate || canInstall) ...[
            const SizedBox(height: 8),
            OutlinedButton(
                onPressed: busy
                    ? null
                    : () => run(() async {
                          final action = canAuthenticate ? 'auth' : 'install';
                          view = await widget.api.write(
                              'models/catalog/${provider['kind']}/$action', {});
                          if (action == 'auth') {
                            authenticationRequired =
                                view['auth']?['ok'] != true;
                            if (authenticationRequired) {
                              problem = setupRemedy(
                                  view['auth']?['error'] ?? '',
                                  auth: true,
                                  kind: connection['kind'] ?? '');
                            }
                          }
                        }),
                child: Text(canAuthenticate
                    ? uiText("Войти в провайдер")
                    : uiText("Установить провайдер"))),
          ],
        ],
      ],
      const SizedBox(height: 16),
      FilledButton(
          onPressed: busy
              ? null
              : view.isEmpty
                  ? () => run(loadModels)
                  : verified
                      ? () => run(finishModel)
                      : selected.isEmpty
                          ? null
                          : editor
                              ? addAndTest
                              : bootstrap
                                  ? advancedConnection
                                  : () => run(checkSelectedModel),
          child: Text(view.isEmpty
              ? uiText("Повторить подключение")
              : verified
                  ? uiText("Использовать эту модель")
                  : editor
                      ? uiText("Подключить и проверить")
                      : bootstrap
                          ? uiText("Выбрать языковую модель")
                          : problem == null
                              ? uiText("Проверить модель")
                              : uiText("Повторить проверку"))),
    ];
  }
}
