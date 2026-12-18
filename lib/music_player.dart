import 'ui_strings.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:clock/clock.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;
import 'chat_api.dart';
import 'music_library.dart';
import 'spotify_connect.dart';

List<Json> musicTracks(dynamic raw) {
  if (raw is! List) return [];
  final valid = RegExp(r'^[0-9a-f]{64}$');
  return [
    for (final item in raw.whereType<Map>())
      if (item['id'] is String &&
          valid.hasMatch(item['id']) &&
          item['title'] is String)
        {
          'id': item['id'],
          'title': item['title'],
          'album': item['album']?.toString(),
          if (item['source'] is String) 'source': item['source']
        }
  ];
}

// A short, quiet loop of surface noise mixed independently of the recording.
Uint8List surfaceNoise() {
  const size = 44100 * 3;
  final wav = ByteData(44 + size * 2);
  void tag(int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      wav.setUint8(offset + i, value.codeUnitAt(i));
    }
  }

  void word(int offset, int value) =>
      wav.setUint16(offset, value, Endian.little);
  void number(int offset, int value) =>
      wav.setUint32(offset, value, Endian.little);
  tag(0, 'RIFF');
  number(4, size * 2 + 36);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  number(16, 16);
  word(20, 1);
  word(22, 1);
  number(24, 44100);
  number(28, 88200);
  word(32, 2);
  word(34, 16);
  tag(36, 'data');
  number(40, size * 2);
  final rng = math.Random(33);
  double hiss = 0, pop = 0;
  for (var i = 0; i < size; i++) {
    hiss = hiss * .65 + (rng.nextDouble() - .5) * 230;
    pop = rng.nextInt(22000) == 0 ? (rng.nextDouble() - .5) * 2700 : pop * .86;
    wav.setInt16(44 + i * 2, (hiss + pop).round(), Endian.little);
  }
  return wav.buffer.asUint8List();
}

class _ListeningGuide {
  _ListeningGuide(this.id, this.steps, this.reveal);
  final String id;
  final List<Map> steps;
  final void Function(int, String) reveal;
  final matches = <({String uri, int step})>[];
  int active = -1;
  bool completed = false;
  bool observingSpotify = false;
  String? get activeUri => active < 0 ? null : matches[active].uri;
  int get count => matches.isEmpty ? steps.length : matches.length;
  Timer? deadline;
  Timer? missingSnapshot;
  final sinceSnapshot = clock.stopwatch();
}

class MusicSession extends ChangeNotifier {
  MusicSession(this.api);
  final ChatApi api;
  SpotifyConnect spotify = SpotifyConnect();
  String? spotifyDevice, connectingCard, connectionErrorCard;
  String spotifyClient = '', spotifyTitle = '', spotifyArtist = '';
  List<Map> spotifyDevices = [];
  Timer? spotifyPoll;
  int spotifyRevision = 0;
  double? spotifyVolume;
  bool spotifyBusy = false, readingSpotify = false;
  _ListeningGuide? _guide;
  String? _guideWaitingForLogin;
  void Function(String)? onGuideConnected;
  Timer? _pauseLimit;

  void endGuide() {
    _guideWaitingForLogin = null;
    _guide?.deadline?.cancel();
    _guide?.missingSnapshot?.cancel();
    _guide = null;
    _pauseLimit?.cancel();
    _pauseLimit = null;
  }

  void _guidePause(bool paused) {
    if (_guide == null) return;
    if (paused) {
      _pauseLimit ??= Timer(const Duration(minutes: 5), endGuide);
    } else {
      _pauseLimit?.cancel();
      _pauseLimit = null;
    }
  }

  void _trackStarted(_ListeningGuide guide, int index) {
    guide.active = index;
    guide.completed = false;
    _guidePause(false);
    guide.deadline?.cancel();
    guide.deadline = Timer(length + const Duration(minutes: 6), endGuide);
  }

  void _trackFinished(_ListeningGuide guide) {
    if (guide.active < 0 || guide.completed) return;
    guide.completed = true;
    final step = guide.matches.isEmpty ? guide.active : guide.matches[guide.active].step;
    guide.reveal(step, guide.steps[step]['comment'] as String);
    if (guide.active + 1 == guide.count) endGuide();
  }

  Future<void> startGuide(String id, List<Json> tracks, List raw, String clientId,
      void Function(int, String) reveal, {void Function(int)? onSkipped}) async {
    if (closed || raw.length < 2 || raw.length > 12 ||
        raw.any((s) => s is! Map || s['query'] is! String || s['comment'] is! String)) return;
    endGuide();
    final guide = _ListeningGuide(id, raw.cast<Map>(), reveal);
    if (tracks.length == raw.length) {
      repeat = false;
      shuffle = false;
      start(id, tracks, 0);
      _guide = guide;
      guide.deadline = Timer(const Duration(minutes: 5), endGuide);
      return;
    }
    _guide = guide;
    guide.deadline = Timer(const Duration(minutes: 5), endGuide);
    try {
      if (clientId.isEmpty || clientId != spotifyClient ||
          (spotify.token == null && spotify.refreshToken == null)) {
        throw LocalizedStateError(clientId.isEmpty
            ? "Для экскурсии нужны доступные записи или настроенный Spotify."
            : "Выберите Spotify Connect в плеере. После входа эта экскурсия начнётся автоматически.");
      }
      for (final (index, step) in guide.steps.indexed) {
        final uri = await spotify.findTrack(clientId, step['query']);
        if (_guide != guide) return;
        if (uri == null) {
          onSkipped?.call(index);
        } else {
          guide.matches.add((uri: uri, step: index));
        }
      }
      if (guide.matches.isEmpty) {
        throw LocalizedStateError("Spotify не нашёл ни одной композиции экскурсии.");
      }
      final response = await spotify.player(clientId, 'GET', 'devices');
      if (_guide != guide) return;
      final devices = (response['devices'] as List).whereType<Map>()
          .where((d) => d['id'] is String && d['is_restricted'] != true).toList();
      final target = devices.where((d) => d['id'] == spotifyDevice).firstOrNull ??
          devices.where((d) => d['is_active'] == true).firstOrNull;
      if (target == null) throw LocalizedStateError("Нет активного устройства Spotify.");
      final settings = await spotify.player(clientId, 'GET', '');
      if (_guide != guide) return;
      if (settings?['shuffle_state'] == true || settings?['device']?['id'] != target['id']) {
        await spotify.player(clientId, 'PUT', 'shuffle', device: target['id'],
            parameters: {'state': 'false'});
        if (_guide != guide) return;
        if (settings?['device']?['id'] == target['id']) {
          var confirmed = false;
          for (var attempt = 0; attempt < 5; attempt++) {
            final state = await spotify.player(clientId, 'GET', '');
            if (_guide != guide) return;
            if (state?['device']?['id'] == target['id'] && state?['shuffle_state'] == false) {
              confirmed = true;
              break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 300));
            if (_guide != guide) return;
          }
          if (!confirmed) throw LocalizedStateError("Spotify не подтвердил выключение случайного порядка.");
        }
      }
      await spotify.player(clientId, 'PUT', 'play', device: target['id'],
          body: {'uris': [for (final match in guide.matches) match.uri], 'position_ms': 0});
      if (_guide != guide) return;
      stop();
      guide.observingSpotify = true;
      _guide = guide;
      guide.deadline = Timer(const Duration(seconds: 30), () {
        if (_guide != guide) return;
        endGuide();
        connectionErrorCard = id;
        _setError("Spotify не подтвердил первый трек. Раскройте «Композиции», чтобы повторить запуск.");
        publish();
      });
      card = id;
      queue = [];
      index = 0;
      spotifyDevices = devices;
      spotifyDevice = target['id'];
      spotifyPoll = Timer.periodic(const Duration(seconds: 5), (_) => refreshSpotify());
      await refreshSpotify();
    } catch (e) {
      if (_guide == guide) {
        endGuide();
        if (clientId.isNotEmpty && (clientId != spotifyClient || spotify.token == null)) {
          _guideWaitingForLogin = id;
        }
        connectionErrorCard = id;
        _setErrorFrom(e, "Экскурсия недоступна.");
        publish();
      }
    }
  }

  void clearSpotify() {
    spotifyPoll?.cancel();
    spotifyRevision++;
    spotifyDevice = null;
    connectingCard = null;
    connectionErrorCard = null;
    spotifyBusy = false;
    readingSpotify = false;
    spotifyTitle = '';
    spotifyArtist = '';
  }

  Future<void> connectSpotify(
      String id, String clientId, List<Json> localTracks, {bool startThisGuide = false}) async {
    if (connectingCard != null || closed) return;
    final waiting = startThisGuide ? id : _guideWaitingForLogin;
    endGuide();
    _guideWaitingForLogin = waiting;
    final ticket = generation;
    connectingCard = id;
    connectionErrorCard = null;
    error = null;
    publish();
    try {
      if (clientId.isEmpty) {
        throw LocalizedStateError(
            "Укажите Client ID в настройках модуля «Музыка». Redirect URI: {0}",
            [spotifyCallback]);
      }
      if (spotifyClient.isNotEmpty && spotifyClient != clientId) {
        spotify.dispose();
        spotify = SpotifyConnect();
      }
      spotifyClient = clientId;
      final data =
          await spotify.player(clientId, 'GET', 'devices', interactive: true);
      if (closed || ticket != generation) return;
      final devices = (data['devices'] as List)
          .whereType<Map>()
          .where((d) => d['id'] is String && d['is_restricted'] != true)
          .toList();
      if (devices.isEmpty) {
        throw LocalizedStateError(
            "Откройте Spotify на устройстве воспроизведения и попробуйте снова.");
      }
      final snapshot = await spotify.player(clientId, 'GET', '');
      if (closed || ticket != generation) return;
      final previousIndex =
          card == id && index < localTracks.length ? index : 0;
      final resume = _guideWaitingForLogin;
      stop();
      card = id;
      queue = localTracks;
      index = previousIndex;
      spotifyDevices = devices;
      spotifyDevice = devices.firstWhere(
          (d) => d['id'] == snapshot?['device']?['id'],
          orElse: () => devices.first)['id'];
      readSnapshot(snapshot);
      spotifyPoll =
          Timer.periodic(const Duration(seconds: 5), (_) => refreshSpotify());
      if (resume != null) onGuideConnected?.call(resume);
    } catch (e) {
      if (ticket == generation && !closed) {
        connectionErrorCard = id;
        _setErrorFrom(e, "Не удалось подключиться к Spotify.");
      }
    } finally {
      if (connectingCard == id) connectingCard = null;
      publish();
    }
  }

  Future<void> playSpotifyQuery(String id, String clientId, String query) async {
    if (closed || connectingCard != null || spotifyBusy) return;
    endGuide();
    final ticket = generation, revision = spotifyRevision;
    bool current() => !closed && ticket == generation && revision == spotifyRevision;
    connectingCard = id;
    connectionErrorCard = null;
    error = null;
    publish();
    try {
      if (clientId.isEmpty || spotifyClient != clientId ||
          (spotify.token == null && spotify.refreshToken == null)) {
        throw LocalizedStateError("В локальной библиотеке совпадений нет. Spotify не подключён в этой сессии.");
      }
      final uri = await spotify.findTrack(clientId, query);
      if (!current()) return;
      if (uri == null) throw LocalizedStateError("В Spotify нет совпадения для «{0}».", [query]);
      final response = await spotify.player(clientId, 'GET', 'devices');
      if (!current()) return;
      final devices = (response['devices'] as List).whereType<Map>()
          .where((d) => d['id'] is String && d['is_restricted'] != true).toList();
      final target = devices.where((d) => d['id'] == spotifyDevice).firstOrNull ??
          devices.where((d) => d['is_active'] == true).firstOrNull;
      if (target == null) throw LocalizedStateError("В Spotify нет активного устройства для воспроизведения.");
      await spotify.player(clientId, 'PUT', 'play', device: target['id'], body: {'uris': [uri]});
      if (!current()) return;
      stop();
      card = id;
      queue = [];
      index = 0;
      spotifyDevices = devices;
      spotifyDevice = target['id'];
      playing = true;
      spotifyTitle = query;
      spotifyPoll = Timer.periodic(const Duration(seconds: 5), (_) => refreshSpotify());
      await refreshSpotify();
    } catch (e) {
      if (current()) {
        connectionErrorCard = id;
        _setErrorFrom(e, "Spotify недоступен.");
      }
    } finally {
      if (connectingCard == id) connectingCard = null;
      publish();
    }
  }

  void readSnapshot(dynamic data) {
    final current = data?['device']?['id'] == spotifyDevice ? data : null;
    final item = current?['item'];
    final guide = _guide;
    final guided = guide != null && guide.id == card && guide.observingSpotify;
    final uri = item?['uri'];
    if (guided && (data == null || (current != null && uri == null && current['is_playing'] != false))) {
      if (data == null && guide.active == guide.count - 1 && playing && length > Duration.zero &&
          position >= length) {
        _trackFinished(guide);
        return;
      }
      guide.missingSnapshot ??= Timer(const Duration(seconds: 30), endGuide);
      return;
    }
    final elapsed = guided ? guide.sinceSnapshot.elapsed : Duration.zero;
    final remaining = length - position;
    // Use only adjacent, recent observations. A long disconnect cannot establish
    // that the previous track played all the way through.
    final nearEnd = guided && guide.active >= 0 && playing && length > Duration.zero &&
        elapsed <= const Duration(seconds: 15) && remaining <= elapsed + const Duration(seconds: 1);
    final previousPosition = position;
    spotifyTitle = item?['name'] ?? 'Spotify Connect';
    spotifyArtist = (item?['artists'] as List? ?? [])
        .whereType<Map>()
        .map((artist) => artist['name'])
        .join(', ');
    final device = current?['device'];
    spotifyVolume = device?['supports_volume'] == false
        ? null
        : (device?['volume_percent'] as num?)?.toDouble();
    playing = current?['is_playing'] == true;
    length = Duration(milliseconds: item?['duration_ms'] ?? 0);
    position = Duration(milliseconds: current?['progress_ms'] ?? 0);
    if (!guided) return;
    guide.missingSnapshot?.cancel();
    guide.missingSnapshot = null;
    guide.sinceSnapshot..reset()..start();
    if (current == null) {
      if (guide.active >= 0) endGuide();
      return;
    }
    final next = guide.active + 1;
    final hasNext = next < guide.matches.length;
    final same = uri != null && uri == guide.activeUri;
    // A repeated URI advances only after the playhead wraps to the beginning.
    final restarted = same && position < previousPosition && position <= elapsed + const Duration(seconds: 1) &&
        nearEnd && playing;
    if (playing && hasNext && uri == guide.matches[next].uri && (!same || restarted) &&
        (next == 0 || guide.completed || nearEnd)) {
      if (next > 0) _trackFinished(guide);
      _trackStarted(guide, next);
    } else if (same && !restarted) {
      final reachedEnd = !playing && length > Duration.zero && position >= length;
      final resetAfterEnd = !playing && current['progress_ms'] == 0 && nearEnd;
      if (reachedEnd || resetAfterEnd) _trackFinished(guide);
      _guidePause(!playing);
    } else if (guide.active >= 0) {
      // Spotify can stop with an empty item, repeat the last song, or start
      // autoplay outside the guide once the supplied queue has finished.
      if (!hasNext && nearEnd) _trackFinished(guide);
      endGuide();
    }
  }

  Future<void> refreshSpotify() async {
    if (spotifyDevice == null || spotifyBusy || readingSpotify) return;
    final rev = spotifyRevision;
    readingSpotify = true;
    try {
      final state = await spotify.player(spotifyClient, 'GET', '');
      if (rev == spotifyRevision) {
        readSnapshot(state);
        publish();
      }
    } catch (e) {
      if (rev == spotifyRevision) {
        final guide = _guide;
        if (guide != null && guide.id == card && guide.observingSpotify) {
          guide.missingSnapshot ??= Timer(const Duration(seconds: 30), endGuide);
        }
        _setErrorFrom(e, "Spotify недоступен.");
        publish();
      }
    } finally {
      if (rev == spotifyRevision) readingSpotify = false;
    }
  }

  Future<bool> spotifyAction(String action,
      {String? device, int? value}) async {
    if (spotifyDevice == null || spotifyBusy) return false;
    if (action == 'previous' || action == 'next' || device != null) endGuide();
    final rev = ++spotifyRevision;
    readingSpotify = false;
    spotifyBusy = true;
    error = null;
    publish();
    try {
      await spotify.player(spotifyClient,
          action == 'next' || action == 'previous' ? 'POST' : 'PUT', action,
          device: device == null ? spotifyDevice : null,
          parameters: value == null
              ? null
              : {
                  action == 'seek' ? 'position_ms' : 'volume_percent':
                      value.toString()
                },
          body: device == null
              ? null
              : {
                  'device_ids': [device],
                  'play': playing
                });
      if (rev != spotifyRevision) return false;
      if (device != null) spotifyDevice = device;
      if (action == 'seek' && value != null) {
        position = Duration(milliseconds: value);
      }
      if (action == 'volume' && value != null) spotifyVolume = value.toDouble();
      if (action == 'pause' || action == 'play') playing = action == 'play';
      if (action == 'pause' || action == 'play') _guidePause(!playing);
      return true;
    } catch (e) {
      if (rev == spotifyRevision) {
        _setErrorFrom(e, "Не удалось управлять Spotify.");
      }
      return false;
    } finally {
      if (rev == spotifyRevision) {
        spotifyBusy = false;
        publish();
      }
    }
  }

  Future<bool> leaveSpotify({bool keepQueue = false}) async {
    final device = spotifyDevice;
    if (device == null) return true;
    final connection = spotify;
    final clientId = spotifyClient;
    final shouldPause = playing && !spotifyBusy;
    final commandPending = spotifyBusy;
    final localCard = card;
    stop();
    if (keepQueue && queue.isNotEmpty) {
      card = localCard;
      length = Duration.zero;
      position = Duration.zero;
      publish();
    }
    if (shouldPause) {
      try {
        await connection.player(clientId, 'PUT', 'pause', device: device);
      } catch (_) {
        return false;
      }
    }
    return !commandPending;
  }

  Future<void> stopSpotify() async {
    if (!spotifyBusy && (!playing || await spotifyAction('pause'))) stop();
  }

  void resetAccount() {
    stop();
    spotify.dispose();
    spotify = SpotifyConnect();
    spotifyClient = '';
  }

  SoLoud get engine => SoLoud.instance;
  String? card;
  (String, List<Object?>)? _error;
  String? get error => _error == null ? null : uiText(_error!.$1, _error!.$2);
  set error(String? value) =>
      _error = value == null ? null : (value, const []);
  void _setError(String template, [List<Object?> args = const []]) =>
      _error = (template, args);
  void _setErrorFrom(Object e, String fallback) {
    if (e is LocalizedStateError) {
      _error = (e.template, e.args);
    } else if (e is StateError) {
      _error = (e.message, const []);
    } else {
      _error = (fallback, const []);
    }
  }
  List<Json> queue = [];
  int index = 0, generation = 0;
  bool initialized = false;
  bool loading = false,
      playing = false,
      vinyl = false,
      repeat = false,
      shuffle = false,
      closed = false;
  double volume = .8;
  Duration length = Duration.zero, position = Duration.zero;
  AudioSource? source, noise;
  Directory? download;
  SoundHandle? voice, surface;
  Timer? timer;
  Future<void> pending = Future.value();
  String get title => queue.isEmpty ? '' : queue[index]['title'] as String;
  void publish() {
    if (!closed) notifyListeners();
  }

  Future<void> release() async {
    timer?.cancel();
    final old = source, oldNoise = noise;
    source = null;
    noise = null;
    voice = null;
    surface = null;
    if (old != null) await engine.disposeSource(old);
    if (oldNoise != null) await engine.disposeSource(oldNoise);
    final cache = download;
    download = null;
    if (cache != null && await cache.exists()) {
      await cache.delete(recursive: true);
    }
  }

  void stop() {
    endGuide();
    clearSpotify();
    generation++;
    pending = pending.then((_) => release());
    card = null;
    playing = false;
    loading = false;
    error = null;
    publish();
  }

  int? enqueueFolder(String id, List<Json> initial, List<Json> songs) {
    if (closed || spotifyDevice != null) return null;
    if (songs.isEmpty) return 0;
    final current = card == null ? initial : queue;
    final paths = {for (final track in current)
      if (track['local'] case final String file) path.canonicalize(file)};
    final added = [for (final track in songs)
      if (paths.add(path.canonicalize(track['local'] as String))) track];
    if (added.isEmpty) return 0;
    if (card == null) {
      card = id;
      index = 0;
      position = length = Duration.zero;
    }
    queue = [...current, ...added];
    publish();
    return added.length;
  }

  void start(String id, List<Json> tracks, int selected, {bool continuingGuide = false}) {
    if (!continuingGuide) endGuide();
    if (closed || tracks.isEmpty) return;
    if (spotifyDevice != null) {
      unawaited(leaveSpotify());
    }
    final ticket = ++generation;
    card = id;
    queue = tracks;
    index = selected;
    loading = true;
    playing = false;
    error = null;
    length = Duration.zero;
    position = Duration.zero;
    publish();
    pending = pending.then((_) async {
      await release();
      if (ticket != generation) return;
      try {
        final track = tracks[selected];
        if (!initialized) {
          if (!engine.isInitialized) await engine.init();
          initialized = true;
        }
        if (ticket != generation) return;
        final local = track['local'] as String?;
        if (local != null) {
          source = await engine.loadFile(local, mode: LoadMode.disk);
        } else {
          final key = track['id'];
          if (key is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) {
            throw const FormatException();
          }
          final temp = await getTemporaryDirectory();
          download = await temp.createTemp('apogeus-music-');
          final file = File(path.join(download!.path, 'track.audio'));
          final response = await api.client
              .send(http.Request('GET', api.uri('music/tracks/$key')))
              .timeout(const Duration(seconds: 30));
          if (response.statusCode != 200) {
            await response.stream.listen(null).cancel();
            throw StateError('audio unavailable');
          }
          final output = file.openWrite();
          var total = 0;
          try {
            await for (final chunk
                in response.stream.timeout(const Duration(seconds: 30))) {
              if (ticket != generation) return;
              total += chunk.length;
              if (total > 64 * 1024 * 1024) throw const FormatException();
              output.add(chunk);
            }
          } finally {
            await output.close();
          }
          if (ticket != generation) return;
          source = await engine.loadFile(file.path, mode: LoadMode.disk);
        }
        if (ticket != generation) return;
        noise = await engine.loadMem('apogeus-surface.wav', surfaceNoise());
        if (ticket != generation) return;
        length = engine.getLength(source!);
        voice = await engine.play(source!, volume: volume);
        surface = await engine.play(noise!,
            volume: volume, looping: true, paused: !vinyl);
        playing = true;
        loading = false;
        if (ticket != generation) return;
        final guide = _guide;
        if (guide != null && guide.id == id) _trackStarted(guide, selected);
        applyVinyl();
        timer = Timer.periodic(const Duration(milliseconds: 300), (_) {
          if (ticket != generation || voice == null) return;
          if (!engine.getIsValidVoiceHandle(voice!)) {
            timer?.cancel();
            if (guide != null && _guide == guide) _trackFinished(guide);
            if (_guide?.id == id && index + 1 < queue.length) {
              start(id, queue, index + 1, continuingGuide: true);
            } else if (repeat || index + 1 < queue.length || shuffle) {
              step(1);
            } else {
              stop();
            }
          } else {
            position = engine.getPosition(voice!);
            publish();
          }
        });
      } catch (_) {
        await release();
        if (ticket == generation) {
          endGuide();
          loading = false;
          playing = false;
          _setError("Не удалось открыть аудио. Проверьте доступ к файлу.");
        }
      }
      publish();
    });
  }

  void step(int direction) {
    if (card == null || queue.isEmpty) return;
    final shift = shuffle && queue.length > 1
        ? 1 + math.Random().nextInt(queue.length - 1)
        : direction;
    start(card!, queue, (index + shift) % queue.length);
  }

  void pause() {
    if (voice == null || loading) return;
    playing = !playing;
    _guidePause(!playing);
    engine.setPause(voice!, !playing);
    if (surface != null) engine.setPause(surface!, !playing || !vinyl);
    publish();
  }

  void seek(double value) {
    if (voice == null) return;
    position = Duration(milliseconds: value.round());
    engine.seek(voice!, position);
    publish();
  }

  void gain(double value) {
    volume = value;
    if (voice != null) engine.setVolume(voice!, value);
    if (surface != null) engine.setVolume(surface!, value);
    publish();
  }

  void applyVinyl() {
    if (voice == null) return;
    final filter = engine.filters.biquadResonantFilter;
    if (vinyl) {
      if (!filter.isActive) filter.activate();
      filter.frequency.value = 6800;
    } else if (filter.isActive) {
      filter.deactivate();
    }
    if (surface != null) engine.setPause(surface!, !vinyl || !playing);
  }

  @override
  void dispose() {
    spotify.dispose();
    closed = true;
    stop();
    pending = pending.then((_) {
      if (initialized) engine.deinit();
    });
    super.dispose();
  }
}

class MusicPanel extends StatelessWidget {
  static const compactHeight = 48.0;
  const MusicPanel(
      {super.key,
      required this.session,
      required this.id,
      required this.tracks,
      this.spotifyGuide = false,
      this.spotifyClientId = '',
      this.compact = false});
  final MusicSession session;
  final String id;
  final List<Json> tracks;
  final bool compact;
  final bool spotifyGuide;
  final String spotifyClientId;
  static const orange = Color(0xffba510e);
  String stamp(Duration time) =>
      '${time.inMinutes}:${(time.inSeconds % 60).toString().padLeft(2, '0')}';
  Future<void> pick(BuildContext context) async {
    final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['mp3', 'ogg', 'wav', 'flac'],
        allowMultiple: true);
    if (!context.mounted || result == null) return;
    final songs = [
      for (final f in result.files)
        if (f.path != null)
          <String, dynamic>{
            'local': f.path,
            'title': path.basenameWithoutExtension(f.name)
          }
    ];
    session.start(id, songs, 0);
  }

  Future<void> devices(BuildContext context) async {
    final s = session;
    List choices = [];
    try {
      choices = (await s.api.get('music/devices'))['devices'] as List;
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
             SnackBar(content: Text(uiText("Не удалось получить устройства."))));
      }
      return;
    }
    if (!context.mounted) return;
    String? target = choices.isEmpty ? null : choices.first['machine_id'];
    String? feedbackKey;
    bool busy = false;
    await showDialog<void>(
        context: context,
        builder: (ctx) => ListenableBuilder(
            listenable: uiLanguage,
            builder: (ctx, _) => StatefulBuilder(builder: (ctx, update) {
              Future<void> send(String action) async {
                update(() {
                  busy = true;
                  feedbackKey = null;
                });
                try {
                  final current = s.card == id && s.queue.isNotEmpty
                      ? s.queue[s.index]['id']
                      : null;
                  final n = tracks.indexWhere((t) => t['id'] == current);
                  await s.api.write('music/control', {
                    'machine_id': target,
                    'card': id,
                    'action': action,
                    'index': n < 0 ? 0 : n,
                    'position': n < 0 ? 0 : s.position.inMilliseconds
                  });
                  if (action == 'start' && s.card == id && s.playing) s.pause();
                  feedbackKey = "Устройство подтвердило команду.";
                } catch (_) {
                  feedbackKey =
                      "Устройство недоступно или трек ещё не открыт в его чате.";
                } finally {
                  if (ctx.mounted) update(() => busy = false);
                }
              }

              return AlertDialog(
                  title: Text(uiText("Воспроизведение на другом устройстве")),
                  content: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (choices.isEmpty)
                       Text(
                          uiText("На нужном устройстве откройте «Музыкальные папки» и разрешите воспроизведение.")),
                    if (choices.isNotEmpty)
                      DropdownButton<String>(
                          isExpanded: true,
                          value: target,
                          items: [
                            for (final d in choices)
                              DropdownMenuItem(
                                  value: d['machine_id'] as String,
                                  child: Text(d['name'].toString(),
                                      overflow: TextOverflow.ellipsis))
                          ],
                          onChanged:
                              busy ? null : (v) => update(() => target = v)),
                    if (target != null)
                      Wrap(children: [
                        for (final item in [
                          ('previous', Icons.skip_previous, uiText("Предыдущий")),
                          ('resume', Icons.play_arrow, uiText("Возобновить")),
                          ('pause', Icons.pause, uiText("Пауза")),
                          ('next', Icons.skip_next, uiText("Следующий")),
                          ('stop', Icons.stop, uiText("Остановить"))
                        ])
                          IconButton(
                              tooltip: item.$3,
                              icon: Icon(item.$2),
                              onPressed: busy ? null : () => send(item.$1))
                      ]),
                    if (feedbackKey != null) Text(uiText(feedbackKey!)),
                    if (busy) const LinearProgressIndicator()
                  ]),
                  actions: [
                    if (target != null && tracks.isNotEmpty)
                      FilledButton(
                          onPressed: busy ? null : () => send('start'),
                          child: Text(uiText("Играть здесь"))),
                    TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text(uiText("Закрыть")))
                  ]);
            })));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Listenable.merge([session, uiLanguage]),
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final ink = scheme.onSurface;
        final dark = scheme.brightness == Brightness.dark;
        final blue = dark ? const Color(0xff9ed5eb) : const Color(0xff246780);
        final orange = dark ? const Color(0xffffb37e) : MusicPanel.orange;
        final selectorStyle =
            Theme.of(context).textTheme.titleMedium?.copyWith(color: ink);
        final s = session,
            active = s.card == id,
            songs = active ? s.queue : tracks;
        final remote = active && s.spotifyDevice != null;
        final title = remote
            ? s.spotifyTitle
            : songs.isEmpty
                ? uiText("Музыка")
                : songs[active ? s.index : 0]['title'].toString();
        final album =
            songs.isEmpty ? null : songs[active ? s.index : 0]['album'];
        final busy =
            (active && (s.loading || s.spotifyBusy)) || s.connectingCard == id;
        Widget control(IconData icon, String label, VoidCallback? fn,
                {Color? color}) =>
            IconButton(
                tooltip: label,
                color: color ?? ink,
                onPressed: fn,
                icon: Icon(icon));
        void openFolders() => MusicLibrary.current?.settings(context,
            enqueue: (folderTracks) => s.enqueueFolder(id, tracks, folderTracks));
        void play() {
          if (remote) {
            s.spotifyAction(s.playing ? 'pause' : 'play');
            return;
          }
          if (active && s.voice != null) {
            s.pause();
          } else if (songs.isEmpty) {
            if (MusicLibrary.current?.folders.isNotEmpty == true) {
              openFolders();
            } else {
              pick(context);
            }
          } else {
            s.start(id, songs, active ? s.index : 0);
          }
        }

        final transport = Row(mainAxisSize: MainAxisSize.min, children: [
          control(
              Icons.skip_previous,
              uiText("Предыдущий"),
              remote
                  ? (busy ? null : () => s.spotifyAction('previous'))
                  : active && songs.length > 1
                      ? () => s.step(-1)
                      : null),
          IconButton.filled(
              style: IconButton.styleFrom(
                  backgroundColor: orange, foregroundColor: dark ? const Color(0xff371a08) : Colors.white),
              tooltip: active && s.playing ? uiText("Пауза") : uiText("Включить"),
              onPressed: busy ? null : play,
              icon: Icon(busy
                  ? Icons.hourglass_top
                  : active && s.playing
                      ? Icons.pause
                      : Icons.play_arrow)),
          control(
              Icons.skip_next,
              uiText("Следующий"),
              remote
                  ? (busy ? null : () => s.spotifyAction('next'))
                  : active && songs.length > 1
                      ? () => s.step(1)
                      : null)
        ]);
        if (compact) {
          return Material(
              color: scheme.surfaceContainerHigh,
              child: SizedBox(height: compactHeight, child: Row(children: [
                const SizedBox(width: 12),
                Icon(Icons.album, color: blue),
                const SizedBox(width: 8),
                Expanded(
                    child: TextButton(
                        onPressed: () => showDialog<void>(
                            context: context,
                            builder: (ctx) => Dialog(
                                child: SingleChildScrollView(
                                    child: MusicPanel(
                                        session: s,
                                        id: id,
                                        tracks: songs,
                                        spotifyClientId: spotifyClientId)))),
                        child: Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: ink)))),
                transport,
                control(
                    Icons.close, uiText("Остановить"), remote ? s.stopSpotify : s.stop)
              ])));
        }
        final controls =
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          DropdownButton<String>(
              style: selectorStyle,
              dropdownColor: scheme.surfaceContainerHigh,
              iconEnabledColor: scheme.onSurfaceVariant,
              value: remote ? 'spotify' : 'library',
              isExpanded: true,
              underline: const SizedBox(),
              items:  [
                DropdownMenuItem(value: 'library', child: Text(uiText("Моя музыка"))),
                const DropdownMenuItem(
                    value: 'spotify', child: Text('Spotify Connect'))
              ],
              onChanged: busy && !remote
                  ? null
                  : (value) {
                      if (value == 'spotify') {
                        s.connectSpotify(
                            id,
                            spotifyClientId.isEmpty
                                ? s.spotifyClient
                                : spotifyClientId,
                            songs, startThisGuide: spotifyGuide);
                      } else if (remote) {
                        final messenger = ScaffoldMessenger.of(context);
                        s.leaveSpotify(keepQueue: true).then((paused) {
                          if (!paused &&
                              messenger.mounted &&
                              !s.closed &&
                              s.spotifyDevice == null) {
                            messenger.showSnackBar( SnackBar(
                                content: Text(
                                    uiText("Выбрана «Моя музыка». Spotify может продолжать играть на своём устройстве."))));
                          }
                        });
                      }
                    }),
          if (remote)
            DropdownButton<String>(
                style: selectorStyle,
                dropdownColor: scheme.surfaceContainerHigh,
                iconEnabledColor: scheme.onSurfaceVariant,
                value: s.spotifyDevice,
                isExpanded: true,
                items: [
                  for (final d in s.spotifyDevices)
                    DropdownMenuItem<String>(
                        value: d['id'],
                        child: Text(d['name'] ?? 'Spotify',
                            overflow: TextOverflow.ellipsis))
                ],
                onChanged: busy
                    ? null
                    : (device) {
                        if (device != null) s.spotifyAction('', device: device);
                      }),
          Text(title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: ink, fontSize: 23, fontWeight: FontWeight.bold)),
          if ((!remote && songs.isNotEmpty
                  ? songs[active ? s.index : 0]['source']
                  : null)
              case final String machine)
            Text(uiText("Папка на устройстве «{0}»", [machine]),
                style: TextStyle(color: blue, fontSize: 12)),
          if (remote && s.spotifyArtist.isNotEmpty)
            Text(s.spotifyArtist, style: TextStyle(color: ink)),
          if (!remote && album != null)
            Text(album.toString(), style: TextStyle(color: ink)),
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
            transport,
            if (!remote)
              control(
                  Icons.shuffle,
                  uiText("Вперемешку"),
                  active
                      ? () {
                          s.shuffle = !s.shuffle;
                          s.endGuide();
                          s.publish();
                        }
                      : null,
                  color: s.shuffle ? orange : ink),
            if (!remote)
              control(
                  Icons.repeat,
                  uiText("Повтор очереди"),
                  active
                      ? () {
                          s.repeat = !s.repeat;
                          s.endGuide();
                          s.publish();
                        }
                      : null,
                  color: s.repeat ? orange : ink)
          ]),
          if (active && s.length.inMilliseconds > 0)
            Row(children: [
              Text(stamp(s.position), style: TextStyle(color: ink)),
              Expanded(
                  child: Slider(
                      activeColor: orange,
                      value: s.position.inMilliseconds
                          .clamp(0, s.length.inMilliseconds)
                          .toDouble(),
                      max: s.length.inMilliseconds.toDouble(),
                      onChanged: remote
                          ? (busy
                              ? null
                              : (v) {
                                  s.position =
                                      Duration(milliseconds: v.round());
                                  s.publish();
                                })
                          : s.seek,
                      onChangeEnd: remote
                          ? (v) => s.spotifyAction('seek', value: v.round())
                          : null)),
              Text(stamp(s.length), style: TextStyle(color: ink))
            ]),
          if (!remote)
            Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilterChip(
                      label: Text(uiText("Виниловый звук")),
                      selected: s.vinyl,
                      onSelected: (v) {
                        s.vinyl = v;
                        s.applyVinyl();
                        s.publish();
                      }),
                  control(Icons.library_music, uiText("Выбрать файлы"),
                      () => pick(context)),
                  control(Icons.folder_open, uiText("Музыкальные папки"),
                      openFolders),
                  if (MusicLibrary.current case final library?)
                    ListenableBuilder(
                        listenable: library,
                        builder: (_, __) => Wrap(children: [
                              if (songs.isNotEmpty)
                                control(
                                    library.liked(songs[active ? s.index : 0])
                                        ? Icons.favorite
                                        : Icons.favorite_border,
                                    library.liked(songs[active ? s.index : 0])
                                        ? uiText("Убрать из избранного")
                                        : uiText("В избранное"),
                                    () => library.toggleFavorite(
                                        songs[active ? s.index : 0])),
                              if (library.favorites.isNotEmpty)
                                PopupMenuButton<int>(
                                    tooltip: uiText("Избранное"),
                                    icon: Icon(
                                        Icons.library_music_outlined,
                                        color: ink),
                                    onSelected: (i) =>
                                        s.start(id, library.favorites, i),
                                    itemBuilder: (_) => [
                                          for (final (i, track)
                                              in library.favorites.indexed)
                                            PopupMenuItem(
                                                value: i,
                                                child: Text(
                                                    track['title'].toString()))
                                        ])
                            ])),
                  control(Icons.speaker_group, uiText("Другое устройство"),
                      () => devices(context)),
                  if (active) control(Icons.stop, uiText("Остановить"), s.stop),
                  if (active)
                    PopupMenuButton<int>(
                        tooltip: uiText("Очередь"),
                        icon: Icon(Icons.queue_music, color: ink),
                        onSelected: (i) => s.start(id, songs, i),
                        itemBuilder: (_) => [
                              for (var i = 0; i < songs.length; i++)
                                PopupMenuItem(
                                    value: i,
                                    child: Text(songs[i]['title'].toString()))
                            ])
                ]),
          if (active && (!remote || s.spotifyVolume != null))
            Row(children: [
              Icon(Icons.volume_up, size: 18, color: blue),
              SizedBox(
                  width: 116,
                  child: Slider(
                      activeColor: blue,
                      value: remote
                          ? (s.spotifyVolume! / 100).clamp(0, 1).toDouble()
                          : s.volume,
                      onChanged: remote
                          ? (busy
                              ? null
                              : (v) {
                                  s.spotifyVolume = v * 100;
                                  s.publish();
                                })
                          : s.gain,
                      onChangeEnd: remote
                          ? (v) => s.spotifyAction('volume',
                              value: (v * 100).round())
                          : null))
            ]),
          if ((active || s.connectionErrorCard == id) && s.error != null)
            Text(s.error!, style: TextStyle(color: ink))
        ]);
        return Container(
            margin: const EdgeInsets.symmetric(vertical: 6),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
                gradient: LinearGradient(
                    colors: [scheme.surfaceContainerLow, scheme.surfaceContainerHigh]),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: scheme.outlineVariant)),
            child: LayoutBuilder(builder: (_, box) {
              final deck = RecordDeck(
                  playing: active && !remote && s.playing, title: title);
              return box.maxWidth >= 460
                  ? Row(children: [
                      SizedBox(width: 174, height: 158, child: deck),
                      const SizedBox(width: 18),
                      Expanded(child: controls)
                    ])
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [SizedBox(height: 126, child: deck), controls]);
            }));
      });
}

class RecordDeck extends StatefulWidget {
  const RecordDeck({super.key, required this.playing, required this.title});
  final bool playing;
  final String title;
  @override
  State<RecordDeck> createState() => _DeckState();
}

class _DeckState extends State<RecordDeck> with SingleTickerProviderStateMixin {
  late final AnimationController spin =
      AnimationController(vsync: this, duration: const Duration(seconds: 7));
  @override
  void initState() {
    super.initState();
    if (widget.playing) spin.repeat();
  }

  @override
  void didUpdateWidget(RecordDeck old) {
    super.didUpdateWidget(old);
    if (widget.playing != old.playing) {
      widget.playing ? spin.repeat() : spin.stop();
    }
  }

  @override
  void dispose() {
    spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _RecordPainter(spin, widget.title));
}

class _RecordPainter extends CustomPainter {
  _RecordPainter(this.spin, this.title) : super(repaint: spin);
  final Animation<double> spin;
  final String title;
  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(size.width * .41, size.height * .47),
        c = Offset(size.width / 2 - r * .11, size.height / 2);
    final bounds = Rect.fromCircle(center: c, radius: r);
    canvas.drawShadow(Path()..addOval(bounds), Colors.black, 4, false);
    canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = const SweepGradient(colors: [
            Color(0xff121311),
            Color(0xff53544d),
            Color(0xff171815),
            Color(0xff363733),
            Color(0xff121311)
          ]).createShader(bounds));
    for (var i = 11; i < 32; i++) {
      canvas.drawCircle(
          c,
          r * i / 32,
          Paint()
            ..color = Colors.black26
            ..style = PaintingStyle.stroke
            ..strokeWidth = .7);
    }
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(spin.value * 2 * math.pi);
    canvas.drawCircle(
        Offset.zero, r * .34, Paint()..color = const Color(0xffce935c));
    canvas.clipPath(
        Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: r * .34)));
    final land = Path()
      ..moveTo(-r * .36, r * .06)
      ..lineTo(-r * .13, -r * .09)
      ..lineTo(0, 0)
      ..lineTo(r * .13, -r * .12)
      ..lineTo(r * .36, r * .03)
      ..lineTo(r * .36, r * .38)
      ..lineTo(-r * .36, r * .38)
      ..close();
    canvas.drawPath(land, Paint()..color = const Color(0xff506969));
    canvas.drawCircle(Offset.zero, 2, Paint()..color = Colors.black);
    canvas.restore();
    final pivot = c + Offset(r * .99, -r * .8),
        bend = c + Offset(r * .84, r * .22),
        tip = c + Offset(r * .57, r * .56);
    final arm = Path()
      ..moveTo(pivot.dx, pivot.dy)
      ..lineTo(bend.dx, bend.dy)
      ..lineTo(tip.dx, tip.dy);
    for (final item in [
      (6.0, const Color(0xff4b453d)),
      (3.0, const Color(0xffdbd7cc))
    ]) {
      canvas.drawPath(
          arm,
          Paint()
            ..color = item.$2
            ..strokeWidth = item.$1
            ..style = PaintingStyle.stroke);
    }
    canvas.drawCircle(pivot, 7, Paint()..color = const Color(0xff716d64));
    canvas.drawCircle(tip, 3.8, Paint()..color = MusicPanel.orange);
  }

  @override
  bool shouldRepaint(_RecordPainter old) =>
      old.spin != spin || old.title != title;
}
