// Port of `@tilawa/core` `src/engine/fuzzy.ts` (v2.1.0).
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:collection/collection.dart' show mergeSort;

import 'align.dart';

const int unitCost = 10;
const int _lengthChange = 2;
const int _confusableCost = 5;
const int _shortVowelCost = 5;

const Set<String> _maddLetters = {
  '\u0627',
  '\u06e6',
  '\u06e5',
  'A',
  'I',
  'U',
  'aa',
  'ii',
  'uu'
};
const Set<String> _shortVowels = {'\u064e', '\u064f', '\u0650', 'a', 'i', 'u'};
const String _wordBoundary = '|';

const List<String> _confusablePairs = [
  'هح',
  'عء',
  'صس',
  'ضد',
  'طت',
  'قك',
  'ذز',
  'ثس'
];
final Set<String> _confusable = {
  for (final pair in _confusablePairs) ...[
    pair[0] + pair[1],
    pair[1] + pair[0]
  ],
};

/// Plain Arabic consonants (no vowel, madd, ghunna or qalqalah mark).
final Set<String> consonants = {
  for (var i = 0; i < 'ءبتثجحخدذرزسشصضطظعغفقكلمنهوي'.length; i++)
    'ءبتثجحخدذرزسشصضطظعغفقكلمنهوي'[i],
};

int subCost(String ref, String obs) {
  if (ref == obs) return 0;
  if (_confusable.contains(ref + obs)) return _confusableCost;
  if (_shortVowels.contains(ref) && _shortVowels.contains(obs)) {
    return _shortVowelCost;
  }
  return unitCost;
}

const Set<String> _ghunnaRuns = {'\u06ba', '\u06fe'};
const Set<String> _ghunnaDoubled = {'ن', 'م'};

bool _isLengthening(String p, int run) {
  if (_maddLetters.contains(p) || _ghunnaRuns.contains(p)) return run >= 2;
  if (_ghunnaDoubled.contains(p)) return run >= 3;
  return false;
}

final Set<String> _held = {..._maddLetters, ..._ghunnaRuns};
bool isHeld(String p) => _held.contains(p);

/// Collapses held-sound runs before posterior CTC scoring.
List<String> collapseHeld(List<String> tokens) {
  final out = <String>[];
  for (var i = 0; i < tokens.length;) {
    var j = i;
    while (j < tokens.length && tokens[j] == tokens[i]) {
      j++;
    }
    final run = j - i;
    final keep = _held.contains(tokens[i])
        ? 1
        : (_ghunnaDoubled.contains(tokens[i]) && run >= 3 ? 2 : run);
    for (var k = 0; k < keep; k++) {
      out.add(tokens[i]);
    }
    i = j;
  }
  return out;
}

int _indelCost(String p, bool lengthening) {
  if (lengthening) return _lengthChange;
  if (p == _wordBoundary) return _lengthChange;
  if (_shortVowels.contains(p)) return _shortVowelCost;
  return unitCost;
}

int _runAt(String s, int k) {
  var a = k;
  var b = k;
  final ch = s.codeUnitAt(k);
  while (a > 0 && s.codeUnitAt(a - 1) == ch) {
    a--;
  }
  while (b + 1 < s.length && s.codeUnitAt(b + 1) == ch) {
    b++;
  }
  return b - a + 1;
}

int insertionCost(String ref, int at, String p, [int? end]) {
  final lim = end ?? ref.length;
  final before = at > 0 && ref[at - 1] == p ? _runAt(ref, at - 1) : 0;
  final after = at < lim && ref[at] == p ? _runAt(ref, at) : 0;
  return _indelCost(p, _isLengthening(p, math.max(before, after) + 1));
}

int deletionCost(String ref, int at) =>
    _indelCost(ref[at], _isLengthening(ref[at], _runAt(ref, at)));

class SpanAlignment {
  final int start;
  final int end;
  final int cost;
  final double per;
  final List<AlignmentOp> path;

  const SpanAlignment({
    required this.start,
    required this.end,
    required this.cost,
    required this.per,
    required this.path,
  });
}

const double _inf = double.infinity;
const double _edit = 1.0 / (1 << 20);
const int midWordStart = 10;

final Map<String, int> _codes = {};
final List<String> _codeKeys = [];
final List<({Float64List row, int filled})?> _subRows = [];

int _tokenCode(String p) {
  final c = _codes[p];
  if (c != null) return c;
  final id = _codeKeys.length;
  _codes[p] = id;
  _codeKeys.add(p);
  _subRows.add(null);
  return id;
}

Float64List _subTable(int refCode) {
  final have = _subRows[refCode];
  if (have != null && have.filled == _codeKeys.length) return have.row;
  final ref = _codeKeys[refCode];
  final row = Float64List(_codeKeys.length);
  for (var c = 0; c < _codeKeys.length; c++) {
    final obs = _codeKeys[c];
    row[c] = ref == obs ? 0.0 : subCost(ref, obs) + _edit;
  }
  _subRows[refCode] = (row: row, filled: _codeKeys.length);
  return row;
}

class GrowingFit {
  final String _ref;
  final int _lo;
  final int _hi;
  final int _n;
  late final Float64List _del;
  late Float64List _col;
  double _cost = 0.0;
  int _heard = 0;

  GrowingFit(this._ref, this._lo, this._hi) : _n = _hi - _lo {
    _del = Float64List(_n + 1);
    for (var i = 1; i <= _n; i++) {
      _del[i] = deletionCost(_ref, _lo + i - 1) + _edit;
    }
    _col = Float64List(_n + 1)..fillRange(0, _n + 1, _inf);
    _col[0] = 0.0;
  }

  int get heard => _heard;

  void push(String p) {
    final next = Float64List(_n + 1);
    var minVal = next[0] = _col[0] + (insertionCost(_ref, _lo, p, _hi) + _edit);
    for (var i = 1; i <= _n; i++) {
      final r = _ref[_lo + i - 1];
      var v = _col[i] + (insertionCost(_ref, _lo + i, p, _hi) + _edit);
      final sub = _col[i - 1] + (r == p ? 0.0 : subCost(r, p) + _edit);
      if (sub < v) v = sub;
      final gap = next[i - 1] + _del[i];
      if (gap < v) v = gap;
      next[i] = v;
      if (v < minVal) minVal = v;
    }
    _col = next;
    _cost = minVal;
    _heard++;
  }

  int? cost() => _cost < _inf ? _cost.floor() : null;
}

int _indelFloor(String p) => _indelCost(p, _isLengthening(p, 1 << 20));

List<({int start, double bound})> fitBounds(
  String ref,
  List<int> starts,
  int Function(int start) endOf,
  String obs,
  double bar,
) {
  final m = obs.length;
  final found = <({int start, double bound})>[];
  final floor = Float64List(m);
  final plain = Float64List(m);
  for (var j = 0; j < m; j++) {
    floor[j] = _indelFloor(obs[j]).toDouble();
    plain[j] = _indelCost(obs[j], false).toDouble();
  }
  final subs = <String, Float64List>{};
  Float64List subRow(String r) => subs.putIfAbsent(r, () {
        final row = Float64List(m);
        for (var j = 0; j < m; j++) {
          row[j] = subCost(r, obs[j]).toDouble();
        }
        return row;
      });

  final rows = <Float64List>[Float64List(m + 1)];
  for (var j = 1; j <= m; j++) {
    rows[0][j] = rows[0][j - 1] + floor[j - 1];
  }

  void walk(int a, int b, int depth, double best) {
    if (best < bar) {
      for (var k = a; k < b; k++) {
        found.add((start: starts[k], bound: best));
      }
      return;
    }
    final row = rows[depth];
    if (rows.length <= depth + 1) rows.add(Float64List(m + 1));
    final next = rows[depth + 1];
    for (var k = a; k < b;) {
      final s = starts[k];
      final e = endOf(s);
      if (s + depth >= e) {
        k++;
        continue;
      }
      final r = ref[s + depth];
      var l = k + 1;
      while (l < b &&
          starts[l] + depth < endOf(starts[l]) &&
          ref[starts[l] + depth] == r) {
        l++;
      }
      final one = l - k == 1;
      final del = one
          ? deletionCost(ref, s + depth).toDouble()
          : _indelFloor(r).toDouble();
      final sub = subRow(r);
      final at = s + depth + 1;
      final before = ref[at - 1];
      final after = at < e ? ref[at] : '';
      var minVal = next[0] = row[0] + del;
      for (var j = 1; j <= m; j++) {
        final p = obs[j - 1];
        var v = row[j] + del;
        final d = row[j - 1] + sub[j - 1];
        if (d < v) v = d;
        final ins = next[j - 1] +
            (!one
                ? floor[j - 1]
                : (p == before || p == after
                    ? insertionCost(ref, at, p, e).toDouble()
                    : plain[j - 1]));
        if (ins < v) v = ins;
        next[j] = v;
        if (v < minVal) minVal = v;
      }
      if (minVal < bar) {
        walk(k, l, depth + 1, math.min(best, next[m]));
      }
      k = l;
    }
  }

  walk(0, starts.length, 0, rows[0][m]);
  mergeSort(found, compare: (x, y) => x.bound.compareTo(y.bound));
  return found;
}

SpanAlignment? alignSubstring(
  String ref,
  int lo,
  int hi,
  String obs,
  bool Function(int offset) isStart, {
  List<double>? conf,
  bool strictStart = false,
}) {
  final n = hi - lo;
  final m = obs.length;
  final w = m + 1;
  final d = Float64List((n + 1) * w);
  int at(int i, int j) => i * w + j;
  String r(int i) => ref[lo + i - 1];
  double insCost(int i, int j) =>
      insertionCost(ref, lo + i, obs[j - 1], hi) + _edit;
  double delCost(int i) => deletionCost(ref, lo + i - 1) + _edit;
  double sub(int i, int j) =>
      r(i) == obs[j - 1] ? 0.0 : subCost(r(i), obs[j - 1]) + _edit;
  double startCost(int i) =>
      isStart(lo + i) ? 0.0 : (strictStart ? _inf : midWordStart.toDouble());

  final skip = Float64List(m + 1)..fillRange(0, m + 1, _inf);
  skip[0] = 0.0;
  if (conf != null) {
    for (var j = 1; j <= m; j++) {
      skip[j] = skip[j - 1] + (unitCost * conf[j - 1]).round() + _edit;
    }
  }

  final obsCode = Int32List(m + 1);
  final insBase = Float64List(m + 1);
  for (var j = 1; j <= m; j++) {
    obsCode[j] = _tokenCode(obs[j - 1]);
    insBase[j] = _indelCost(obs[j - 1], false) + _edit;
  }

  for (var i = 0; i <= n; i++) {
    final start = startCost(i);
    final row = i * w;
    d[row] = start;
    final prevCode = lo + i > 0 ? _tokenCode(ref[lo + i - 1]) : -1;
    final nextCode = lo + i < hi ? _tokenCode(ref[lo + i]) : -1;
    final del = i > 0 ? delCost(i) : _inf;
    final subRow = i > 0 ? _subTable(prevCode) : null;
    for (var j = 1; j <= m; j++) {
      final c = obsCode[j];
      final ins = c == prevCode || c == nextCode ? insCost(i, j) : insBase[j];
      var best = d[row + j - 1] + ins;
      final sk = start + skip[j];
      if (sk < best) best = sk;
      if (subRow != null) {
        final diag = d[row - w + j - 1] + subRow[c];
        if (diag < best) best = diag;
        final up = d[row - w + j] + del;
        if (up < best) best = up;
      }
      d[row + j] = best;
    }
  }

  var endI = -1;
  for (var i = 0; i <= n; i++) {
    if (endI == -1 || d[at(i, m)] < d[at(endI, m)]) endI = i;
  }
  if (endI == -1 || d[at(endI, m)] >= _inf) return null;

  final ops = <AlignmentOp>[];
  var i = endI;
  var j = m;
  while (j > 0) {
    final here = d[at(i, j)];
    if (here == startCost(i) + skip[j]) {
      for (var k = j; k > 0; k--) {
        ops.add(AlignmentOp.ins(obs[k - 1], k - 1));
      }
      break;
    }
    if (i > 0 && j > 0 && here == d[at(i - 1, j - 1)] + sub(i, j)) {
      ops.add(r(i) == obs[j - 1]
          ? AlignmentOp.match(r(i), i - 1, j - 1)
          : AlignmentOp.sub(r(i), obs[j - 1], i - 1, j - 1));
      i--;
      j--;
    } else if (i > 0 && here == d[at(i - 1, j)] + delCost(i)) {
      ops.add(AlignmentOp.del(r(i), i - 1));
      i--;
    } else {
      ops.add(AlignmentOp.ins(obs[j - 1], j - 1));
      j--;
    }
  }
  final path = ops.reversed.toList();
  for (final o in path) {
    if (o.op != AlignOpKind.ins) o.refAt -= i;
  }

  final length = endI - i;
  var edits = 0;
  for (final o in path) {
    if (o.op != AlignOpKind.match) edits++;
  }
  return SpanAlignment(
    start: lo + i,
    end: lo + endI,
    cost: d[at(endI, m)].floor(),
    per: length > 0 ? edits / length : (edits > 0 ? double.infinity : 0.0),
    path: path,
  );
}
