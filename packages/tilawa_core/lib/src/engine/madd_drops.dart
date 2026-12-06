// Port of `@tilawa/core` `src/engine/madd-drops.ts` (v2.1.0).
import 'fuzzy.dart';
import 'parallel_phrases.dart';
import 'reference.dart';

const Set<String> _madd = {'\u0627', '\u06e6', '\u06e5', 'A', 'I', 'U'};

bool isMaddLetter(String p) => _madd.contains(p);

int _trail(String phonemes) {
  var n = 0;
  while (n < phonemes.length &&
      _madd.contains(phonemes[phonemes.length - 1 - n])) {
    n++;
  }
  return n;
}

int stemConsonant(String phonemes, int start, int end) {
  var i = end - 1;
  while (i >= start && _madd.contains(phonemes[i])) {
    i--;
  }
  while (i >= start && !consonants.contains(phonemes[i])) {
    i--;
  }
  return i;
}

class MaddDrop {
  final int next;
  final String alt;
  const MaddDrop({required this.next, required this.alt});
}

class MaddSites {
  final Map<int, int> munfasil;
  final Map<int, MaddDrop> drops;
  const MaddSites({required this.munfasil, required this.drops});
}

final Expando<MaddSites> _cache = Expando<MaddSites>('maddSites');

MaddSites maddSites(ReferenceIndex index) {
  final hit = _cache[index];
  if (hit != null) return hit;
  final text = index.wordText;
  if (text == null || text.length != index.words.length) {
    const empty = MaddSites(munfasil: {}, drops: {});
    _cache[index] = empty;
    return empty;
  }
  final skel = [for (final t in text) letterSkeleton(t)];
  final phone = [
    for (final w in index.words) index.phonemes.substring(w.start, w.end)
  ];
  final attested = skel.toSet();
  final grams = <String, List<int>>{};
  for (var i = 0; i + 4 <= index.words.length; i++) {
    if (index.words[i].surah != index.words[i + 3].surah) continue;
    final key = skel.sublist(i, i + 4).join('\x00');
    (grams[key] ??= <int>[]).add(i);
  }
  final munfasil = <int, int>{};
  final drops = <int, MaddDrop>{};
  for (var i = 0; i < index.words.length - 1; i++) {
    final ph = phone[i];
    if (_trail(ph) == 0) continue;
    final w = index.words[i];
    final n = index.words[i + 1];
    if (n.surah != w.surah ||
        n.ayah != w.ayah ||
        !phone[i + 1].startsWith('ء')) {
      continue;
    }
    munfasil[i] = i + 1;
    final sk = skel[i];
    if (sk.isEmpty) continue;
    final last = sk[sk.length - 1];
    if (!'اوي'.contains(last)) continue;
    final short = sk.substring(0, sk.length - 1);
    if (short.isEmpty || !attested.contains(short)) continue;
    if (i + 3 >= index.words.length || index.words[i + 3].surah != w.surah) {
      continue;
    }
    final key = [short, ...skel.sublist(i + 1, i + 4)].join('\x00');
    var alt = '';
    for (final j in grams[key] ?? const <int>[]) {
      final there = index.words[j];
      if (there.surah == w.surah && there.ayah == w.ayah) continue;
      final altPh = phone[j];
      if (altPh.isEmpty || _trail(altPh) > 0) continue;
      alt = altPh;
      break;
    }
    if (alt.isNotEmpty) drops[i] = MaddDrop(next: i + 1, alt: alt);
  }
  final sites = MaddSites(munfasil: munfasil, drops: drops);
  _cache[index] = sites;
  return sites;
}
