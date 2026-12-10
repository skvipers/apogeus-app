import 'dart:math' as math;
import 'dart:typed_data';

import 'package:apogeus_app/speech_capture.dart';
import 'package:flutter_test/flutter_test.dart';

import 'voice_test_audio.dart';

Uint8List roomNoise(int frames, int peak, {Uint8List? speech}) {
  final random = math.Random(7);
  final bytes = Uint8List(frames * SpeechCapture.frameBytes);
  final pcm = ByteData.sublistView(bytes);
  final voice = speech == null ? null : ByteData.sublistView(speech);
  for (var i = 0; i < bytes.length; i += 2) {
    final sample = (voice != null && i < voice.lengthInBytes)
        ? voice.getInt16(i, Endian.little)
        : 0;
    pcm.setInt16(
        i, sample + random.nextInt(2 * peak + 1) - peak, Endian.little);
  }
  return bytes;
}

void main() {
  setUpAll(loadTestVad);
  late SpeechCapture capture;
  setUp(() => capture = SpeechCapture());
  tearDown(() => capture.dispose());

  test('stationary microphone noise and an isolated click never submit a turn',
      () {
    for (final peak in [0, 150, 500, 1300]) {
      expect(capture.add(roomNoise(1600, peak)), isNull);
      expect(capture.speaking, isFalse);
    }
    final click = Uint8List(640);
    ByteData.sublistView(click).setInt16(200, 30000, Endian.little);
    capture.add(click);
    expect(capture.add(Uint8List(32000)), isNull);
    expect(capture.speaking, isFalse);
  });

  test('steady fan hum mixed with room noise never opens the mic as a turn',
      () {
    final bytes = roomNoise(1600, 150);
    final pcm = ByteData.sublistView(bytes);
    for (var i = 0; i < bytes.length; i += 2) {
      final hum =
          (180 * math.sin(2 * math.pi * 120 * (i ~/ 2) / 16000)).round();
      pcm.setInt16(i, pcm.getInt16(i, Endian.little) + hum, Endian.little);
    }
    expect(capture.add(bytes), isNull);
    expect(capture.speaking, isFalse);
  });

  test('a very quiet word after silence is detected across unaligned reads',
      () {
    capture.add(Uint8List(32000));
    final speech = attenuatedSpeech(125);
    expect(capture.add(speech.sublist(0, 535)), isNull);
    expect(capture.add(speech.sublist(535)), isNull);
    expect(capture.speaking, isTrue);
    final wav = capture.add(Uint8List(32000))!;
    final header = ByteData.sublistView(wav);
    expect(String.fromCharCodes(wav.take(4)), 'RIFF');
    expect(header.getUint32(24, Endian.little), 16000);
    expect(header.getUint32(40, Endian.little), wav.length - 44);
  });

  test('a noisy room ends a spoken turn without the 30 second cap', () {
    expect(capture.add(roomNoise(50, 150)), isNull);
    expect(capture.add(roomNoise(30, 150, speech: speechSample)), isNull);
    expect(capture.speaking, isTrue);
    final tail = roomNoise(40, 150);
    var elapsed = 0;
    Uint8List? wav;
    for (; elapsed < 40 && wav == null; elapsed++) {
      wav = capture
          .add(Uint8List.sublistView(tail, elapsed * 640, (elapsed + 1) * 640));
    }
    expect(wav, isNotNull);
    expect(elapsed * 20, inInclusiveRange(500, 720));
    expect(wav!.length, lessThan(2 * 32000));
  });

  test('a hesitation and quieter final word remain in the same WAV', () {
    capture.add(speechSample);
    expect(capture.add(Uint8List(320 * 32)), isNull); // 320 ms
    expect(capture.add(attenuatedSpeech(16)), isNull);
    expect(capture.add(Uint8List(320 * 32)), isNull);
    final wav = capture.add(Uint8List(32000))!;
    expect(wav.length, greaterThan(44 + 2 * speechSample.length + 320 * 32));
  });
}
