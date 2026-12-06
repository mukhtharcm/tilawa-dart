// Port of `@tilawa/core` `src/engine/checker-swap-tail.ts` (v2.1.0).
import 'events.dart';

class SwapTailSpan {
  final int obsFrom;
  final int obsTo;
  const SwapTailSpan(this.obsFrom, this.obsTo);
}

class SwapTailAccusation extends SwapTailSpan {
  final ErrorClass cls;
  final int word;
  final int last;
  final bool lexicon;

  const SwapTailAccusation({
    required this.cls,
    required this.word,
    required this.last,
    required int obsFrom,
    required int obsTo,
    this.lexicon = false,
  }) : super(obsFrom, obsTo);
}

({int obsFrom, int obsTo, String observed})? swapTailUnion(
  SwapTailAccusation? wrong,
  SwapTailAccusation added, {
  required int Function(int wi) nextWord,
  required List<SwapTailSpan> visits,
  required bool Function(int prev) labelledPause,
  required String Function(int obsFrom, int obsTo) heard,
  required String? Function(int wi, String heard) spellsWord,
}) {
  if (wrong == null ||
      wrong.cls != 'wrong_word' ||
      added.cls != 'added_word' ||
      added.lexicon ||
      nextWord(wrong.last) != added.word ||
      wrong.obsFrom < 0 ||
      wrong.obsTo <= wrong.obsFrom ||
      added.obsTo <= added.obsFrom ||
      wrong.obsTo > added.obsFrom) {
    return null;
  }
  if (visits.any((v) => v.obsFrom < added.obsFrom && v.obsTo > wrong.obsTo)) {
    return null;
  }
  for (var k = wrong.obsTo - 1; k < added.obsFrom; k++) {
    if (labelledPause(k)) return null;
  }
  final obs = heard(wrong.obsFrom, added.obsTo);
  return spellsWord(wrong.word, obs) == null
      ? null
      : (obsFrom: wrong.obsFrom, obsTo: added.obsTo, observed: obs);
}
