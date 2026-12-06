import 'dart:convert';
import 'dart:io';

import 'package:tilawa_core/tilawa_core.dart';
import 'package:tilawa_ort_ffi/tilawa_ort_ffi.dart';

/// Pure-Dart CLI example decoding a 16 kHz mono WAV file via `dart:ffi`.
///
/// Run with:
/// `ORT_LIB_PATH=/path/to/libonnxruntime.so dart run example/example.dart model.onnx ref-v3.json.gz audio.wav`
Future<void> main(List<String> args) async {
  if (args.length < 3) {
    stderr.writeln(
        'Usage: dart run example/example.dart <model.onnx> <ref-v3.json.gz> <audio.wav>');
    exit(64);
  }

  final refBytes = File(args[1]).readAsBytesSync();
  final refJson =
      jsonDecode(utf8.decode(gzip.decode(refBytes))) as Map<String, dynamic>;
  final reference = loadReferenceIndex(refJson);

  final backend = FfiOrtSessionBackend.loadFile(args[0], threads: 2);
  final engine = TilawaEngine(
    backend: backend,
    manifest: TilawaModelRegistry.v2LiteManifest,
    reference: reference,
  );

  final session = engine.startFreeRecitation();
  session.events.listen((event) {
    if (event is PositionEvent &&
        event.state == 'locked' &&
        event.observed.isNotEmpty) {
      final w = event.observed.first.word;
      stdout.writeln('Locked: ${w.surah}:${w.ayah}:${w.word}');
    }
  });

  final wav = File(args[2]).readAsBytesSync();
  await session.pushAudio(pcm16ToFloat(wav.sublist(44)), sampleRate: 16000);
  await session.end();
  await session.dispose();
  await engine.dispose();
}
