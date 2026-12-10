import 'ui_strings.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

const spotifyCallback = 'http://127.0.0.1:43821/callback';

class LocalizedStateError extends StateError {
  LocalizedStateError(this.template, [this.args = const []]) : super(template);
  final String template;
  final List<Object?> args;
  @override
  String get message => uiText(template, args);
  @override
  String toString() => 'Bad state: $message';
}

class SpotifyConnect {
  final client = http.Client();
  HttpServer? callback;
  String? token, refreshToken;
  DateTime expires = DateTime(1970);
  bool closed = false;
  String nonce() => base64Url
      .encode(List.generate(32, (_) => Random.secure().nextInt(256)))
      .replaceAll('=', '');

  Future<void> exchange(Map<String, String> body) async {
    final res = await client
        .post(Uri.https('accounts.spotify.com', '/api/token'), body: body)
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200 || closed) {
      throw LocalizedStateError("Не удалось авторизоваться в Spotify.");
    }
    final data = jsonDecode(res.body);
    token = data['access_token'];
    refreshToken = data['refresh_token'] ?? refreshToken;
    expires =
        DateTime.now().add(Duration(seconds: (data['expires_in'] as int) - 30));
  }

  Future<void> authorize(String id, {bool interactive = true}) async {
    if (!RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(id)) {
      throw LocalizedStateError(
          "Укажите Client ID Spotify в настройках модуля «Музыка».");
    }
    if (token != null && DateTime.now().isBefore(expires)) return;
    if (refreshToken != null) {
      try {
        await exchange({
          'grant_type': 'refresh_token',
          'client_id': id,
          'refresh_token': refreshToken!
        });
        return;
      } catch (_) {
        token = null;
        refreshToken = null;
      }
    }
    if (!interactive || closed) {
      throw LocalizedStateError("Подключите Spotify повторно.");
    }
    final verifier = nonce(), state = nonce();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 43821);
    callback = server;
    try {
      final url = Uri.https('accounts.spotify.com', '/authorize', {
        'client_id': id,
        'response_type': 'code',
        'redirect_uri': spotifyCallback,
        'scope': 'user-read-playback-state user-modify-playback-state',
        'code_challenge_method': 'S256',
        'code_challenge': base64Url
            .encode(sha256.convert(ascii.encode(verifier)).bytes)
            .replaceAll('=', ''),
        'state': state
      });
      if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
        throw LocalizedStateError("Не удалось открыть вход в Spotify.");
      }
      final valid = server.firstWhere((r) {
        if (r.method == 'GET' &&
            r.uri.path == '/callback' &&
            r.uri.queryParameters['state'] == state) return true;
        r.response.statusCode = 404;
        r.response.close();
        return false;
      });
      final req = await valid.timeout(const Duration(minutes: 3));
      final code = req.uri.queryParameters['code'];
      req.response.headers.contentType =
          ContentType('text', 'plain', charset: 'utf-8');
      req.response.write(uiText("Вернитесь в Apogeus."));
      await req.response.close();
      if (code == null || closed) throw LocalizedStateError("Вход отменён.");
      await exchange({
        'client_id': id,
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': spotifyCallback,
        'code_verifier': verifier
      });
    } finally {
      await server.close(force: true);
      callback = null;
    }
  }

  Future<dynamic> player(String id, String method, String action,
      {String? device,
      Map<String, dynamic>? body,
      Map<String, String>? parameters,
      bool interactive = false}) async {
    await authorize(id, interactive: interactive);
    final uri = Uri.https(
        'api.spotify.com',
        action.isEmpty ? '/v1/me/player' : '/v1/me/player/$action',
        {...?parameters, if (device != null) 'device_id': device});
    final request = http.Request(method, uri)
      ..headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final res = await client.send(request).timeout(const Duration(seconds: 15));
    final responseBody = await res.stream.bytesToString().timeout(const Duration(seconds: 15));
    if (res.statusCode == 401) {
      token = null;
      expires = DateTime(1970);
    }
    if (res.statusCode >= 400) {
      throw LocalizedStateError(
          "Spotify вернул {0}. Проверьте Premium и доступность устройства.",
          [res.statusCode]);
    }
    return responseBody.isEmpty ? null : jsonDecode(responseBody);
  }

  Future<String?> findTrack(String id, String query) async {
    await authorize(id, interactive: false);
    final response = await client.get(Uri.https('api.spotify.com', '/v1/search',
        {'q': query, 'type': 'track', 'limit': '10'}), headers: {'Authorization': 'Bearer $token'})
        .timeout(const Duration(seconds: 15));
    if (response.statusCode == 401) {
      token = null;
      throw LocalizedStateError("Подключите Spotify повторно.");
    }
    if (response.statusCode != 200) {
      throw LocalizedStateError("Поиск Spotify недоступен.");
    }
    final items = jsonDecode(utf8.decode(response.bodyBytes))['tracks']['items'] as List;
    final words = RegExp(r'[\p{L}\p{N}]+', unicode: true);
    Set<String> tokens(String text) => words.allMatches(text.toLowerCase()).map((m) => m[0]!).toSet();
    final wanted = tokens(query);
    for (final item in items.whereType<Map>()) {
      final artists = (item['artists'] as List).whereType<Map>().map((a) => a['name']).join(' ');
      final uri = item['uri'];
      if (wanted.isNotEmpty && tokens('${item['name']} $artists').containsAll(wanted) &&
          item['is_playable'] != false && uri is String && RegExp(r'^spotify:track:[A-Za-z0-9]{22}$').hasMatch(uri)) return uri;
    }
    return null;
  }

  void dispose() {
    closed = true;
    token = null;
    refreshToken = null;
    callback?.close(force: true);
    client.close();
  }
}
