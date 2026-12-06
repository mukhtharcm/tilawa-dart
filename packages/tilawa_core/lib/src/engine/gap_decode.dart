// Port of `@tilawa/core` `src/engine/gap-decode.ts` (v2.1.0).
import 'dart:math' as math;

import 'package:collection/collection.dart' show mergeSort;

import 'align.dart';
import 'fuzzy.dart';

const double gapPadS = 0.3;
const double gapMinConf = 0.6;
const int _minAdded = 3;

class GapPhoneme {
  final String p;
  final int start;
  final int end;
  final double conf;

  const GapPhoneme(
      {required this.p,
      required this.start,
      required this.end,
      required this.conf});
}

class WordGap {
  final int fromFrame;
  final int toFrame;
  final String left;
  final String right;

  const WordGap({
    required this.fromFrame,
    required this.toFrame,
    required this.left,
    required this.right,
  });
}

int minGapFrames(int frameMs) =>
    math.max(1, ((gapPadS * 1000.0) / frameMs).round());

List<GapPhoneme> placeGap(
    List<GapPhoneme> phonemes, WordGap gap, List<GapPhoneme> kept) {
  final placed = [
    for (final p in kept)
      GapPhoneme(
        p: p.p,
        start: math.max(gap.fromFrame, math.min(gap.toFrame - 1, p.start)),
        end: math.max(
            gap.fromFrame, math.min(gap.toFrame - 1, math.max(p.start, p.end))),
        conf: p.conf,
      ),
  ];
  final out = <GapPhoneme>[
    for (final p in phonemes)
      if ((p.start + p.end) / 2.0 < gap.fromFrame ||
          (p.start + p.end) / 2.0 >= gap.toFrame)
        p,
    ...placed,
  ];
  mergeSort(out,
      compare: (a, b) =>
          a.start != b.start ? a.start - b.start : a.end - b.end);
  return out;
}

bool gapCarriesAddition(List<String> phones) {
  if (phones.length < _minAdded) return false;
  var c = 0;
  for (final ph in phones) {
    if (consonants.contains(ph)) c++;
  }
  return c >= 2;
}

List<GapPhoneme> recoverGapPhonemes(
  List<GapPhoneme> decoded,
  int gapStart,
  int gapEnd,
  String left,
  String right,
) {
  final mid = [
    for (final p in decoded)
      if ((p.start + p.end) / 2.0 >= gapStart &&
          (p.start + p.end) / 2.0 < gapEnd)
        p,
  ];
  var a = 0;
  for (var k = math.min(mid.length, left.length); k > 0; k--) {
    final prefix = [for (var i = 0; i < k; i++) mid[i].p].join();
    if (left.endsWith(prefix)) {
      a = k;
      break;
    }
  }
  final last = left.isNotEmpty ? left[left.length - 1] : null;
  while (a < mid.length && last != null && mid[a].p == last) {
    a++;
  }
  var b = mid.length;
  for (var k = math.min(b - a, right.length); k > 0; k--) {
    final suffix = [for (var i = b - k; i < b; i++) mid[i].p].join();
    if (right.startsWith(suffix)) {
      b -= k;
      break;
    }
  }
  final first = right.isNotEmpty ? right[0] : null;
  while (b > a && first != null && mid[b - 1].p == first) {
    b--;
  }
  return mid.sublist(a, b);
}

List<WordGap> interWordGaps({
  required String phonemes,
  required int from,
  required int to,
  required int Function(int offset) wordAt,
  required String Function(int wi) wordText,
  required List<GapPhoneme> obs,
  required int minFrames,
  double minConf = gapMinConf,
}) {
  if (obs.isEmpty || to <= from) return const [];
  final path =
      align(phonemes.substring(from, to), [for (final p in obs) p.p].join());
  final segs = <({int wi, int first, int last, bool confident})>[];
  for (final op in path) {
    if (op.op != AlignOpKind.match && op.op != AlignOpKind.sub) continue;
    final wi = wordAt(from + op.refAt);
    final ph = obs[op.obsAt];
    if (segs.isEmpty || segs.last.wi != wi) {
      segs.add((
        wi: wi,
        first: ph.start,
        last: ph.end,
        confident: ph.conf >= minConf
      ));
    } else {
      final tail = segs.last;
      segs[segs.length - 1] = (
        wi: tail.wi,
        first: tail.first,
        last: ph.end,
        confident: tail.confident || ph.conf >= minConf,
      );
    }
  }
  final gaps = <WordGap>[];
  for (var i = 0; i < segs.length - 1; i++) {
    final left = segs[i];
    final right = segs[i + 1];
    if (right.wi != left.wi + 1 || !left.confident || !right.confident) {
      continue;
    }
    final fromFrame = left.last + 1;
    final toFrame = right.first;
    if (toFrame - fromFrame < minFrames) continue;
    final leftText = wordText(left.wi);
    final rightText = wordText(right.wi);
    if (leftText.isEmpty || rightText.isEmpty) continue;
    gaps.add(WordGap(
        fromFrame: fromFrame,
        toFrame: toFrame,
        left: leftText,
        right: rightText));
  }
  return gaps;
}
