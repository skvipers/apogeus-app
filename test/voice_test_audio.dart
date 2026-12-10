import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

// Flutter's unit-test runner doesn't build the app's native targets.
void loadTestVad() {
  final dir = Directory('.dart_tool/test-vad').absolute
    ..createSync(recursive: true);
  final lock = File('${dir.path}/build.lock').openSync(mode: FileMode.append);
  try {
    lock.lockSync(FileLock.blockingExclusive);
    for (final args in [
      [
        '-S',
        'native/vad',
        '-B',
        dir.path,
        if (Platform.isWindows) ...['-A', 'x64']
      ],
      ['--build', dir.path, '--config', 'Release'],
    ]) {
      final result = Process.runSync('cmake', args);
      if (result.exitCode != 0) {
        throw StateError('${result.stdout}\n${result.stderr}');
      }
    }
    final lib = Platform.isWindows
        ? 'Release/apogeus_vad.dll'
        : Platform.isMacOS
            ? 'libapogeus_vad.dylib'
            : 'libapogeus_vad.so';
    DynamicLibrary.open('${dir.path}/$lib');
  } finally {
    lock.closeSync();
  }
}

// A synthetic Russian speech sample, mono PCM16 at 16 kHz.
final speechSample = File('test/fixtures/speech_16k.pcm').readAsBytesSync();

Uint8List attenuatedSpeech(int divisor) {
  final bytes = Uint8List.fromList(speechSample);
  final pcm = ByteData.sublistView(bytes);
  for (var i = 0; i < bytes.length; i += 2) {
    pcm.setInt16(i, pcm.getInt16(i, Endian.little) ~/ divisor, Endian.little);
  }
  return bytes;
}
