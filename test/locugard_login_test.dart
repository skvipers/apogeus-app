import 'dart:convert';

import 'package:apogeus_app/windows_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('apogeus/auth');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const identity = 'https://auth.example:9443';
  final rp = Uri.parse(identity).host;
  final session = WindowsSession()..identity = identity;
  const assertion = {
    'type': 'public-key',
    'rawId': 'fixture',
    'response': {'clientDataJSON': 'opaque-client-data', 'signature': 'opaque'},
  };
  late Map<String, dynamic> options;
  late List<String> requests;
  late List<String> calls;
  late http.Client client;
  late bool cancelled;
  late int verifyStatus;

  setUp(() {
    options = {
      'rpId': rp,
      'challenge': '-_8',
      'userVerification': 'required',
      'timeout': 60000,
    };
    requests = [];
    calls = [];
    cancelled = false;
    verifyStatus = 200;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'sign') {
        expect(call.arguments['origin'], identity);
        expect(call.arguments['payload'],
            [...utf8.encode('locugard:app_login:$rp:device:'), 251, 255]);
        return 'device-signature';
      }
      expect(call.method, 'getPasskeyAssertion');
      expect(jsonDecode(call.arguments['options'] as String), options);
      if (cancelled) throw PlatformException(code: 'passkey_cancelled');
      return jsonEncode(assertion);
    });
    client = MockClient((req) async {
      expect(req.url.origin, identity);
      expect(req.method, 'POST');
      requests.add(req.url.path);
      final body = jsonDecode(req.body);
      if (req.url.path == '/auth/app/login/options') {
        expect(body, {'device_id': 'device'});
        return http.Response(
            jsonEncode({
              'rp_id': rp,
              'challenge_hex': 'fbff',
              'challenge_id': 'attempt',
              'passkey_options': options,
            }),
            200);
      }
      expect(req.url.path, '/auth/app/login/verify');
      expect(body, {
        'device_id': 'device',
        'challenge_id': 'attempt',
        'signature_b64': 'device-signature',
        'passkey_assertion': assertion,
        'audience': 'apogeus',
      });
      return http.Response(
          verifyStatus == 200 ? '{"accepted":true}' : '{}', verifyStatus);
    });
  });
  tearDown(() {
    client.close();
    messenger.setMockMethodCallHandler(channel, null);
  });
  test('sends both proofs for the same challenge', () async {
    expect(await session.authenticateAndroidDevice(client, 'device'),
        {'accepted': true});
    expect(calls, ['sign', 'getPasskeyAssertion']);
    expect(requests, ['/auth/app/login/options', '/auth/app/login/verify']);
  });
  test('cancellation stops before verify', () async {
    cancelled = true;
    await expectLater(
        session.authenticateAndroidDevice(client, 'device'),
        throwsStateError);
    expect(requests, ['/auth/app/login/options']);
  });
  for (final entry in {
    'rpId': 'another.example',
    'challenge': 'different',
    'userVerification': 'preferred',
  }.entries) {
    test('rejects invalid ${entry.key} before requesting a signature',
        () async {
      options[entry.key] = entry.value;
      await expectLater(
          session.authenticateAndroidDevice(client, 'device'),
          throwsFormatException);
      expect(calls, isEmpty);
      expect(requests, ['/auth/app/login/options']);
    });
  }
  test('propagates server rejection without retry or session', () async {
    verifyStatus = 403;
    await expectLater(
        session.authenticateAndroidDevice(client, 'device'),
        throwsStateError);
    expect(requests, ['/auth/app/login/options', '/auth/app/login/verify']);
  });
}
