import 'dart:async';
import 'dart:io';

import 'package:apogeus_app/windows_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Windows login delegates to passkey once; cached chat requires Hello',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final dir = await Directory.systemTemp.createTemp('apogeus-hello-');
    addTearDown(() => dir.delete(recursive: true));
    final device = File.fromUri(dir.uri.resolve('device-id'));
    await device.writeAsString('test-device');
    final executable = File.fromUri(dir.uri.resolve('app.exe'));
    final helper = File.fromUri(dir.uri.resolve('data/locugard-windows.ps1'));
    await helper.parent.create();
    await helper.writeAsString(r'''
param($Action, $DeviceId, $Origin)
if ($Action -eq 'login' -and $DeviceId -eq 'test-device' -and $Origin -eq 'https://lab.example:8443') {
    Add-Content "$PSScriptRoot/calls" 'passkey'
}
exit 1
''');
    const channel = MethodChannel('apogeus/auth');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final prompts = <String>[];
    var consent = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'verifyUser');
      prompts.add(call.arguments['message'] as String);
      return consent;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await File.fromUri(dir.uri.resolve('connection.json')).writeAsString(
        '{"locugard":true,"verified_origin":"https://lab.example:8766",'
        '"verified_locugard":true,"verified_session":"test-owner"}');
    final session = WindowsSession(profileDirectory: dir);
    await session.init();
    expect(session.identity, 'https://lab.example:8443');
    expect(session.hasDeviceId, isTrue);
    final outer = Zone.current;
    await IOOverrides.runZoned(() async {
      await expectLater(session.login(), throwsStateError);
    }, createFile: (path) {
      if (path == Platform.resolvedExecutable) return executable;
      return outer.run(() => File(path));
    });
    expect(prompts, isEmpty);
    expect(await File.fromUri(helper.parent.uri.resolve('calls')).readAsLines(),
        ['passkey']);
    expect(session.token, isNull);
    await expectLater(session.unlockCachedSession(), throwsStateError);
    consent = true;
    expect(await session.unlockCachedSession(), contains('test-owner'));
    expect(prompts, List.filled(2, 'Открыть сохранённый чат'));
  }, skip: !Platform.isWindows);
}
