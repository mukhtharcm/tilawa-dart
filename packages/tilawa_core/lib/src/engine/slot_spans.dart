// Port of `@tilawa/core` `src/engine/slot-spans.ts` (v2.1.0).
import 'dart:math' as math;
import 'dart:typed_data';

import 'fuzzy.dart';
import 'parallel_phrases.dart';
import 'reference.dart';

class SlotSpan {
  final List<int> starts;
  final int length;
  final List<int> slots;

  const SlotSpan(
      {required this.starts, required this.length, required this.slots});
}

final Expando<List<SlotSpan>> _cache = Expando<List<SlotSpan>>('slotSpans');

class _Ayah {
  final int surah;
  final int ayah;
  final int lo;
  final int n;
  final List<String> sk;
  const _Ayah(this.surah, this.ayah, this.lo, this.n, this.sk);
}

List<int>? _compat(List<_Ayah> ayahs, int i, int j) {
  if (i < 0 || j < 0 || i >= ayahs.length || j >= ayahs.length) return null;
  final a = ayahs[i];
  final b = ayahs[j];
  if (a.n != b.n || a.n == 0) return null;
  final diffs = <int>[];
  for (var k = 0; k < a.n; k++) {
    if (a.sk[k] != b.sk[k]) diffs.add(k);
  }
  return diffs.length <= 1 ? diffs : null;
}

bool _consecutive(List<_Ayah> ayahs, int prev, int next) {
  if (prev < 0 || next < 0 || prev >= ayahs.length || next >= ayahs.length) {
    return false;
  }
  final a = ayahs[prev];
  final b = ayahs[next];
  return a.surah == b.surah && b.ayah == a.ayah + 1;
}

String spanId(SlotSpan span) => '${span.starts.join(",")}:${span.length}';

SlotSpan? longestSpanAt(List<SlotSpan> spans, int word) {
  SlotSpan? best;
  for (final span in spans) {
    if (!span.starts.any((st) => word >= st && word < st + span.length)) {
      continue;
    }
    if (best == null || span.length > best.length) best = span;
  }
  return best;
}

List<SlotSpan> slotSpans(ReferenceIndex index) {
  final hit = _cache[index];
  if (hit != null) return hit;
  final text = index.wordText;
  if (text == null || text.length != index.words.length) {
    const empty = <SlotSpan>[];
    _cache[index] = empty;
    return empty;
  }

  final ayahs = <_Ayah>[];
  var lo = 0;
  for (var i = 0; i < index.words.length;) {
    final w = index.words[i];
    var j = i + 1;
    while (j < index.words.length &&
        index.words[j].surah == w.surah &&
        index.words[j].ayah == w.ayah) {
      j++;
    }
    final sk = <String>[
      for (var k = i; k < j; k++) letterSkeleton(text[k]),
    ];
    ayahs.add(_Ayah(w.surah, w.ayah, lo, j - i, sk));
    lo = j;
    i = j;
  }

  final groups = <String, List<int>>{};
  for (var i = 0; i < ayahs.length; i++) {
    final a = ayahs[i];
    for (var k = 0; k < a.n; k++) {
      final key =
          '${a.n}\x00$k\x00${a.sk.sublist(0, k).join("\x00")}\x00${a.sk.sublist(k + 1).join("\x00")}';
      (groups[key] ??= <int>[]).add(i);
    }
  }

  final runs = <String, SlotSpan>{};
  for (final idxs in groups.values) {
    final uniq = idxs.toSet().toList()..sort();
    for (var a = 0; a < uniq.length; a++) {
      for (var b = a + 1; b < uniq.length; b++) {
        final diff = _compat(ayahs, uniq[a], uniq[b]);
        if (diff == null || diff.length != 1) continue;
        var i = uniq[a];
        var j = uniq[b];
        while (i > 0 &&
            j > 0 &&
            _consecutive(ayahs, i - 1, i) &&
            _consecutive(ayahs, j - 1, j) &&
            _compat(ayahs, i - 1, j - 1) != null) {
          i--;
          j--;
        }
        final slots = <int>[];
        var words = 0;
        var ii = i;
        var jj = j;
        var ayahsN = 0;
        while (ii < ayahs.length && jj < ayahs.length) {
          if (ayahsN > 0 &&
              (!_consecutive(ayahs, ii - 1, ii) ||
                  !_consecutive(ayahs, jj - 1, jj))) {
            break;
          }
          final d = _compat(ayahs, ii, jj);
          if (d == null) break;
          for (final k in d) {
            slots.add(words + k);
          }
          words += ayahs[ii].n;
          ayahsN++;
          ii++;
          jj++;
        }
        if (words < 4 || slots.isEmpty) continue;
        final starts = [ayahs[i].lo, ayahs[j].lo]..sort();
        final span = SlotSpan(starts: starts, length: words, slots: slots);
        runs[spanId(span)] = span;
      }
    }
  }

  final out = runs.values.toList();
  _cache[index] = out;
  return out;
}

({double edits, int phones, int end})? wordSubstringCost(
    String word, String heard,
    {bool tail = false}) {
  if (word.isEmpty || heard.isEmpty) return null;
  final n = word.length;
  final m = heard.length;
  var best = double.infinity;
  var phones = 0;
  var end = 0;
  for (var s = 0; s < m; s++) {
    final len = m - s;
    var prev = Float64List(len + 1)..fillRange(0, len + 1, double.infinity);
    prev[0] = 0.0;
    for (var i = 1; i <= n; i++) {
      final cur = Float64List(len + 1)..fillRange(0, len + 1, double.infinity);
      cur[0] = prev[0] + deletionCost(word, i - 1);
      for (var j = 1; j <= len; j++) {
        final h = heard[s + j - 1];
        final sub = prev[j - 1] + subCost(word[i - 1], h);
        final del = prev[j] + deletionCost(word, i - 1);
        final ins = cur[j - 1] + insertionCost(word, i, h, n);
        cur[j] = math.min(sub, math.min(del, ins));
      }
      prev = cur;
    }
    for (var j = 1; j <= len; j++) {
      if ((!tail || s + j >= m - 2) && prev[j] < best) {
        best = prev[j];
        phones = j;
        end = s + j;
      }
    }
  }
  if (!best.isFinite) return null;
  return (edits: best / unitCost, phones: phones, end: end);
}

class ContinuationPick {
  final int id;
  final double edits;
  final int phones;
  const ContinuationPick(this.id, this.edits, this.phones);
}

ContinuationPick? continuationDecision(
  String heard,
  List<({int id, String phonemes})> candidates,
  int current,
  double Function(int n) margin,
  double maxCost,
) {
  if (heard.length < 4 || candidates.length < 2) return null;
  final scored = <({int id, double edits, int phones, double per})>[];
  for (final c in candidates) {
    if (c.phonemes.isEmpty) return null;
    final fit = wordSubstringCost(c.phonemes, heard, tail: true);
    if (fit == null) return null;
    scored.add((
      id: c.id,
      edits: fit.edits,
      phones: fit.phones,
      per: fit.edits / c.phonemes.length
    ));
  }
  final curList = scored.where((s) => s.id == current);
  if (curList.isEmpty) return null;
  final cur = curList.first;
  bool beats(({int id, double edits, int phones, double per}) a,
          ({int id, double edits, int phones, double per}) b) =>
      a.edits + margin(math.max(1, a.phones)) <= b.edits;

  if (cur.per <= maxCost &&
      scored.every((s) => s.id == current || !beats(s, cur))) {
    return ContinuationPick(current, cur.edits, cur.phones);
  }
  final winners = scored
      .where((s) =>
          s.id != current &&
          s.per <= maxCost &&
          beats(s, cur) &&
          scored.every((o) => o.id == s.id || beats(s, o)))
      .toList();
  if (cur.per > maxCost && winners.length == 1) {
    return ContinuationPick(
        winners.first.id, winners.first.edits, winners.first.phones);
  }
  return null;
}
