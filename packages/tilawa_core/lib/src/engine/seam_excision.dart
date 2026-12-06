// Port of `@tilawa/core` `src/engine/seam-excision.ts` (v2.1.0).
import 'dart:math' as math;

import 'ayah_ledger.dart';
import 'ctc.dart';

final RegExp _surplusNasalRe = RegExp(r'([^ۦۥں۾ڇؙۜ])ں+');

String surplusNasal(String raw) =>
    raw.replaceAllMapped(_surplusNasalRe, (m) => '${m[1]}ن');

List<double>? excisedNeighbourMargins(
  PosteriorFrames frames,
  int Function(String phone) idOf,
  List<List<String>> forms,
  int from,
  int to,
  (int, int) cut,
) {
  if (forms.length != 3 ||
      forms.any((f) => f.isEmpty) ||
      from < frames.startFrame ||
      to > frames.endFrame ||
      cut.$1 < from ||
      cut.$2 > to ||
      cut.$2 <= cut.$1) {
    return null;
  }

  double best(int drop) {
    var nll = double.infinity;
    var paths = <List<String>>[const []];
    for (var i = 0; i < forms.length; i++) {
      if (i == drop) continue;
      final next = <List<String>>[];
      for (final path in paths) {
        for (final form in forms[i]) {
          next.add([...path, form]);
        }
      }
      paths = next;
    }
    for (final path in paths) {
      final h = hypothesis([
        for (final p in path) [p]
      ], idOf);
      final v = frames.nll(h.ids, from, to, repeats: h.repeats, cut: cut);
      nll = math.min(nll, v);
    }
    return nll;
  }

  final read = best(-1);
  if (!read.isFinite) return null;
  return [best(0) - read, best(1) - read];
}
