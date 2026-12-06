// Port of `@tilawa/core` `src/engine/local.ts` (v2.1.0).
import 'dart:math' as math;
import 'dart:typed_data';

import 'fuzzy.dart';
import 'reference.dart';

const int _jumpCost = 2 * unitCost;
const double _jumpDistance = 1e-3;
const int _backAyahs = 2;
const int _aheadAyahs = 2;
const int _surahEntry = 3 * unitCost;
const int _recentWindow = 16;

class LocalPosition {
  final int offset;
  final int origin;
  final int edits;
  final double recentCost;
  final double stepCost;
  final int wordMatches;
  final int consonantMatches;
  final int previousMatches;

  const LocalPosition({
    required this.offset,
    required this.origin,
    required this.edits,
    required this.recentCost,
    required this.stepCost,
    required this.wordMatches,
    required this.consonantMatches,
    required this.previousMatches,
  });
}

class LocalSearchOptions {
  final bool countMatches;
  final bool countConsonants;
  final ({int from, int to})? passage;
  final bool restartNoEntry;

  const LocalSearchOptions({
    this.countMatches = true,
    this.countConsonants = false,
    this.passage,
    this.restartNoEntry = false,
  });
}

class LocalSearchSnapshot {
  final int lo;
  final Float64List cost;
  final Int32List origin;
  final Int32List edits;
  final Int32List matches;
  final Int32List consonantHits;
  final Int32List previous;
  final int best;
  final int ayah;
  final List<double> recent;

  const LocalSearchSnapshot({
    required this.lo,
    required this.cost,
    required this.origin,
    required this.edits,
    required this.matches,
    required this.consonantHits,
    required this.previous,
    required this.best,
    required this.ayah,
    required this.recent,
  });
}

/// Streaming alignment around a bookmark over a bounded window of nearby ayahs.
class LocalSearch {
  final ReferenceIndex _index;
  final bool _counting;
  final bool _consonants;
  final ({int from, int to})? _passage;
  final bool _restartNoEntry;
  final String _ref;

  late final List<int> _ayahOfWord;
  late final List<int> _ayahStart;
  late final List<int> _ayahEnd;
  late final Set<int> _wordStarts;
  late final Set<int> _surahFirst;

  int _lo = 0;
  Float64List _cost = Float64List(0);
  Int32List _origin = Int32List(0);
  Int32List _edits = Int32List(0);
  Int32List _matches = Int32List(0);
  Int32List _consonantHits = Int32List(0);
  Int32List _previous = Int32List(0);
  int _best;
  int _ayah = -1;
  final List<double> _recent = [];

  LocalSearch(
    this._index, {
    required int offset,
    required int origin,
    required int edits,
    int wordMatches = 0,
    int consonantMatches = 0,
    LocalSearchOptions options = const LocalSearchOptions(),
  })  : _counting = options.countMatches,
        _consonants = options.countConsonants && options.countMatches,
        _passage = options.passage,
        _restartNoEntry = options.restartNoEntry,
        _ref = _index.phonemes,
        _best = offset {
    _ayahOfWord = [];
    _ayahStart = [];
    _ayahEnd = [];
    for (var i = 0; i < _index.words.length; i++) {
      final w = _index.words[i];
      final prev = i > 0 ? _index.words[i - 1] : null;
      if (prev == null || prev.surah != w.surah || prev.ayah != w.ayah) {
        _ayahStart.add(w.start);
        _ayahEnd.add(w.end);
      } else {
        _ayahEnd[_ayahEnd.length - 1] = w.end;
      }
      _ayahOfWord.add(_ayahStart.length - 1);
    }
    _wordStarts = {for (final w in _index.words) w.start};
    _surahFirst = {
      for (var i = 1; i < _index.words.length; i++)
        if (_index.words[i].surah != _index.words[i - 1].surah &&
            _index.words[i].surah != 9)
          _index.words[i].start,
    };

    _recentre(offset);
    _cost[offset - _lo] = 0.0;
    _origin[offset - _lo] = origin;
    _edits[offset - _lo] = edits;
    if (_counting) _matches[offset - _lo] = wordMatches;
    if (_consonants) _consonantHits[offset - _lo] = consonantMatches;
  }

  int _surahOf(int offset) => _index.words[_index.wordAt(offset)].surah;
  int _entry(int offset) => _surahFirst.contains(offset) ? _surahEntry : 0;
  int _crossing(int offset) =>
      _surahOf(offset) == _surahOf(math.max(0, _best - 1)) ? 0 : _surahEntry;
  int _ayahOf(int offset) =>
      _ayahOfWord[_index.wordAt(math.max(0, offset - 1))];

  void _recentre(int offset) {
    final a = _ayahOf(offset);
    if (a == _ayah) return;
    _ayah = a;
    final newLo = _ayahStart[math.max(0, a - _backAyahs)];
    final newHi = _ayahEnd[math.min(_ayahEnd.length - 1, a + _aheadAyahs)];
    final len = newHi - newLo + 1;
    final c = Float64List(len)..fillRange(0, len, double.infinity);
    final o = Int32List(len);
    final e = Int32List(len);
    final m = Int32List(_counting ? len : 0);
    final q = Int32List(_consonants ? len : 0);
    final r = Int32List(_consonants ? len : 0);
    for (var i = 0; i < len; i++) {
      final old = newLo + i - _lo;
      if (old >= 0 && old < _cost.length) {
        c[i] = _cost[old];
        o[i] = _origin[old];
        e[i] = _edits[old];
        if (_counting) m[i] = _matches[old];
        if (_consonants) {
          q[i] = _consonantHits[old];
          r[i] = _previous[old];
        }
      }
    }
    _lo = newLo;
    _cost = c;
    _origin = o;
    _edits = e;
    _matches = m;
    _consonantHits = q;
    _previous = r;
  }

  void step(String p) {
    final n = _cost.length;
    final base = _cost[_best - _lo];
    final jumpsTo =
        _passage != null && _best >= _passage.from && _best <= _passage.to
            ? _passage.to
            : 1 << 30;
    final c = Float64List(n);
    final o = Int32List(n);
    final e = Int32List(n);
    final m = Int32List(_counting ? n : 0);
    final q = Int32List(_consonants ? n : 0);
    final r = Int32List(_consonants ? n : 0);

    for (var i = 0; i < n; i++) {
      final at = _lo + i;
      var bc = _cost[i] + insertionCost(_ref, at, p);
      var bo = _origin[i];
      var be = _edits[i] + 1;
      var bm = _counting ? _matches[i] : 0;
      var bq = _consonants ? _consonantHits[i] : 0;
      var br = _consonants ? _previous[i] : 0;

      if (i > 0) {
        final ent = _entry(at - 1);
        final s = subCost(_ref[at - 1], p) + ent;
        final edit = _ref[at - 1] == p ? 0 : 1;
        final opens = _wordStarts.contains(at - 1);
        final hit = _consonants &&
                edit == 0 &&
                consonants.contains(p) &&
                (opens || (at - 2 >= 0 && _ref[at - 2] != p))
            ? 1
            : 0;

        if (_cost[i - 1] + s <= bc) {
          bc = _cost[i - 1] + s;
          bo = _origin[i - 1];
          be = _edits[i - 1] + edit;
          if (_counting) bm = (opens ? 0 : _matches[i - 1]) + 1 - edit;
          if (_consonants) {
            bq = (opens ? 0 : _consonantHits[i - 1]) + hit;
            br = opens ? _matches[i - 1] : _previous[i - 1];
          }
        }

        final from = at - 1;
        if (from != _best && from < jumpsTo && _wordStarts.contains(from)) {
          final cross = _crossing(from);
          final enter = ent != 0 && !(_restartNoEntry && cross == 0) ? ent : 0;
          final j = base +
              _jumpCost +
              (from - _best).abs() * _jumpDistance +
              s -
              ent +
              enter +
              (ent != 0 ? 0 : cross);
          if (j < bc) {
            bc = j;
            bo = from;
            be = edit;
            bm = 1 - edit;
            bq = hit;
            br = 0;
          }
        }

        final d = c[i - 1] + deletionCost(_ref, at - 1) + ent;
        if (d < bc) {
          bc = d;
          bo = o[i - 1];
          be = e[i - 1] + 1;
          if (_counting) bm = opens ? 0 : m[i - 1];
          if (_consonants) {
            bq = opens ? 0 : q[i - 1];
            br = opens ? m[i - 1] : r[i - 1];
          }
        }
      }

      c[i] = bc;
      o[i] = bo;
      e[i] = be;
      if (_counting) m[i] = bm;
      if (_consonants) {
        q[i] = bq;
        r[i] = br;
      }
    }

    var k = -1;
    for (var i = 0; i < n; i++) {
      if (k == -1 ||
          c[i] < c[k] ||
          (c[i] == c[k] &&
              (_lo + i - _best - 1).abs() < (_lo + k - _best - 1).abs())) {
        k = i;
      }
    }
    final minVal = c[k];
    for (var i = 0; i < n; i++) {
      c[i] -= minVal;
    }
    _recent.add(minVal - base);
    if (_recent.length > _recentWindow) _recent.removeAt(0);
    _cost = c;
    _origin = o;
    _edits = e;
    _matches = m;
    _consonantHits = q;
    _previous = r;
    _best = _lo + k;
    _recentre(_best);
  }

  LocalPosition position() {
    final i = _best - _lo;
    final sum = _recent.fold<double>(0.0, (a, b) => a + b);
    final recentCost =
        _recent.isNotEmpty ? sum / unitCost / _recent.length : 0.0;
    return LocalPosition(
      offset: _best,
      origin: _origin[i],
      edits: _edits[i],
      recentCost: recentCost,
      stepCost: (_recent.isNotEmpty ? _recent.last : 0.0) / unitCost,
      wordMatches: _counting ? _matches[i] : 0,
      consonantMatches: _consonants ? _consonantHits[i] : 0,
      previousMatches: _consonants ? _previous[i] : 0,
    );
  }

  LocalSearchSnapshot save() => LocalSearchSnapshot(
        lo: _lo,
        cost: _cost,
        origin: _origin,
        edits: _edits,
        matches: _matches,
        consonantHits: _consonantHits,
        previous: _previous,
        best: _best,
        ayah: _ayah,
        recent: List<double>.of(_recent),
      );

  void restore(LocalSearchSnapshot s) {
    _lo = s.lo;
    _cost = s.cost;
    _origin = s.origin;
    _edits = s.edits;
    _matches = s.matches;
    _consonantHits = s.consonantHits;
    _previous = s.previous;
    _best = s.best;
    _ayah = s.ayah;
    _recent
      ..clear()
      ..addAll(s.recent);
  }
}
