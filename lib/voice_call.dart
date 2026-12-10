import 'ui_strings.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:http/http.dart' as http;

import 'chat_api.dart';
import 'speech_capture.dart';

class VoiceCall extends StatefulWidget {
  const VoiceCall(
      {super.key,
      required this.api,
      required this.name,
      required this.onEnd,
      this.input = -1,
      this.onInput,
      this.hasReply});
  final ChatApi api;
  final String name;
  final VoidCallback onEnd;
  final int input;
  final ValueChanged<int>? onInput;
  final bool Function(String id)? hasReply;

  @override
  State<VoiceCall> createState() => _VoiceCallState();
}

class _VoiceCallState extends State<VoiceCall> with WidgetsBindingObserver {
  static const mic = MethodChannel('apogeus/audio');
  late final engine = SoLoud.instance;
  int generation = 0;
  String status = 'Подключение';
  bool listening = false;
  late int input = widget.input;
  Map<int, String> devices = {};
  String? parentId;
  int meter = 0, seconds = 0;
  Stopwatch? turnLatency;
  Duration silence = Duration.zero;
  Duration? lastLatency;
  Timer? ticker;
  bool stopped = false, talking = false;
  SoundHandle? handle;
  http.Client? speechConnection;
  bool finished = false;

  bool current(int ticket) => mounted && ticket == generation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && !stopped) setState(() => seconds++);
    });
    unawaited(run());
  }

  void stage(String next) {
    if (mounted && status != next) {
      setState(() {
        status = next;
        seconds = 0;
      });
    }
  }

  Future<void> releaseDevices() async {
    speechConnection?.close();
    speechConnection = null;
    final playing = handle;
    handle = null;
    final cancel = mic.invokeMethod<void>('cancel');
    try {
      if (playing != null && engine.isInitialized) await engine.stop(playing);
    } finally {
      await cancel;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      generation++;
      unawaited(releaseDevices());
      setState(() {
        listening = false;
        talking = false;
        stopped = true;
        status = 'Разговор приостановлен';
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ticker?.cancel();
    finish();
    super.dispose();
  }

  void finish() {
    if (finished) return;
    finished = true;
    generation++;
    unawaited(releaseDevices());
  }

  Future<Uint8List?> listen(int ticket, {required bool repeat}) async {
    final turn = SpeechCapture();
    try {
      await mic.invokeMethod<void>(
          Platform.isWindows ? 'startLive' : 'start', input);
      if (!current(ticket)) return null;
      setState(() {
        listening = true;
        meter = 0;
      });
      stage(repeat ? 'Не расслышал. Повторите, я слушаю' : 'Слушаю');
      var lastSamples = DateTime.now();
      while (current(ticket)) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        if (!current(ticket)) return null;
        if (!widget.api.sessionCurrent) {
          throw ApiFailure(401, 'unauthorized', null);
        }
        final bytes = await mic.invokeMethod<Uint8List>('readPcm');
        if (!current(ticket)) return null;
        if (bytes == null || bytes.isEmpty) {
          if (DateTime.now().difference(lastSamples).inSeconds >= 5) {
            throw PlatformException(code: 'mic_unavailable');
          }
          continue;
        }
        lastSamples = DateTime.now();
        final wav = turn.add(bytes);
        if (wav != null) {
          silence = turn.trailingSilence;
          turnLatency = Stopwatch()..start();
          setState(() => listening = false);
          await mic.invokeMethod<void>('cancel');
          return wav;
        }
        final bars = (math.log(1 + turn.level / 8) * 1.6).round().clamp(0, 10);
        if (bars != meter) setState(() => meter = bars);
        if (turn.speaking) stage('Слышу вас');
      }
      return null;
    } finally {
      turn.dispose();
    }
  }

  Future<void> play(int ticket, Uint8List bytes, String clip) async {
    if (!engine.isInitialized) await engine.init();
    if (!current(ticket)) return;
    final source = await engine.loadMem('voice-$clip.wav', bytes);
    try {
      if (!current(ticket)) return;
      final sound = await engine.play(source);
      if (!current(ticket)) {
        await engine.stop(sound);
        return;
      }
      handle = sound;
      setState(() {
        if (turnLatency case final timer?) {
          lastLatency = timer.elapsed + silence;
          turnLatency = null;
        }
        talking = true;
        status = uiText("Говорит {0}", [widget.name]);
      });
      while (current(ticket) && engine.getIsValidVoiceHandle(sound)) {
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
      if (handle == sound) handle = null;
    } finally {
      if (engine.isInitialized) await engine.disposeSource(source);
    }
  }

  Stream<Uint8List> replyAudio(
      int ticket, String parent, http.Client connection) async* {
    var path = 'voice/reply/$parent';
    final timer = Stopwatch()..start();
    while (current(ticket)) {
      var ended = false;
      await for (final part in widget.api.voicePackets(connection, path)) {
        if (!current(ticket)) return;
        if (ended) throw const FormatException('unexpected voice packet');
        switch (part['state']) {
          case 'audio':
            yield base64Decode(part['audio'] as String);
          case 'done':
            return;
          case 'waiting':
            if (timer.elapsed > const Duration(minutes: 5)) {
              throw TimeoutException('reply');
            }
            await Future<void>.delayed(const Duration(milliseconds: 450));
            ended = true;
          case 'part':
            final audio = part['audio']; // A server sending a whole sentence.
            if (audio is String) yield base64Decode(audio);
            path =
                'voice/reply/$parent?offset=${part['offset']}&prefix=${part['prefix']}';
            timer.reset();
            ended = true;
          case 'error':
            throw ApiFailure(503, 'speech_failed', null);
          default:
            throw const FormatException('invalid voice packet');
        }
      }
      if (!ended && current(ticket)) {
        throw const FormatException('truncated voice stream');
      }
    }
  }

  Future<void> reply(int ticket, String parent) async {
    final connection = widget.api.openVoiceClient();
    speechConnection = connection;
    final packets = StreamIterator(replyAudio(ticket, parent, connection));
    var drained = false;
    try {
      var available = await packets.moveNext();
      var index = 0;
      while (current(ticket) && available) {
        final bytes = packets.current;
        final playback = play(ticket, bytes, '$parent-${index++}').then((_) {
          if (current(ticket)) stage('Готовлю продолжение');
        });
        final next = packets.moveNext();
        await Future.wait<void>([playback, next.then<void>((_) {})]);
        available = await next;
      }
      drained = !available;
    } finally {
      connection.close();
      if (!drained) await packets.cancel();
      if (identical(speechConnection, connection)) speechConnection = null;
    }
  }

  Future<void> run() async {
    final ticket = ++generation;
    setState(() {
      stopped = false;
      talking = false;
      listening = false;
      parentId = null;
      seconds = 0;
      status = 'Подключение';
    });
    try {
      await releaseDevices();
      if (!current(ticket)) return;
      if (Platform.isAndroid &&
          await mic.invokeMethod<bool>('permission') != true) {
        throw PlatformException(code: 'mic_denied');
      }
      if (!current(ticket)) return;
      if (Platform.isWindows) {
        devices = await mic.invokeMapMethod<int, String>('inputs') ?? {};
        if (!current(ticket)) return;
      }
      await widget.api.write('voice/prepare', {});
      var repeat = false;
      while (current(ticket)) {
        final wav = await listen(ticket, repeat: repeat);
        if (!current(ticket) || wav == null) return;
        stage('Распознаю речь');
        String text;
        try {
          text = await widget.api.transcribeVoice(wav);
          if (text.isEmpty) throw ApiFailure(422, 'transcription_failed', null);
        } on ApiFailure catch (e) {
          if (e.code != 'transcription_failed' || repeat) rethrow;
          repeat = true;
          continue;
        }
        if (!current(ticket)) return;
        repeat = false;
        if (text.trimLeft().startsWith(RegExp(r'^[/\\]'))) {
          throw const FormatException('command');
        }
        stage('Жду ответ');
        final message = await widget.api
            .write('messages', {'text': text, 'input_mode': 'voice'});
        if (!current(ticket)) return;
        parentId = message['id'] as String;
        await reply(ticket, message['id'] as String);
        if (current(ticket)) {
          setState(() {
            talking = false;
            parentId = null;
          });
        }
      }
    } catch (e) {
      if (!current(ticket)) return;
      await releaseDevices();
      if (!current(ticket)) return;
      setState(() {
        stopped = true;
        listening = false;
        talking = false;
        status = switch (e) {
          PlatformException(code: 'mic_denied') =>
            uiText("Разрешите доступ к микрофону в настройках приложения"),
          PlatformException() => uiText("Не удалось открыть микрофон"),
          ApiFailure(code: 'transcription_failed') =>
            uiText("Не удалось распознать речь. Проверьте уровень микрофона и повторите"),
          ApiFailure(code: 'reply_failed') => uiText("Не удалось подготовить ответ"),
          ApiFailure(status: 401) => uiText("Нужно заново войти в приложение"),
          TimeoutException() => uiText("Слишком долгое ожидание на этапе «{0}»", [uiText(status)]),
          ApiFailure(code: 'speech_failed') =>
            uiText("Не удалось озвучить ответ. Текст доступен в чате"),
          FormatException(message: 'command') =>
            uiText("Команду со слэшем можно отправить в чате"),
          _ => uiText("Разговор прервался. Проверьте подключение и чат"),
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final voicing = status == 'Жду ответ' &&
        parentId != null &&
        widget.hasReply?.call(parentId!) == true;
    final label = voicing ? uiText("Готовлю озвучку") : uiText(status);
    final hint = status == 'Слушаю' && seconds >= 4 && meter == 0
        ? uiText("Нет сигнала. Проверьте микрофон")
        : null;
    final busy = !stopped && !listening && !talking;
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(children: [
          if (busy)
            const SizedBox.square(
                dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
          else
            Icon(
                stopped
                    ? Icons.mic_off_outlined
                    : listening
                        ? Icons.mic
                        : Icons.graphic_eq,
                size: 20),
          const SizedBox(width: 8),
          Expanded(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Semantics(
                    liveRegion: true,
                    child: Text(label, style: theme.textTheme.labelLarge)),
                if (hint != null) Text(hint, style: theme.textTheme.bodySmall),
                if (listening && lastLatency != null && hint == null)
                  Text(
                      uiText("До начала ответа: {0} с", [(lastLatency!.inMilliseconds / 1000).toStringAsFixed(1)]),
                      style: theme.textTheme.bodySmall),
                if (busy && seconds >= 3)
                  Text(uiText("{0} с", [seconds]), style: theme.textTheme.bodySmall),
                if (listening)
                  Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: LinearProgressIndicator(
                          value: meter / 10,
                          semanticsLabel: uiText("Уровень микрофона"))),
              ])),
          if (Platform.isWindows &&
              (listening || stopped) &&
              devices.isNotEmpty)
            PopupMenuButton<int>(
                tooltip: uiText("Выбрать микрофон"),
                initialValue: input,
                icon: const Icon(Icons.tune),
                onSelected: (id) {
                  if (id == input && !stopped) return;
                  input = id;
                  widget.onInput?.call(id);
                  unawaited(run());
                },
                itemBuilder: (_) => [
                       PopupMenuItem(
                          value: -1,
                          child: Text(uiText("Микрофон Windows по умолчанию"))),
                      for (final entry in devices.entries)
                        PopupMenuItem(
                            value: entry.key, child: Text(entry.value)),
                    ]),
          if (stopped || talking)
            IconButton(
                tooltip: stopped ? uiText("Повторить") : uiText("Перебить"),
                icon: Icon(stopped ? Icons.refresh : Icons.pan_tool_outlined),
                onPressed: run),
          IconButton(
              tooltip: uiText("Завершить разговор"),
              icon: Icon(Icons.call_end, color: theme.colorScheme.error),
              onPressed: () {
                finish();
                widget.onEnd();
              }),
        ]),
      ),
    );
  }
}
