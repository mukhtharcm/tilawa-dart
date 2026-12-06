// Port of `@tilawa/core` `src/engine/duration.ts` (v2.1.0).
import 'dart:math' as math;

import 'package:collection/collection.dart' show mergeSort;

import 'multihead.dart';

class DurationConfig {
  final int rightContext;
  final int window;
  final int minVowels;

  const DurationConfig({
    this.rightContext = 10,
    this.window = 64,
    this.minVowels = 5,
  });
}

enum DurationKind { short, madd, gem }

class DurationSite {
  final DurationKind kind;
  final int ref;
  final int token;
  final int from;
  final int to;
  final int? maddClass;

  const DurationSite({
    required this.kind,
    required this.ref,
    required this.token,
    required this.from,
    required this.to,
    this.maddClass,
  });
}

class DurationRatio extends DurationSite {
  final double frames;
  final double ratio;
  final double? gemProb;

  const DurationRatio({
    required super.kind,
    required super.ref,
    required super.token,
    required super.from,
    required super.to,
    super.maddClass,
    required this.frames,
    required this.ratio,
    this.gemProb,
  });
}

class RunningMedian {
  final int window;
  final List<double> _values = [];

  RunningMedian([this.window = 64]);

  int get count => _values.length;

  void push(double v) {
    if (!v.isFinite || v <= 0) return;
    _values.add(v);
    if (_values.length > window) _values.removeAt(0);
  }

  double? median() {
    if (_values.isEmpty) return null;
    final s = List<double>.of(_values)..sort();
    final m = s.length >> 1;
    return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2.0;
  }
}

double? occupancy(HeadFrames heads, int token, int from, int to) {
  var n = 0.0;
  for (var f = from; f < to; f++) {
    final row = heads.timingRow(f);
    if (row == null) return null;
    n += math.exp(row[token]);
  }
  return n;
}

class DelayedDurations {
  final HeadFrames _heads;
  final RunningMedian _rate;
  final int _rightContext;
  final int _minVowels;
  final Map<String, DurationSite> _pending = {};
  final Set<String> _done = {};
  final List<DurationRatio> _results = [];

  DelayedDurations(this._heads, [DurationConfig cfg = const DurationConfig()])
      : _rate = RunningMedian(cfg.window),
        _rightContext = cfg.rightContext,
        _minVowels = cfg.minVowels;

  void add(DurationSite site) {
    final key = '${site.ref}@${site.from}';
    if (_done.contains(key) ||
        _pending.containsKey(key) ||
        site.to <= site.from) {
      return;
    }
    _pending[key] = site;
  }

  double? get median => _rate.count >= _minVowels ? _rate.median() : null;

  List<DurationRatio> flush() {
    final edge = _heads.auxEnd - _rightContext;
    final ready = _pending.entries.where((e) => e.value.to <= edge).toList();
    mergeSort(ready, compare: (a, b) => a.value.from - b.value.from);
    final out = <DurationRatio>[];
    for (final entry in ready) {
      final key = entry.key;
      final s = entry.value;
      _pending.remove(key);
      _done.add(key);
      final frames = occupancy(_heads, s.token, s.from, s.to);
      if (frames == null) continue;
      if (s.kind == DurationKind.short) {
        _rate.push(frames);
        continue;
      }
      final med = median;
      if (med == null) continue;
      double? gemProb;
      if (s.kind == DurationKind.gem) {
        var n = 0;
        var sum = 0.0;
        for (var f = s.from; f < s.to; f++) {
          final g = _heads.gemAt(f);
          if (g != null) {
            n++;
            sum += g;
          }
        }
        if (n > 0) gemProb = sum / n;
      }
      final r = DurationRatio(
        kind: s.kind,
        ref: s.ref,
        token: s.token,
        from: s.from,
        to: s.to,
        maddClass: s.maddClass,
        frames: frames,
        ratio: frames / med,
        gemProb: gemProb,
      );
      out.add(r);
      _results.add(r);
    }
    return out;
  }

  List<DurationRatio> all() => List.unmodifiable(_results);
}
