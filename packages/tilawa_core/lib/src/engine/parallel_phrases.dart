// Port of `@tilawa/core` `src/engine/parallel-phrases.ts` (v2.1.0).
import 'reference.dart';

const double phraseSwitch = 4.0;
const double phrasePeak = 0.1;
const int _phraseLen = 4;

final Set<String> _marks = {
  for (var i = 0;
      i < '\u064e\u064f\u0650\u06ea\u06e6\u06e5\u0627\u0640\u06dc\u0619'.length;
      i++)
    '\u064e\u064f\u0650\u06ea\u06e6\u06e5\u0627\u0640\u06dc\u0619'[i],
};

final RegExp _diacritics = RegExp(r'[\u0640\u064b-\u065f\u0670\u06d6-\u06ed]');
final RegExp _alefFold = RegExp(r'[ٱأإآى]');

/// Letter skeleton of a mushaf word: diacritics stripped, alef and alif maqsura folded.
String letterSkeleton(String word) => word
    .replaceAll(_diacritics, '')
    .replaceAllMapped(_alefFold, (m) => m[0] == 'ى' ? 'ي' : 'ا');

String _consonants(String phonemes) {
  final sb = StringBuffer();
  for (var i = 0; i < phonemes.length; i++) {
    final c = phonemes[i];
    if (!_marks.contains(c)) sb.write(c);
  }
  return sb.toString();
}

class ParallelPath {
  final int start;
  final int word;
  final String written;
  final String alt;
  final String altWord;

  const ParallelPath({
    required this.start,
    required this.word,
    required this.written,
    required this.alt,
    required this.altWord,
  });
}

final Expando<Map<int, List<ParallelPath>>> _cache =
    Expando<Map<int, List<ParallelPath>>>('parallelPaths');

Map<int, List<ParallelPath>> parallelPaths(ReferenceIndex index) {
  final hit = _cache[index];
  if (hit != null) return hit;
  final text = index.wordText;
  final map = <int, List<ParallelPath>>{};
  if (text == null || text.length != index.words.length) {
    _cache[index] = map;
    return map;
  }

  final skel = [for (final t in text) letterSkeleton(t)];
  final phone = [
    for (final w in index.words) index.phonemes.substring(w.start, w.end)
  ];
  final groups = <String, List<int>>{};

  for (var i = 0; i + _phraseLen <= index.words.length; i++) {
    if (index.words[i].surah != index.words[i + _phraseLen - 1].surah) continue;
    var anyEmpty = false;
    for (var k = i; k < i + _phraseLen; k++) {
      if (phone[k].isEmpty) {
        anyEmpty = true;
        break;
      }
    }
    if (anyEmpty) continue;
    for (var j = 1; j < _phraseLen - 1; j++) {
      final key =
          '$j\x00${skel.sublist(i, i + j).join("\x00")}\x00|\x00${skel.sublist(i + j + 1, i + _phraseLen).join("\x00")}';
      (groups[key] ??= <int>[]).add(i);
    }
  }

  final seen = <String>{};
  for (final entry in groups.entries) {
    final key = entry.key;
    final starts = entry.value;
    final j = int.parse(key.substring(0, key.indexOf('\x00')));
    final by = <String, Set<String>>{};
    for (final s in starts) {
      (by[skel[s + j]] ??= <String>{}).add(phone[s + j]);
    }
    if (by.length < 2) continue;
    for (final s in starts) {
      final mine = _consonants(phone[s + j]);
      final written = phone.sublist(s, s + _phraseLen).join();
      for (final bEntry in by.entries) {
        if (bEntry.key == skel[s + j]) continue;
        for (final altWord in bEntry.value) {
          if (_consonants(altWord) == mine || altWord == phone[s + j]) continue;
          final id = '$s\x00$j\x00$altWord';
          if (!seen.add(id)) continue;
          final alt = phone.sublist(s, s + j).join() +
              altWord +
              phone.sublist(s + j + 1, s + _phraseLen).join();
          final path = ParallelPath(
              start: s,
              word: s + j,
              written: written,
              alt: alt,
              altWord: altWord);
          (map[path.word] ??= <ParallelPath>[]).add(path);
        }
      }
    }
  }

  _cache[index] = map;
  return map;
}
