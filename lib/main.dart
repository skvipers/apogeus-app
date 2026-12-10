import 'ui_strings.dart';
import 'dart:io';
import 'dart:async';
import 'appearance.dart';
import 'atmosphere.dart';
import 'chat_api.dart';
import 'chat_store.dart';
import 'package:path_provider/path_provider.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_localizations/flutter_localizations.dart';
import 'app_destination.dart';
import 'app_prefs.dart';
import 'calendar.dart';
import 'chat.dart';
import 'notes_library.dart';
import 'owner_settings.dart';
import 'projects.dart';
import 'proposals.dart';
import 'updater.dart';
import 'windows_session.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Appearance.current.restore();
  runApp(const ApogeusApp());
}

class ApogeusApp extends StatelessWidget {
  const ApogeusApp({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([Appearance.current, uiLanguage]),
        builder: (_, __) => MaterialApp(
          title: 'Apogeus',
          locale: Locale(uiLanguage.value),
          supportedLocales: const [Locale('ru'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (_, child) => Atmosphere(child: child!),
          debugShowCheckedModeBanner: false,
          themeMode: Appearance.current.mode,
          theme: Appearance.current.build(Brightness.light),
          darkTheme: Appearance.current.build(Brightness.dark),
          home:
              WindowsSession.enabled ? const WindowsLogin() : const AppShell(),
        ),
      );
}

class WindowsLogin extends StatefulWidget {
  const WindowsLogin({super.key, this.session});
  final WindowsSession? session;
  @override
  State<WindowsLogin> createState() => _WindowsLoginState();
}

class _WindowsLoginState extends State<WindowsLogin> {
  WindowsSession get ownerSession => widget.session ?? WindowsSession.current;
  bool busy = false;
  bool loaded = false;
  String? error;
  final credential = TextEditingController();

  @override
  void initState() {
    super.initState();
    ownerSession.init().whenComplete(() {
      if (mounted) {
        setState(() {
          loaded = true;
        });
      }
    });
  }

  @override
  void dispose() {
    credential.dispose();
    super.dispose();
  }

  Future<void> mode(bool locugard) async {
    setState(() {
      busy = true;
      error = null;
    });
    credential.clear();
    try {
      await ownerSession.selectMode(locugard);
    } catch (e) {
      if (mounted) {
        setState(() => error = uiText("Не удалось сохранить выбор подключения."));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openServerSettings() async {
    final locugard = ownerSession.useLocuGard;
    var server = locugard ? ownerSession.locugardOrigin : ownerSession.directOrigin;
    var identityServer = ownerSession.identity;
    var saving = false;
    var checking = false;
    var checked = false;
    String? dialogError;
    await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final theme = Theme.of(dialogContext);
          Future<void> probe() async {
            setDialogState(() {
              checking = true;
              checked = false;
              dialogError = null;
            });
            try {
              await ownerSession.checkDirectServer(server);
              checked = true;
            } catch (e) {
              dialogError = entryFailure(e, uiText("Ошибка подключения."), address: server);
            } finally {
              if (dialogContext.mounted) setDialogState(() => checking = false);
            }
          }

          Future<void> save() async {
            final previousDirect = ownerSession.directOrigin;
            final previousLocugard = ownerSession.locugardOrigin;
            final previousIdentity = ownerSession.identity;
            setDialogState(() {
              saving = true;
              dialogError = null;
            });
            try {
              await ownerSession.configureServers(
                server: server,
                identityServer: locugard
                    ? identityServer
                    : ownerSession.identity,
              );
              final changed = locugard
                  ? (ownerSession.locugardOrigin != previousLocugard ||
                      ownerSession.identity != previousIdentity)
                  : ownerSession.directOrigin != previousDirect;
              if (changed) {
                credential.clear();
              }
              if (mounted) {
                setState(() => error = null);
              }
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop(true);
              }
            } catch (e) {
              if (dialogContext.mounted) {
                setDialogState(() {
                  saving = false;
                  dialogError = entryFailure(
                    e,
                    uiText("Не удалось сохранить адреса серверов."),
                  );
                });
              }
            }
          }

          return AlertDialog(
            title: Text(
              locugard
                  ? uiText("Серверы LocuGard")
                  : uiText("Настройки сервера"),
            ),
            content: SingleChildScrollView(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      key: const ValueKey('server_settings_server_field'),
                      initialValue: server,
                      onChanged: (value) {
                        server = value;
                        if (checked || dialogError != null) {
                          setDialogState(() {
                            checked = false;
                            dialogError = null;
                          });
                        }
                      },
                      enabled: !saving && !checking,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      textInputAction: locugard
                          ? TextInputAction.next
                          : TextInputAction.done,
                      onFieldSubmitted:
                          (!locugard && !saving && !checking) ? (_) => save() : null,
                      decoration: InputDecoration(
                        labelText: uiText("Адрес сервера"),
                        hintText: locugard
                            ? 'https://apogeus.example:8766'
                            : WindowsSession.defaultDirectOrigin,
                      ),
                    ),
                    if (locugard) ...[
                      const SizedBox(height: 12),
                      TextFormField(
                        key: const ValueKey('server_settings_identity_field'),
                        initialValue: identityServer,
                        onChanged: (value) => identityServer = value,
                        enabled: !saving,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: saving ? null : (_) => save(),
                        decoration: InputDecoration(
                          labelText: uiText("Служба входа"),
                          hintText: 'https://id.example:8443',
                        ),
                      ),
                    ],
                    if (!locugard)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          icon: const Icon(Icons.network_check_outlined),
                          onPressed: saving || checking ? null : probe,
                          label: Text(checking ? uiText("Проверяем подключение…") : uiText("Проверить сервер")),
                        ),
                      ),
                    if (checked)
                      Semantics(
                        liveRegion: true,
                        child: Text(uiText("Канал владельца отвечает. Для входа введите токен.")),
                      ),
                    if (dialogError != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        dialogError!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving
                    ? null
                    : () => Navigator.of(dialogContext).pop(false),
                child: Text(uiText("Отмена")),
              ),
              FilledButton(
                onPressed: saving || checking ? null : save,
                child: Text(
                  saving ? uiText("Сохранение…") : uiText("Сохранить"),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> direct() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ownerSession.directLogin(ownerSession.directOrigin, credential.text);
      credential.clear();
    } catch (e) {
      if (mounted) {
        setState(() => error = entryFailure(e, uiText("Ошибка подключения.")));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> readCache() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final owner = ownerSession;
      final session = await owner.unlockCachedSession();
      final dir = await getApplicationSupportDirectory();
      final store = ChatStore(dir, Uri.parse('${owner.apiOrigin}/api/v1/'));
      final rows = <Map>[];
      try {
        final active = store.root['sessions']?[session];
        if (active != null) {
          rows.addAll(
              (active?['messages'] as Map? ?? {}).values.whereType<Map>());
        }
      } finally {
        store.close();
      }
      if (!mounted) return;
      rows.sort(
          (a, b) => (a['seq'] as int? ?? 0).compareTo(b['seq'] as int? ?? 0));
      await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => Scaffold(
                appBar: AppBar(title: Text(uiText("Сохранённый чат"))),
                body: rows.isEmpty
                    ?  Center(
                        child: Text(uiText("На этом устройстве пока нет сообщений.")))
                    : ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, i) => ListTile(
                            title: Text(rows[i]['role'] == 'owner'
                                ? uiText("Вы")
                                : uiText("Ассистент")),
                            subtitle:
                                SelectableText('${rows[i]['text'] ?? ''}'))),
              )));
    } catch (e) {
      if (mounted) {
        setState(() => error = entryFailure(e, uiText("Не удалось открыть историю.")));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String entryFailure(Object error, String fallback, {String? address}) {
    if (error is FormatException) return error.message;
    if (error is StateError) return error.message;
    if (error is HandshakeException) {
      return uiText("Сертификат сервера не принят. Проверьте доверие к локальному центру сертификации и имя сервера, затем повторите вход.");
    }
    if (error is SocketException ||
        error is TimeoutException ||
        error.toString().contains('ClientException')) {
      if (!ownerSession.useLocuGard) {
        final host = Uri.parse(address ?? ownerSession.directOrigin).host;
        if (['localhost', '127.0.0.1', '::1'].contains(host)) {
          if (defaultTargetPlatform == TargetPlatform.android) {
            return uiText("Этот адрес ведёт на телефон. Если Apogeus запущен на другом устройстве, укажите его HTTPS-адрес в настройках сервера и повторите проверку.");
          }
          return uiText("Локальный сервер недоступен. В папке Apogeus запустите python -m apogeus --home <home> run для экземпляра с прямым каналом и повторите проверку.");
        }
        return uiText("Сервер недоступен. Проверьте его HTTPS-адрес и порт в настройках сервера, убедитесь, что Apogeus запущен, и повторите проверку.");
      }
      return uiText("Сервер недоступен. Проверьте адрес, сеть и запуск выбранной службы, затем повторите вход.");
    }
    return '$fallback ${uiError(error)}';
  }

  Future<void> login() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ownerSession.login();
    } catch (e) {
      if (mounted) setState(() => error = entryFailure(e, uiText("Не удалось войти.")));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pair() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ownerSession.pairAndLogin();
    } catch (e) {
      if (mounted) {
        setState(
            () => error = entryFailure(e, uiText("Не удалось привязать устройство.")));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: ownerSession,
        builder: (_, __) {
          if (ownerSession.ready) return const AppShell();
          if (!loaded) {
            return const Scaffold(
                body: Center(child: CircularProgressIndicator()));
          }
          final locugard = ownerSession.useLocuGard;
          final p = ownerSession.pairing;
          final paired = ownerSession.hasDeviceId;
          final serverConfigured = locugard
              ? ownerSession.locugardOrigin.trim().isNotEmpty && ownerSession.identity.trim().isNotEmpty
              : ownerSession.directOrigin.trim().isNotEmpty;
          final theme = Theme.of(context);
          return Scaffold(
            body: Stack(
              children: [
                Center(
                    child: SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const LanguagePicker(),
                          const SizedBox(height: 16),
                          if (p == null) ...[
                            Text(uiText("Подключение к Apogeus"),
                                style: theme.textTheme.titleLarge),
                            const SizedBox(height: 16),
                            SegmentedButton<bool>(
                              segments: [
                                ButtonSegment(
                                    value: false,
                                    label: Text(uiText("Напрямую"))),
                                const ButtonSegment(
                                    value: true, label: Text('LocuGard')),
                              ],
                              selected: {locugard},
                              onSelectionChanged:
                                  busy ? null : (values) => mode(values.single),
                            ),
                            const SizedBox(height: 16),
                          ],
                          if (!serverConfigured && p == null)
                            ActionChip(
                              avatar: const Icon(Icons.settings_outlined, size: 16),
                              label: Text(uiText("Сервер не настроен")),
                              tooltip: uiText("Настройки сервера"),
                              onPressed: busy ? null : openServerSettings,
                            ),
                          if (!locugard && serverConfigured) ...[
                            TextField(
                                controller: credential,
                                enabled: !busy,
                                obscureText: true,
                                autocorrect: false,
                                enableSuggestions: false,
                                onSubmitted: busy ? null : (_) => direct(),
                                decoration: InputDecoration(
                                    labelText: uiText("Токен владельца"))),
                            const SizedBox(height: 8),
                            Text(uiText(
                                "Введите токен из файла secrets/owner-<id>.token, созданного установщиком на сервере. Токен действует в приложении до выхода.")),
                            const SizedBox(height: 16),
                            FilledButton(
                                onPressed: busy ? null : direct,
                                child: Text(busy
                                    ? uiText("Проверяем подключение…")
                                    : uiText("Подключиться"))),
                          ],
                          if (locugard &&
                              serverConfigured &&
                              !paired &&
                              p == null) ...[
                            Text(uiText("Подключение устройства"),
                                style: theme.textTheme.titleLarge),
                            const SizedBox(height: 8),
                            Text(uiText(
                                "Войдите в LocuGard, чтобы открыть настройки сервера и выбрать модель для основного чата.")),
                            const SizedBox(height: 16),
                          ],
                          if (locugard && p != null) ...[
                            Text(uiText("Подтвердите устройство в браузере"),
                                style: theme.textTheme.titleMedium,
                                textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            SelectableText(
                              p.userCode,
                              style: theme.textTheme.headlineMedium?.copyWith(
                                letterSpacing: 3,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (p.keyFingerprint.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(uiText("Отпечаток: {0}", [p.keyFingerprint]),
                                  style: theme.textTheme.bodySmall,
                                  textAlign: TextAlign.center),
                            ],
                            const SizedBox(height: 16),
                            const LinearProgressIndicator(),
                            const SizedBox(height: 12),
                            Wrap(spacing: 8, children: [
                              OutlinedButton(
                                onPressed: ownerSession.openVerificationUrl,
                                child: Text(uiText("Открыть браузер снова")),
                              ),
                              TextButton(
                                onPressed: ownerSession.cancelPairing,
                                child: Text(uiText("Отмена")),
                              ),
                            ]),
                          ] else if (locugard &&
                              serverConfigured &&
                              paired) ...[
                            FilledButton(
                              onPressed: busy ? null : login,
                              child: Text(busy
                                  ? uiText("Выполняется вход…")
                                  : Platform.isAndroid
                                      ? uiText("Войти по биометрии / PIN")
                                      : uiText("Войти через Windows Hello")),
                            ),
                            const SizedBox(height: 8),
                            TextButton(
                              onPressed: busy ? null : pair,
                              child:
                                  Text(uiText("Привязать заново через браузер")),
                            ),
                          ] else if (locugard && serverConfigured) ...[
                            FilledButton(
                              onPressed: busy ? null : pair,
                              child: Text(busy
                                  ? uiText("Подключение…")
                                  : uiText(
                                      "Подключить через браузер (LocuGard)")),
                            ),
                          ],
                          if (ownerSession.canReadCache && p == null)
                            TextButton(
                                onPressed: busy ? null : readCache,
                                child: Text(uiText(
                                    "Открыть сохранённый чат без сети"))),
                          if (error != null) ...[
                            const SizedBox(height: 12),
                            Text(error!,
                                style:
                                    TextStyle(color: theme.colorScheme.error),
                                textAlign: TextAlign.center),
                          ],
                        ],
                      ),
                    ),
                  ),
                )),
                Positioned(
                  top: 8,
                  right: 8,
                  child: SafeArea(
                    child: IconButton(
                      key: const ValueKey('login_server_settings_button'),
                      tooltip: uiText("Настройки сервера"),
                      icon: const Icon(Icons.settings_outlined, size: 20),
                      color: theme.colorScheme.onSurfaceVariant,
                      onPressed: (busy || p != null) ? null : openServerSettings,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
}

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final appearanceApi = ChatApi();
  final _prefs = AppPrefs.current;
  Timer? appearanceTimer;
  @override
  void initState() {
    super.initState();
    _prefs.addListener(_onPrefsChanged);
    if (!_prefs.showsDestination(_page)) {
      _page = _prefs.visibleDestinations.first;
    }
    unawaited(Appearance.current.sync(appearanceApi));
    appearanceTimer = Timer.periodic(const Duration(seconds: 8),
        (_) => Appearance.current.sync(appearanceApi));
  }

  AppDestination _page = AppDestination.chat;
  bool? expandedNavigation;
  final draft = TextEditingController();

  void _onPrefsChanged() {
    setState(() {
      if (!_prefs.showsDestination(_page)) {
        _page = _prefs.visibleDestinations.first;
      }
    });
  }

  @override
  void dispose() {
    appearanceTimer?.cancel();
    _prefs.removeListener(_onPrefsChanged);
    appearanceApi.client.close();
    draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final extended =
        expandedNavigation ?? MediaQuery.sizeOf(context).width >= 1040;
    const railWidth = 72.0;
    const expandedRailWidth = 208.0;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final destinations = _prefs.visibleDestinations;
    final selectedIndex = destinations.indexOf(_page);
    final hasMenu = destinations.length > 1;
    void select(int index) => setState(() => _page = destinations[index]);
    return Scaffold(
      appBar: AppBar(
          toolbarHeight: 48,
          title: Text('Apogeus', style: theme.textTheme.titleMedium),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Divider(height: 1, color: cs.outlineVariant),
          ),
          actions: [
            if (WindowsSession.enabled)
              IconButton(
                  onPressed: WindowsSession.current.logout,
                  icon: const Icon(Icons.logout),
                  tooltip: uiText("Выйти и сменить подключение"))
          ]),
      body: SafeArea(
          child: Row(children: [
        if (wide && hasMenu)
          NavigationRail(
            selectedIndex: selectedIndex,
            onDestinationSelected: select,
            backgroundColor: cs.surfaceContainer,
            minWidth: railWidth,
            minExtendedWidth: expandedRailWidth,
            extended: extended,
            indicatorShape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
            leading: Builder(
              builder: (context) {
                final animation = NavigationRail.extendedAnimation(context);
                return AnimatedBuilder(
                  animation: animation,
                  builder: (context, child) => SizedBox(
                    width: railWidth +
                        (expandedRailWidth - railWidth) * animation.value,
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: child,
                    ),
                  ),
                  child: SizedBox(
                    width: railWidth,
                    child: Center(
                      child: IconButton(
                        tooltip: extended
                            ? uiText("Свернуть навигацию")
                            : uiText("Развернуть навигацию"),
                        onPressed: () =>
                            setState(() => expandedNavigation = !extended),
                        icon: Icon(extended ? Icons.menu_open : Icons.menu),
                      ),
                    ),
                  ),
                );
              },
            ),
            destinations: [
              for (final item in destinations)
                NavigationRailDestination(
                    icon: Icon(item.icon), label: Text(item.label))
            ],
          ),
        if (wide && hasMenu) const VerticalDivider(width: 1),
        Expanded(
          key: const ValueKey('workspace'),
          child: IndexedStack(index: _page.index, children: [
            for (final item in AppDestination.values)
              switch (item) {
                AppDestination.chat =>
                  ChatScreen(draft: draft, active: _page == item),
                AppDestination.projects =>
                  ProjectsScreen(active: _page == item),
                AppDestination.notes => NotesScreen(active: _page == item),
                AppDestination.calendar =>
                  CalendarScreen(active: _page == item),
                AppDestination.proposals =>
                  ProposalsScreen(active: _page == item),
                AppDestination.settings => OwnerSettings(active: _page == item),
              },
          ]),
        ),
      ])),
      bottomNavigationBar: wide
          ? ColoredBox(
              color: cs.surfaceContainerLow,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Divider(height: 1),
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Text(
                      'Apogeus / $currentVersionLabel',
                      textAlign: TextAlign.end,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(fontFamily: plexMono),
                    ),
                  ),
                ],
              ),
            )
          : hasMenu
              ? MobileDestinationBar(
                  destinations: destinations,
                  selected: _page,
                  onSelected: (item) {
                    if (_prefs.showsDestination(item)) {
                      setState(() => _page = item);
                    }
                  },
                )
              : null,
    );
  }
}
