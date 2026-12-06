// Port of `@tilawa/core` `src/engine/evidence.ts` (v2.1.0).
import 'events.dart';

class SeamInsertionEvidence {
  final WordRef word;
  final String observed;
  final int fromFrame;
  final int toFrame;
  final double marginal;

  const SeamInsertionEvidence({
    required this.word,
    required this.observed,
    required this.fromFrame,
    required this.toFrame,
    required this.marginal,
  });

  Map<String, dynamic> toJson() => {
        'word': word.toJson(),
        'observed': observed,
        'fromFrame': fromFrame,
        'toFrame': toFrame,
        'marginal': marginal,
      };

  factory SeamInsertionEvidence.fromJson(Map<String, dynamic> j) =>
      SeamInsertionEvidence(
        word: WordRef.fromJson(j['word'] as Map<String, dynamic>),
        observed: j['observed'] as String,
        fromFrame: (j['fromFrame'] as num).toInt(),
        toFrame: (j['toFrame'] as num).toInt(),
        marginal: (j['marginal'] as num).toDouble(),
      );
}

class DecodedPhoneme {
  final String p;
  final int start;
  final int end;
  final double conf;
  final List<SeamInsertionEvidence>? seamInsertions;

  const DecodedPhoneme(this.p, this.start, this.end, this.conf,
      {this.seamInsertions});

  Map<String, dynamic> toJson() => {
        'p': p,
        'start': start,
        'end': end,
        'conf': conf,
        if (seamInsertions != null)
          'seamInsertions': [for (final s in seamInsertions!) s.toJson()],
      };

  factory DecodedPhoneme.fromJson(Map<String, dynamic> j) => DecodedPhoneme(
        j['p'] as String,
        (j['start'] as num).toInt(),
        (j['end'] as num).toInt(),
        (j['conf'] as num).toDouble(),
        seamInsertions: (j['seamInsertions'] as List?)
            ?.map((e) =>
                SeamInsertionEvidence.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class TopKPosteriors {
  final int k;
  final int startFrame;
  final int nFrames;
  final List<int> ids;
  final List<double> probs;

  const TopKPosteriors({
    required this.k,
    required this.startFrame,
    required this.nFrames,
    required this.ids,
    required this.probs,
  });

  Map<String, dynamic> toJson() => {
        'k': k,
        'startFrame': startFrame,
        'nFrames': nFrames,
        'ids': ids,
        'probs': probs,
      };

  factory TopKPosteriors.fromJson(Map<String, dynamic> j) => TopKPosteriors(
        k: (j['k'] as num).toInt(),
        startFrame: (j['startFrame'] as num).toInt(),
        nFrames: (j['nFrames'] as num).toInt(),
        ids: [for (final v in j['ids'] as List) (v as num).toInt()],
        probs: [for (final v in j['probs'] as List) (v as num).toDouble()],
      );
}

/// 20 ms auxiliary head rows attached to [MultiHeadPosteriors].
class AuxHeadPosteriors {
  final int startFrame;
  final int nFrames;
  final List<double>? timing;
  final List<double>? gem;
  final List<double>? boundary;
  final List<double>? conf;

  /// Optional articulatory / tajweed heads (future Tilawa v3+, 3 class probs per 20 ms frame).
  final List<double>? tafkheem;
  final List<double>? ghunna;
  final List<double>? qalqalah;

  const AuxHeadPosteriors({
    required this.startFrame,
    required this.nFrames,
    this.timing,
    this.gem,
    this.boundary,
    this.conf,
    this.tafkheem,
    this.ghunna,
    this.qalqalah,
  });

  bool get hasAny =>
      timing != null ||
      gem != null ||
      boundary != null ||
      conf != null ||
      tafkheem != null ||
      ghunna != null ||
      qalqalah != null;

  Map<String, dynamic> toJson() => {
        'startFrame': startFrame,
        'nFrames': nFrames,
        if (timing != null) 'timing': timing,
        if (gem != null) 'gem': gem,
        if (boundary != null) 'boundary': boundary,
        if (conf != null) 'conf': conf,
        if (tafkheem != null) 'tafkheem': tafkheem,
        if (ghunna != null) 'ghunna': ghunna,
        if (qalqalah != null) 'qalqalah': qalqalah,
      };

  static List<double>? _dlist(Object? v) =>
      v == null ? null : [for (final x in v as List) (x as num).toDouble()];

  factory AuxHeadPosteriors.fromJson(Map<String, dynamic> j) =>
      AuxHeadPosteriors(
        startFrame: (j['startFrame'] as num).toInt(),
        nFrames: (j['nFrames'] as num).toInt(),
        timing: _dlist(j['timing']),
        gem: _dlist(j['gem']),
        boundary: _dlist(j['boundary']),
        conf: _dlist(j['conf']),
        tafkheem: _dlist(j['tafkheem']),
        ghunna: _dlist(j['ghunna']),
        qalqalah: _dlist(j['qalqalah']),
      );
}

/// Tilawa-v2/v3 multi-head outputs aligned with 40 ms frames.
class MultiHeadPosteriors {
  final int startFrame;
  final int nFrames;
  final int vocab;
  final List<double>? inter1;
  final List<double>? snr;
  final AuxHeadPosteriors? aux;

  const MultiHeadPosteriors({
    required this.startFrame,
    required this.nFrames,
    required this.vocab,
    this.inter1,
    this.snr,
    this.aux,
  });

  Map<String, dynamic> toJson() => {
        'startFrame': startFrame,
        'nFrames': nFrames,
        'vocab': vocab,
        if (inter1 != null) 'inter1': inter1,
        if (snr != null) 'snr': snr,
        if (aux != null) 'aux': aux!.toJson(),
      };

  factory MultiHeadPosteriors.fromJson(Map<String, dynamic> j) =>
      MultiHeadPosteriors(
        startFrame: (j['startFrame'] as num).toInt(),
        nFrames: (j['nFrames'] as num).toInt(),
        vocab: (j['vocab'] as num).toInt(),
        inter1: AuxHeadPosteriors._dlist(j['inter1']),
        snr: AuxHeadPosteriors._dlist(j['snr']),
        aux: j['aux'] == null
            ? null
            : AuxHeadPosteriors.fromJson(j['aux'] as Map<String, dynamic>),
      );
}

class PhonemeEvidence {
  final String inventory;
  final int frameMs;
  final List<DecodedPhoneme> phonemes;
  final TopKPosteriors? posteriors;
  final MultiHeadPosteriors? heads;
  final int? decodedTo;

  const PhonemeEvidence(
    this.inventory,
    this.frameMs,
    this.phonemes, {
    this.posteriors,
    this.heads,
    this.decodedTo,
  });

  PhonemeEvidence copyWith({
    List<DecodedPhoneme>? phonemes,
    TopKPosteriors? posteriors,
    bool clearPosteriors = false,
    MultiHeadPosteriors? heads,
    bool clearHeads = false,
    int? decodedTo,
  }) =>
      PhonemeEvidence(
        inventory,
        frameMs,
        phonemes ?? this.phonemes,
        posteriors: clearPosteriors ? null : (posteriors ?? this.posteriors),
        heads: clearHeads ? null : (heads ?? this.heads),
        decodedTo: decodedTo ?? this.decodedTo,
      );

  Map<String, dynamic> toJson() => {
        'inventory': inventory,
        'frameMs': frameMs,
        'phonemes': [for (final p in phonemes) p.toJson()],
        if (posteriors != null) 'posteriors': posteriors!.toJson(),
        if (heads != null) 'heads': heads!.toJson(),
        if (decodedTo != null) 'decodedTo': decodedTo,
      };

  factory PhonemeEvidence.fromJson(Map<String, dynamic> j) => PhonemeEvidence(
        j['inventory'] as String,
        (j['frameMs'] as num).toInt(),
        [
          for (final p in j['phonemes'] as List)
            DecodedPhoneme.fromJson(p as Map<String, dynamic>)
        ],
        posteriors: j['posteriors'] == null
            ? null
            : TopKPosteriors.fromJson(j['posteriors'] as Map<String, dynamic>),
        heads: j['heads'] == null
            ? null
            : MultiHeadPosteriors.fromJson(j['heads'] as Map<String, dynamic>),
        decodedTo: (j['decodedTo'] as num?)?.toInt(),
      );
}

class EvidenceError implements Exception {
  final String message;
  const EvidenceError(this.message);
  @override
  String toString() => 'EvidenceError: $message';
}
