import 'package:flutter_test/flutter_test.dart';
import 'package:tilawa_flutter/tilawa_flutter.dart';

void main() {
  test('TilawaWorkerEvent models expose position and mistake helpers', () {
    const candidate =
        TilawaCandidate(surah: 36, ayah: 2, word: 1, confidence: 0.96);
    expect(candidate.toString(), '36:2:1 (96%)');

    const pos = TilawaPositionUpdate(
      sessionId: 1,
      state: 'locked',
      timeMs: 1200,
      holdStart: false,
      totalMatches: 1,
      candidates: [candidate],
    );
    expect(pos.candidates.first.surah, 36);

    const mistake = TilawaMistakeUpdate(
      sessionId: 1,
      id: 'm1',
      timeMs: 2400,
      state: 'confirmed',
      errorClass: 'wrong_word',
      surah: 36,
      ayah: 2,
      word: 2,
      expected: 'aلْحaكIمi',
      expectedWord: 'الْحَكِيمِ',
      observed: 'aلْكaرIمi',
      confidence: 0.88,
    );
    expect(mistake.isConfirmed, isTrue);
    expect(mistake.isResolved, isFalse);
    expect(mistake.expectedWord, 'الْحَكِيمِ');

    // Verify tilawa_core re-export is available through tilawa_flutter.
    expect(TilawaModelRegistry.v2LiteManifest.frameMs, greaterThan(0));
  });
}
