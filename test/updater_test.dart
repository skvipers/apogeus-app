import 'dart:io';

import 'package:apogeus_app/updater.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
      'release status distinguishes server error, unpublished and current build',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var status = 503;
    server.listen((request) async {
      request.response.statusCode = status;
      if (status == 200) {
        request.response.write('{"version":"0.1.0","build":1,"artifacts":'
            '{"windows":{"url":"https://example.test/a.msix"},'
            '"android":{"url":"https://example.test/a.apk"}}}');
      }
      await request.response.close();
    });
    final updater = AppUpdater();
    addTearDown(updater.dispose);
    final base = Uri.parse('http://127.0.0.1:${server.port}');
    await updater.check(base);
    expect(updater.error, contains('503'));
    expect(updater.checkedOnce, isFalse);
    status = 404;
    await updater.check(base);
    expect(updater.error, isNull);
    expect(updater.checkedOnce, isTrue);
    expect(updater.releasePublished, isFalse);
    status = 200;
    await updater.check(base, manual: true);
    expect(updater.releasePublished, isTrue);
    expect(updater.available, isNull);
  });

  final sample = {
    'version': '0.1.0',
    'build': 9,
    'api_version': 1,
    'notes': 'Автообновление и фиксы',
    'artifacts': {
      'windows': {
        'filename': 'Apogeus-0.1.0.9-x64.msix',
        'url':
            'https://updates.example:8766/releases/Apogeus-0.1.0.9-x64.msix',
        'appinstaller_url':
            'https://updates.example:8766/releases/Apogeus.appinstaller',
        'sha256': 'abc123',
        'size': 12345,
      },
      'android': {
        'filename': 'Apogeus-0.1.0+9.apk',
        'url': 'https://updates.example:8766/releases/Apogeus-0.1.0+9.apk',
        'sha256': 'def456',
        'size': 23456,
      },
    },
  };

  test('parseUpdateManifest returns UpdateInfo when build is newer', () {
    final win = parseUpdateManifest(sample, currentBuild: 8, isWindows: true);
    expect(win, isNotNull);
    expect(win!.label, '0.1.0+9');
    expect(win.appInstallerUrl,
        'https://updates.example:8766/releases/Apogeus.appinstaller');
    expect(win.notes, 'Автообновление и фиксы');

    final android =
        parseUpdateManifest(sample, currentBuild: 8, isWindows: false);
    expect(android, isNotNull);
    expect(android!.url,
        'https://updates.example:8766/releases/Apogeus-0.1.0+9.apk');
    expect(android.appInstallerUrl, isNull);
  });

  test('parseUpdateManifest returns null when already up to date', () {
    expect(
        parseUpdateManifest(sample, currentBuild: 9, isWindows: true), isNull);
    expect(
        parseUpdateManifest(sample, currentBuild: 10, isWindows: true), isNull);
  });
}
