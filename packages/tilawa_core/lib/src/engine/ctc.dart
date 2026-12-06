// Port of `@tilawa/core` `src/engine/ctc.ts` (v2.1.0).
import 'dart:math' as math;
import 'dart:typed_data';

import 'evidence.dart';

const double _minP = 1e-6;

/// Accumulates top-k posterior rows and computes exact CTC negative log-likelihoods.
class PosteriorFrames {
  final int size;
  final int? boundaryId;
  final List<int> _ids = [];
  final List<double> _probs = [];
  int _k = 0;
  int _start = -1;
  final Map<int, Float64List> _cache = {};
  final Map<String, ({int from, double nll})> _chains = {};

  PosteriorFrames(this.size, {this.boundaryId});

  int get startFrame => _start;
  int get endFrame => _start + (_k == 0 ? 0 : _ids.length ~/ _k);

  void append(TopKPosteriors p) {
    if (p.ids.length != p.nFrames * p.k || p.probs.length != p.nFrames * p.k) {
      throw EvidenceError(
        'Posterior rows hold ${p.ids.length} ids and ${p.probs.length} probs, '
        'expected nFrames x k = ${p.nFrames * p.k}',
      );
    }
    if (_k != 0 && p.k != _k) {
      throw EvidenceError(
          'Posterior k changed from $_k to ${p.k} within a session');
    }
    if (_start != -1 && p.startFrame != endFrame) {
      throw EvidenceError(
        'Posterior rows start at frame ${p.startFrame}, expected $endFrame to continue the session',
      );
    }
    for (var i = 0; i < p.ids.length; i++) {
      final id = p.ids[i];
      if (id < 0 || id > size) {
        throw EvidenceError(
            'Posterior token id $id is outside the inventory\'s 0..$size');
      }
    }
    if (_start == -1) _start = p.startFrame;
    _k = p.k;
    _ids.addAll(p.ids);
    _probs.addAll(p.probs);
  }

  void dropBefore(int frame) {
    if (_k == 0) return;
    final drop = math.min(_ids.length ~/ _k, frame - _start);
    if (drop <= 0) return;
    _ids.removeRange(0, drop * _k);
    _probs.removeRange(0, drop * _k);
    _start += drop;
    _cache.removeWhere((f, _) => f < _start);
    _chains.removeWhere((_, chain) => chain.from < _start);
  }

  bool lists(int frame, int id) {
    final r = (frame - _start) * _k;
    for (var c = 0; c < _k; c++) {
      if (_ids[r + c] == id) return true;
    }
    return false;
  }

  Float64List row(int frame) {
    final cached = _cache[frame];
    if (cached != null) return cached;
    final r = (frame - _start) * _k;
    final p = Float64List(size + 1);
    var listed = 0.0;
    var unlisted = size + 1;
    for (var c = 0; c < _k; c++) {
      final id = _ids[r + c];
      if (p[id] == 0.0) unlisted--;
      p[id] += _probs[r + c];
      listed += _probs[r + c];
    }
    final rest = unlisted > 0 ? math.max(0.0, 1.0 - listed) / unlisted : 0.0;
    var total = 0.0;
    for (var i = 0; i <= size; i++) {
      if (p[i] == 0.0) p[i] = rest;
      total += p[i];
    }
    final b = boundaryId;
    if (b != null && b > 0 && b <= size) {
      p[0] += p[b];
      p[b] = 0.0;
    }
    final out = Float64List(size + 1);
    for (var i = 0; i <= size; i++) {
      final v = p[i] / total;
      out[i] = math.log(v > _minP ? v : _minP);
    }
    _cache[frame] = out;
    return out;
  }

  double nll(
    List<int> labels,
    int from,
    int to, {
    List<(int, int)>? repeats,
    (int, int)? cut,
  }) {
    if (repeats != null || cut != null || from < _start) {
      return ctcNll(row, labels, from, to, repeats: repeats, cut: cut);
    }
    final key = '$from $to ${labels.join(",")}';
    final known = _chains[key];
    if (known != null) return known.nll;
    final value = ctcNll(row, labels, from, to);
    if (_chains.length >= 4096) _chains.clear();
    _chains[key] = (from: from, nll: value);
    return value;
  }
}

double ctcNll(
  List<double> Function(int frame) rowAt,
  List<int> labels,
  int from,
  int to, {
  List<(int, int)>? repeats,
  (int, int)? cut,
}) {
  final l = labels.length;
  if (cut != null && from >= cut.$1 && from < cut.$2) from = cut.$2;
  if (to <= from) return l > 0 ? double.infinity : 0.0;
  final sLen = 2 * l + 1;
  final token = Int32List(sLen);
  final skips = Uint8List(sLen);
  for (var s = 1; s < sLen; s += 2) {
    token[s] = labels[(s - 1) >> 1];
  }
  for (var s = 3; s < sLen; s += 2) {
    skips[s] = token[s] != token[s - 2] ? 1 : 0;
  }
  final back = _repeatBack(repeats, l);
  var prev = Float64List(sLen)..fillRange(0, sLen, double.negativeInfinity);
  var next = Float64List(sLen);
  final r0 = rowAt(from);
  prev[0] = r0[0];
  if (l > 0) prev[1] = r0[token[1]];
  for (var f = from + 1; f < to; f++) {
    if (cut != null && f >= cut.$1 && f < cut.$2) continue;
    final r = rowAt(f);
    next[0] = prev[0] + r[0];
    for (var s = 1; s < sLen; s++) {
      var a = logAdd(prev[s], prev[s - 1]);
      if (skips[s] == 1) a = logAdd(a, prev[s - 2]);
      if (back != null && (s & 1) == 1) {
        final extra = back[(s - 1) >> 1];
        for (var k = 0; k < extra.length; k++) {
          a = logAdd(a, prev[extra[k]]);
        }
      }
      next[s] = a + r[token[s]];
    }
    final tmp = prev;
    prev = next;
    next = tmp;
  }
  final end = l > 0 ? logAdd(prev[sLen - 1], prev[sLen - 2]) : prev[0];
  return -end;
}

List<Int32List>? _repeatBack(List<(int, int)>? repeats, int l) {
  if (repeats == null || repeats.isEmpty || l == 0) return null;
  final sLen = 2 * l + 1;
  final lists = List<List<int>>.generate(l, (_) => []);
  final seen = List<Set<int>>.generate(l, (_) => {});
  var any = false;
  for (final (start, end) in repeats) {
    if (start < 0 || end < start || end >= l) continue;
    void add(int state) {
      if (state < 0 ||
          state >= sLen ||
          state == 2 * start + 1 ||
          !seen[start].add(state)) {
        return;
      }
      lists[start].add(state);
      any = true;
    }

    add(2 * end + 1);
    add(2 * end + 2);
  }
  return any ? [for (final xs in lists) Int32List.fromList(xs)] : null;
}

double logAdd(double a, double b) {
  if (a == double.negativeInfinity) return b;
  if (b == double.negativeInfinity) return a;
  return a > b ? a + _log1p(math.exp(b - a)) : b + _log1p(math.exp(a - b));
}

double _log1p(double x) => math.log(1.0 + x);
