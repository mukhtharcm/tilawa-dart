import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tilawa_core/tilawa_core.dart';
import 'package:tilawa_ort_ffi/tilawa_ort_ffi.dart';

String? _findOrtLib() {
  final env = Platform.environment['ORT_LIB_PATH'];
  if (env != null && File(env).existsSync()) return env;
  const candidates = [
    '/usr/local/lib/libonnxruntime.so',
    '/usr/lib/libonnxruntime.so',
    '/usr/local/lib/libonnxruntime.dylib',
    '/opt/homebrew/lib/libonnxruntime.dylib',
  ];
  for (final c in candidates) {
    if (File(c).existsSync()) return c;
  }
  return null;
}

void main() {
  final ortLib = _findOrtLib();

  test('FfiOrtSessionBackend + TilawaListener runs tiny-v2 multi-head model',
      () async {
    if (ortLib == null) {
      markTestSkipped(
          'Set ORT_LIB_PATH to libonnxruntime.{so,dylib,dll} to run FFI tests');
      return;
    }
    final manifestFile =
        File('../tilawa_core/test/fixtures/tiny-v2/manifest.json');
    final modelFile = File('../tilawa_core/test/fixtures/tiny-v2/model.onnx');
    final manifest = ModelManifest.fromJson(
      jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>,
    );

    final backend =
        FfiOrtSessionBackend.loadFile(modelFile.path, libraryPath: ortLib);
    final listener = TilawaListener(backend: backend, manifest: manifest);

    try {
      expect(backend.backendName, startsWith('ort_ffi-'));
      expect(
          backend.outputNames,
          containsAll([
            'log_probs',
            'inter1_log_probs',
            'timing_log_probs',
            'gem',
            'boundary',
            'conf'
          ]));

      // 1.5 s of 440 Hz tone at 16 kHz.
      final samples = Float32List(24000);
      for (var i = 0; i < samples.length; i++) {
        samples[i] = 0.2 * math.sin(2.0 * math.pi * 440.0 * i / 16000.0);
      }

      final chunks = <PhonemeEvidence>[];
      for (var off = 0; off < samples.length; off += 3200) {
        final end = math.min(off + 3200, samples.length);
        final ev =
            await listener.push(Float32List.sublistView(samples, off, end));
        if (ev != null) chunks.add(ev);
      }
      final tail = await listener.end();
      if (tail != null) chunks.add(tail);

      expect(listener.isMultiHead, isTrue);
      expect(chunks, isNotEmpty);
      final totalFrames =
          chunks.fold<int>(0, (s, c) => s + (c.posteriors?.nFrames ?? 0));
      expect(totalFrames, greaterThan(30));

      final firstWithHeads = chunks.firstWhere((c) => c.heads != null);
      expect(firstWithHeads.heads!.inter1, isNotNull);
      expect(firstWithHeads.heads!.snr, isNotNull);
      expect(firstWithHeads.heads!.aux?.timing, isNotNull);
      expect(firstWithHeads.heads!.aux?.gem, isNotNull);
      expect(firstWithHeads.heads!.aux?.boundary, isNotNull);
      expect(firstWithHeads.heads!.aux?.conf, isNotNull);
    } finally {
      await listener.dispose();
      await backend.dispose();
    }
  });

  test(
      'FfiOrtSessionBackend + TilawaListener decodes real v2 lite model on WAV audio',
      () async {
    final modelPath = Platform.environment['TILAWA_TEST_MODEL'];
    final wavPath = Platform.environment['TILAWA_TEST_WAV'];
    if (ortLib == null ||
        modelPath == null ||
        wavPath == null ||
        !File(modelPath).existsSync() ||
        !File(wavPath).existsSync()) {
      markTestSkipped(
          'Set ORT_LIB_PATH, TILAWA_TEST_MODEL, and TILAWA_TEST_WAV to run real-audio decode test');
      return;
    }
    final modelFile = File(modelPath);
    final wavFile = File(wavPath);

    final backend = FfiOrtSessionBackend.loadFile(modelFile.path,
        libraryPath: ortLib, threads: 2);
    final listener = TilawaListener(
        backend: backend, manifest: TilawaModelRegistry.v2LiteManifest);
    try {
      final wav = readWav(wavFile.readAsBytesSync());
      final sw = Stopwatch()..start();
      final phonemes = <DecodedPhoneme>[];
      var headFrames = 0;
      for (var off = 0; off < wav.samples.length; off += 3200) {
        final end = math.min(off + 3200, wav.samples.length);
        final ev = await listener.push(
            Float32List.sublistView(wav.samples, off, end),
            sampleRate: wav.sampleRate);
        if (ev != null) {
          phonemes.addAll(ev.phonemes);
          headFrames += ev.heads?.nFrames ?? 0;
        }
      }
      final tail = await listener.end();
      if (tail != null) {
        phonemes.addAll(tail.phonemes);
        headFrames += tail.heads?.nFrames ?? 0;
      }
      sw.stop();

      final audioSec = wav.samples.length / wav.sampleRate;
      final rtf = (sw.elapsedMicroseconds / 1e6) / audioSec;
      // ignore: avoid_print
      print('lite-v2 on yasin.wav (${audioSec.toStringAsFixed(2)}s): '
          '${phonemes.length} tokens, $headFrames head frames, '
          'wall=${sw.elapsedMilliseconds}ms, RTF=${rtf.toStringAsFixed(3)}');
      // ignore: avoid_print
      print('decoded: ${phonemes.map((p) => p.p).join()}');

      expect(listener.isMultiHead, isTrue);
      expect(phonemes.length, greaterThan(50));
      expect(headFrames, greaterThan(100));
      // Must contain Arabic phonemes and word-boundary `|` tokens from tilawa-atomic-v3.
      expect(phonemes.any((p) => p.p == '|'), isTrue);
      expect(rtf, lessThan(0.5));
    } finally {
      await listener.dispose();
      await backend.dispose();
    }
  });

  test(
      'Full TilawaEngine (lite-v2 + ref-v3 + Tracker + Checker) locks Ya-Sin on WAV audio',
      () async {
    final modelPath = Platform.environment['TILAWA_TEST_MODEL'];
    final refV3Path = Platform.environment['TILAWA_REF_V3'];
    final phrasesPath = Platform.environment['TILAWA_PHRASES'];
    final wavPath = Platform.environment['TILAWA_TEST_WAV'];
    if (ortLib == null ||
        modelPath == null ||
        refV3Path == null ||
        wavPath == null ||
        !File(modelPath).existsSync() ||
        !File(refV3Path).existsSync() ||
        !File(wavPath).existsSync()) {
      markTestSkipped(
          'Set ORT_LIB_PATH, TILAWA_TEST_MODEL, TILAWA_REF_V3, and TILAWA_TEST_WAV to run full engine test');
      return;
    }
    final modelFile = File(modelPath);
    final refV3File = File(refV3Path);
    final phrasesFile = phrasesPath != null ? File(phrasesPath) : null;
    final wavFile = File(wavPath);

    final ref = loadReferenceIndex(
        jsonDecode(refV3File.readAsStringSync()) as Map<String, dynamic>);
    final phrases = (phrasesFile != null && phrasesFile.existsSync())
        ? parsePhrases(
            jsonDecode(phrasesFile.readAsStringSync()) as Map<String, dynamic>)
        : const <Phrase>[];
    final backend = FfiOrtSessionBackend.loadFile(modelFile.path,
        libraryPath: ortLib, threads: 2);
    final engine = TilawaEngine(
      backend: backend,
      manifest: TilawaModelRegistry.v2LiteManifest,
      reference: ref,
      phrases: phrases,
      tier: 'lite',
      modelRelease: 'models-v2',
    );
    final session = engine.startFreeRecitation();
    try {
      expect(
          engine.capabilities.supported, containsAll(memorizationErrorClasses));
      final wav = readWav(wavFile.readAsBytesSync());
      final allEvents = <EngineEvent>[];
      final sw = Stopwatch()..start();
      for (var off = 0; off < wav.samples.length; off += 3200) {
        final end = math.min(off + 3200, wav.samples.length);
        allEvents.addAll(await session.pushAudio(
            Float32List.sublistView(wav.samples, off, end),
            sampleRate: wav.sampleRate));
      }
      allEvents.addAll(await session.end());
      sw.stop();

      final locked = allEvents
          .whereType<PositionEvent>()
          .where((e) => e.state == 'locked')
          .toList();
      final mistakes = session.mistakes();
      // ignore: avoid_print
      print('Full TilawaEngine on yasin.wav: ${locked.length} locked events '
          '(first=${locked.first.observed.first.word}, last=${locked.last.observed.first.word}), '
          '${mistakes.length} confirmed mistakes, ${session.durations().length} duration ratios, '
          'wall=${sw.elapsedMilliseconds}ms');

      expect(locked, isNotEmpty);
      expect(locked.first.observed.first.word.surah, 36);
      expect(locked.last.observed.first.word.surah, 36);
      expect(locked.last.observed.first.word.ayah, greaterThanOrEqualTo(4));
      expect(mistakes, isEmpty);
    } finally {
      await session.dispose();
      await engine.dispose();
    }
  });
}
