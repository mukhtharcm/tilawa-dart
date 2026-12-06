// Port of `@tilawa/core` `src/engine/checker-lexical.ts` (v2.1.0).
import 'dart:math' as math;
import 'dart:typed_data';

import 'fuzzy.dart';
import 'reference.dart';

const int _endMax = 4;
const Set<String> _mark = {'\u0687', '\u06dc', '\u0619'};

String _form(String s) =>
    collapseHeld([for (var i = 0; i < s.length; i++) s[i]]).join();

({String stem, String sa, String sb})? _residual(String a, String b) {
  var i = 0;
  while (i < a.length && i < b.length && a[i] == b[i]) {
    i++;
  }
  final sa = a.substring(i);
  final sb = b.substring(i);
  if (i == 0 ||
      sa.length > _endMax ||
      sb.length > _endMax ||
      i <= sa.length ||
      i <= sb.length) {
    return null;
  }
  return (stem: a.substring(0, i), sa: sa, sb: sb);
}

String _consonantsOf(String s) {
  final sb = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (consonants.contains(s[i])) sb.write(s[i]);
  }
  return sb.toString();
}

String? _endSegment(String sa, String sb) {
  final ca = _consonantsOf(sa);
  final cb = _consonantsOf(sb);
  if (ca.isEmpty == cb.isEmpty) return null;
  return ca.isNotEmpty ? ca : cb;
}

double _endingCost(String stem, String sa, String sb) {
  final ref = stem + sa;
  final base = stem.length;
  final n = sa.length;
  final m = sb.length;
  var row = Float64List(m + 1);
  for (var j = 1; j <= m; j++) {
    row[j] = row[j - 1] + insertionCost(ref, base, sb[j - 1], ref.length);
  }
  for (var i = 1; i <= n; i++) {
    final next = Float64List(m + 1);
    next[0] = row[0] + deletionCost(ref, base + i - 1);
    for (var j = 1; j <= m; j++) {
      final sub = row[j - 1] + subCost(sa[i - 1], sb[j - 1]);
      final del = row[j] + deletionCost(ref, base + i - 1);
      final ins =
          next[j - 1] + insertionCost(ref, base + i, sb[j - 1], ref.length);
      next[j] = math.min(sub, math.min(del, ins));
    }
    row = next;
  }
  return row[m];
}

int hardConsonantEdits(String expected, String observed) {
  final a = _form(expected);
  final b = _form(observed);
  List<({int at, int run})> extract(String s) {
    final out = <({int at, int run})>[];
    var run = -1;
    for (var i = 0; i < s.length; i++) {
      if (consonants.contains(s[i])) {
        if (i == 0 || s[i - 1] != s[i]) run++;
        out.add((at: i, run: run));
      }
    }
    return out;
  }

  final r = extract(a);
  final o = extract(b);
  final width = o.length + 1;
  int cell(int i, int j, int state) => (i * width + j) * 5 + state;
  final total = (r.length + 1) * width * 5;
  final cost = Float64List(total)..fillRange(0, total, double.infinity);
  final closed = Float64List(total)..fillRange(0, total, double.infinity);
  cost[0] = 0.0;
  closed[0] = 0.0;

  for (var i = 0; i <= r.length; i++) {
    for (var j = 0; j <= o.length; j++) {
      for (var state = 0; state < 5; state++) {
        final from = cell(i, j, state);
        if (!cost[from].isFinite) continue;
        void step(int di, int dj, int charge) {
          var activeR = state == 1 || state >= 3;
          var activeO = state == 2 || state >= 3;
          var joined = state == 4;
          if (charge >= unitCost) {
            if (di != 0) activeR = true;
            if (dj != 0) activeO = true;
            if (di != 0 && dj != 0) joined = true;
          }
          final ni = i + di;
          final nj = j + dj;
          final keepR =
              activeR && ni < r.length && i < r.length && r[ni].run == r[i].run;
          final keepO =
              activeO && nj < o.length && j < o.length && o[nj].run == o[j].run;
          final finished = joined
              ? ((!keepR && !keepO) ? 1 : 0)
              : ((activeR && !keepR) ? 1 : 0) + ((activeO && !keepO) ? 1 : 0);
          final next =
              keepR && keepO ? (joined ? 4 : 3) : (keepR ? 1 : (keepO ? 2 : 0));
          final to = cell(ni, nj, next);
          final c = cost[from] + charge;
          final h = closed[from] + finished;
          if (c < cost[to] || (c == cost[to] && h < closed[to])) {
            cost[to] = c;
            closed[to] = h;
          }
        }

        if (i < r.length && j < o.length) {
          step(1, 1, subCost(a[r[i].at], b[o[j].at]));
        }
        if (i < r.length) step(1, 0, deletionCost(a, r[i].at));
        if (j < o.length) {
          step(0, 1,
              insertionCost(a, i < r.length ? r[i].at : a.length, b[o[j].at]));
        }
      }
    }
  }
  final v = closed[cell(r.length, o.length, 0)];
  return v.isFinite ? v.toInt() : 1 << 20;
}

class LexicalWords {
  final ReferenceIndex _index;
  late final List<List<String>> _forms;
  late final Set<String> _isolated;
  late final Map<String, Set<String>> _connected;
  late final Map<String, List<String>> _rawByForm;
  late final Map<String, List<String>> _byStem;
  late final List<List<String>> _wordNorms;
  late final Map<String, List<String>> _bySkel;

  LexicalWords(this._index) {
    _forms = List<List<String>>.generate(_index.words.length, (i) {
      final w = _index.words[i];
      final set = <String>{};
      final own = _index.phonemes.substring(w.start, w.end);
      if (own.isNotEmpty) set.add(_form(own));
      final wf = _index.wordForms;
      if (wf != null && i < wf.length) {
        for (final f in wf[i]) {
          if (f.isNotEmpty) set.add(_form(f));
        }
      }
      return set.toList();
    });

    _isolated = {
      for (final f in _index.isolatedWordForms ?? const <String>[])
        if (f.isNotEmpty) _form(f),
    };

    _connected = {};
    bool sameAyah(int a, int b) =>
        b >= 0 &&
        b < _index.words.length &&
        _index.words[a].surah == _index.words[b].surah &&
        _index.words[a].ayah == _index.words[b].ayah;

    int neighbor(int wi, int dir) {
      var at = wi + dir;
      while (
          sameAyah(wi, at) && _index.words[at].start == _index.words[at].end) {
        at += dir;
      }
      return sameAyah(wi, at) ? at : -1;
    }

    for (var wi = 0; wi < _index.words.length; wi++) {
      final w = _index.words[wi];
      if (w.start == w.end) continue;
      final before = neighbor(wi, -1);
      final after = neighbor(wi, 1);
      final key = _contextKey(
        before < 0 ? null : _boundary(_word(before), true),
        after < 0 ? null : _boundary(_word(after), false),
      );
      final text = _form(_word(wi));
      (_connected[text] ??= <String>{}).add(key);
    }

    final attested = <String>{};
    for (final list in _forms) {
      for (final f in list) {
        if (f.isNotEmpty) attested.add(f);
      }
    }

    _rawByForm = {};
    for (final list in _index.wordForms ?? const <List<String>>[]) {
      for (final raw in list) {
        if (raw.isEmpty) continue;
        final key = _form(raw);
        final have = _rawByForm[key];
        if (have != null) {
          if (!have.contains(raw)) have.add(raw);
        } else {
          _rawByForm[key] = [raw];
        }
      }
    }

    _byStem = {};
    for (final f in attested) {
      for (var n = 0; n <= _endMax && n < f.length; n++) {
        final stem = f.substring(0, f.length - n);
        if (stem.length <= n) continue;
        (_byStem[stem] ??= <String>[]).add(f);
      }
    }

    _wordNorms = [
      for (final list in _forms)
        {
          for (final f in list)
            if (_norm(f).isNotEmpty) _norm(f),
        }.toList(),
    ];

    _bySkel = {};
    for (final list in _wordNorms) {
      for (final n in list) {
        final sk = _consonantsOf(n);
        if (sk.length < 2) continue;
        final have = _bySkel[sk];
        if (have == null) {
          _bySkel[sk] = [n];
        } else if (!have.contains(n)) {
          have.add(n);
        }
      }
    }
  }

  String _word(int wi) =>
      _index.phonemes.substring(_index.words[wi].start, _index.words[wi].end);

  static String? _boundary(String text, bool before) {
    final f = _form(text);
    if (f.isEmpty) return null;
    return before ? f[f.length - 1] : f[0];
  }

  static String _contextKey(String? before, String? after) =>
      '${before ?? "^"}|${after ?? "\$"}';

  static String _norm(String s) => collapseHeld([
        for (var i = 0; i < s.length; i++)
          if (!_mark.contains(s[i])) s[i]
      ]).join();

  static bool _same(String a, String b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] == b[i]) continue;
      if (consonants.contains(a[i]) ||
          consonants.contains(b[i]) ||
          subCost(a[i], b[i]) >= unitCost) {
        return false;
      }
    }
    return true;
  }

  bool matches(int wi, String heard) => _forms[wi].contains(_form(heard));

  static List<String> _tajweedVariants(List<String> own) {
    final out = <String>{...own};
    for (final f in own) {
      if (f.contains('\u06ba') || f.contains('\u06fe')) {
        out.add(f.replaceAll('\u06ba', 'ن').replaceAll('\u06fe', 'ن'));
        if (f.contains('\u06fe')) {
          out.add(f.replaceAll('\u06ba', 'ن').replaceAll('\u06fe', 'م'));
        }
      }
    }
    return out.toList();
  }

  ({bool observedConsonant})? ending(int wi, String heardRaw) {
    final heard = _form(heardRaw);
    final own = _forms[wi];
    if (heard.isEmpty || own.isEmpty) return null;
    final ownAll = _tajweedVariants(own);
    if (ownAll.contains(heard)) return null;
    if (ownAll.any((f) {
      final r = _residual(f, heard);
      return r != null && _endSegment(r.sa, r.sb) == null;
    })) {
      return null;
    }

    ({String f, double cost})? written;
    for (final f in own) {
      final r = _residual(f, heard);
      if (r == null || _endSegment(r.sa, r.sb) == null) continue;
      final c = _endingCost(r.stem, r.sa, r.sb);
      if (written == null || c < written.cost) written = (f: f, cost: c);
    }
    if (written == null || written.cost < unitCost) return null;

    var best = double.infinity;
    final stems = <String>{};
    for (var n = 0; n <= _endMax && n < written.f.length; n++) {
      final stem = written.f.substring(0, written.f.length - n);
      if (stem.length > n) stems.add(stem);
    }
    for (final stem in stems) {
      for (final alt in _byStem[stem] ?? const <String>[]) {
        if (own.contains(alt)) continue;
        final fromWritten = _residual(written.f, alt);
        if (fromWritten == null ||
            _endSegment(fromWritten.sa, fromWritten.sb) == null) {
          continue;
        }
        final fromHeard = _residual(alt, heard);
        if (fromHeard == null) continue;
        best = math.min(
            best, _endingCost(fromHeard.stem, fromHeard.sa, fromHeard.sb));
      }
    }
    if (written.cost - best < unitCost) return null;
    final diff = _residual(written.f, heard);
    return diff == null
        ? null
        : (observedConsonant: _consonantsOf(diff.sb).isNotEmpty);
  }

  List<String> droppedSuffixes(int wi) {
    final written = _form(_word(wi));
    final own = _forms[wi];
    if (written.isEmpty || own.isEmpty) return const [];
    final stems = <String>{};
    for (var n = 0; n <= _endMax && n < written.length; n++) {
      final stem = written.substring(0, written.length - n);
      if (stem.length > n) stems.add(stem);
    }
    final out = <String>[];
    final seen = <String>{};
    for (final stem in stems) {
      for (final alt in _byStem[stem] ?? const <String>[]) {
        if (own.contains(alt) || alt.length >= written.length) continue;
        final r = _residual(written, alt);
        if (r == null ||
            _consonantsOf(r.sa).isEmpty ||
            _consonantsOf(r.sb).isNotEmpty) {
          continue;
        }
        for (final raw in _rawByForm[alt] ?? const <String>[]) {
          if (seen.add(raw)) out.add(raw);
        }
      }
    }
    return out;
  }

  List<int> _nearIds(int wi) {
    final before = <int>[];
    final after = <int>[];
    for (var i = wi - 1; i >= 0 && before.length < 3; i--) {
      if (_index.words[i].start != _index.words[i].end) before.add(i);
    }
    for (var i = wi + 1; i < _index.words.length && after.length < 3; i++) {
      if (_index.words[i].start != _index.words[i].end) after.add(i);
    }
    final ids = [...before.reversed, wi, ...after];
    return _index.words[wi].start == _index.words[wi].end
        ? ids.where((i) => i != wi).toList()
        : ids;
  }

  bool _explainsSeam(int wi, String heard, {bool fragments = false}) {
    final n = _norm(heard);
    if (n.isEmpty) return true;
    final ids = _nearIds(wi);
    final lists = [
      for (final i in ids)
        fragments
            ? {
                ..._wordNorms[i],
                if (_index.isolatedWordForms != null &&
                    i < _index.isolatedWordForms!.length &&
                    _norm(_index.isolatedWordForms![i]).isNotEmpty)
                  _norm(_index.isolatedWordForms![i]),
              }.toList()
            : _wordNorms[i],
    ];
    bool match(String f) {
      if (fragments) {
        for (var a = 0; a + n.length <= f.length; a++) {
          if (_same(n, f.substring(a, a + n.length))) return true;
        }
        return false;
      }
      return _same(n, f) ||
          (n.length < f.length && _same(n, f.substring(0, n.length)));
    }

    for (final list in lists) {
      for (final f in list) {
        if (match(f)) return true;
      }
    }
    for (var a = 0; a < ids.length; a++) {
      var combos = <String>[''];
      for (var b = a; b < ids.length && b < a + 4; b++) {
        final next = <String>{};
        for (final c in combos) {
          for (final f in lists[b]) {
            next.add(c + f);
          }
        }
        final uniq = next.toList();
        if (b > a) {
          for (final acc in uniq) {
            if (match(acc)) return true;
          }
        }
        combos = uniq.length > 8 ? uniq.sublist(0, 8) : uniq;
      }
    }
    return false;
  }

  String? surplusWord(int wi, String heard) {
    final n = _norm(heard);
    final sk = _consonantsOf(n);
    if (sk.length < 2) return null;
    for (final f in _bySkel[sk] ?? const <String>[]) {
      if (_same(n, f)) return _explainsSeam(wi, heard) ? null : f;
    }
    return null;
  }

  bool fragmentOfSeam(int wi, String heard) =>
      _explainsSeam(wi, heard, fragments: true);

  bool alternative(int wi, String heard, {String? before, String? after}) {
    final normalized = _form(heard);
    final key = (before != null || after != null)
        ? _contextKey(before == null ? null : _boundary(before, true),
            after == null ? null : _boundary(after, false))
        : null;
    final known = _isolated.contains(normalized) ||
        (key != null && (_connected[normalized]?.contains(key) ?? false));
    return known &&
        !matches(wi, heard) &&
        _forms[wi].isNotEmpty &&
        _forms[wi]
            .every((expected) => hardConsonantEdits(expected, normalized) >= 2);
  }
}

final Expando<LexicalWords> _lexCache = Expando<LexicalWords>('lexicalWords');

LexicalWords lexicalWords(ReferenceIndex index) =>
    _lexCache[index] ??= LexicalWords(index);
