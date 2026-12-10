import 'ui_strings.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'local_ca.dart';
import 'session_key.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

class PairingPrompt {
  const PairingPrompt({
    required this.pairId,
    required this.pollSecret,
    required this.userCode,
    required this.verificationUrl,
    required this.keyFingerprint,
  });

  final String pairId;
  final String pollSecret;
  final String userCode;
  final String verificationUrl;
  final String keyFingerprint;
}

Uri directServerOrigin(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.authority.contains('@') ||
      uri.port < 1 || uri.port > 65535 ||
      uri.hasQuery ||
      uri.hasFragment ||
      !['', '/', '/api/v1', '/api/v1/'].contains(uri.path)) {
    throw  FormatException(
        uiText("Введите адрес сервера, например http://127.0.0.1:8766."));
  }
  final local = ['127.0.0.1', 'localhost', '::1'].contains(uri.host);
  if (uri.scheme != 'https' && !(local && uri.scheme == 'http')) {
    throw  FormatException(
        uiText("Для другого компьютера укажите адрес HTTPS. HTTP доступен на этом устройстве."));
  }
  return Uri.parse(uri.origin);
}

String locugardServerOrigin(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty ||
      uri.authority.contains('@') || uri.hasQuery || uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/') || uri.port < 1 || uri.port > 65535) {
    throw FormatException(uiText('Введите HTTPS-адрес сервера без пути, например https://server.example:8443.'));
  }
  return uri.origin;
}

class WindowsSession extends ChangeNotifier {
  WindowsSession({this.profileDirectory});
  final Directory? profileDirectory;
  static final current = WindowsSession();
  static bool get enabled =>
      (Platform.isWindows || Platform.isAndroid) &&
      (kReleaseMode ||
          !(const bool.fromEnvironment('APOGEUS_CORE') ||
              const bool.hasEnvironment('APOGEUS_API') ||
              const bool.fromEnvironment('APOGEUS_MOCK')));
  String locugardOrigin = '';
  String identity = '';
  static const _authChannel = MethodChannel('apogeus/auth');

  static const defaultDirectOrigin = 'http://127.0.0.1:8766';
  String directOrigin = defaultDirectOrigin;
  bool useLocuGard = false;
  String? _verifiedOrigin;
  String? _verifiedIdentity;
  String? _verifiedSession;
  bool? _verifiedLocuGard;
  bool get canReadCache =>
      _verifiedOrigin == apiOrigin &&
      _verifiedLocuGard == useLocuGard &&
      (!useLocuGard || (identity.isNotEmpty && _verifiedIdentity == identity)) &&
      _verifiedSession != null;
  String get apiOrigin => useLocuGard ? locugardOrigin : directOrigin;

  String? token;
  String? _refresh;
  Timer? _timer;
  bool ready = false;
  int generation = 0;
  PairingPrompt? pairing;
  bool _pairingCancelled = false;
  Future<void>? _initialization;
  final _deviceIds = <String, String>{};

  Future<File> _profileFile() async {
    final dir = profileDirectory ?? await getApplicationSupportDirectory();
    return File.fromUri(dir.uri.resolve('connection.json'));
  }

  Future<void> saveProfile() async {
    final f = await _profileFile();
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(
        jsonEncode({
          'direct_origin': directOrigin,
          'channel_origin': locugardOrigin,
          'identity_origin': identity,
          'device_ids': _deviceIds,
          'locugard': useLocuGard,
          'verified_origin': _verifiedOrigin,
          'verified_identity': _verifiedIdentity,
          'verified_session': _verifiedSession,
          'verified_locugard': _verifiedLocuGard
        }),
        flush: true);
    await tmp.rename(f.path);
  }

  Future<void> selectMode(bool locugard) async {
    if (ready || pairing != null) return;
    useLocuGard = locugard;
    notifyListeners();
    await saveProfile();
  }

  Future<void> configureServers({required String server, required String identityServer}) async {
    if (ready || pairing != null || token != null) {
      throw StateError(uiText('Для смены сервера выйдите из текущей сессии.'));
    }
    final oldSettings = (directOrigin, locugardOrigin, identity);
    if (useLocuGard) {
      final channel = locugardServerOrigin(server);
      final auth = locugardServerOrigin(identityServer);
      locugardOrigin = channel;
      identity = auth;
    } else {
      directOrigin = directServerOrigin(server).origin;
    }
    try {
      await saveProfile();
    } catch (_) {
      directOrigin = oldSettings.$1;
      locugardOrigin = oldSettings.$2;
      identity = oldSettings.$3;
      rethrow;
    }
    notifyListeners();
  }

  Never _wrongDirectService() => throw FormatException(uiText(
      "По этому адресу нет канала владельца Apogeus. Откройте настройки сервера и проверьте адрес и порт."));

  Object? _directJson(http.Response response) {
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      _wrongDirectService();
    }
  }

  Future<void> checkDirectServer([String? address]) async {
    final target = directServerOrigin(address ?? directOrigin);
    final response = await _request('${target.origin}/api/v1/session', null, locugard: false);
    if (response.statusCode >= 500) {
      throw FormatException(uiText("Канал владельца вернул HTTP {0}. Проверьте адрес и запуск сервера.", [response.statusCode]));
    }
    if (response.statusCode != 401) _wrongDirectService();
    final body = _directJson(response);
    if (body is! Map || body['error'] is! Map || body['error']['code'] != 'unauthorized') {
      _wrongDirectService();
    }
  }

  Future<void> directLogin(String address, String credential) async {
    if (ready) throw StateError(uiText("Для смены сервера выйдите из текущей сессии."));
    final target = directServerOrigin(address);
    final bearer = credential.trim();
    if (bearer.isEmpty || !RegExp(r'^[!-~]+$').hasMatch(bearer)) {
      throw  FormatException(uiText("Введите токен владельца сервера."));
    }
    useLocuGard = false;
    directOrigin = target.origin;
    await saveProfile();
    final response =
        await _request('$directOrigin/api/v1/session', bearer, locugard: false);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw StateError(
          uiText("Токен отклонён. Скопируйте токен владельца с этого сервера и повторите вход."));
    }
    if (response.statusCode != 200) {
      throw StateError(
          uiText("Канал владельца вернул HTTP {0}. Проверьте адрес и запуск сервера.", [response.statusCode]));
    }
    final session = _directJson(response);
    if (session is! Map || session['role'] != 'owner') {
      throw StateError(uiText("Адрес не подтвердил сессию владельца Apogeus."));
    }
    await rememberOwner(session);
    generation++;
    token = bearer;
    ready = true;
    notifyListeners();
  }

  Future<void> rememberOwner(Map session) async {
    _verifiedOrigin = apiOrigin;
    _verifiedIdentity = useLocuGard ? identity : null;
    _verifiedLocuGard = useLocuGard;
    _verifiedSession = chatSessionKey(session);
    await saveProfile();
  }

  Future<String> unlockCachedSession() async {
    if (!canReadCache ||
        await _authChannel.invokeMethod<bool>(
                'verifyUser', {'message': uiText('Открыть сохранённый чат')}) !=
            true) {
      throw StateError(
          uiText("Для чтения истории подтвердите личность на этом устройстве."));
    }
    return _verifiedSession!;
  }

  Future<void> init() => _initialization ??= _loadProfile();

  Future<void> _loadProfile() async {
    try {
      final profile = await _profileFile();
      if (await profile.exists()) {
        final raw = jsonDecode(await profile.readAsString());
        if (raw is! Map) {
          throw const FormatException('Invalid connection profile');
        }
        directOrigin = directServerOrigin('${raw['direct_origin'] ?? defaultDirectOrigin}').origin;
        if (raw['channel_origin'] case final String value when value.isNotEmpty) {
          locugardOrigin = locugardServerOrigin(value);
        }
        if (raw['identity_origin'] case final String value when value.isNotEmpty) {
          identity = locugardServerOrigin(value);
        }
        if (raw['device_ids'] case final Map devices) {
          for (final entry in devices.entries) {
            if (entry.key is String && entry.value is String && entry.value.isNotEmpty) {
              _deviceIds[entry.key] = entry.value;
            }
          }
        }
        useLocuGard = raw['locugard'] == true;
        if (raw['verified_origin'] case final String value) {
          _verifiedOrigin = value;
        }
        if (raw['verified_session'] case final String value) {
          _verifiedSession = value;
        }
        if (raw['verified_locugard'] case final bool value) {
          _verifiedLocuGard = value;
        }
        _verifiedIdentity = raw['verified_identity'] as String?;
        if (!raw.containsKey('identity_origin') &&
            _verifiedLocuGard == true && _verifiedOrigin != null) {
          // Earlier releases used the verified channel host and identity port 8443.
          locugardOrigin = locugardServerOrigin(_verifiedOrigin!);
          identity = Uri.parse(locugardOrigin).replace(port: 8443).origin;
          _verifiedIdentity = identity;
          final legacy = Platform.isWindows && profileDirectory == null
              ? File('${Platform.environment['LOCALAPPDATA']}/Apogeus/device-id')
              : File.fromUri(profile.parent.uri.resolve('device-id'));
          if (await legacy.exists()) {
            final device = (await legacy.readAsString()).trim();
            if (device.isNotEmpty) _deviceIds[identity] = device;
          }
          await saveProfile();
        }
      }
    } on Exception {/* A missing or malformed profile starts in direct mode. */}
    notifyListeners();
  }

  bool get hasDeviceId => _deviceIds.containsKey(identity);

  String get _helperPath => File(Platform.resolvedExecutable)
      .parent
      .uri
      .resolve('data/locugard-windows.ps1')
      .toFilePath();

  String get _shellPath =>
      '${Platform.environment['SystemRoot']}/System32/WindowsPowerShell/v1.0/powershell.exe';

  static Future<void> openExternalUrl(String url) async {
    if (url.isEmpty) return;
    if (Platform.isWindows) {
      final uri = Uri.parse(url);
      if (!{'https', 'http'}.contains(uri.scheme) ||
          !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw StateError(uiText('Нет корректной ссылки'));
      }
    } else if (Platform.isAndroid) {
      await _authChannel.invokeMethod('openUrl', {'url': url});
    }
  }

  Future<void> openVerificationUrl() async {
    final url = pairing?.verificationUrl;
    if (url == null || url.isEmpty) return;
    final uri = Uri.parse(url);
    if (uri.scheme != 'https' || uri.host.isEmpty || uri.authority.contains('@') || uri.origin != identity) {
      throw FormatException(uiText('Нет корректной ссылки'));
    }
    await openExternalUrl(url);
  }

  void cancelPairing() {
    _pairingCancelled = true;
    pairing = null;
    notifyListeners();
  }

  Uint8List _hexToBytes(String hex) {
    final clean = hex.trim();
    if (clean.isEmpty || clean.length.isOdd) {
      throw const FormatException('Invalid hex challenge');
    }
    final out = Uint8List(clean.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  Future<Map<String, dynamic>> _postIdentity(
      http.Client client, String path, Map<String, dynamic> body) async {
    final req = http.Request('POST', Uri.parse('$identity$path'))
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode(body);
    final res = await client
        .send(req)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 12));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      if (path == '/auth/app/login/verify' && res.statusCode == 403) {
        Object? rejection;
        try {
          rejection = jsonDecode(utf8.decode(res.bodyBytes));
        } on FormatException {
          // A proxy can return an HTML error page instead of LocuGard JSON.
        }
        if (rejection is Map && rejection['error'] == 'user_verification_required') {
          throw StateError(uiText("LocuGard не принял ключ доступа (passkey). Проверьте, что выбран ключ этого аккаунта. Если ошибка повторится, проверьте настройки входа Android в LocuGard."));
        }
      }
      throw StateError('LocuGard $path: HTTP ${res.statusCode}');
    }
    return jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  }

  Future<String> _androidSign(String operation, String rpId, String subject,
      String challengeHex) async {
    final prefix = utf8.encode('locugard:$operation:$rpId:$subject:');
    final challenge = _hexToBytes(challengeHex);
    final payload = Uint8List(prefix.length + challenge.length)
      ..setRange(0, prefix.length, prefix)
      ..setRange(prefix.length, prefix.length + challenge.length, challenge);
    final sig = await _authChannel.invokeMethod<String>(
      'sign',
      {'payload': payload, 'origin': identity},
    );
    if (sig == null || sig.isEmpty) {
      throw StateError(uiText("Не удалось подписать вызов ключом устройства"));
    }
    return sig;
  }

  Future<Map<String, dynamic>> _startPairingSession() async {
    if (Platform.isWindows) {
      final result = await Process.run(_shellPath, [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        _helperPath,
        'pair',
        '-Origin', identity,
      ]);
      if (result.exitCode != 0) {
        final detail = (result.stderr as String).trim();
        throw StateError(detail.isEmpty
            ? uiText("Не удалось начать привязку устройства")
            : uiText("Не удалось начать привязку: {0}", [detail]));
      }
      return jsonDecode(result.stdout as String) as Map<String, dynamic>;
    }
    final client = ownerHttpClient(locugard: true);
    try {
      final devName =
          await _authChannel.invokeMethod<String>('getDeviceName') ??
              'Apogeus Android';
      final challenge = await _postIdentity(client, '/auth/app/pair/start', {
        'device_name': devName,
        'hardware_binding': true,
      });
      final pairId = challenge['pair_id'] as String;
      final pollSecret = challenge['poll_secret'] as String;
      final rpId = challenge['rp_id'] as String;
      if (rpId != Uri.parse(identity).host) {
        throw FormatException(uiText('LocuGard прислал неверный запрос passkey.'));
      }
      final challengeHex = challenge['challenge_hex'] as String;
      final pem = await _authChannel.invokeMethod<String>('ensureKey', {'origin': identity});
      if (pem == null || pem.isEmpty) {
        throw StateError(uiText("Не удалось создать ключ в Android KeyStore"));
      }
      final sig = await _androidSign('app_pair', rpId, pairId, challengeHex);
      final submitted =
          await _postIdentity(client, '/auth/app/pair/submit-key', {
        'pair_id': pairId,
        'poll_secret': pollSecret,
        'public_key_pem': pem,
        'signature_b64': sig,
      });
      return {
        'pair_id': pairId,
        'poll_secret': pollSecret,
        'user_code': submitted['user_code'],
        'verification_url': submitted['verification_url'],
        'key_fingerprint': submitted['key_fingerprint'],
        'expires_at': submitted['expires_at'],
      };
    } finally {
      client.close();
    }
  }

  Future<void> _waitForForeground() async {
    if (!Platform.isAndroid) return;
    final binding = WidgetsBinding.instance;
    if (binding.lifecycleState == AppLifecycleState.resumed) return;
    final done = Completer<void>();
    late final _ResumeObserver obs;
    obs = _ResumeObserver(() {
      if (!done.isCompleted) done.complete();
    });
    binding.addObserver(obs);
    try {
      await done.future.timeout(const Duration(minutes: 2));
      await Future<void>.delayed(const Duration(milliseconds: 250));
    } finally {
      binding.removeObserver(obs);
    }
  }

  Future<void> pairAndLogin() async {
    if (identity.isEmpty || locugardOrigin.isEmpty) {
      throw FormatException(uiText('Укажите адреса Apogeus и LocuGard в настройках подключения.'));
    }
    _pairingCancelled = false;
    final data = await _startPairingSession();
    final prompt = PairingPrompt(
      pairId: data['pair_id'] as String,
      pollSecret: data['poll_secret'] as String,
      userCode: data['user_code'] as String,
      verificationUrl: data['verification_url'] as String,
      keyFingerprint: (data['key_fingerprint'] as String?) ?? '',
    );
    pairing = prompt;
    notifyListeners();

    final client = ownerHttpClient(locugard: true);
    try {
      await openVerificationUrl();
      final deadline = DateTime.now().add(const Duration(minutes: 5));
      while (!_pairingCancelled && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (_pairingCancelled) return;
        final body = await _postIdentity(client, '/auth/app/pair/status', {
          'pair_id': prompt.pairId,
          'poll_secret': prompt.pollSecret,
        });
        final st = body['status'] as String?;
        if (st == 'approved') {
          final deviceId = (body['device_id'] as String?)?.trim() ?? '';
          if (deviceId.isEmpty) {
            throw StateError(uiText("LocuGard не вернул device_id"));
          }
          _deviceIds[identity] = deviceId;
          await saveProfile();
          pairing = null;
          notifyListeners();
          await _waitForForeground();
          await login();
          return;
        }
        if (st == 'denied' || st == 'rejected' || st == 'expired') {
          throw StateError(st == 'expired'
              ? uiText("Время привязки истекло")
              : uiText("Привязка отклонена в LocuGard"));
        }
      }
      if (!_pairingCancelled) {
        throw StateError(uiText("Время ожидания подтверждения истекло"));
      }
    } finally {
      client.close();
      if (pairing?.pairId == prompt.pairId) {
        pairing = null;
        notifyListeners();
      }
    }
  }

  Future<Map<String, dynamic>> authenticateAndroidDevice(
      http.Client client, String device) async {
    final challenge = await _postIdentity(
        client, '/auth/app/login/options', {'device_id': device});
    final options = challenge['passkey_options'];
    final rp = Uri.parse(identity).host;
    final hex = challenge['challenge_hex'];
    if (options is! Map<String, dynamic> ||
        hex is! String ||
        challenge['rp_id'] != rp ||
        options['rpId'] != rp ||
        options['userVerification'] != 'required' ||
        options['challenge'] !=
            base64Url.encode(_hexToBytes(hex)).replaceAll('=', '')) {
      throw  FormatException(uiText("LocuGard прислал неверный запрос passkey."));
    }
    final signature = await _androidSign('app_login', rp, device, hex);
    String? raw;
    try {
      raw = await _authChannel.invokeMethod<String>(
          'getPasskeyAssertion', {'options': jsonEncode(options)});
    } on PlatformException catch (e) {
      throw StateError(switch (e.code) {
        'passkey_cancelled' => uiText("Подтверждение входа отменено."),
        'passkey_missing' => uiText("Не найден passkey аккаунта LocuGard."),
        _ => uiText("Android не смог получить passkey для этого сервера LocuGard."),
      });
    }
    final assertion = raw == null ? null : jsonDecode(raw);
    if (assertion is! Map<String, dynamic> ||
        assertion['type'] != 'public-key' ||
        assertion['rawId'] is! String ||
        assertion['response'] is! Map) {
      throw  FormatException(uiText("Android не вернул подтверждение passkey."));
    }
    return _postIdentity(client, '/auth/app/login/verify', {
      'device_id': device,
      'challenge_id': challenge['challenge_id'],
      'signature_b64': signature,
      'passkey_assertion': assertion,
      'audience': 'apogeus',
    });
  }

  Future<void> login() async {
    await init();
    if (!hasDeviceId) {
      throw StateError(
          uiText("Устройство ещё не привязано. Нажмите «Подключить через браузер»."));
    }
    final device = _deviceIds[identity]!;
    Map<String, dynamic> sessionPair;
    if (defaultTargetPlatform == TargetPlatform.windows) {
      final result = await Process.run(_shellPath, [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        _helperPath,
        'login',
        '-Origin', identity,
        '-DeviceId',
        device,
      ]);
      if (result.exitCode != 0) {
        throw StateError(
            uiText("Не удалось войти в LocuGard. Проверьте подключение и выберите passkey привязанного аккаунта."));
      }
      sessionPair = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    } else {
      final client = ownerHttpClient(locugard: true);
      try {
        sessionPair = await authenticateAndroidDevice(client, device);
      } finally {
        client.close();
      }
    }
    _install(sessionPair);
    try {
      final response = await _request('$locugardOrigin/api/v1/session', token!);
      if (response.statusCode != 200 ||
          jsonDecode(response.body)['role'] != 'owner') {
        throw StateError(uiText("Канал Apogeus не подтвердил доступ владельца"));
      }
      await rememberOwner(jsonDecode(response.body) as Map);
      generation++;
      ready = true;
      notifyListeners();
    } catch (_) {
      await logout();
      rethrow;
    }
  }

  Future<http.Response> _request(String url, String? bearer,
      {bool post = false, bool locugard = true}) async {
    final request = http.Request(post ? 'POST' : 'GET', Uri.parse(url))
      ..followRedirects = false;
    if (bearer != null) request.headers['Authorization'] = 'Bearer $bearer';
    final client = ownerHttpClient(locugard: locugard);
    try {
      return await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 10));
    } finally {
      client.close();
    }
  }

  void _install(Map<String, dynamic> pair) {
    token = pair['access_token'] as String;
    final refresh = _refresh = pair['refresh_token'] as String;
    _timer?.cancel();
    _timer = Timer(Duration(seconds: ((pair['access_expires_in'] as int) ~/ 2)),
        () async {
      final client = ownerHttpClient(locugard: true);
      try {
        final body = await _postIdentity(
            client, '/auth/app/refresh', {'refresh_token': refresh});
        if (_refresh != refresh) return;
        _install(body);
      } catch (_) {
        if (_refresh == refresh) await logout();
      } finally {
        client.close();
      }
    });
  }

  Future<void> logout() async {
    generation++;
    final old = token;
    final revoke = useLocuGard;
    _timer?.cancel();
    token = _refresh = null;
    ready = false;
    notifyListeners();
    if (old != null && revoke) {
      try {
        await _request('$identity/auth/app/logout', old, post: true);
      } on Exception {/* Local credentials have been discarded. */}
    }
  }
}

class _ResumeObserver with WidgetsBindingObserver {
  _ResumeObserver(this.onResumed);
  final VoidCallback onResumed;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResumed();
  }
}
