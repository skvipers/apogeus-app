import 'dart:convert';
import 'dart:io';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/windows_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('LocuGard profiles bind pairing and cached history to the selected identity', () async {
    final dir = Directory.systemTemp.createTempSync('apogeus_endpoints_');
    addTearDown(() => dir.deleteSync(recursive: true));
    const channel = 'https://chat.example:8766';
    const auth = 'https://identity.example:9443';
    final profile = File.fromUri(dir.uri.resolve('connection.json'));
    await profile.writeAsString(jsonEncode({
      'locugard': true, 'channel_origin': channel, 'identity_origin': auth,
      'device_ids': {auth: 'device-A'}, 'verified_origin': channel,
      'verified_identity': auth, 'verified_locugard': true, 'verified_session': 'owner-A',
    }));
    final session = WindowsSession(profileDirectory: dir);
    await session.init();
    expect(session.hasDeviceId && session.canReadCache, isTrue);
    for (final invalid in ['http://localhost:8443', 'https://example/path', 'https://example:65536']) {
      await expectLater(session.configureServers(server: channel, identityServer: invalid), throwsFormatException);
      expect(session.identity, auth);
    }
    await session.configureServers(server: channel, identityServer: 'https://new.example:9443/');
    final restored = WindowsSession(profileDirectory: dir);
    await restored.init();
    expect(restored.identity, 'https://new.example:9443');
    expect(restored.apiOrigin, channel);
    expect(restored.canReadCache, isFalse);
    expect(restored.hasDeviceId, isFalse);
    await restored.selectMode(false);
    await restored.configureServers(server: 'http://localhost:9876/api/v1', identityServer: '');
    expect(restored.apiOrigin, 'http://localhost:9876');
    await restored.selectMode(true);
    await restored.configureServers(server: channel, identityServer: auth);
    expect(restored.hasDeviceId && restored.canReadCache, isTrue);
  });

  test('Direct owner URLs allow TLS and literal loopback only', () {
    expect(directServerOrigin('https://unit.example/api/v1/').origin,
        'https://unit.example');
    expect(directServerOrigin('http://[::1]:8766').origin, 'http://[::1]:8766');
    for (final s in [
      'http://192.0.2.2:8766',
      'https://user@domain.test',
      'https://domain.test/?token=hello',
      'https://domain.test/#token',
      'https://domain.test/other',
      'http://localhost.example',
      'ftp://localhost'
    ]) {
      expect(() => directServerOrigin(s), throwsFormatException, reason: s);
    }
  });

  test('pre-auth Direct check sends no credentials and rejects unrelated HTTP services', () async {
    final dir = Directory.systemTemp.createTempSync('apogeus_first_run_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final owner = WindowsSession(profileDirectory: dir);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    owner.directOrigin = 'http://127.0.0.1:${server.port}';
    var code = 401;
    var body = '{"error":{"code":"unauthorized"}}';
    final headers = <String?>[];
    server.listen((req) async {
      expect(req.uri.path, '/api/v1/session');
      headers.add(req.headers.value(HttpHeaders.authorizationHeader));
      req.response.statusCode = code;
      req.response.write(body);
      await req.response.close();
    });
    await owner.checkDirectServer();
    expect(owner.ready, isFalse);
    expect(owner.token, isNull);
    final wrongService = throwsA(isA<FormatException>().having(
        (e) => e.message, 'message', contains('Apogeus')));
    body = 'other service: raw response';
    await expectLater(owner.checkDirectServer(), wrongService);
    code = 200;
    await expectLater(owner.checkDirectServer(), wrongService);
    expect(headers, [null, null, null]);
    await expectLater(owner.directLogin(owner.directOrigin, 'test-only'), wrongService);
    expect(owner.ready, isFalse);
  });

  test('Direct session uses one origin for HTTP and WS and remembers no bearer',
      () async {
    final dir = Directory.systemTemp.createTempSync('apogeus_direct_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final owner = WindowsSession(profileDirectory: dir);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final target = 'http://127.0.0.1:${server.port}';
    final stray = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirect = Uri.parse('http://127.0.0.1:${stray.port}/another');
    var strayHits = 0;
    stray.listen((r) {
      strayHits++;
      r.response.close();
    });
    addTearDown(() => server.close(force: true));
    addTearDown(() => stray.close(force: true));
    const bearer = 'synthetic-owner-for-test';
    final paths = <String>[];
    server.listen((req) async {
      final path = req.uri.path;
      paths.add(path);
      if (req.headers.value('Authorization') != 'Bearer $bearer') {
        req.response.statusCode = 401;
      } else if (path == '/api/v1/session') {
        req.response.write(jsonEncode({
          'role': 'owner',
          'device_id': 'test-device',
          'account_id': 'test-owner',
          'instance_id': 'test-instance',
          'conversation_id': 'test-chat',
          'assistant_id': 'test-assistant'
        }));
      } else if (path == '/api/v1/messages') {
        req.response.write(jsonEncode({'id': 'message'}));
      } else if (path == '/api/v1/events' &&
          req.uri.queryParameters['after'] == 'redirect') {
        await req.response.redirect(redirect);
        return;
      } else if (path == '/api/v1/events') {
        final ws = await WebSocketTransformer.upgrade(req);
        ws.add('connected');
        await ws.close();
        return;
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });
    await expectLater(owner.directLogin(target, 'invalid'), throwsStateError);
    expect(owner.ready, isFalse);
    await owner.directLogin(target, bearer);
    final api = ChatApi(session: owner);
    addTearDown(api.client.close);
    expect(owner.ready, isTrue);
    expect(owner.useLocuGard, isFalse);
    expect(api.base.origin, target);
    await expectLater(
        api.channelSocket(redirect.toString(), {}), throwsStateError);
    await expectLater(
        owner.directLogin(redirect.origin, 'other'), throwsStateError);
    expect((await api.write('messages', {'text': 'hello'}))['id'], 'message');
    final ws = await api.events('0');
    expect(await ws.first, 'connected');
    await expectLater(
        api.events('redirect'), throwsA(isA<WebSocketException>()));
    expect(strayHits, 0);
    expect(paths,
        containsAll(['/api/v1/session', '/api/v1/messages', '/api/v1/events']));
    expect(owner.canReadCache, isTrue);
    await owner.logout();
    expect(owner.ready, isFalse);
    expect(owner.token, isNull);
    expect(() => api.client.headers, throwsStateError);
    final profile =
        File.fromUri(dir.uri.resolve('connection.json')).readAsStringSync();
    expect(profile, isNot(contains(bearer)));
    final restored = WindowsSession(profileDirectory: dir);
    await restored.init();
    expect(restored.token, isNull);
    expect(restored.canReadCache, isTrue);
    expect(restored.apiOrigin, target);
    await restored.selectMode(true);
    expect(restored.apiOrigin, isEmpty);
    expect(restored.canReadCache, isFalse);
  });
}
