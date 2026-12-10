import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// One WebRTC classifier per microphone session. Frames are 20 ms, 16 kHz mono.
class WebRtcVad {
  static final _lib = DynamicLibrary.open(Platform.isWindows
      ? 'apogeus_vad.dll'
      : Platform.isMacOS
          ? 'libapogeus_vad.dylib'
          : 'libapogeus_vad.so');
  static final _create =
      _lib.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
          'fvad_new');
  static final _rate = _lib.lookupFunction<Int Function(Pointer<Void>, Int),
      int Function(Pointer<Void>, int)>('fvad_set_sample_rate');
  static final _mode = _lib.lookupFunction<Int Function(Pointer<Void>, Int),
      int Function(Pointer<Void>, int)>('fvad_set_mode');
  static final _process = _lib.lookupFunction<
      Int Function(Pointer<Void>, Pointer<Int16>, Size),
      int Function(Pointer<Void>, Pointer<Int16>, int)>('fvad_process');
  static final _free = _lib.lookupFunction<Void Function(Pointer<Void>),
      void Function(Pointer<Void>)>('fvad_free');

  final _state = _create();
  late final Pointer<Int16> _buffer;
  late final Int16List _samples;

  WebRtcVad() {
    if (_state == nullptr) throw StateError('Cannot allocate WebRTC VAD');
    try {
      if (_rate(_state, 16000) != 0 || _mode(_state, 2) != 0) {
        throw StateError('Invalid WebRTC VAD configuration');
      }
      _buffer = calloc<Int16>(320);
      _samples = _buffer.asTypedList(320);
    } catch (_) {
      _free(_state);
      rethrow;
    }
  }

  bool isSpeech(ByteData frame, int peak) {
    // Boost low-level microphones for classification only. Keep the original PCM.
    final gain = peak == 0 ? 1 : (32767 ~/ peak).clamp(1, 12);
    for (var i = 0; i < _samples.length; ++i) {
      _samples[i] = frame.getInt16(i * 2, Endian.little) * gain;
    }
    return _process(_state, _buffer, _samples.length) == 1;
  }

  void dispose() {
    calloc.free(_buffer);
    _free(_state);
  }
}
