import 'ui_strings.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'windows_session.dart';
import 'local_ca.dart';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

typedef Json = Map<String, dynamic>;

class ApiFailure implements Exception {
  ApiFailure(this.status, this.code, this.retryAfter);
  final int status;
  final String code;
  final Duration? retryAfter;
  bool get transient => status == 429 || status >= 500 || code == 'in_progress';
  @override
  String toString() => code;
}

class LocalChannelClient extends http.BaseClient {
  late final transport = ownerHttpClient(locugard: session?.useLocuGard == true);
  final Uri endpoint;
  LocalChannelClient(this.endpoint, {this.session, this.generation});
  final WindowsSession? session;
  final int? generation;
  Map<String, String> get headers {
    final owner = session;
    if (owner != null) {
      if (endpoint.origin != owner.apiOrigin || owner.generation != generation) {
        throw StateError('Unexpected API origin');
      }
      final token = owner.token;
      if (token == null) throw ApiFailure(401, 'unauthorized', null);
      return {'Authorization': 'Bearer $token'};
    }
    if (!const bool.fromEnvironment('APOGEUS_CORE') ||
        const bool.fromEnvironment('dart.vm.product')) return {};
    const supplied = String.fromEnvironment('APOGEUS_DEV_TOKEN');
    final token = Platform.environment['APOGEUS_DEV_TOKEN'] ?? supplied;
    if (!['127.0.0.1', 'localhost', '10.0.2.2'].contains(endpoint.host)) {
      throw StateError('Local owner API requires loopback');
    }
    return {'Authorization': 'Bearer $token'};
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url.origin != endpoint.origin) {
      throw StateError('Unexpected API origin');
    }
    request.headers.addAll(headers);
    request.headers['Accept-Language'] = uiLanguage.value;
    request.followRedirects = false;
    return transport.send(request);
  }

  @override
  void close() => transport.close();
}

class ChatApi {
  ChatApi({WindowsSession? session})
      : this._(session ?? (WindowsSession.enabled ? WindowsSession.current : null));

  ChatApi._(WindowsSession? session)
      : base = session == null
            ? Uri.parse(const String.fromEnvironment('APOGEUS_API',
                defaultValue: 'http://127.0.0.1:8765/api/v1/'))
            : Uri.parse('${session.apiOrigin}/api/v1/'),
        _session = session,
        _generation = session?.generation;

  final Uri base;
  final WindowsSession? _session;
  final int? _generation;
  bool get sessionCurrent => _session == null || (_session.ready && _session.generation == _generation);
  late final client = LocalChannelClient(base, session: _session, generation: _generation);
  Uri uri(String path) => base.resolve(path);
  Future<Uint8List> attachmentBytes(Json item) {
    final attachment = item['attachment'];
    final id = item['attachment_id'] ?? item['file_id'] ??
        (attachment is Map ? attachment['id'] : null) ?? item['id'];
    return client.readBytes(uri('attachments/$id/content')).timeout(const Duration(seconds: 30));
  }

  String key() => List.generate(
      16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  final random = Random.secure();

  Future<Json> decode(http.BaseRequest request) async {
    final res = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(request.url.path.contains('/models/') && (request.url.path.endsWith('/test') || request.url.path.endsWith('/auth') || request.url.path.endsWith('/install'))
            || request.url.path.endsWith('/decision') || request.url.path.endsWith('/card-action')
            || request.url.path.endsWith('/appearance/themes/generate')
            || request.url.path.endsWith('/owner/personality/preview')
            ? const Duration(minutes: 6)
            : request.url.path.contains('/voice/reply/') ? const Duration(minutes: 11)
            : request.url.path.endsWith('/music/control') ? const Duration(seconds:125) : const Duration(seconds:20));
    if (res.statusCode >= 400) {
      String code = 'HTTP ${res.statusCode}';
      try {
        code = jsonDecode(utf8.decode(res.bodyBytes))['error']['code'] ?? code;
      } on FormatException {/* Non-JSON gateway response. */}
      final header = res.headers['retry-after'];
      Duration? delay;
      if (header != null) {
        final seconds = int.tryParse(header);
        if (seconds != null) {
          delay = Duration(seconds: seconds);
        } else {
          try {
            delay = HttpDate.parse(header).difference(DateTime.now());
          } on FormatException {/* Use local backoff. */}
        }
      }
      throw ApiFailure(res.statusCode, code, delay);
    }
    return jsonDecode(utf8.decode(res.bodyBytes)) as Json;
  }

  Future<Json> get(String path) => decode(http.Request('GET', uri(path)));

  http.Client openVoiceClient() => LocalChannelClient(base, session: _session, generation: _generation);

  Stream<Json> voicePackets(http.Client connection, String path) async* {
    const timeout = Duration(minutes: 11);
    final request = http.Request('POST', uri(path))
      ..headers.addAll({'Accept': 'application/x-ndjson', 'Content-Type': 'application/json',
                        'Idempotency-Key': key()})
      ..body = '{}';
    final response = await connection.send(request).timeout(timeout);
    final body = response.stream.timeout(timeout).transform(utf8.decoder);
    if (response.statusCode >= 400) {
      final error = await body.join();
      var code = 'HTTP ${response.statusCode}';
      try { code = jsonDecode(error)['error']['code'] as String; } on FormatException { /* Gateway error. */ }
      throw ApiFailure(response.statusCode, code, null);
    }
    if (response.headers['content-type']?.startsWith('application/x-ndjson') == true) {
      await for (final line in body.transform(const LineSplitter())) {
        yield jsonDecode(line) as Json;
      }
    } else {
      yield jsonDecode(await body.join()) as Json;
    }
  }
  Future<Json> write(String path, Json data,
          {String method = 'POST', String? id}) =>
      decode(http.Request(method, uri(path))
        ..headers.addAll({
          'Content-Type': 'application/json',
          'Idempotency-Key': id ?? key()
        })
        ..body = jsonEncode(data));

  Future<Json> upload(String name, List<int> bytes, String mime) =>
      decode(http.MultipartRequest('POST', uri('attachments'))
        ..headers['Idempotency-Key'] = key()
        ..files.add(http.MultipartFile.fromBytes('file', bytes,
            filename: name, contentType: MediaType.parse(mime))));

  Future<Json> uploadArtifact(String path, String name) async {
    final extension = name.split('.').last.toLowerCase();
    const mimeTypes = {
      'png': 'image/png',
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
      'gif': 'image/gif',
      'webp': 'image/webp',
      'bmp': 'image/bmp',
      'svg': 'image/svg+xml',
      'pdf': 'application/pdf',
      'txt': 'text/plain',
      'md': 'text/markdown',
    };
    final file = await http.MultipartFile.fromPath('file', path,
        filename: name,
        contentType: MediaType.parse(
            mimeTypes[extension] ?? 'application/octet-stream'));
    if (file.length > 10 * 1024 * 1024) {
      throw ApiFailure(413, 'too_large', null);
    }
    return decode(http.MultipartRequest('POST', uri('artifacts/upload'))
      ..headers['Idempotency-Key'] = key()
      ..files.add(file));
  }

  Future<String> transcribeVoice(List<int> wavBytes) async {
    final req = http.MultipartRequest('POST', uri('voice/transcribe'))
      ..files.add(http.MultipartFile.fromBytes('file', wavBytes,
          filename: 'dictation.wav', contentType: MediaType('audio', 'wav')));
    final res = await client
        .send(req)
        .then(http.Response.fromStream)
        .timeout(const Duration(minutes: 8));
    if (res.statusCode >= 400) {
      String code = 'HTTP ${res.statusCode}';
      try {
        code = jsonDecode(utf8.decode(res.bodyBytes))['error']['code'] ?? code;
      } on FormatException {/* Non-JSON gateway response. */}
      throw ApiFailure(res.statusCode, code, null);
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    return (body['text'] as String?)?.trim() ?? '';
  }

  Future<Json> markWatched(Json item) => write('cinema/watched', {
        'title': item['title'],
        if (item['year'] != null) 'year': item['year'],
        if (item['tmdb_id'] is int) 'tmdb_id': item['tmdb_id'],
        if (item['media_type'] != null) 'media_type': item['media_type'],
        'status': 'watched',
      });

  Future<WebSocket> events(String cursor) => channelSocket('events', {'after': cursor});

  Future<WebSocket> channelSocket(String path, Map<String, String> query) async {
    if (_session?.generation != _generation) throw StateError('Session changed');
    final endpoint = uri(path);
    if (endpoint.origin != base.origin) throw StateError('Unexpected API origin');
    final ws = endpoint.replace(scheme: base.scheme == 'https' ? 'wss' : 'ws', queryParameters: query);
    final transport = _SocketHandshakeClient(ownerTransport(locugard: _session?.useLocuGard == true));
    try {
      return await WebSocket.connect(ws.toString(), headers: client.headers, customClient: transport);
    } finally {
      transport.close();
    }
  }
}

/// Dart's WebSocket handshake opens one HttpClientRequest. Keep its bearer on
/// the selected server even when a proxy or server replies with a redirect.
class _SocketHandshakeClient implements HttpClient {
  _SocketHandshakeClient(this._client);
  final HttpClient _client;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = await _client.openUrl(method, url);
    request.followRedirects = false;
    return request;
  }

  @override
  void close({bool force = false}) => _client.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
