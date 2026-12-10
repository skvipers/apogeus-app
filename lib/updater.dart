import 'ui_strings.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'windows_session.dart';
import 'local_ca.dart';

const currentAppVersion =
    String.fromEnvironment('APOGEUS_APP_VERSION', defaultValue: '0.1.0');
const currentAppBuild =
    int.fromEnvironment('APOGEUS_APP_BUILD', defaultValue: 7);

String get currentVersionLabel => '$currentAppVersion+$currentAppBuild';

class UpdateInfo {
  const UpdateInfo({
    required this.version,
    required this.build,
    required this.notes,
    required this.url,
    this.appInstallerUrl,
    this.sha256,
    this.size,
  });

  final String version;
  final int build;
  final String notes;
  final String url;
  final String? appInstallerUrl;
  final String? sha256;
  final int? size;

  String get label => '$version+$build';
}

UpdateInfo? parseUpdateManifest(
  Map<String, dynamic> data, {
  required int currentBuild,
  required bool isWindows,
}) {
  final build = data['build'];
  final version = data['version'];
  if (build is! int || version is! String || build <= currentBuild) {
    return null;
  }
  final artifacts = data['artifacts'];
  if (artifacts is! Map) return null;
  final platform = artifacts[isWindows ? 'windows' : 'android'];
  if (platform is! Map) return null;
  final url = platform['url'];
  if (url is! String || url.isEmpty) return null;
  final appInstaller = platform['appinstaller_url'];
  return UpdateInfo(
    version: version,
    build: build,
    notes: (data['notes'] is String) ? (data['notes'] as String).trim() : '',
    url: url,
    appInstallerUrl:
        appInstaller is String && appInstaller.isNotEmpty ? appInstaller : null,
    sha256: platform['sha256'] is String ? platform['sha256'] as String : null,
    size: platform['size'] is int ? platform['size'] as int : null,
  );
}

class AppUpdater extends ChangeNotifier {
  static final current = AppUpdater();

  UpdateInfo? available;
  bool checking = false;
  bool downloading = false;
  double? downloadProgress;
  bool checkedOnce = false;
  bool releasePublished = false;
  bool dismissed = false;
  String? error;
  String? _origin;
  int _checkId = 0;

  Future<UpdateInfo?> check(Uri apiBase, {bool manual = false}) async {
    if (_origin != apiBase.origin) {
      _origin = apiBase.origin;
      checkedOnce = checking = dismissed = releasePublished = false;
      available = null;
    }
    if (checking) return available;
    if (!manual && checkedOnce) return available;
    final id = ++_checkId;
    checking = true;
    error = null;
    if (manual) dismissed = false;
    notifyListeners();
    final client = ownerHttpClient(locugard: WindowsSession.current.useLocuGard && apiBase.origin == WindowsSession.current.locugardOrigin);
    try {
      final uri = apiBase.resolve('/releases/latest.json');
      final res = await client.get(uri).timeout(const Duration(seconds: 8));
      if (id != _checkId) return null;
      if (res.statusCode == 404) {
        checkedOnce = true;
        releasePublished = false;
        available = null;
        return null;
      }
      if (res.statusCode != 200) {
        error =
            uiText("Сервер обновлений вернул HTTP {0}. Повторите проверку позже.", [res.statusCode]);
        return available;
      }
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      final platformKey = Platform.isWindows ? 'windows' : 'android';
      if (decoded is! Map<String, dynamic> ||
          decoded['version'] is! String ||
          decoded['build'] is! int ||
          decoded['artifacts'] is! Map) {
        throw  FormatException(uiText("Некорректное описание выпуска"));
      }
      final artifact = decoded['artifacts'][platformKey];
      if (artifact != null &&
          (artifact is! Map ||
              artifact['url'] is! String ||
              (artifact['url'] as String).isEmpty)) {
        throw  FormatException(uiText("Отсутствует ссылка на установщик"));
      }
      available = parseUpdateManifest(
        decoded,
        currentBuild: currentAppBuild,
        isWindows: Platform.isWindows,
      );
      checkedOnce = true;
      releasePublished = artifact != null;
      return available;
    } catch (e) {
      if (id == _checkId) error = uiText("Не удалось проверить обновления: {0}", [e]);
      return available;
    } finally {
      client.close();
      if (id == _checkId) {
        checking = false;
        notifyListeners();
      }
    }
  }

  void dismiss() {
    dismissed = true;
    notifyListeners();
  }

  Future<bool> launchUpdate() async {
    final info = available;
    if (info == null || downloading) return false;
    if (Platform.isWindows) {
      downloading = true;
      downloadProgress = 0;
      error = null;
      notifyListeners();
      final client = http.Client();
      try {
        final uri = Uri.parse(info.url);
        final rawName = uri.pathSegments.isNotEmpty
            ? uri.pathSegments.last
            : 'Apogeus-${info.version}.${info.build}-x64.msix';
        final safeName = rawName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        final fileName = safeName.toLowerCase().endsWith('.msix')
            ? safeName
            : '$safeName.msix';
        final outDir = Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}ApogeusUpdates',
        );
        await outDir.create(recursive: true);
        final target = File('${outDir.path}${Platform.pathSeparator}$fileName');
        final part = File('${target.path}.part');
        if (await part.exists()) {
          await part.delete();
        }
        final req = http.Request('GET', uri);
        final res = await client.send(req).timeout(const Duration(seconds: 30));
        if (res.statusCode != 200) {
          throw HttpException('HTTP ${res.statusCode}', uri: uri);
        }
        final total = res.contentLength ?? info.size ?? 0;
        var received = 0;
        final sink = part.openWrite();
        try {
          await for (final chunk
              in res.stream.timeout(const Duration(seconds: 60))) {
            sink.add(chunk);
            received += chunk.length;
            if (total > 0) {
              downloadProgress = (received / total).clamp(0.0, 1.0);
              notifyListeners();
            }
          }
          await sink.flush();
        } finally {
          await sink.close();
        }
        if (await target.exists()) {
          await target.delete();
        }
        await part.rename(target.path);
        await Process.start(
          'cmd',
          ['/c', 'start', '', target.path],
          runInShell: false,
        );
        return true;
      } catch (e) {
        error = uiText("Не удалось скачать обновление: {0}", [e]);
        return false;
      } finally {
        client.close();
        downloading = false;
        downloadProgress = null;
        notifyListeners();
      }
    }
    if (Platform.isAndroid) {
      try {
        await WindowsSession.openExternalUrl(info.url);
        return true;
      } catch (e) {
        error = uiText("Не удалось открыть загрузку APK: {0}", [e]);
        notifyListeners();
        return false;
      }
    }
    return false;
  }
}
