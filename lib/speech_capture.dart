import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'web_rtc_vad.dart';

/// Detect a spoken turn in 16 kHz, mono, signed little-endian PCM.
class SpeechCapture {
  static const frameBytes = 640; // 20 ms
  final _lead = Queue<Uint8List>();
  final _speech = BytesBuilder(copy: false);
  final _vad = WebRtcVad();
  final _roomLevels = Queue<double>();
  Uint8List _tail = Uint8List(0);
  int _voiced = 0, _quiet = 0;
  double _floor = 0;
  double level = 0;
  bool get speaking => _speech.isNotEmpty;
  Duration get trailingSilence => Duration(milliseconds: _quiet * 20);
  void dispose() => _vad.dispose();

  Uint8List? add(Uint8List bytes) {
    final block = Uint8List.fromList([..._tail, ...bytes]);
    var peak = 0.0;
    var i = 0;
    for (; i + frameBytes <= block.length; i += frameBytes) {
      final frame = Uint8List.sublistView(block, i, i + frameBytes);
      final samples = ByteData.sublistView(frame);
      var total = 0, squares = 0, samplePeak = 0, crossings = 0;
      var previous = samples.getInt16(0, Endian.little);
      for (var j = 0; j < frameBytes; j += 2) {
        final sample = samples.getInt16(j, Endian.little);
        total += sample;
        squares += sample * sample;
        if (sample.abs() > samplePeak) samplePeak = sample.abs();
        if (sample.isNegative != previous.isNegative) crossings++;
        previous = sample;
      }
      const count = frameBytes ~/ 2;
      final mean = total / count;
      final level = math.sqrt(math.max(0, squares / count - mean * mean));
      if (level > peak) peak = level;
      final voice = _vad.isSpeech(samples, samplePeak);
      // WebRTC can briefly flag stationary broadband noise as speech at startup.
      // Learn its level even before the first quiet frame, but spare sustained vowels.
      _roomLevels.addLast(level);
      if (_roomLevels.length > 7) _roomLevels.removeFirst();
      if (_roomLevels.length == 7) {
        final low = _roomLevels.reduce(math.min);
        final high = _roomLevels.reduce(math.max);
        final background =
            !speaking || !voice || crossings > 96 || high <= low * 1.12;
        if (background && high <= low * 1.35) _floor = low;
      }
      _floor = math.min(_floor, level);
      final voiced = voice && level > math.max(3, _floor * 1.5);
      if (!speaking) {
        _lead.addLast(frame);
        if (_lead.length > 25) _lead.removeFirst(); // Preserve a soft onset (500 ms).
        _voiced = voiced ? _voiced + 1 : (_voiced - 2).clamp(0, 7);
        if (!voiced || _voiced < 7) continue;
        _lead.forEach(_speech.add);
        _lead.clear();
      } else {
        _speech.add(frame);
      }
      _quiet = voiced ? 0 : _quiet + 1;
      if (_quiet >= 32 || _speech.length >= 30 * 32000) {
        return _wav(_speech.takeBytes());
      }
    }
    _tail = Uint8List.fromList(block.sublist(i));
    if (i > 0) level = peak;
    return null;
  }

  Uint8List _wav(Uint8List pcm) {
    final bytes = Uint8List(44 + pcm.length);
    final h = ByteData.sublistView(bytes);
    bytes.setAll(0, 'RIFF'.codeUnits);
    h.setUint32(4, bytes.length - 8, Endian.little);
    bytes.setAll(8, 'WAVEfmt '.codeUnits);
    h.setUint32(16, 16, Endian.little);
    h.setUint16(20, 1, Endian.little);
    h.setUint16(22, 1, Endian.little);
    h.setUint32(24, 16000, Endian.little);
    h.setUint32(28, 32000, Endian.little);
    h.setUint16(32, 2, Endian.little);
    h.setUint16(34, 16, Endian.little);
    bytes.setAll(36, 'data'.codeUnits);
    h.setUint32(40, pcm.length, Endian.little);
    final samples = ByteData.sublistView(pcm);
    var peak = 0;
    for (var i = 0; i < pcm.length; i += 2) {
      final amplitude = samples.getInt16(i, Endian.little).abs();
      if (amplitude > peak) peak = amplitude;
    }
    if (peak > 0 && peak < 6000) {
      final gain = (6000 / peak).clamp(1.0, 24.0);
      for (var i = 0; i < pcm.length; i += 2) {
        h.setInt16(44 + i, (samples.getInt16(i, Endian.little) * gain).round(),
            Endian.little);
      }
    } else {
      bytes.setAll(44, pcm);
    }
    return bytes;
  }
}
