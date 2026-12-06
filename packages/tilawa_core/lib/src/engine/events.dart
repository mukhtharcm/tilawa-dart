// Port of `@tilawa/core` `src/engine/events.ts` (v2.1.0).

const int eventSchemaVersion = 1;

class WordRef {
  final int surah;
  final int ayah;
  final int word;

  const WordRef(this.surah, this.ayah, this.word);

  WordRef plain() => WordRef(surah, ayah, word);

  @override
  bool operator ==(Object other) =>
      other is WordRef &&
      other.surah == surah &&
      other.ayah == ayah &&
      other.word == word;

  @override
  int get hashCode => Object.hash(surah, ayah, word);

  Map<String, dynamic> toJson() => {'surah': surah, 'ayah': ayah, 'word': word};

  factory WordRef.fromJson(Map<String, dynamic> j) => WordRef(
        (j['surah'] as num).toInt(),
        (j['ayah'] as num).toInt(),
        (j['word'] as num).toInt(),
      );

  @override
  String toString() => '$surah:$ayah:$word';
}

class WordSpan {
  final WordRef start;
  final WordRef end;

  const WordSpan(this.start, this.end);

  @override
  bool operator ==(Object other) =>
      other is WordSpan && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  Map<String, dynamic> toJson() =>
      {'start': start.toJson(), 'end': end.toJson()};

  factory WordSpan.fromJson(Map<String, dynamic> j) => WordSpan(
        WordRef.fromJson(j['start'] as Map<String, dynamic>),
        WordRef.fromJson(j['end'] as Map<String, dynamic>),
      );
}

class PositionCandidate {
  final WordRef word;
  final WordRef spanStart;
  final WordRef spanEnd;
  final double confidence;
  final double cost;
  final double per;
  final bool basmalaPrefix;

  const PositionCandidate(
    this.word,
    this.spanStart,
    this.spanEnd,
    this.confidence,
    this.cost,
    this.per, {
    this.basmalaPrefix = false,
  });

  WordSpan get span => WordSpan(spanStart, spanEnd);

  Map<String, dynamic> toJson() => {
        'word': word.toJson(),
        'span': {'start': spanStart.toJson(), 'end': spanEnd.toJson()},
        'confidence': confidence,
        'cost': cost,
        'per': per,
        if (basmalaPrefix) 'prefix': 'basmala',
      };
}

/// `'acquiring' | 'locked' | 'ambiguous' | 'lost'`
typedef TrackerState = String;

/// `'suspected' | 'confirmed' | 'resolved' | 'uncertain'`
typedef CheckerState = String;

/// Memorization + pronunciation error class names matching `@tilawa/core`.
typedef ErrorClass = String;

const List<ErrorClass> memorizationErrorClasses = [
  'wrong_word',
  'omitted_word',
  'added_word',
  'skipped_passage',
];

const List<ErrorClass> allErrorClasses = [
  ...memorizationErrorClasses,
  'short_vowel',
  'consonant_h_ha',
  'consonant_ain_hamza',
  'consonant_sad_sin',
  'consonant_dad_dal',
  'consonant_ta_ta',
  'consonant_qaf_kaf',
  'consonant_dhal_zay',
  'consonant_tha_sin',
  'missing_shadda',
  'madd_natural',
];

class Relocation {
  final WordRef from;
  final WordRef to;
  const Relocation(this.from, this.to);

  Map<String, dynamic> toJson() => {'from': from.toJson(), 'to': to.toJson()};
}

sealed class EngineEvent {
  final int v;
  const EngineEvent({this.v = eventSchemaVersion});
  String get type;
  Map<String, dynamic> toJson();
}

class PositionEvent extends EngineEvent {
  @override
  String get type => 'position';

  final int timeMs;
  final String referenceVersion;
  final WordRef? expected;
  final List<PositionCandidate> observed;
  final TrackerState state;
  final bool holdStart;
  final Relocation? relocated;
  final bool spanHold;
  final List<WordRef>? withdrawn;
  final List<PositionCandidate>? hypotheses;

  const PositionEvent({
    required this.timeMs,
    required this.referenceVersion,
    required this.expected,
    required this.observed,
    required this.state,
    this.holdStart = false,
    this.relocated,
    this.spanHold = false,
    this.withdrawn,
    this.hypotheses,
    super.v,
  });

  static const _keep = Object();

  PositionEvent copyWith({
    int? timeMs,
    Object? expected = _keep,
    List<PositionCandidate>? observed,
    TrackerState? state,
    bool? holdStart,
    Object? relocated = _keep,
    bool? spanHold,
    Object? withdrawn = _keep,
    Object? hypotheses = _keep,
  }) =>
      PositionEvent(
        timeMs: timeMs ?? this.timeMs,
        referenceVersion: referenceVersion,
        expected:
            identical(expected, _keep) ? this.expected : expected as WordRef?,
        observed: observed ?? this.observed,
        state: state ?? this.state,
        holdStart: holdStart ?? this.holdStart,
        relocated: identical(relocated, _keep)
            ? this.relocated
            : relocated as Relocation?,
        spanHold: spanHold ?? this.spanHold,
        withdrawn: identical(withdrawn, _keep)
            ? this.withdrawn
            : withdrawn as List<WordRef>?,
        hypotheses: identical(hypotheses, _keep)
            ? this.hypotheses
            : hypotheses as List<PositionCandidate>?,
      );

  @override
  Map<String, dynamic> toJson() => {
        'type': 'position',
        'v': v,
        'timeMs': timeMs,
        'referenceVersion': referenceVersion,
        'expected': expected?.toJson(),
        'observed': [for (final c in observed) c.toJson()],
        'state': state,
        if (holdStart) 'hold': 'start',
        if (relocated != null) 'relocated': relocated!.toJson(),
        if (spanHold) 'spanHold': true,
        if (withdrawn != null)
          'withdrawn': [for (final w in withdrawn!) w.toJson()],
        if (hypotheses != null)
          'hypotheses': [for (final h in hypotheses!) h.toJson()],
      };

  /// Canonical JSON without `spanHold` / `timeMs` / `trace`, matching upstream tracker's `unchanged` check.
  String bare() {
    final m = toJson()
      ..remove('spanHold')
      ..remove('timeMs');
    return canonicalJson(m);
  }
}

class CheckerEvent extends EngineEvent {
  @override
  String get type => 'checker';

  final String id;
  final int timeMs;
  final CheckerState state;
  final ErrorClass errorClass;
  final WordRef location;

  /// Raw Tilawa phoneme sequence expected at [location] (matching `@tilawa/core`).
  ///
  /// For human-readable Arabic display in UI, use [expectedWord] instead.
  final String? expected;

  /// Human-readable Uthmani Arabic word(s) at [location], when available from `ref-v3.json`.
  final String? expectedWord;

  /// Raw Tilawa phoneme sequence observed from the reciter, if available.
  String? observed;
  final double confidence;
  final int? occurrence;
  final bool due;

  CheckerEvent({
    required this.id,
    required this.timeMs,
    required this.state,
    required this.errorClass,
    required this.location,
    this.expected,
    this.expectedWord,
    this.observed,
    required this.confidence,
    this.occurrence,
    this.due = false,
    super.v,
  });

  @override
  Map<String, dynamic> toJson() => {
        'type': 'checker',
        'v': v,
        'id': id,
        'timeMs': timeMs,
        'state': state,
        'errorClass': errorClass,
        'location': location.toJson(),
        if (expected != null) 'expected': expected,
        if (observed != null) 'observed': observed,
        'confidence': confidence,
        if (occurrence != null) 'occurrence': occurrence,
        if (due) 'due': true,
      };
}

class CapabilityEvent extends EngineEvent {
  @override
  String get type => 'capabilities';

  final String modelVersion;
  final String referenceVersion;
  final List<ErrorClass> supported;
  final List<ErrorClass> unsupported;
  final String? sdkVersion;
  final String? modelRelease;
  final String? modelSha256;
  final String? tier;
  final String? backend;

  const CapabilityEvent({
    required this.modelVersion,
    required this.referenceVersion,
    required this.supported,
    required this.unsupported,
    this.sdkVersion,
    this.modelRelease,
    this.modelSha256,
    this.tier,
    this.backend,
    super.v,
  });

  factory CapabilityEvent.forSupported({
    required String modelVersion,
    required String referenceVersion,
    required Iterable<ErrorClass> supportedClasses,
    String? sdkVersion,
    String? modelRelease,
    String? modelSha256,
    String? tier,
    String? backend,
  }) {
    final s = supportedClasses.toSet();
    return CapabilityEvent(
      modelVersion: modelVersion,
      referenceVersion: referenceVersion,
      supported: [
        for (final c in allErrorClasses)
          if (s.contains(c)) c
      ],
      unsupported: [
        for (final c in allErrorClasses)
          if (!s.contains(c)) c
      ],
      sdkVersion: sdkVersion,
      modelRelease: modelRelease,
      modelSha256: modelSha256,
      tier: tier,
      backend: backend,
    );
  }

  @override
  Map<String, dynamic> toJson() => {
        'type': 'capabilities',
        'v': v,
        'modelVersion': modelVersion,
        'referenceVersion': referenceVersion,
        'supported': supported,
        'unsupported': unsupported,
        if (sdkVersion != null) 'sdkVersion': sdkVersion,
        if (modelRelease != null) 'modelRelease': modelRelease,
        if (modelSha256 != null) 'modelSha256': modelSha256,
        if (tier != null) 'tier': tier,
        if (backend != null) 'backend': backend,
      };
}

/// JSON serializer with JS-compatible number formatting (integral doubles without `.0`,
/// non-finite as `null`, `-0.0` as `0`) for exact tracker deduplication parity.
String canonicalJson(Object? v) {
  final sb = StringBuffer();
  void w(Object? x) {
    if (x == null) {
      sb.write('null');
    } else if (x is bool) {
      sb.write(x);
    } else if (x is num) {
      sb.write(jsNumber(x));
    } else if (x is String) {
      sb.write('"');
      sb.write(x.replaceAll('\\', '\\\\').replaceAll('"', '\\"'));
      sb.write('"');
    } else if (x is List) {
      sb.write('[');
      for (var i = 0; i < x.length; i++) {
        if (i > 0) sb.write(',');
        w(x[i]);
      }
      sb.write(']');
    } else if (x is Map) {
      sb.write('{');
      var first = true;
      x.forEach((k, val) {
        if (!first) sb.write(',');
        first = false;
        sb.write('"$k":');
        w(val);
      });
      sb.write('}');
    }
  }

  w(v);
  return sb.toString();
}

String jsNumber(num x) {
  if (x is int) return '$x';
  final d = x as double;
  if (!d.isFinite) return 'null';
  if (d == 0) return '0';
  if (d == d.truncateToDouble() && d.abs() < 1e21) return d.toInt().toString();
  return d.toString();
}
