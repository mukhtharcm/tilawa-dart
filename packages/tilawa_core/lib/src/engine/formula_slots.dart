// Port of `@tilawa/core` `src/engine/formula-slots.ts` (v2.1.0).
import 'parallel_phrases.dart';
import 'reference.dart';

final Expando<Map<int, List<String>>> _cache =
    Expando<Map<int, List<String>>>('formulaSlots');

Map<int, List<String>> formulaSlots(ReferenceIndex index) {
  final hit = _cache[index];
  if (hit != null) return hit;
  final slots = <int, List<String>>{};
  final text = index.wordText;
  if (text == null || text.length != index.words.length) {
    _cache[index] = slots;
    return slots;
  }
  final skel = [for (final t in text) letterSkeleton(t)];
  final groups = <String, List<int>>{};
  for (var i = 2; i < index.words.length; i++) {
    final word = index.words[i];
    final next = i + 1 < index.words.length ? index.words[i + 1] : null;
    final lead = index.words[i - 2];
    if (next != null && next.surah == word.surah && next.ayah == word.ayah) {
      continue;
    }
    if (lead.surah != word.surah || lead.ayah != word.ayah) continue;
    if (index.words[i - 2].start == index.words[i - 2].end ||
        index.words[i - 1].start == index.words[i - 1].end ||
        word.start == word.end) {
      continue;
    }
    final key = '${skel[i - 2]}\x00${skel[i - 1]}';
    (groups[key] ??= <int>[]).add(i);
  }
  for (final group in groups.values) {
    for (final i in group) {
      final forms = <String>{};
      for (final j in group) {
        if (skel[i] == skel[j]) continue;
        final w = index.words[j];
        forms.add(index.phonemes.substring(w.start, w.end));
      }
      if (forms.isNotEmpty) slots[i] = forms.toList();
    }
  }
  _cache[index] = slots;
  return slots;
}
