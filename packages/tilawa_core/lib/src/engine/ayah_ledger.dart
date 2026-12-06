// Port of `@tilawa/core` `src/engine/ayah-ledger.ts` (v2.1.0).
import 'ctc.dart';

({List<int> ids, List<(int, int)> repeats}) hypothesis(
  List<List<String>> ayahs,
  int Function(String phone) idOf,
) {
  final ids = <int>[];
  final repeats = <(int, int)>[];
  void span(int start) {
    final end = ids.length - 1;
    if (end >= start) repeats.add((start, end));
  }

  for (final words in ayahs) {
    final ayahStart = ids.length;
    for (final word in words) {
      if (word.isEmpty) continue;
      final start = ids.length;
      for (var i = 0; i < word.length; i++) {
        ids.add(idOf(word[i]));
      }
      if (ids.length > start) span(start);
    }
    if (ids.length > ayahStart) span(ayahStart);
  }
  return (ids: ids, repeats: repeats);
}

double? absenceMargin(
  PosteriorFrames frames,
  int Function(String phone) idOf,
  List<List<String>> ayahs,
  int drop,
  int from,
  int to,
) {
  if (drop < 0 || drop >= ayahs.length || to <= from) return null;
  final read = hypothesis(ayahs, idOf);
  final skipAyahs = [
    for (var i = 0; i < ayahs.length; i++)
      if (i != drop) ayahs[i],
  ];
  final skip = hypothesis(skipAyahs, idOf);
  if (read.ids.isEmpty || skip.ids.isEmpty) return null;
  final readNll = frames.nll(read.ids, from, to, repeats: read.repeats);
  final skipNll = frames.nll(skip.ids, from, to, repeats: skip.repeats);
  if (!skipNll.isFinite) {
    return readNll.isFinite ? double.negativeInfinity : null;
  }
  if (!readNll.isFinite) return double.infinity;
  return readNll - skipNll;
}
