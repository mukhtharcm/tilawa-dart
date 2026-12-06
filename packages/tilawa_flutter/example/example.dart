import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tilawa_flutter/tilawa_flutter.dart';

/// Minimal Flutter-side usage of `package:tilawa_flutter/tilawa_flutter.dart`.
///
/// In a production Flutter app, call this inside a background isolate
/// initialized with `BackgroundIsolateBinaryMessenger.ensureInitialized`.
Future<void> trackPcmStream({
  required String modelPath,
  required Uint8List refV3JsonGz,
  required String phrasesJson,
  required Stream<Uint8List> pcm16Stream,
}) async {
  final refJson =
      jsonDecode(utf8.decode(gzip.decode(refV3JsonGz))) as Map<String, dynamic>;
  final reference = loadReferenceIndex(refJson);
  final phrases =
      parsePhrases(jsonDecode(phrasesJson) as Map<String, dynamic>);

  final backend = await FlutterOrtSessionBackend.loadFile(
    modelPath,
    intraOpNumThreads: 2,
  );
  final engine = TilawaEngine(
    backend: backend,
    manifest: TilawaModelRegistry.v2LiteManifest,
    reference: reference,
    phrases: phrases,
  );

  final session = engine.startFreeRecitation();
  final sub = session.events.listen((event) {
    if (event is PositionEvent && event.observed.isNotEmpty) {
      final top = event.observed.first.word;
      stdout.writeln(
        '[${event.state}] ${top.surah}:${top.ayah}:${top.word}',
      );
    } else if (event is CheckerEvent) {
      stdout.writeln(
        '[mistake:${event.state}] ${event.errorClass} @ '
        '${event.location.surah}:${event.location.ayah}:${event.location.word}',
      );
    }
  });

  await for (final chunk in pcm16Stream) {
    await session.pushAudio(pcm16ToFloat(chunk), sampleRate: 16000);
  }

  await session.end();
  await sub.cancel();
  await session.dispose();
  await engine.dispose();
}
