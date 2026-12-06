import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tilawa_core/tilawa_core.dart';

void main() {
  test('Fbank & SnrEstimator match @tilawa/core 2.1.0 Node oracle within 1e-5',
      () {
    final samples = Float32List(3200);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = 0.25 * math.sin(2.0 * math.pi * 440.0 * i / 16000.0) +
          0.1 * math.cos(2.0 * math.pi * 1200.0 * i / 16000.0);
    }
    final fb = Fbank();
    final frames = fb.push(samples);
    expect(frames.length, 18);

    // Exact oracle values recorded from `@tilawa/core` 2.1.0 `dist/runtime/fbank.js`.
    const expectedFirst8 = [
      -13.085695266723633,
      -12.425074577331543,
      -13.182744026184082,
      -13.96676254272461,
      -12.135146141052246,
      -10.823897361755371,
      -9.554399490356445,
      -9.112347602844238,
    ];
    for (var i = 0; i < 8; i++) {
      expect(frames.first[i], closeTo(expectedFirst8[i], 1e-5));
    }
    for (var i = 72; i < 80; i++) {
      expect(frames.last[i], closeTo(-15.942384719848633, 1e-5));
    }

    final snr = SnrEstimator();
    final snrs = [for (final f in frames) snr.push(f)];
    expect(snrs.take(5).every((v) => v == 0.0), isTrue);
  });

  test(
      'Tracker v2 loads ref-v3.json and locks on Ya-Sin 36:2-5 with | word boundaries',
      () {
    final refPath = Platform.environment['TILAWA_REF_V3'];
    final phrasesPath = Platform.environment['TILAWA_PHRASES'];
    if (refPath == null ||
        phrasesPath == null ||
        !File(refPath).existsSync() ||
        !File(phrasesPath).existsSync()) {
      markTestSkipped(
          'Set TILAWA_REF_V3 and TILAWA_PHRASES to run reference-asset smoke tests');
      return;
    }
    final refFile = File(refPath);
    final phrasesFile = File(phrasesPath);

    final asset =
        jsonDecode(refFile.readAsStringSync()) as Map<String, dynamic>;
    final index = loadReferenceIndex(asset);
    final phrases = parsePhrases(
        jsonDecode(phrasesFile.readAsStringSync()) as Map<String, dynamic>);
    expect(index.inventoryId, 'tilawa-atomic-v3');
    expect(index.boundary, '|');
    expect(index.words.length, greaterThan(77000));

    final ayahs = (asset['ayahs'] as List).cast<Map<String, dynamic>>();
    String phonemesOf(int s, int a) =>
        ayahs.firstWhere((x) => x['s'] == s && x['a'] == a)['p'] as String;

    final phs = <DecodedPhoneme>[];
    var frame = 0;
    final text = [for (var a = 2; a <= 5; a++) phonemesOf(36, a)].join('|');
    for (var i = 0; i < text.length; i++) {
      phs.add(DecodedPhoneme(text[i], frame, frame + 1, 0.99));
      frame += 2;
    }

    final tracker = Tracker(
        index, TrackerOptions(mode: 'free', acquireMs: 1000, phrases: phrases));
    final events = <PositionEvent>[];
    for (var f = 0; f <= frame; f++) {
      final cell = phs.where((p) => p.start == f).toList();
      events.addAll(tracker.push(
          PhonemeEvidence('tilawa-atomic-v3', 40, cell, decodedTo: f + 1)));
    }
    events.addAll(tracker.end());

    final locks = events
        .where((e) => e.state == 'locked' && e.observed.isNotEmpty)
        .toList();
    expect(locks, isNotEmpty);
    expect(locks.first.observed.first.word.surah, 36);
    expect(locks.last.observed.first.word.surah, 36);
    expect(locks.last.observed.first.word.ayah, 5);
  });
}
