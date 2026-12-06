// Port of `@tilawa/core` `src/engine/reference.ts` (v2.1.0), supporting both `ref-v2` and `ref-v3`.
import 'dart:convert';
import 'dart:io';

import 'events.dart';

const String wordBoundaryToken = '|';
const int _gramSize = 4;

class AuxStrings {
  final String gem;
  final String madd;
  final String tafkheem;
  final String ghunna;
  final String qalqalah;

  const AuxStrings({
    required this.gem,
    required this.madd,
    required this.tafkheem,
    required this.ghunna,
    required this.qalqalah,
  });
}

class Phrase {
  final String name;
  final String text;
  final String p;
  const Phrase(this.name, this.text, this.p);
}

List<Phrase> parsePhrases(Map<String, dynamic> asset) {
  final list = asset['phrases'] as List? ?? const [];
  return [
    for (final x in list.cast<Map<String, dynamic>>())
      Phrase(x['name'] as String, x['text'] as String, x['p'] as String),
  ];
}

class AyahRef {
  final int surah;
  final int ayah;
  const AyahRef(this.surah, this.ayah);
}

class ReferenceWord extends WordRef {
  final int start;
  final int end;
  const ReferenceWord(
      super.surah, super.ayah, super.word, this.start, this.end);
}

const Map<String, String> _legacyToAtomic = {
  '\u064e': 'a',
  '\u0650': 'i',
  '\u064f': 'u',
  '\u0627': 'A',
  '\u06e6': 'I',
  '\u06e5': 'U',
  '\u0672': '\u0621',
  '\u06fe': '\u0645',
  '\u06ea': 'A',
  '\u0640': 'A',
};

const Map<String, String> _shortForLong = {'A': 'a', 'I': 'i', 'U': 'u'};

/// Converts legacy (`ref-v2`) labels to the `tilawa-atomic-v3` inventory when needed.
String normalizePhonemesForReference(String phonemes, ReferenceIndex index) {
  if (index.inventoryId != 'tilawa-atomic-v3') return phonemes;
  var allKnown = true;
  for (var i = 0; i < phonemes.length; i++) {
    if (!index.tokens.contains(phonemes[i])) {
      allKnown = false;
      break;
    }
  }
  if (allKnown) return phonemes;

  final out = <String>[];
  for (var i = 0; i < phonemes.length; i++) {
    final raw = phonemes[i];
    final p = _legacyToAtomic[raw] ?? raw;
    if (!index.tokens.contains(p) || p == index.boundary) continue;
    final shortV = _shortForLong[p];
    if (shortV != null && out.isNotEmpty && out.last == shortV) {
      out.removeLast();
    }
    if (out.isEmpty || out.last != p) {
      out.add(p);
    }
  }
  return out.isEmpty ? phonemes : out.join();
}

String? _plainOnset(String connected, String? iso) {
  if (connected.isEmpty ||
      iso == null ||
      iso.isEmpty ||
      connected[0] != iso[0]) {
    return null;
  }
  int run(String s) {
    var n = 1;
    while (n < s.length && s[n] == s[0]) {
      n++;
    }
    return n;
  }

  final extra = run(connected) - run(iso);
  return extra > 0 ? connected.substring(extra) : null;
}

class ReferenceIndex {
  final String version;
  final String inventoryId;
  final Set<String> tokens;
  final String phonemes;
  final List<ReferenceWord> words;
  final List<List<String>>? wordForms;
  final List<String>? isolatedWordForms;
  final List<String>? wordText;
  final int gramSize;
  final Map<String, List<int>> grams;
  final String? boundary;
  final List<List<String>>? waqfForms;
  final List<String?>? waslForms;
  final AuxStrings? aux;

  final List<int> _starts;

  ReferenceIndex._({
    required this.version,
    required this.inventoryId,
    required this.tokens,
    required this.phonemes,
    required this.words,
    required this.grams,
    this.wordForms,
    this.isolatedWordForms,
    this.wordText,
    this.boundary,
    this.waqfForms,
    this.waslForms,
    this.aux,
  })  : gramSize = _gramSize,
        _starts = [for (final w in words) w.start];

  /// Index into [words] of the word covering [offset].
  int wordAt(int offset) {
    var lo = 0;
    var hi = _starts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_starts[mid] <= offset) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// Loads a `ref-v2` or `ref-v3` reference asset from gzip-compressed JSON bytes.
  static ReferenceIndex fromGzipBytes(List<int> gzBytes) => loadReferenceIndex(
      jsonDecode(utf8.decode(gzip.decode(gzBytes))) as Map<String, dynamic>);

  /// Loads a `ref-v2` or `ref-v3` reference asset from a JSON string.
  static ReferenceIndex fromJsonString(String jsonStr) =>
      loadReferenceIndex(jsonDecode(jsonStr) as Map<String, dynamic>);
}

ReferenceIndex loadReferenceIndex(Map<String, dynamic> asset) {
  final inv = asset['inventory'] as Map<String, dynamic>;
  if (inv.containsKey('compact_tokens')) {
    return _loadV3(asset);
  }
  return _loadV2(asset);
}

ReferenceIndex _loadV2(Map<String, dynamic> asset) {
  final words = <ReferenceWord>[];
  final wordForms = <List<String>>[];
  final isolatedWordForms = <String>[];
  final wordText = <String>[];
  final sb = StringBuffer();

  for (final ayah in (asset['ayahs'] as List).cast<Map<String, dynamic>>()) {
    final s = (ayah['s'] as num).toInt();
    final a = (ayah['a'] as num).toInt();
    final w = (ayah['w'] as List).cast<String>();
    final p = ayah['p'] as String;
    final o = [for (final x in ayah['o'] as List) (x as num).toInt()];
    final iso = (ayah['iso'] as List?)?.cast<String>() ?? const <String>[];
    final base = sb.length;
    for (var i = 0; i < w.length; i++) {
      final end = i + 1 < o.length ? o[i + 1] : p.length;
      words.add(ReferenceWord(s, a, i + 1, base + o[i], base + end));
      final connected = p.substring(o[i], end);
      final isoI = i < iso.length ? iso[i] : '';
      final forms = <String>{};
      if (connected.isNotEmpty) forms.add(connected);
      if (isoI.isNotEmpty) forms.add(isoI);
      final plain = _plainOnset(connected, isoI);
      if (plain != null && plain.isNotEmpty) forms.add(plain);
      wordForms.add(forms.toList());
      isolatedWordForms.add(isoI);
      wordText.add(w[i]);
    }
    sb.write(p);
  }

  final inv = asset['inventory'] as Map<String, dynamic>;
  return _finish(
    version: asset['version'] as String,
    inventoryId: inv['id'] as String,
    tokensStr: inv['tokens'] as String,
    phonemes: sb.toString(),
    words: words,
    wordForms: wordForms,
    isolatedWordForms: isolatedWordForms,
    wordText: wordText,
  );
}

ReferenceIndex _loadV3(Map<String, dynamic> asset) {
  final words = <ReferenceWord>[];
  final wordForms = <List<String>>[];
  final isolatedWordForms = <String>[];
  final waqfForms = <List<String>>[];
  final waslForms = <String?>[];
  final wordText = <String>[];
  final phBuf = StringBuffer();
  final gemBuf = StringBuffer();
  final maddBuf = StringBuffer();
  final tafBuf = StringBuffer();
  final ghuBuf = StringBuffer();
  final qalBuf = StringBuffer();

  for (final ayah in (asset['ayahs'] as List).cast<Map<String, dynamic>>()) {
    final s = (ayah['s'] as num).toInt();
    final a = (ayah['a'] as num).toInt();
    final w = (ayah['w'] as List).cast<String>();
    final p = ayah['p'] as String;
    final o = [for (final x in ayah['o'] as List) (x as num).toInt()];
    final isoRaw = ayah['iso'] as List? ?? const [];
    final waqfRaw = ayah['waqf'] as List? ?? const [];
    final we = ayah['we'] as String? ?? '';
    final aux = ayah['aux'] as Map<String, dynamic>;
    final auxGem = aux['gem'] as String;
    final auxMadd = aux['madd'] as String;
    final auxTaf = aux['tafkheem'] as String;
    final auxGhu = aux['ghunna'] as String;
    final auxQal = aux['qalqalah'] as String;

    for (var i = 0; i < w.length; i++) {
      // `p` puts `|` between words; the word is everything up to it.
      final end = i + 1 < o.length ? o[i + 1] - 1 : p.length;
      final connected = p.substring(o[i], end);
      final start = phBuf.length;
      phBuf.write(connected);
      gemBuf.write(auxGem.substring(o[i], end));
      maddBuf.write(auxMadd.substring(o[i], end));
      tafBuf.write(auxTaf.substring(o[i], end));
      ghuBuf.write(auxGhu.substring(o[i], end));
      qalBuf.write(auxQal.substring(o[i], end));
      words.add(ReferenceWord(s, a, i + 1, start, phBuf.length));

      final last = i == w.length - 1;
      final wasl = last && we.isNotEmpty && we != connected ? we : null;
      final waqfI = i < waqfRaw.length
          ? (waqfRaw[i] as List).cast<String>()
          : const <String>[];
      final isoI = i < isoRaw.length
          ? (isoRaw[i] as List).cast<String>()
          : const <String>[];

      final forms = <String>{};
      if (connected.isNotEmpty) forms.add(connected);
      for (final x in waqfI) {
        if (x.isNotEmpty) forms.add(x);
      }
      for (final x in isoI) {
        if (x.isNotEmpty) forms.add(x);
      }
      if (wasl != null && wasl.isNotEmpty) forms.add(wasl);

      wordForms.add(forms.toList());
      isolatedWordForms.add(isoI.isNotEmpty ? isoI.first : connected);
      waqfForms.add(List<String>.of(waqfI));
      waslForms.add(wasl);
      wordText.add(w[i]);
    }
  }

  final inv = asset['inventory'] as Map<String, dynamic>;
  return _finish(
    version: asset['version'] as String,
    inventoryId: inv['id'] as String,
    tokensStr: inv['compact_tokens'] as String,
    phonemes: phBuf.toString(),
    words: words,
    wordForms: wordForms,
    isolatedWordForms: isolatedWordForms,
    wordText: wordText,
    boundary: wordBoundaryToken,
    waqfForms: waqfForms,
    waslForms: waslForms,
    aux: AuxStrings(
      gem: gemBuf.toString(),
      madd: maddBuf.toString(),
      tafkheem: tafBuf.toString(),
      ghunna: ghuBuf.toString(),
      qalqalah: qalBuf.toString(),
    ),
  );
}

ReferenceIndex _finish({
  required String version,
  required String inventoryId,
  required String tokensStr,
  required String phonemes,
  required List<ReferenceWord> words,
  List<List<String>>? wordForms,
  List<String>? isolatedWordForms,
  List<String>? wordText,
  String? boundary,
  List<List<String>>? waqfForms,
  List<String?>? waslForms,
  AuxStrings? aux,
}) {
  final grams = <String, List<int>>{};
  for (var i = 0; i + _gramSize <= phonemes.length; i++) {
    final g = phonemes.substring(i, i + _gramSize);
    (grams[g] ??= <int>[]).add(i);
  }
  final tokens = <String>{
    for (var i = 0; i < tokensStr.length; i++) tokensStr[i],
  };
  return ReferenceIndex._(
    version: version,
    inventoryId: inventoryId,
    tokens: tokens,
    phonemes: phonemes,
    words: words,
    grams: grams,
    wordForms: wordForms,
    isolatedWordForms: isolatedWordForms,
    wordText: wordText,
    boundary: boundary,
    waqfForms: waqfForms,
    waslForms: waslForms,
    aux: aux,
  );
}
