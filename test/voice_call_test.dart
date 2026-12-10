import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:apogeus_app/chat_api.dart';
import 'package:apogeus_app/voice_call.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'voice_test_audio.dart';

class CallApi extends ChatApi {
  @override
  http.Client openVoiceClient() => MockClient((_) => throw UnsupportedError('unused'));

  @override
  Stream<Json> voicePackets(http.Client connection, String path) async* {
    yield await write(path, {});
  }

  @override
  bool get sessionCurrent => true;

  final transcription = Completer<String>();
  final sent = <Json>[];
  bool missNext = false;

  @override
  Future<String> transcribeVoice(List<int> wavBytes) {
    expect(String.fromCharCodes(wavBytes.take(4)), 'RIFF');
    if (missNext) {
      missNext = false;
      throw ApiFailure(422, 'transcription_failed', null);
    }
    return transcription.future;
  }

  @override
  Future<Json> write(String path, Json data,
      {String method = 'POST', String? id}) async {
    if (path == 'voice/prepare') return {};
    if (path == 'messages') {
      sent.add(data);
      return {'id': 'mine'};
    }
    expect(path, 'voice/reply/mine');
    return {'state': 'done'};
  }
}

void main() {
  setUpAll(loadTestVad);
  test('voice audio is readable before the sentence completes', () async {
    final body = StreamController<List<int>>();
    final connection = MockClient.streaming((request, _) async {
      expect(request.headers['Accept'], 'application/x-ndjson');
      return http.StreamedResponse(body.stream, 200,
          headers: {'content-type': 'application/x-ndjson'});
    });
    final packets =
        StreamIterator(ChatApi().voicePackets(connection, 'voice/reply/test'));
    final first = packets.moveNext();
    body.add(utf8.encode('{"state":"aud'));
    body.add(utf8.encode('io","audio":"YQ=="}\n'));
    expect(await first.timeout(const Duration(seconds: 2)), isTrue);
    expect(packets.current['audio'], 'YQ==');
    final next = packets.moveNext();
    body.add(utf8.encode('{"state":"part","offset":3,"prefix":"abc"}\n'));
    expect(await next, isTrue);
    expect(packets.current['offset'], 3);
    final eof = packets.moveNext();
    await body.close();
    expect(await eof, isFalse);
    connection.close();
  });
  testWidgets(
      'switching Windows microphone receives quiet speech without a send button',
      (tester) async {
    final api = CallApi();
    final opened = <int>[];
    var closed = false;
    var inputReads = 0;
    const channel = MethodChannel('apogeus/audio');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'inputs') return {1: 'USB mic'};
      if (call.method == 'startLive') opened.add(call.arguments as int);
      if (call.method == 'readPcm') {
        final bytes = Uint8List(4096);
        if (opened.last == 1 && ++inputReads == 5) return attenuatedSpeech(100);
        return bytes;
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      const Expanded(child: Text('История чата')),
      VoiceCall(api: api, name: 'Omi', onEnd: () => closed = true),
    ]))));
    await tester.pump();
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Нет сигнала. Проверьте микрофон'), findsOneWidget);
    expect(find.text('История чата'), findsOneWidget);
    expect(tester.getSize(find.byType(VoiceCall)).height, lessThan(120));
    await tester.tap(find.byTooltip('Выбрать микрофон'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('USB mic'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));
    expect(opened, [-1, 1]);
    expect(find.byTooltip('Отправить реплику'), findsNothing);
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump();
    expect(find.text('Распознаю речь'), findsOneWidget);
    await tester.tap(find.byTooltip('Завершить разговор'));
    api.transcription.complete('Запоздалая реплика');
    await tester.pumpWidget(const SizedBox());
    expect(closed, isTrue);
    expect(api.sent, isEmpty);
  }, skip: !Platform.isWindows);

  for (final scenario in ['continue', 'leave', 'repeat']) {
    final leave = scenario == 'leave', repeat = scenario == 'repeat';
    testWidgets(
        leave
            ? 'leaving discards a pending transcript'
            : 'hands-free conversation: $scenario', (tester) async {
      final api = CallApi()..missNext = repeat;
      var starts = 0, reads = 0;
      var recording = false;
      const channel = MethodChannel('apogeus/audio');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'inputs':
            return {0: 'Микрофон'};
          case 'startLive':
          case 'start':
            starts++;
            reads = 0;
            recording = true;
          case 'cancel':
            recording = false;
          case 'readPcm':
            expect(recording, isTrue);
            if (reads++ != 0) return Uint8List(32000);
            return speechSample;
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(MaterialApp(
          home:
              Scaffold(body: VoiceCall(api: api, name: 'Omi', onEnd: () {}))));
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 85));
      }
      if (repeat) {
        expect(starts, 2);
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(milliseconds: 85));
        }
      }
      expect(find.text('Распознаю речь'), findsOneWidget);
      expect(recording, isFalse);
      if (leave) await tester.pumpWidget(const SizedBox());
      api.transcription.complete('Привет');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(
          api.sent,
          leave
              ? isEmpty
              : [
                  {'text': 'Привет', 'input_mode': 'voice'}
                ]);
      expect(
          starts,
          leave
              ? 1
              : repeat
                  ? 3
                  : 2, reason: tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).join(' '));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
      expect(recording, isFalse);
    });
  }
}
