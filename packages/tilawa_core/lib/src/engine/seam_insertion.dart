// Port of `@tilawa/core` `src/engine/seam-insertion.ts` (v2.1.0).
import 'dart:math' as math;
import 'dart:typed_data';

import 'ctc.dart';

double _add(double a, double b) {
  if (a == double.negativeInfinity) return b;
  if (b == double.negativeInfinity) return a;
  return math.max(a, b) + math.log(1.0 + math.exp(-(a - b).abs()));
}

class _Arc {
  final int src;
  final int dst;
  final double cost;
  final bool insertion;
  const _Arc(this.src, this.dst, this.cost, this.insertion);
}

class _Word {
  final List<int> first;
  final List<int> last;
  final int blank;
  const _Word(this.first, this.last, this.blank);
}

double? seamInsertionMarginal(
  PosteriorFrames frames,
  List<List<List<int>>> before,
  List<List<int>> candidate,
  List<List<List<int>>> after,
  int from,
  int to,
  double insertionCost, {
  bool repeats = true,
}) {
  if (before.isEmpty ||
      after.isEmpty ||
      candidate.isEmpty ||
      !insertionCost.isFinite ||
      from < frames.startFrame ||
      to > frames.endFrame ||
      to <= from) {
    return null;
  }
  final groups = [...before, candidate, ...after];
  for (final g in groups) {
    if (g.isEmpty) return null;
    for (final f in g) {
      if (f.isEmpty) return null;
      for (final p in f) {
        if (p <= 0) return null;
      }
    }
  }

  final labels = <int>[0];
  final arcs = <_Arc>[];
  final seen = <String>{};

  int state(int label) {
    labels.add(label);
    return labels.length - 1;
  }

  void arc(int src, int dst, [double cost = 0.0, bool insertion = false]) {
    final key = '$src:$dst:$cost:$insertion';
    if (seen.add(key)) arcs.add(_Arc(src, dst, cost, insertion));
  }

  void connect(List<int> sources, List<int> first,
      {double cost = 0.0, bool insertion = false, bool repeat = false}) {
    for (final src in sources) {
      for (final dst in first) {
        if (src != dst &&
            (repeat || labels[src] == 0 || labels[src] != labels[dst])) {
          arc(src, dst, cost, insertion);
        }
      }
    }
  }

  _Word word(List<List<int>> forms, List<int> sources,
      {bool inserted = false}) {
    final blank = state(0);
    final first = <int>[];
    final last = <int>[];
    final unique = <String, List<int>>{};
    for (final f in forms) {
      unique[f.join(',')] = f;
    }
    for (final form in unique.values) {
      var prev = -1;
      for (var i = 0; i < form.length; i++) {
        final current = state(form[i]);
        if (i == 0) {
          first.add(current);
        } else {
          final between = state(0);
          arc(prev, between);
          arc(between, current);
          if (labels[prev] != labels[current]) arc(prev, current);
        }
        prev = current;
      }
      last.add(prev);
      arc(prev, blank);
    }
    connect(sources, first,
        cost: inserted ? insertionCost : 0.0, insertion: inserted);
    if (repeats) connect([...last, blank], first, repeat: true);
    return _Word(first, last, blank);
  }

  _Word side(List<List<List<int>>> forms, List<int> sources) {
    var first = <int>[];
    _Word? tail;
    var curSources = sources;
    for (final variants in forms) {
      tail = word(variants, curSources);
      if (first.isEmpty) first = tail.first;
      curSources = [...tail.last, tail.blank];
    }
    if (repeats) connect(curSources, first, repeat: true);
    return tail!;
  }

  final left = side(before, [0]);
  final boundary = [...left.last, left.blank];
  final extra = word(candidate, boundary, inserted: true);
  final right = side(after, [...boundary, ...extra.last, extra.blank]);
  final finals = [...right.last, right.blank];
  for (var s = 0; s < labels.length; s++) {
    arc(s, s);
  }

  final sLen = labels.length;
  final tLen = to - from;
  final alpha = <Float64List>[
    Float64List(sLen)..fillRange(0, sLen, double.negativeInfinity)
  ];
  alpha[0][0] = 0.0;
  for (var t = 0; t < tLen; t++) {
    final prev = alpha[t];
    final next = Float64List(sLen)..fillRange(0, sLen, double.negativeInfinity);
    final row = frames.row(from + t);
    for (final p in labels) {
      if (p >= row.length) return null;
    }
    for (final a in arcs) {
      next[a.dst] =
          _add(next[a.dst], prev[a.src] - a.cost + row[labels[a.dst]]);
    }
    alpha.add(next);
  }
  var z = double.negativeInfinity;
  for (final s in finals) {
    z = _add(z, alpha[tLen][s]);
  }
  if (!z.isFinite) return null;

  var beta = Float64List(sLen)..fillRange(0, sLen, double.negativeInfinity);
  var used = double.negativeInfinity;
  for (final s in finals) {
    beta[s] = 0.0;
  }
  for (var t = tLen - 1; t >= 0; t--) {
    final prev = Float64List(sLen)..fillRange(0, sLen, double.negativeInfinity);
    final row = frames.row(from + t);
    for (final a in arcs) {
      final b = -a.cost + row[labels[a.dst]] + beta[a.dst];
      prev[a.src] = _add(prev[a.src], b);
      if (a.insertion) used = _add(used, alpha[t][a.src] + b);
    }
    beta = prev;
  }
  return math.max(0.0, math.min(1.0, math.exp(used - z)));
}
