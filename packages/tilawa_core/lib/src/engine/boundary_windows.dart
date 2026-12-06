// Port of `@tilawa/core` `src/engine/boundary-windows.ts` (v2.1.0).
import 'dart:math' as math;

import 'reference.dart';

List<String> legalForms(ReferenceIndex index, int wi) {
  final own =
      index.phonemes.substring(index.words[wi].start, index.words[wi].end);
  if (index.boundary == null) return [own];
  final wasl = index.waslForms != null && wi < index.waslForms!.length
      ? index.waslForms![wi]
      : null;
  final waqf = index.waqfForms != null && wi < index.waqfForms!.length
      ? index.waqfForms![wi]
      : const <String>[];
  final wf = index.wordForms != null && wi < index.wordForms!.length
      ? index.wordForms![wi]
      : const <String>[];
  return <String>{own, ...waqf, if (wasl != null) wasl, ...wf}.toList();
}

List<String> legalReadings(
  ReferenceIndex index,
  List<int> ws,
  Set<int> vary, {
  int cap = 12,
}) {
  final base = [
    for (final wi in ws)
      index.phonemes.substring(index.words[wi].start, index.words[wi].end)
  ];
  final out = <String>{base.join()};
  for (var i = 0; i < ws.length; i++) {
    final wi = ws[i];
    if (vary.contains(wi)) {
      for (final f in legalForms(index, wi)) {
        final sb = StringBuffer();
        for (var j = 0; j < base.length; j++) {
          sb.write(j == i ? f : base[j]);
        }
        out.add(sb.toString());
      }
    }
  }
  if (ws.length > 1 && vary.contains(ws.first) && vary.contains(ws.last)) {
    for (final f in legalForms(index, ws.first)) {
      for (final g in legalForms(index, ws.last)) {
        final sb = StringBuffer();
        for (var j = 0; j < base.length; j++) {
          sb.write(j == 0 ? f : (j == ws.length - 1 ? g : base[j]));
        }
        out.add(sb.toString());
      }
    }
  }
  final list = out.toList();
  return list.length > cap ? list.sublist(0, cap) : list;
}

List<(int, int)> boundaryWindows(
  int f0,
  int f1,
  List<int> boundaries,
  int snap,
  int maxCount,
  int lo,
  int hi,
) {
  int snapTo(int f) {
    var best = f;
    var gap = snap + 1;
    for (final b in boundaries) {
      final d = (b - f).abs();
      if (d < gap) {
        gap = d;
        best = b;
      }
    }
    return best;
  }

  final s0 = snapTo(f0);
  final s1 = snapTo(f1);
  final out = <(int, int)>[(f0, f1)];
  for (final w in [(s0, s1), (math.max(f0, s0), math.min(f1, s1))]) {
    if (out.length >= maxCount) break;
    if (w.$2 - w.$1 < 2 || w.$1 < lo || w.$2 > hi) continue;
    if (!out.any((e) => e.$1 == w.$1 && e.$2 == w.$2)) out.add(w);
  }
  return out;
}
