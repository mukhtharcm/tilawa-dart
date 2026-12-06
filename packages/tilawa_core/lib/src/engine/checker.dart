// Port of `@tilawa/core` `src/engine/checker.ts` (v2.1.0).
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:collection/collection.dart' show mergeSort;

import 'align.dart' as edit_align;
import 'ayah_ledger.dart';
import 'boundary_windows.dart';
import 'checker_lexical.dart';
import 'checker_swap_tail.dart';
import 'ctc.dart';
import 'duration.dart';
import 'events.dart';
import 'evidence.dart';
import 'formula_slots.dart';
import 'fuzzy.dart';
import 'gap_decode.dart';
import 'gating.dart';
import 'listener_channel.dart';
import 'madd_drops.dart';
import 'multihead.dart';
import 'mushaf_marks.dart';
import 'noisy_channel.dart';
import 'parallel_phrases.dart';
import 'reference.dart';
import 'seam_excision.dart';
import 'slot_spans.dart';
import 'tracker.dart';

/// Confirmation rule for suspected wrong or added words.
sealed class CheckerConfirm {
  const CheckerConfirm();
}

class CheckerConfirmDelay extends CheckerConfirm {
  final int ms;
  const CheckerConfirmDelay([this.ms = 2500]);
}

class CheckerConfirmNextWord extends CheckerConfirm {
  const CheckerConfirmNextWord();
}

class CheckerRefinements {
  final bool omissionDue;
  const CheckerRefinements({this.omissionDue = true});
}

class CheckerPolicy {
  final CheckerConfirm confirm;
  final bool countResolved;
  final double minConfidence;
  final bool localWindow;
  final double? localWindowNats;
  final bool finaliseFree;
  final CheckerRefinements refinements;

  const CheckerPolicy({
    this.confirm = const CheckerConfirmDelay(2500),
    this.countResolved = false,
    this.minConfidence = 0.6,
    this.localWindow = true,
    this.localWindowNats,
    this.finaliseFree = true,
    this.refinements = const CheckerRefinements(),
  });
}

class SeamInsertionCandidate {
  final int word;
  final String said;
  final int fromFrame;
  final int toFrame;
  final int seamFromFrame;
  final int seamToFrame;
  final int? prefixFrame;

  const SeamInsertionCandidate({
    required this.word,
    required this.said,
    required this.fromFrame,
    required this.toFrame,
    required this.seamFromFrame,
    required this.seamToFrame,
    this.prefixFrame,
  });
}

class BoundaryWindowsConfig {
  final bool enabled;
  final int snapFrames;
  final int maxWindows;

  const BoundaryWindowsConfig({
    this.enabled = true,
    this.snapFrames = 3,
    this.maxWindows = 3,
  });
}

class CheckerV2Options {
  final GatingConfig? gating;
  final BoundaryWindowsConfig? boundaryWindows;
  final bool? verifySkips;
  final bool? declaredFlankAnchor;
  final bool? occurrences;
  final bool? durations;
  final DurationConfig? durationConfig;

  const CheckerV2Options({
    this.gating,
    this.boundaryWindows,
    this.verifySkips,
    this.declaredFlankAnchor,
    this.occurrences,
    this.durations,
    this.durationConfig,
  });
}

class CheckerOptions {
  final CheckerV2Options v2;
  final bool Function(SeamInsertionCandidate candidate)? seamInsertion;
  final CheckerPolicy policy;
  final List<Phrase> phrases;
  final ({WordRef from, WordRef to})? passage;
  final ChannelCounts? channel;

  const CheckerOptions({
    this.v2 = const CheckerV2Options(),
    this.seamInsertion,
    this.policy = const CheckerPolicy(),
    this.phrases = const [],
    this.passage,
    this.channel,
  });
}

const double _jump = 2.0 * unitCost;
const double _leadCost = 1.0;
const double _phrase = 1.0 / 64.0;
const double _wrongThreshold = 0.3;
const int _soft = 3;
const int _held = 2;
const int _minHard = 2;
const int _minAdded = 3;
const double _minCoverage = 0.5;
const int _onsetCount = 3;
const int _history = 160;
const int _afterDrop = 24;
const int _maxWindow = 240;
const int _keep = 120;
const int _aheadAyahs = 2;
const double _phraseMaxCost = 0.3;
const int _jumpWords = 4;
const double _fitsPassageThreshold = 0.35;
const double _support = 10.0;
const double _unsure = 0.8;

const Map<String, String> _manner = {
  'ن': 'nasal',
  'م': 'nasal',
  'ں': 'nasal',
  '۾': 'nasal',
  'ر': 'liquid',
  'ل': 'liquid',
  'و': 'glide',
  'ي': 'glide',
  'ء': 'obstruent',
  'ب': 'obstruent',
  'ت': 'obstruent',
  'ث': 'obstruent',
  'ج': 'obstruent',
  'ح': 'obstruent',
  'خ': 'obstruent',
  'د': 'obstruent',
  'ذ': 'obstruent',
  'ز': 'obstruent',
  'س': 'obstruent',
  'ش': 'obstruent',
  'ص': 'obstruent',
  'ض': 'obstruent',
  'ط': 'obstruent',
  'ظ': 'obstruent',
  'ع': 'obstruent',
  'غ': 'obstruent',
  'ف': 'obstruent',
  'ق': 'obstruent',
  'ك': 'obstruent',
  'ه': 'obstruent',
};

const Set<String> _pauseToken = {'\u06dc', '\u0619'};
const int _suffixHoldMs = (1 + 2) * 2 * 40;
const Set<String> _waqfEdge = {
  '\u06e6',
  '\u06e5',
  '\u06ba',
  '\u06fe',
  '\u0687',
  '\u06dc',
  '\u0619'
};
const Set<String> _vowelSet = {
  '\u064e',
  '\u064f',
  '\u0650',
  '\u0627',
  '\u06e6',
  '\u06e5',
  '\u06ea'
};

const double _inf = double.infinity;
const int _opStart = 0;
const int _opIns = 1;
const int _opDiag = 2;
const int _opDel = 3;
const int _opJump = 4;
const int _opLead = 5;

enum _StepKind { diag, del, ins, lead, jump }

class _Step {
  final _StepKind op;
  final int ref;
  final int obs;
  final int at;

  const _Step.diag(this.ref, this.obs)
      : op = _StepKind.diag,
        at = -1;
  const _Step.del(this.ref)
      : op = _StepKind.del,
        obs = -1,
        at = -1;
  const _Step.ins(this.at, this.obs)
      : op = _StepKind.ins,
        ref = -1;
  const _Step.lead(this.obs)
      : op = _StepKind.lead,
        ref = -1,
        at = -1;
  const _Step.jump()
      : op = _StepKind.jump,
        ref = -1,
        obs = -1,
        at = -1;

  bool get hasObs =>
      op == _StepKind.diag || op == _StepKind.ins || op == _StepKind.lead;
  bool get hasRef => op == _StepKind.diag || op == _StepKind.del;
}

class _Heard {
  final String p;
  final int start;
  final int end;
  final double conf;
  bool junk = false;

  _Heard(this.p, this.start, this.end, this.conf);
}

class _Visit {
  final int word;
  int covered;
  int consumed;
  double cost;
  double hard;
  int kept;
  int obsFrom;
  int obsTo;
  int? stepFrom;
  int? stepTo;

  _Visit({
    required this.word,
    this.covered = 0,
    this.consumed = 0,
    this.obsFrom = -1,
    this.obsTo = -1,
    this.stepFrom,
  })  : cost = 0.0,
        hard = 0.0,
        kept = 0,
        stepTo = null;
}

class _PhraseSpec {
  final String written;
  final String alt;
  final double need;
  const _PhraseSpec(
      {required this.written, required this.alt, required this.need});
}

class _Issue {
  final ErrorClass cls;
  final int word;
  int last;
  int obsFrom;
  int obsTo;
  String? observed;
  ({int obsFrom, int obsTo, String observed})? heardUnion;
  (int, int)? supportRange;
  bool wordLocal;
  String? pair;
  bool pairOnset;
  _PhraseSpec? phrase;
  bool lexicon;
  bool madd;
  bool stringPath;
  bool manner;

  _Issue({
    required this.cls,
    required this.word,
    required this.last,
    required this.obsFrom,
    required this.obsTo,
    this.observed,
    this.heardUnion,
    this.supportRange,
    this.wordLocal = false,
    this.pair,
    this.pairOnset = false,
    this.phrase,
    this.lexicon = false,
    this.madd = false,
    this.stringPath = false,
    this.manner = false,
  });

  _Issue copyWith({
    ErrorClass? cls,
    int? word,
    int? last,
    int? obsFrom,
    int? obsTo,
    String? observed,
    ({int obsFrom, int obsTo, String observed})? heardUnion,
    (int, int)? supportRange,
    bool? wordLocal,
    String? pair,
    bool? pairOnset,
    _PhraseSpec? phrase,
    bool? lexicon,
    bool? madd,
    bool? stringPath,
    bool? manner,
  }) =>
      _Issue(
        cls: cls ?? this.cls,
        word: word ?? this.word,
        last: last ?? this.last,
        obsFrom: obsFrom ?? this.obsFrom,
        obsTo: obsTo ?? this.obsTo,
        observed: observed ?? this.observed,
        heardUnion: heardUnion ?? this.heardUnion,
        supportRange: supportRange ?? this.supportRange,
        wordLocal: wordLocal ?? this.wordLocal,
        pair: pair ?? this.pair,
        pairOnset: pairOnset ?? this.pairOnset,
        phrase: phrase ?? this.phrase,
        lexicon: lexicon ?? this.lexicon,
        madd: madd ?? this.madd,
        stringPath: stringPath ?? this.stringPath,
        manner: manner ?? this.manner,
      );
}

class _Open {
  final String id;
  _Issue issue;
  final int sinceMs;
  final int? occurrence;
  bool due;

  _Open({
    required this.id,
    required this.issue,
    required this.sinceMs,
    this.occurrence,
    this.due = false,
  });
}

class _AyahSpan {
  int wordFrom;
  int wordTo;
  int frameFrom;
  int frameTo;
  _AyahSpan(this.wordFrom, this.wordTo, this.frameFrom, this.frameTo);
}

class _MaddHit {
  final int word;
  final int frame;
  final int span;
  final int consObs;
  final int hamzaObs;
  final bool pause;
  final bool matched;

  const _MaddHit({
    required this.word,
    required this.frame,
    required this.span,
    required this.consObs,
    required this.hamzaObs,
    required this.pause,
    required this.matched,
  });
}

class _PassageRange {
  int from;
  int to;
  _PassageRange(this.from, this.to);
}

class _JudgeResult {
  final Map<int, _Issue> issues;
  final List<_Issue> lexical;
  final int head;
  final int furthest;
  final List<_Step> steps;
  final Set<int> right;
  final Set<int> bound;
  final List<_Visit> visits;

  const _JudgeResult({
    required this.issues,
    required this.lexical,
    required this.head,
    required this.furthest,
    required this.steps,
    required this.right,
    required this.bound,
    required this.visits,
  });
}

class _DpCache {
  int lo = -1;
  int hi = -1;
  int a0 = -1;
  int lead = -1;
  int rows = 0;
  Float64List d = Float64List(0);
  Uint8List op = Uint8List(0);
  Int32List jumpFrom = Int32List(0);
  final List<_Heard> heard = [];
  final List<bool> junk = [];
}

String _at(String s, int i) => i >= 0 && i < s.length ? s[i] : '';

/// Full Tilawa v2 mistake checker (1:1 port of `@tilawa/core` `src/engine/checker.ts`).
class Checker {
  final ReferenceIndex _index;
  final CheckerOptions _options;
  final CheckerPolicy _policy;
  final CheckerConfirm _confirm;
  final bool _omissionDue;
  final double _minConfidence;
  late final Map<String, int> _tokenId;
  late final String? _boundaryToken;
  late final int? _boundaryId;
  late final PosteriorFrames? _frames;
  late final double _supportMargin;
  late final bool _v3;
  late final HeadFrames _heads;
  late final GatingConfig _gating;
  late final bool _windowsEnabled;
  late final int _snapFrames;
  late final int _maxWindows;
  late final bool? _verifySkipsOpt;
  late final bool _flankAnchor;
  late final bool _occurrencesOn;
  late final DelayedDurations? _durations;

  List<int> _boundaryFrames = [];
  int _occurrence = 1;
  late final Channel _omissionChannel;
  late final bool _rankOmission;
  late final String _ref;
  late final List<ReferenceWord> _words;
  late final LexicalWords _lexical;
  final Map<String, double> _insertionEvidence = {};
  final Map<String, ({int until, ({int from, int to, String said})? span})>
      _seamExcisionCache = {};
  late final Map<int, List<ParallelPath>> _parallels;
  late final MaddSites _madd;
  late final Map<int, List<String>> _formulas;
  late final List<SlotSpan> _allSpans;
  late final Map<String, SlotSpan> _spanById;
  final Set<String> _resolvedSpans = {};
  final Set<String> _watching = {};
  int _cursor = -1;

  final Map<int, _AyahSpan> _readAyah = {};
  final Map<int, _AyahSpan> _lockedAyah = {};
  int _settled = -1;
  int _lockSurah = -1;
  ({int left, int right})? _pendingGap;
  final Set<int> _ledgerDone = {};
  final Map<int, _Issue> _ledgerIssues = {};
  final Map<int, int> _ledgerSpans = {};
  int _chunkFrom = 0;
  final Map<int, ({_Open o, bool sure})> _frozen = {};

  late final Set<int> _wordStarts;
  final List<int> _ayahOf = [];
  final List<int> _ayahFirst = [];
  final List<int> _ayahLast = [];
  late final List<String> _phrases;
  late final bool _latched;
  _PassageRange? _passage;
  late final Set<int> _copyText;
  late final Set<String> _residueConsonant;
  late final List<String> _inventory;

  int _frameMs = 0;
  int _nowMs = 0;
  bool _trackerLocked = false;
  late bool _declared;
  List<_Heard> _obs = [];
  final List<({int frame, int span})> _pastMadd = [];
  int? _anchor;
  int _lead = 0;
  bool _fromLock = false;
  int _lo = 0;
  int _hi = 0;
  int _furthest = -1;
  final Map<int, _Open> _open = {};
  final Set<int> _decided = {};
  final List<({int word, int last})> _confirmedSkips = [];
  final List<CheckerEvent> _emitted = [];
  int _seq = 0;
  List<_Step> _steps = [];

  int _costLo = -1;
  int _costHi = -1;
  Float64List _delCost = Float64List(0);
  final Map<String, ({Float64List sub, Float64List ins})> _rowCosts = {};
  final _DpCache _dp = _DpCache();

  Checker(this._index, [this._options = const CheckerOptions()])
      : _policy = _options.policy,
        _confirm = _options.policy.confirm,
        _omissionDue = _options.policy.refinements.omissionDue,
        _minConfidence = _options.policy.minConfidence {
    _tokenId = {};
    var idx = 0;
    for (final t in _index.tokens) {
      _tokenId[t] = ++idx;
    }
    _inventory = _index.tokens.toList();
    _boundaryToken = _index.boundary;
    _boundaryId = _boundaryToken == null ? null : _tokenId[_boundaryToken];
    _frames = _policy.localWindow
        ? PosteriorFrames(_index.tokens.length, boundaryId: _boundaryId)
        : null;
    _supportMargin = _policy.localWindowNats ?? _support;

    final v2 = _options.v2;
    _v3 = _boundaryToken != null;
    _heads = HeadFrames(boundaryId: _boundaryId);
    _gating = v2.gating ?? GatingConfig(absenceSpanQuality: _v3);
    final bw = v2.boundaryWindows;
    _windowsEnabled = bw?.enabled ?? _v3;
    _snapFrames = bw?.snapFrames ?? 3;
    _maxWindows = bw?.maxWindows ?? 3;
    _verifySkipsOpt = v2.verifySkips;
    _flankAnchor = v2.declaredFlankAnchor ?? _v3;
    _occurrencesOn = v2.occurrences ?? _v3;
    final durEnabled = v2.durations ?? _v3;
    _durations = durEnabled && _index.aux != null
        ? DelayedDurations(_heads, v2.durationConfig ?? const DurationConfig())
        : null;

    _omissionChannel = channelFromCounts(_options.channel ?? listenerChannel);
    _rankOmission = _omissionChannel.phones.isNotEmpty;
    _ref = _index.phonemes;
    _words = _index.words;
    _lexical = lexicalWords(_index);
    _parallels = parallelPaths(_index);
    _madd = maddSites(_index);
    _formulas = formulaSlots(_index);
    _allSpans = slotSpans(_index);
    _spanById = {for (final s in _allSpans) spanId(s): s};
    _wordStarts = {for (final w in _words) w.start};
    _residueConsonant = {...consonants, '\u0687', '\u06ba', '\u06fe'};

    for (var i = 0; i < _words.length; i++) {
      final w = _words[i];
      final prev = i > 0 ? _words[i - 1] : null;
      if (prev == null || prev.surah != w.surah || prev.ayah != w.ayah) {
        _ayahFirst.add(i);
        _ayahLast.add(i);
      } else {
        _ayahLast[_ayahFirst.length - 1] = i;
      }
      _ayahOf.add(_ayahFirst.length - 1);
    }

    final fatiha = _words.where((w) => w.surah == 1 && w.ayah == 1).toList();
    _phrases = [
      for (final ph in _options.phrases)
        normalizePhonemesForReference(ph.p, _index),
      if (fatiha.isNotEmpty)
        _ref.substring(fatiha.first.start, fatiha.last.end),
    ];

    _latched = _options.passage == null;
    if (_options.passage != null) {
      _passage = _PassageRange(
          _wordIndex(_options.passage!.from), _wordIndex(_options.passage!.to));
    }
    _declared = _passage != null;

    _copyText = {};
    final skel = <String>[];
    final copies = <String, int>{};
    for (var a = 0; a < _ayahFirst.length; a++) {
      final t = _ayahText(a);
      skel.add(t);
      copies[t] = (copies[t] ?? 0) + 1;
    }
    for (var a = 0; a < skel.length; a++) {
      if ((copies[skel[a]] ?? 0) > 1) {
        for (var w = _ayahFirst[a]; w <= _ayahLast[a]; w++) {
          _copyText.add(w);
        }
      }
    }
    for (final s in _allSpans) {
      final slot = s.slots.toSet();
      for (final st in s.starts) {
        for (var off = 0; off < s.length; off++) {
          if (!slot.contains(off)) _copyText.add(st + off);
        }
      }
    }
  }

  bool get _gatingOn =>
      _gating.enabled == true || (_gating.enabled == null && _heads.hasAny);
  bool get _verifySkips => _verifySkipsOpt ?? (_v3 || _heads.hasAny);

  String _insertionKey(WordRef word, String observed, int from, int to) =>
      jsonEncode([word.surah, word.ayah, word.word, observed, from, to]);

  int _nextWord(int wi) {
    var k = wi + 1;
    while (k < _words.length && _words[k].end == _words[k].start) {
      k++;
    }
    return k;
  }

  int _prevWord(int wi) {
    var k = wi - 1;
    while (k > 0 && _words[k].end == _words[k].start) {
      k--;
    }
    return k;
  }

  int _wordIndex(WordRef r) => _words.indexWhere(
      (w) => w.surah == r.surah && w.ayah == r.ayah && w.word == r.word);

  WordRef _toRef(int i) =>
      WordRef(_words[i].surah, _words[i].ayah, _words[i].word);

  bool _offPassage(int wi) =>
      _passage != null &&
      (_ayahOf[wi] < _ayahOf[_passage!.from] - 1 ||
          _ayahOf[wi] > _ayahOf[_passage!.to] + 1);

  bool _fitsPassage(int from, int to) {
    final text = _ref.substring(_words[from].start, _words[to].end);
    final a = alignSubstring(
      _ref,
      _words[_passage!.from].start,
      _words[_passage!.to].end,
      text,
      _wordStarts.contains,
    );
    return a != null && a.cost / unitCost / text.length < _fitsPassageThreshold;
  }

  bool _labelledPause(int prev) {
    if (_frameMs <= 0 || prev < 0 || prev + 1 >= _obs.length) return false;
    var a = _obs[prev].end + 1;
    final b = _obs[prev + 1].start;
    final fr = _frames;
    if (fr != null &&
        fr.startFrame >= 0 &&
        a >= fr.startFrame &&
        b <= fr.endFrame) {
      final id = _tokenId[_obs[prev].p];
      if (id != null && id != 0) {
        while (a < b) {
          final row = fr.row(a);
          var best = 0;
          for (var i = 1; i < row.length; i++) {
            if (row[i] > row[best]) best = i;
          }
          if (best != id) break;
          a++;
        }
      }
    }
    if (b - a < minGapFrames(_frameMs)) return false;
    if (fr == null ||
        fr.startFrame < 0 ||
        a < fr.startFrame ||
        b > fr.endFrame) {
      return true;
    }
    final owns = math.log(0.5);
    for (var f = a; f < b; f++) {
      if (fr.row(f)[0] < owns) return false;
    }
    return true;
  }

  List<_MaddHit> _measureMadd(List<_Step> aligned) {
    final exact = <int, int>{};
    final seen = <int>{};
    for (final s in aligned) {
      if (s.op == _StepKind.diag && _ref[s.ref] == _obs[s.obs].p) {
        exact[s.ref] = s.obs;
        seen.add(_index.wordAt(s.ref));
      }
    }
    final out = <_MaddHit>[];
    for (final wi in seen) {
      final next = _madd.munfasil[wi];
      if (next == null) continue;
      final cons = stemConsonant(_ref, _words[wi].start, _words[wi].end);
      final hamza = _words[next].start;
      final consObs = exact[cons];
      final hamzaObs = exact[hamza];
      if (cons < _words[wi].start ||
          consObs == null ||
          hamzaObs == null ||
          hamzaObs <= consObs) {
        continue;
      }
      final span = _obs[hamzaObs].start - _obs[consObs].start;
      if (span <= 0) continue;
      var pause = false;
      for (var k = consObs; k < hamzaObs && !pause; k++) {
        pause = _labelledPause(k);
      }
      var matched = false;
      if (!pause) {
        for (final s in aligned) {
          if (s.op != _StepKind.diag || s.obs <= consObs || s.obs >= hamzaObs) {
            continue;
          }
          if (s.ref < _words[wi].start || s.ref >= _words[wi].end) continue;
          if (_ref[s.ref] == _obs[s.obs].p && isMaddLetter(_ref[s.ref])) {
            matched = true;
          }
        }
      }
      out.add(_MaddHit(
        word: wi,
        frame: _obs[consObs].start,
        span: span,
        consObs: consObs,
        hamzaObs: hamzaObs,
        pause: pause,
        matched: matched,
      ));
    }
    return out;
  }

  ({List<_MaddHit> flags, List<({int frame, int span})> baseline}) _maddNow(
      List<_Step> aligned) {
    final hits = _measureMadd(aligned);
    mergeSort(hits, compare: (a, b) => a.frame - b.frame);
    final baseline = [
      for (final p in _pastMadd) (frame: p.frame, span: p.span)
    ];
    final flags = <_MaddHit>[];
    for (final m in hits) {
      final earlier = [
        for (final b in baseline)
          if (b.frame < m.frame) b
      ];
      var minSpan = 1 << 30;
      for (final b in earlier) {
        if (b.span < minSpan) minSpan = b.span;
      }
      if (_madd.drops.containsKey(m.word) &&
          !m.pause &&
          earlier.isNotEmpty &&
          m.span < minSpan) {
        flags.add(m);
      } else if (m.matched &&
          !m.pause &&
          !baseline.any((b) => b.frame == m.frame)) {
        baseline.add((frame: m.frame, span: m.span));
      }
    }
    return (flags: flags, baseline: baseline);
  }

  bool _overlapsConfirmedSkip(int word, int last) =>
      _confirmedSkips.any((s) => word <= s.last && s.word <= last);

  CheckerEvent _event(_Open o, CheckerState state, [double? confidence]) {
    final issue = o.issue;
    final conf = confidence ?? _clarity(issue);
    final wt = _index.wordText;
    String? expectedWord;
    if (wt != null &&
        issue.word >= 0 &&
        issue.last >= issue.word &&
        issue.last < wt.length) {
      final joined = wt.sublist(issue.word, issue.last + 1).join(' ').trim();
      if (joined.isNotEmpty) {
        expectedWord = joined;
      }
    }
    final e = CheckerEvent(
      id: o.id,
      timeMs: _nowMs,
      state: state,
      errorClass: issue.cls,
      location: _toRef(issue.word),
      expected:
          _ref.substring(_words[issue.word].start, _words[issue.last].end),
      expectedWord: expectedWord,
      observed: issue.heardUnion != null
          ? issue.heardUnion!.observed
          : issue.observed,
      confidence: conf,
      occurrence: _occurrencesOn ? (o.occurrence ?? _occurrence) : null,
      due: o.due && state == 'suspected',
    );
    _emitted.add(e);
    return e;
  }

  double _clarity(_Issue issue) {
    final from = math.max(0, math.min(issue.obsFrom, _obs.length - 1));
    final to = math.min(_obs.length, math.max(issue.obsTo, from + 1));
    final loIdx =
        (issue.cls == 'omitted_word' || issue.cls == 'skipped_passage')
            ? math.max(0, from - 3)
            : from;
    final hiIdx =
        (issue.cls == 'omitted_word' || issue.cls == 'skipped_passage')
            ? math.min(_obs.length, to + 3)
            : to;
    if (loIdx >= hiIdx || _obs.isEmpty) return 0.0;
    var sum = 0.0;
    for (var i = loIdx; i < hiIdx; i++) {
      sum += _obs[i].conf;
    }
    return sum / (hiIdx - loIdx);
  }

  void _decide(_Open o, List<CheckerEvent> out, [CheckerState? state]) {
    _open.remove(o.issue.word);
    _decided.add(o.issue.word);
    final finalState = state ?? (_sureOf(o) ? 'confirmed' : 'uncertain');
    if (o.issue.cls == 'skipped_passage' && finalState == 'confirmed') {
      _confirmedSkips.add((word: o.issue.word, last: o.issue.last));
    }
    out.add(_event(o, finalState));
  }

  List<int> _wordRange(int a, int b) => [for (var i = a; i < b; i++) i];

  double? _meanEntropy(int f0, int f1) {
    final fr = _frames;
    if (fr == null || f1 <= f0) return null;
    var h = 0.0;
    for (var f = f0; f < f1; f++) {
      h += rowEntropy(fr.row(f));
    }
    return h / (f1 - f0);
  }

  bool _clears(
    _Issue issue,
    List<List<int>> written,
    List<List<int>> decoded,
    int f0,
    int f1,
    double llr,
    double need,
  ) {
    if (!_gatingOn) return llr >= need;
    double? best(List<List<int>> xs) {
      double? m;
      for (final x in xs) {
        final v = _heads.inter1Nll(x, f0, f1);
        if (v == null) return null;
        m = m == null ? v : math.min(m, v);
      }
      return m;
    }

    final w = best(written);
    final d = best(decoded);
    final llrInter1 = w != null && d != null ? w - d : null;
    final base = _heads.stats(f0, f1);
    final stats = FrameStats(
      entropy: _meanEntropy(f0, f1),
      confMean: base.confMean,
      confMin: base.confMin,
      snr: base.snr,
    );
    return gate(
      GateInput(
          cls: issue.cls,
          llrFinal: llr,
          llrInter1: llrInter1,
          need: need,
          stats: stats),
      _gating,
    ).pass;
  }

  bool? _supported(_Issue issue, [bool requireFinite = false, double? margin]) {
    if (issue.lexicon) return null;
    if (issue.madd) return null;
    final fr = _frames;
    if (fr == null ||
        fr.startFrame < 0 ||
        (issue.cls == 'skipped_passage' && !_verifySkips)) {
      return null;
    }

    List<int> heardAt(int wi) => [
          for (final s in _steps)
            if (s.op == _StepKind.diag && _index.wordAt(s.ref) == wi) s.obs,
        ];

    final before = _prevWord(issue.word);
    final after =
        issue.cls == 'added_word' ? issue.word : _nextWord(issue.last);
    final left = before < issue.word ? heardAt(before) : const <int>[];
    final right = after < _words.length ? heardAt(after) : const <int>[];
    final from = left.isNotEmpty ? before : issue.word;
    final to = right.isNotEmpty
        ? after
        : (issue.cls == 'added_word' ? issue.word : issue.last);
    final rawAt = issue.supportRange != null
        ? [issue.supportRange!.$1, issue.supportRange!.$2 - 1]
        : [
            ...left,
            ...right,
            if (issue.obsTo > issue.obsFrom) ...[
              issue.obsFrom,
              issue.obsTo - 1
            ],
          ];
    final at = [
      for (final k in rawAt)
        if (k >= 0 && k < _obs.length) k
    ];
    if (at.isEmpty && !issue.wordLocal) return null;
    List<int> ids(String s) =>
        [for (var i = 0; i < s.length; i++) _tokenId[s[i]] ?? 0];

    if (issue.wordLocal && issue.obsTo > issue.obsFrom) {
      final a0 = _obs[issue.obsFrom].start;
      final b0 = _obs[issue.obsTo - 1].end + 1;
      if (a0 < fr.startFrame || b0 > fr.endFrame) return null;
      final word =
          _ref.substring(_words[issue.word].start, _words[issue.last].end);
      final need = margin ?? _supportNeed(issue);
      final expectedNll = fr.nll(ids(word), a0, b0);
      final observedNll = fr.nll(ids(issue.observed ?? ''), a0, b0);
      if (requireFinite && (!expectedNll.isFinite || !observedNll.isFinite)) {
        return null;
      }
      return _clears(issue, [ids(word)], [ids(issue.observed ?? '')], a0, b0,
          expectedNll - observedNll, need);
    }

    if (issue.pair != null &&
        issue.supportRange != null &&
        issue.supportRange!.$2 > issue.supportRange!.$1) {
      final a0 = _obs[issue.supportRange!.$1].start;
      final b0 = _obs[issue.supportRange!.$2 - 1].end + 1;
      if (a0 < fr.startFrame || b0 > fr.endFrame) return null;
      final through = _nextWord(issue.last);
      final writtenPair =
          _ref.substring(_words[issue.word].start, _words[through].end);
      final need = margin ?? _supportNeed(issue);
      final expectedNll = fr.nll(ids(writtenPair), a0, b0);
      final observedNll = fr.nll(ids(issue.pair!), a0, b0);
      if (requireFinite && (!expectedNll.isFinite || !observedNll.isFinite)) {
        return null;
      }
      return _clears(issue, [ids(writtenPair)], [ids(issue.pair!)], a0, b0,
          expectedNll - observedNll, need);
    }

    if (at.isEmpty) return null;
    var minAt = at.first;
    var maxAt = at.first;
    for (final k in at) {
      if (k < minAt) minAt = k;
      if (k > maxAt) maxAt = k;
    }
    final f0 = _obs[minAt].start;
    final f1 = _obs[maxAt].end + 1;
    if (f0 < fr.startFrame || f1 > fr.endFrame) return null;

    if (issue.phrase != null && issue.supportRange != null) {
      String collapse(String t) =>
          collapseHeld([for (var i = 0; i < t.length; i++) t[i]]).join();
      final altNll = fr.nll(ids(collapse(issue.phrase!.alt)), f0, f1);
      if (!altNll.isFinite) return requireFinite ? null : false;
      final writtenIds = ids(collapse(issue.phrase!.written));
      return _clears(
        issue,
        [writtenIds],
        [ids(collapse(issue.phrase!.alt))],
        f0,
        f1,
        fr.nll(writtenIds, f0, f1) - altNll,
        issue.phrase!.need,
      );
    }

    String span(int a, int b) =>
        a < b ? _ref.substring(_words[a].start, _words[b - 1].end) : '';
    final written = _ref.substring(_words[from].start, _words[to].end);
    final observed = issue.observed ?? '';
    final decoded = issue.cls == 'added_word'
        ? span(from, issue.word) + observed + span(issue.word, to + 1)
        : span(from, issue.word) +
            (issue.cls == 'wrong_word' ? observed : '') +
            span(issue.last + 1, to + 1);
    final need = margin ?? _supportNeed(issue);
    double nll(List<int> labels, int a, int b) =>
        issue.cls == 'skipped_passage' && labels.length > b - a
            ? _inf
            : fr.nll(labels, a, b);
    final expectedNll = nll(ids(written), f0, f1);
    final observedNll = nll(ids(decoded), f0, f1);
    if (requireFinite && (!expectedNll.isFinite || !observedNll.isFinite)) {
      return null;
    }
    if (!_windowsEnabled) {
      return _clears(issue, [ids(written)], [ids(decoded)], f0, f1,
          expectedNll - observedNll, need);
    }
    final leftWords = _wordRange(from, issue.word);
    final rightWords = issue.cls == 'added_word'
        ? _wordRange(issue.word, to + 1)
        : _wordRange(issue.last + 1, to + 1);
    final middle = issue.cls == 'added_word'
        ? const <int>[]
        : _wordRange(issue.word, issue.last + 1);
    final writtenForms = [
      for (final s in legalReadings(
        _index,
        [...leftWords, ...middle, ...rightWords],
        {...leftWords, ...rightWords, if (middle.length == 1) ...middle},
        cap: 8,
      ))
        ids(s),
    ];
    final leftForms =
        legalReadings(_index, leftWords, leftWords.toSet(), cap: 3);
    final rightForms =
        legalReadings(_index, rightWords, rightWords.toSet(), cap: 3);
    final middleSaid =
        (issue.cls == 'omitted_word' || issue.cls == 'skipped_passage')
            ? ''
            : observed;
    final decodedSet = <String>{
      for (final l in leftForms)
        for (final r in rightForms) l + middleSaid + r,
    };
    final decodedForms = [for (final s in decodedSet) ids(s)];
    for (final (a, b) in boundaryWindows(f0, f1, _boundaryFrames, _snapFrames,
        _maxWindows, fr.startFrame, fr.endFrame)) {
      var e = _inf;
      for (final w in writtenForms) {
        final v = nll(w, a, b);
        if (v < e) e = v;
      }
      var o = _inf;
      for (final d in decodedForms) {
        final v = nll(d, a, b);
        if (v < o) o = v;
      }
      if (!_clears(issue, writtenForms, decodedForms, a, b, e - o, need)) {
        return false;
      }
    }
    return true;
  }

  bool _flankHeld(_Issue issue) {
    if (!_flankAnchor || _trackerLocked || !_declared || _passage == null) {
      return true;
    }
    bool anchored(int wi) {
      final need = math.min(_onsetCount, _words[wi].end - _words[wi].start);
      var n = 0;
      for (final s in _steps) {
        if (s.op == _StepKind.diag &&
            _index.wordAt(s.ref) == wi &&
            s.obs >= 0 &&
            s.obs < _obs.length &&
            _ref[s.ref] == _obs[s.obs].p) {
          n++;
        }
      }
      return n >= need;
    }

    final before = _prevWord(issue.word);
    final after =
        issue.cls == 'added_word' ? issue.word : _nextWord(issue.last);
    bool inside(int wi) => wi >= _passage!.from && wi <= _passage!.to;
    final flanks = <int>[
      if (before < issue.word && before >= 0 && inside(before)) before,
      if (after < _words.length && after >= 0 && inside(after)) after,
    ];
    return flanks.isNotEmpty && flanks.every(anchored);
  }

  String _stripEdge(String s) {
    var a = 0;
    var b = s.length;
    while (a < b && _waqfEdge.contains(s[a])) {
      a++;
    }
    while (b > a && _waqfEdge.contains(s[b - 1])) {
      b--;
    }
    return s.substring(a, b);
  }

  String _heardSpan(_Issue issue) {
    final from = math.max(0, issue.obsFrom);
    final to = math.min(_obs.length, issue.obsTo);
    final sb = StringBuffer();
    if (from < to) {
      for (var i = from; i < to; i++) {
        if (!_obs[i].junk) sb.write(_obs[i].p);
      }
    }
    final live = sb.toString();
    return _stripEdge(live.isNotEmpty ? live : (issue.observed ?? ''));
  }

  int _consonantCount(String s) =>
      collapseHeld([for (var i = 0; i < s.length; i++) s[i]])
          .where(consonants.contains)
          .length;

  String? _lastManner(String phones) {
    final bare = _stripEdge(phones);
    for (var i = bare.length - 1; i >= 0; i--) {
      final m = _manner[bare[i]];
      if (m != null) return m;
    }
    return null;
  }

  String? _pausalManner(int wi) {
    final iso = _index.isolatedWordForms != null &&
            wi < _index.isolatedWordForms!.length
        ? _index.isolatedWordForms![wi]
        : '';
    return _lastManner(iso.isNotEmpty
        ? iso
        : _ref.substring(_words[wi].start, _words[wi].end));
  }

  bool _heardSure(_Issue issue) =>
      issue.manner || _clarity(issue) >= _minConfidence;

  double _supportNeed(_Issue issue) {
    final weak = issue.cls == 'wrong_word' && _changedClarity(issue) < _unsure;
    if (issue.manner) return weak ? 2.0 * _supportMargin : _supportMargin;
    if (issue.stringPath) {
      final heard = _heardSpan(issue);
      final written =
          _ref.substring(_words[issue.word].start, _words[issue.last].end);
      if (_consonantCount(heard) <= _consonantCount(written) &&
          _lexical.surplusWord(issue.word, heard) == null) {
        return 2.0 * _supportMargin;
      }
    }
    return weak ? 2.0 * _supportMargin : _supportMargin;
  }

  double _changedClarity(_Issue issue) {
    final loIdx = math.max(0, issue.obsFrom);
    final hiIdx = math.min(_obs.length, issue.obsTo);
    final heard = loIdx < hiIdx ? _obs.sublist(loIdx, hiIdx) : const <_Heard>[];
    final heardStr = [for (final p in heard) p.p].join();
    final ops = edit_align.align(
        _ref.substring(_words[issue.word].start, _words[issue.last].end),
        heardStr);
    final changed = <double>[
      for (final o in ops)
        if (o.op == edit_align.AlignOpKind.sub ||
            o.op == edit_align.AlignOpKind.ins)
          heard[o.obsAt].conf,
    ];
    if (changed.isEmpty) return 1.0;
    var sum = 0.0;
    for (final c in changed) {
      sum += c;
    }
    return sum / changed.length;
  }

  IssueDropFit? _continuationFit(_Issue issue, int cutAt, int to) {
    if (issue.word < 0 || issue.word >= _words.length) return null;
    final from = _words[issue.word].start;
    if (cutAt <= from || from >= _hi || cutAt > _hi) return null;
    final loIdx = math.max(0, math.min(issue.obsTo, _obs.length));
    final hiIdx = math.max(loIdx, math.min(to, _obs.length));
    final heard = [for (var i = loIdx; i < hiIdx; i++) _obs[i].p].join();
    return issueDropFit(
        _ref.substring(from, _hi), _ref.substring(cutAt, _hi), heard);
  }

  IssueDropFit? _insertionFit(_Issue issue, int to) {
    if (issue.word < 0 || issue.word >= _words.length) return null;
    final from = _words[issue.word].start;
    if (issue.obsTo <= issue.obsFrom || to <= issue.obsTo || from >= _hi) {
      return null;
    }
    final fIdx = math.max(0, math.min(issue.obsFrom, _obs.length));
    final mIdx = math.max(fIdx, math.min(issue.obsTo, _obs.length));
    final tIdx = math.max(mIdx, math.min(to, _obs.length));
    final heard = [for (var i = fIdx; i < tIdx; i++) _obs[i].p].join();
    final kept = [for (var i = mIdx; i < tIdx; i++) _obs[i].p].join();
    return insertionDropFit(_ref.substring(from, _hi), heard, kept);
  }

  void _sealAll(List<CheckerEvent> out) {
    for (final o in _open.values.toList()) {
      _open.remove(o.issue.word);
      _decided.add(o.issue.word);
      out.add(_event(o, 'uncertain'));
    }
  }

  void _sealOpen(List<CheckerEvent> out, [Set<int>? skip]) {
    final ordered = _open.values.toList();
    mergeSort(ordered, compare: (a, b) => a.issue.obsFrom - b.issue.obsFrom);
    final keep = <int>{};
    for (final o in ordered) {
      _Open? next;
      for (final x in ordered) {
        if (x.issue.obsFrom > o.issue.obsTo) {
          next = x;
          break;
        }
      }
      final to = next != null ? next.issue.obsFrom : _obs.length;
      final fit = _continuationFit(o.issue, _words[o.issue.word].end, to);
      final inserted =
          o.issue.cls == 'added_word' ? _insertionFit(o.issue, to) : null;
      if ((fit?.explains ?? false) || (inserted?.explains ?? false)) {
        keep.add(o.issue.word);
      }
    }
    for (final o in _open.values.toList()) {
      if (keep.contains(o.issue.word) ||
          (skip?.contains(o.issue.word) ?? false)) {
        continue;
      }
      _open.remove(o.issue.word);
      _decided.add(o.issue.word);
      out.add(_event(o, 'uncertain'));
    }
  }

  void _noteSpan(int wi) {
    if (wi < 0) return;
    for (final s in _allSpans) {
      final id = spanId(s);
      if (_resolvedSpans.contains(id) || _watching.contains(id)) continue;
      if (s.starts.any((st) => wi >= st && wi < st + s.length)) {
        _watching.add(id);
      }
    }
  }

  bool _heldSlot(int wi) {
    for (final id in _watching) {
      if (_resolvedSpans.contains(id)) continue;
      final s = _spanById[id];
      if (s == null) continue;
      for (final st in s.starts) {
        for (final off in s.slots) {
          if (st + off == wi) return true;
        }
      }
    }
    return false;
  }

  Set<int> _slotWords() {
    final out = <int>{};
    for (final id in _watching) {
      if (_resolvedSpans.contains(id)) continue;
      final s = _spanById[id];
      if (s == null) continue;
      for (final st in s.starts) {
        for (final off in s.slots) {
          out.add(st + off);
        }
      }
    }
    return out;
  }

  void _resolveWatching() {
    _resolvedSpans.addAll(_watching);
    _watching.clear();
  }

  bool _sureOf(_Open o) =>
      ((_declared && !_latched) || _trackerLocked) &&
      _heardSure(o.issue) &&
      _supported(o.issue) != false &&
      _flankHeld(o.issue);

  void _releaseFrozen(List<CheckerEvent> out, bool drop,
      [int from = -1, int end = 1 << 30]) {
    for (final entry in _frozen.entries.toList()) {
      final wi = entry.key;
      final f = entry.value;
      if (wi < from || wi >= end) continue;
      _frozen.remove(wi);
      _decided.add(f.o.issue.word);
      out.add(_event(
          f.o, drop ? 'resolved' : (f.sure ? 'confirmed' : 'uncertain')));
    }
  }

  void _freezeSlot(int wi, _Open o) {
    if (_frozen.containsKey(wi)) return;
    _frozen[wi] = (o: o, sure: _sureOf(o));
    _open.remove(wi);
  }

  bool _spanStillOpen(int wi) {
    for (final id in _watching) {
      if (_resolvedSpans.contains(id)) continue;
      final s = _spanById[id];
      if (s == null) continue;
      if (s.starts.any((st) => wi >= st && wi < st + s.length + 4)) return true;
    }
    return false;
  }

  void _rebase(int from, int to, List<CheckerEvent> out) {
    SlotSpan? span;
    for (final s in _allSpans) {
      if (s.starts.contains(from) && s.starts.contains(to)) {
        span = s;
        break;
      }
    }
    if (span == null || _anchor == null) return;
    final delta = to - from;
    final end = from + span.length;
    final slotAt = {for (final off in span.slots) from + off};
    for (final wi in _open.keys.toList()) {
      if (wi < from || wi >= end) continue;
      final o = _open.remove(wi)!;
      if (slotAt.contains(wi)) {
        out.add(_event(o, 'resolved'));
      } else {
        final moved = o.issue.word + delta;
        if (_decided.contains(moved)) {
          _decided.add(o.issue.word);
          out.add(_event(o, 'resolved'));
        } else {
          final issue =
              o.issue.copyWith(word: moved, last: o.issue.last + delta);
          _open[issue.word] = _Open(
            id: o.id,
            issue: issue,
            sinceMs: o.sinceMs,
            occurrence: o.occurrence,
            due: o.due,
          );
        }
      }
    }
    _releaseFrozen(out, true, from, end);
    for (final w in _decided.toList()) {
      if (w >= from && w < end && !slotAt.contains(w)) _decided.add(w + delta);
    }
    for (final entry in _ledgerSpans.entries.toList()) {
      final w = entry.key;
      final last = entry.value;
      if (w < from || w >= end) continue;
      _ledgerSpans.remove(w);
      if (!slotAt.contains(w)) _ledgerSpans[w + delta] = last + delta;
    }
    for (final sk in _confirmedSkips.toList()) {
      if (sk.word >= from && sk.word < end && !slotAt.contains(sk.word)) {
        _confirmedSkips.add((word: sk.word + delta, last: sk.last + delta));
      }
    }
    if (_anchor! >= from && _anchor! <= end) {
      _anchor = _anchor! + delta;
    } else if (_anchor! < from) {
      _anchor = to;
    }
    if (_furthest >= from && _furthest < end) _furthest += delta;
    if (_furthest < _anchor!) _furthest = _anchor!;
    if (_passage != null) {
      _passage!.from += delta;
      _passage!.to = math.max(_passage!.from, _passage!.to + delta);
    }
    _clearLedger();
    final ayah = _ayahOf[_anchor!];
    _lo = _words[_ayahFirst[math.max(0, ayah - 1)]].start;
    final far = _ayahOf[math.max(_anchor!, _furthest)];
    _hi = _words[_ayahLast[math.min(_ayahLast.length - 1, far + _aheadAyahs)]]
        .end;
  }

  void _dropAnchor(List<CheckerEvent> out) {
    for (final wi in _ledgerIssues.keys.toList()) {
      final o = _open[wi];
      _ledgerIssues.remove(wi);
      if (o == null) continue;
      _open.remove(wi);
      _decided.add(wi);
      final finalState = _sureOf(o) ? 'confirmed' : 'uncertain';
      if (o.issue.cls == 'skipped_passage' && finalState == 'confirmed') {
        _confirmedSkips.add((word: o.issue.word, last: o.issue.last));
      }
      out.add(_event(o, finalState));
    }
    _sealAll(out);
    _anchor = null;
    _furthest = -1;
    if (_obs.length > _afterDrop) {
      _obs = _obs.sublist(_obs.length - _afterDrop);
    }
  }

  void _clearLedger() {
    _readAyah.clear();
    _lockedAyah.clear();
    _settled = -1;
    _lockSurah = -1;
    _pendingGap = null;
    _ledgerIssues.clear();
  }

  void _growSpan(
      Map<int, _AyahSpan> map, int ayah, int word, int frameFrom, int frameTo) {
    final h = map[ayah];
    if (h == null) {
      map[ayah] = _AyahSpan(word, word, frameFrom, frameTo);
    } else {
      h.wordFrom = math.min(h.wordFrom, word);
      h.wordTo = math.max(h.wordTo, word);
      h.frameFrom = math.min(h.frameFrom, frameFrom);
      h.frameTo = math.max(h.frameTo, frameTo);
    }
  }

  String _ayahText(int ayah) {
    final sb = StringBuffer();
    for (var i = _ayahFirst[ayah]; i <= _ayahLast[ayah]; i++) {
      final wt = _index.wordText != null && i < _index.wordText!.length
          ? _index.wordText![i]
          : '';
      sb.write(letterSkeleton(wt));
      sb.write('\x00');
    }
    final s = sb.toString();
    return s.isNotEmpty
        ? s
        : _ref.substring(
            _words[_ayahFirst[ayah]].start, _words[_ayahLast[ayah]].end);
  }

  List<String> _wordPhones(int from, int to) => [
        for (var i = from; i <= to; i++)
          _ref.substring(_words[i].start, _words[i].end)
      ];

  _AyahSpan? _spanFrames(int ayah) => _readAyah[ayah] ?? _lockedAyah[ayah];

  int? _ledgerFloor() {
    if (_pendingGap == null || _frames == null) return null;
    final span = _spanFrames(_pendingGap!.left);
    return span?.frameFrom;
  }

  bool _ayahFinished(int ayah) =>
      (_lockedAyah[ayah]?.wordTo ?? -1) >= _ayahLast[ayah] ||
      (_readAyah[ayah]?.wordTo ?? -1) >= _ayahLast[ayah];

  void _closeGap(List<CheckerEvent> out, Map<int, _Issue> issues, int left,
      int right, bool force) {
    final fr = _frames;
    if (fr == null ||
        fr.startFrame < 0 ||
        _words[_ayahFirst[left]].surah != _words[_ayahFirst[right]].surah) {
      return;
    }
    final rightLock = _lockedAyah[right];
    final rightRead = _readAyah[right];
    final wordTo = math.max(rightLock?.wordTo ?? -1, rightRead?.wordTo ?? -1);
    if (!force && wordTo < _ayahLast[right] && _settled <= right) return;
    if (_pendingGap != null &&
        _pendingGap!.left == left &&
        _pendingGap!.right == right) {
      _pendingGap = null;
    }
    final leftSpan = _spanFrames(left);
    final rightTo = math.max(rightLock?.frameTo ?? 0, rightRead?.frameTo ?? 0);
    if (leftSpan == null ||
        wordTo < _ayahFirst[right] ||
        rightTo <= leftSpan.frameFrom) {
      return;
    }
    if (leftSpan.frameFrom < fr.startFrame || rightTo > fr.endFrame) return;
    final leftTo = math.max(leftSpan.wordTo, _lockedAyah[left]?.wordTo ?? -1);
    final leftWords = _wordPhones(math.max(_ayahFirst[left], leftSpan.wordFrom),
        math.min(_ayahLast[left], leftTo));
    final rightWords =
        _wordPhones(_ayahFirst[right], math.min(_ayahLast[right], wordTo));
    int idOf(String p) => _tokenId[p] ?? 0;
    var at = 0;
    final boundary = rightLock?.frameFrom ?? rightRead?.frameFrom ?? rightTo;
    for (var i = 0; i < _obs.length; i++) {
      if (_obs[i].start < boundary) at = i;
    }
    for (var a = left + 1; a < right; a++) {
      if (_ayahFinished(a) || _ledgerDone.contains(a)) continue;
      if (_ayahText(a) == _ayahText(left) || _ayahText(a) == _ayahText(right)) {
        continue;
      }
      var n = 0;
      for (var i = _ayahFirst[a]; i <= _ayahLast[a]; i++) {
        if (_words[i].end > _words[i].start) n++;
      }
      if (n < 3) continue;
      final margin = absenceMargin(
        fr,
        idOf,
        [leftWords, _wordPhones(_ayahFirst[a], _ayahLast[a]), rightWords],
        1,
        leftSpan.frameFrom,
        rightTo,
      );
      _ledgerDone.add(a);
      if (margin == null || margin < phraseSwitch) continue;
      final wi = _ayahFirst[a];
      if (_decided.contains(wi) ||
          _heldSlot(wi) ||
          _overlapsConfirmedSkip(wi, _ayahLast[a])) {
        continue;
      }
      final openIssue = _open[wi];
      if (openIssue != null &&
          openIssue.issue.cls != 'wrong_word' &&
          openIssue.issue.cls != 'omitted_word') {
        if (openIssue.issue.cls == 'skipped_passage') {
          _ledgerSpans[wi] = _ayahLast[a];
        }
        continue;
      }
      final existing = issues[wi];
      if (existing != null &&
          existing.cls != 'wrong_word' &&
          existing.cls != 'omitted_word') {
        if (existing.cls == 'skipped_passage') _ledgerSpans[wi] = _ayahLast[a];
        continue;
      }
      if (openIssue != null) {
        _open.remove(wi);
        out.add(_event(openIssue, 'resolved'));
      }
      final issue = _Issue(
          cls: 'skipped_passage',
          word: wi,
          last: _ayahLast[a],
          obsFrom: at,
          obsTo: at);
      _ledgerIssues[wi] = issue;
      _ledgerSpans[wi] = issue.last;
      issues[wi] = issue;
    }
  }

  void _keepLedger(Map<int, _Issue> issues) {
    for (final entry in _ledgerIssues.entries.toList()) {
      final wi = entry.key;
      final issue = entry.value;
      if (_decided.contains(wi) || _ayahFinished(_ayahOf[wi])) {
        _ledgerIssues.remove(wi);
        if (!_decided.contains(wi)) _ledgerSpans.remove(wi);
        continue;
      }
      final now = issues[wi];
      if (now == null || now.cls == 'wrong_word' || now.cls == 'omitted_word') {
        issues[wi] = issue;
      }
    }
  }

  void _noteLock() {
    if (_cursor < 0 || _obs.isEmpty) return;
    final ayah = _ayahOf[_cursor];
    final surah = _words[_ayahFirst[ayah]].surah;
    final from = _obs[math.min(_chunkFrom, _obs.length - 1)];
    final to = _obs.last;
    _growSpan(_lockedAyah, ayah, _cursor, from.start, to.end + 1);
    if (surah != _lockSurah) {
      _settled = -1;
      _lockSurah = surah;
      _pendingGap = null;
    }
    if (_settled < 0) {
      if (_ayahFinished(ayah)) _settled = ayah;
      return;
    }
    if (ayah > _settled + 1 &&
        _pendingGap?.right != ayah &&
        _words[_ayahFirst[_settled]].surah == surah &&
        ayah - _settled <= _aheadAyahs + 1) {
      _pendingGap = (left: _settled, right: ayah);
    }
    if (_ayahFinished(ayah) && ayah > _settled) _settled = ayah;
  }

  void _setWindow() {
    final a = _ayahOf[_anchor!];
    _lo = _words[_ayahFirst[math.max(0, a - 1)]].start;
    final f = _ayahOf[math.max(_anchor!, _furthest)];
    _hi =
        _words[_ayahLast[math.min(_ayahLast.length - 1, f + _aheadAyahs)]].end;
  }

  ({Float64List sub, Float64List ins}) _costsFor(String p) {
    var c = _rowCosts[p];
    if (c == null) {
      final n = _hi - _lo;
      final sub = Float64List(n);
      final ins = Float64List(n + 1);
      for (var i = 0; i < n; i++) {
        sub[i] = subCost(_ref[_lo + i], p).toDouble();
      }
      for (var i = 0; i <= n; i++) {
        ins[i] = insertionCost(_ref, _lo + i, p, _hi).toDouble();
      }
      c = (sub: sub, ins: ins);
      _rowCosts[p] = c;
    }
    return c;
  }

  List<_Step> _align() {
    if (_lo != _costLo || _hi != _costHi) {
      _costLo = _lo;
      _costHi = _hi;
      _rowCosts.clear();
      _delCost = Float64List(_hi - _lo);
      for (var i = 0; i < _hi - _lo; i++) {
        final at = _lo + i;
        final ch = _ref[at];
        _delCost[i] = (ch == _at(_ref, at - 1) || ch == _at(_ref, at + 1))
            ? _held.toDouble()
            : deletionCost(_ref, at).toDouble();
      }
    }
    final a0 = _words[_anchor!].start - _lo;
    final n = _hi - _lo;
    final m = _obs.length;
    final w = n + 1;
    if (_dp.lo != _lo || _dp.hi != _hi || _dp.a0 != a0 || _dp.lead != _lead) {
      _dp.lo = _lo;
      _dp.hi = _hi;
      _dp.a0 = a0;
      _dp.lead = _lead;
      _dp.rows = 0;
    }
    var kept = math.min(_dp.rows, m);
    for (var j = 0; j < kept; j++) {
      final h = _obs[j];
      if (!identical(_dp.heard[j], h) || _dp.junk[j] != h.junk) {
        kept = j;
        break;
      }
    }
    if ((m + 1) * w > _dp.d.length) {
      final size = 2 * (m + 1) * w;
      final d = Float64List(size);
      final op = Uint8List(size);
      final copyLen = (kept + 1) * w;
      if (copyLen > 0 && _dp.d.isNotEmpty) {
        final lim = math.min(copyLen, _dp.d.length);
        d.setRange(0, lim, _dp.d);
        op.setRange(0, lim, _dp.op);
      }
      _dp.d = d;
      _dp.op = op;
    }
    if (m + 1 > _dp.jumpFrom.length) {
      final jumpFrom = Int32List(2 * (m + 1));
      if (kept + 1 > 0 && _dp.jumpFrom.isNotEmpty) {
        final lim = math.min(kept + 1, _dp.jumpFrom.length);
        jumpFrom.setRange(0, lim, _dp.jumpFrom);
      }
      _dp.jumpFrom = jumpFrom;
    }
    final d = _dp.d;
    final op = _dp.op;
    final jumpFrom = _dp.jumpFrom;

    var startCount = 0;
    final starts = Int32List(n + 1);
    for (var i = 0; i <= n; i++) {
      if (_wordStarts.contains(_lo + i)) starts[startCount++] = i;
    }
    void jumps(int j) {
      final row = j * w;
      var k = 0;
      var low = d[row];
      for (var i = 1; i <= n; i++) {
        final v = d[row + i];
        if (v < low) {
          low = v;
          k = i;
        }
      }
      jumpFrom[j] = k;
      final via = low + _jump;
      for (var x = 0; x < startCount; x++) {
        final at = row + starts[x];
        if (via < d[at]) {
          d[at] = via;
          op[at] = _opJump;
        }
      }
    }

    if (_dp.rows == 0 || kept == 0) {
      d.fillRange(0, w, _inf);
      op.fillRange(0, w, _opStart);
      d[a0] = 0.0;
      op[a0] = _opStart;
      for (var i = a0 + 1; i <= n; i++) {
        d[i] = d[i - 1] + _delCost[i - 1];
        op[i] = _opDel;
      }
      jumps(0);
    }
    for (var j = kept + 1; j <= m; j++) {
      final p = _obs[j - 1].p;
      final cf = _costsFor(p);
      final sub = cf.sub;
      final insCost = cf.ins;
      final prevP = j >= 2 ? _obs[j - 2].p : null;
      final noise = p == prevP ? _held.toDouble() : unitCost.toDouble();
      final row = j * w;
      final prev = row - w;
      final junk = _obs[j - 1].junk;
      final leadAt = j <= _lead ? a0 : -1;
      {
        final ins = d[prev] +
            (junk
                ? _phrase
                : leadAt == 0
                    ? _leadCost
                    : insCost[0] < noise
                        ? insCost[0]
                        : noise);
        d[row] = ins < _inf ? ins : _inf;
        op[row] = ins < _inf && leadAt == 0 ? _opLead : _opIns;
      }
      var left = d[row];
      for (var i = 1; i <= n; i++) {
        var best = d[prev + i - 1] + sub[i - 1];
        var o = _opDiag;
        final double extra;
        if (junk) {
          extra = _phrase;
        } else if (i == leadAt) {
          extra = _leadCost;
        } else {
          final c = insCost[i];
          extra = c < noise ? c : noise;
        }
        final ins = d[prev + i] + extra;
        if (ins < best) {
          best = ins;
          o = i == leadAt ? _opLead : _opIns;
        }
        final del = left + _delCost[i - 1];
        if (del < best) {
          best = del;
          o = _opDel;
        }
        d[row + i] = best;
        op[row + i] = o;
        left = best;
      }
      jumps(j);
    }
    if (_dp.heard.length > m) {
      _dp.heard.length = m;
      _dp.junk.length = m;
    }
    for (var j = kept; j < m; j++) {
      if (j < _dp.heard.length) {
        _dp.heard[j] = _obs[j];
        _dp.junk[j] = _obs[j].junk;
      } else {
        _dp.heard.add(_obs[j]);
        _dp.junk.add(_obs[j].junk);
      }
    }
    _dp.rows = m;

    var i = 0;
    for (var k = 1; k <= n; k++) {
      if (d[m * w + k] < d[m * w + i]) i = k;
    }
    final outSteps = <_Step>[];
    var j = m;
    for (;;) {
      final o = op[j * w + i];
      if (o == _opStart) break;
      if (o == _opIns) {
        outSteps.add(_Step.ins(_lo + i, --j));
      } else if (o == _opLead) {
        outSteps.add(_Step.lead(--j));
      } else if (o == _opDiag) {
        outSteps.add(_Step.diag(_lo + --i, --j));
      } else if (o == _opDel) {
        outSteps.add(_Step.del(_lo + --i));
      } else {
        outSteps.add(const _Step.jump());
        i = jumpFrom[j];
      }
    }
    return outSteps.reversed.toList();
  }

  void _markPhrases(int from) {
    for (var end = from + 1; end <= _obs.length; end++) {
      for (final p in _phrases) {
        final start = math.max(0, end - (p.length * 1.6).ceil() - 4);
        final tail = [for (var i = start; i < end; i++) _obs[i].p].join();
        final a = alignSubstring(tail, 0, tail.length, p, (_) => true);
        if (a == null ||
            a.end < tail.length - 1 ||
            a.cost / unitCost / p.length > _phraseMaxCost) {
          continue;
        }
        if (_anchor != null) {
          final text = alignSubstring(
              _ref, _lo, _hi, tail.substring(a.start), (_) => true);
          if (text != null && text.cost <= a.cost) continue;
        }
        for (var k = start + a.start; k < end; k++) {
          _obs[k].junk = true;
        }
      }
    }
  }

  void _charge(_Visit v, double cost) {
    v.cost += cost;
    if (cost >= unitCost) v.hard++;
  }

  double _subCharge(String r, String p) => r == p
      ? 0.0
      : (consonants.contains(r) && consonants.contains(p)
          ? subCost(r, p).toDouble()
          : _soft.toDouble());

  double _delCharge(int at) {
    final ch = _ref[at];
    return (ch == _at(_ref, at - 1) || ch == _at(_ref, at + 1))
        ? _held.toDouble()
        : (consonants.contains(ch) ? unitCost.toDouble() : _soft.toDouble());
  }

  double _insCharge(int at, String p, String? prev) =>
      (p == _at(_ref, at - 1) || p == _at(_ref, at) || p == prev)
          ? _held.toDouble()
          : (consonants.contains(p) ? unitCost.toDouble() : _soft.toDouble());

  List<_Step> _chargeAlign(int wi, int from, int to) {
    final start = _words[wi].start;
    final n = _words[wi].end - start;
    final m = math.max(0, to - from);
    final w = m + 1;
    final cost = Float64List((n + 1) * w);
    final back = Int32List((n + 1) * w);
    final kind = Uint8List((n + 1) * w);
    for (var j = 1; j <= m; j++) {
      final prevP = (from + j - 2) >= 0 ? _obs[from + j - 2].p : null;
      cost[j] = cost[j - 1] + _insCharge(start, _obs[from + j - 1].p, prevP);
      back[j] = j - 1;
      kind[j] = _opIns;
    }
    for (var i = 1; i <= n; i++) {
      final at = start + i - 1;
      final del = _delCharge(at);
      final row = i * w;
      final above = row - w;
      cost[row] = cost[above] + del;
      back[row] = above;
      kind[row] = _opDel;
      for (var j = 1; j <= m; j++) {
        final p = _obs[from + j - 1].p;
        final prevP = (from + j - 2) >= 0 ? _obs[from + j - 2].p : null;
        final sub = _subCharge(_ref[at], p);
        var best = cost[above + j - 1] + sub;
        var b = above + j - 1;
        var k = _opDiag;
        final dcost = cost[above + j] + del;
        if (dcost < best) {
          best = dcost;
          b = above + j;
          k = _opDel;
        }
        final icost = cost[row + j - 1] + _insCharge(at + 1, p, prevP);
        if (icost < best) {
          best = icost;
          b = row + j - 1;
          k = _opIns;
        }
        cost[row + j] = best;
        back[row + j] = b;
        kind[row + j] = k;
      }
    }
    final path = <_Step>[];
    for (var cell = n * w + m; cell > 0;) {
      final i = cell ~/ w;
      final j = cell % w;
      final how = kind[cell];
      if (how == _opDiag) {
        path.add(_Step.diag(start + i - 1, from + j - 1));
      } else if (how == _opDel) {
        path.add(_Step.del(start + i - 1));
      } else {
        path.add(_Step.ins(start + i, from + j - 1));
      }
      cell = back[cell];
    }
    return path.reversed.toList();
  }

  bool _wrong(_Visit v, [int? lastOpt]) {
    final last = lastOpt ?? v.word;
    var weight = 0;
    var cons = 0;
    for (var k = _words[v.word].start; k < _words[last].end; k++) {
      final hard = consonants.contains(_ref[k]);
      weight += hard ? unitCost : _soft;
      if (hard) cons++;
    }
    final length = _words[last].end - _words[v.word].start;
    return v.cost / ((weight * v.covered) / length) > _wrongThreshold &&
        v.hard >= math.max(1, math.min(_minHard, cons));
  }

  String _skeleton(int wi) {
    final sb = StringBuffer();
    for (var i = _words[wi].start; i < _words[wi].end; i++) {
      if (consonants.contains(_ref[i])) sb.write(_ref[i]);
    }
    return sb.toString();
  }

  bool _hasConsonant(int wi) {
    for (var i = _words[wi].start; i < _words[wi].end; i++) {
      if (consonants.contains(_ref[i])) return true;
    }
    return false;
  }

  _Visit _scoreGap(int from, int to, List<_Heard> said) {
    final start = _words[from].start;
    final end = _words[to].end;
    final v = _Visit(
        word: from,
        covered: end - start,
        consumed: said.length,
        obsFrom: 0,
        obsTo: 0);
    final a = alignSubstring(
      _ref,
      start,
      end,
      [for (final p in said) p.p].join(),
      (o) => o == start,
      strictStart: true,
    );
    if (a == null) {
      v.cost = _inf;
      v.hard = _inf;
      return v;
    }
    var at = start;
    for (final o in a.path) {
      if (o.op == edit_align.AlignOpKind.ins) {
        final prevP = o.obsAt - 1 >= 0 ? said[o.obsAt - 1].p : null;
        _charge(v, _insCharge(at, o.obs!, prevP));
      } else {
        at = a.start + o.refAt + 1;
        _charge(
          v,
          o.op == edit_align.AlignOpKind.del
              ? _delCharge(at - 1)
              : _subCharge(
                  o.ref!, o.op == edit_align.AlignOpKind.sub ? o.obs! : o.ref!),
        );
      }
    }
    for (var k = a.end; k < end; k++) {
      _charge(v, _delCharge(k));
    }
    return v;
  }

  Float64List _edgeFit(int wi, List<String> heard, bool after,
      [bool noise = false]) {
    final w = _words[wi];
    final n = w.end - w.start;
    int r(int i) => after ? w.start + i : w.end - 1 - i;
    int pos(int i) => after ? w.start + i : w.end - i;
    double ins(int i, int j) {
      final cost = insertionCost(_ref, pos(i), heard[j - 1], w.end).toDouble();
      if (!noise) return cost;
      final prevP = j >= 2 ? heard[j - 2] : null;
      return math.min(
          cost, heard[j - 1] == prevP ? _held.toDouble() : unitCost.toDouble());
    }

    double del(int i) {
      final ri = r(i);
      if (noise &&
          (_ref[ri] == _at(_ref, ri - 1) || _ref[ri] == _at(_ref, ri + 1))) {
        return _held.toDouble();
      }
      return deletionCost(_ref, ri).toDouble();
    }

    var row = Float64List(heard.length + 1);
    for (var j = 1; j <= heard.length; j++) {
      row[j] = row[j - 1] + ins(0, j);
    }
    for (var i = 1; i <= n; i++) {
      final next = Float64List(heard.length + 1);
      next[0] = row[0] + del(i - 1);
      for (var j = 1; j <= heard.length; j++) {
        next[j] = math.min(
          row[j - 1] + subCost(_ref[r(i - 1)], heard[j - 1]),
          math.min(row[j] + del(i - 1), next[j - 1] + ins(i, j)),
        );
      }
      row = next;
    }
    return row;
  }

  void _resplit(_Issue issue, _Visit v, bool after) {
    if (v.obsFrom < 0) return;
    final at = <int>[];
    for (var k = v.obsFrom; k < v.obsTo; k++) {
      if (!_obs[k].junk) at.add(k);
    }
    if (!after) {
      final rev = at.reversed.toList();
      at
        ..clear()
        ..addAll(rev);
    }
    final heard = [for (final k in at) _obs[k].p];
    final keep = [
      for (final k in at)
        if (k < issue.obsFrom || k >= issue.obsTo) _obs[k].p
    ];
    final now = _edgeFit(v.word, keep, after)[keep.length];
    final fit = _edgeFit(v.word, heard, after);
    var best = -1;
    for (var s = 0; s + _minAdded + 1 <= heard.length; s++) {
      var c = 0;
      for (var k = s; k < heard.length; k++) {
        if (consonants.contains(heard[k])) c++;
      }
      if (c < 2) continue;
      if (best < 0 || fit[s] < fit[best]) best = s;
    }
    if (best < 0 || fit[best] > now) return;
    final rest = at.sublist(best)..sort();
    issue.obsFrom = rest.first;
    issue.obsTo = rest.last + 1;
    issue.observed = [for (final k in rest) _obs[k].p].join();
  }

  List<_Step> _wordSteps(int wi, int from, int to) {
    final word = _words[wi];
    final n = word.end - word.start;
    final m = to - from;
    final width = m + 1;
    final d = Float64List((n + 1) * width);
    final op = Uint8List(d.length);
    double ins(int at, int j) {
      final p = _obs[from + j - 1].p;
      final prevP = (from + j - 2) >= 0 ? _obs[from + j - 2].p : null;
      return math.min(insertionCost(_ref, at, p, word.end).toDouble(),
          p == prevP ? _held.toDouble() : unitCost.toDouble());
    }

    double del(int at) {
      final ch = _ref[at];
      return (ch == _at(_ref, at - 1) || ch == _at(_ref, at + 1))
          ? _held.toDouble()
          : deletionCost(_ref, at).toDouble();
    }

    for (var j = 1; j <= m; j++) {
      d[j] = d[j - 1] + ins(word.start, j);
      op[j] = _opIns;
    }
    for (var i = 1; i <= n; i++) {
      final row = i * width;
      final prev = row - width;
      final at = word.start + i - 1;
      d[row] = d[prev] + del(at);
      op[row] = _opDel;
      for (var j = 1; j <= m; j++) {
        final p = _obs[from + j - 1].p;
        d[row + j] = d[prev + j - 1] + subCost(_ref[at], p);
        op[row + j] = _opDiag;
        final deletion = d[prev + j] + del(at);
        if (deletion < d[row + j]) {
          d[row + j] = deletion;
          op[row + j] = _opDel;
        }
        final insertion = d[row + j - 1] + ins(at + 1, j);
        if (insertion < d[row + j]) {
          d[row + j] = insertion;
          op[row + j] = _opIns;
        }
      }
    }
    final path = <_Step>[];
    var i = n;
    var j = m;
    while (i > 0 || j > 0) {
      final o = op[i * width + j];
      if (o == _opDiag) {
        path.add(_Step.diag(word.start + --i, from + --j));
      } else if (o == _opDel) {
        path.add(_Step.del(word.start + --i));
      } else {
        path.add(_Step.ins(word.start + i, from + --j));
      }
    }
    return path.reversed.toList();
  }

  ({double cost, List<({int refAt, int obs})> matches})? _fitSpan(
      String reference, int from, int to) {
    final n = reference.length;
    final m = to - from;
    if (n == 0 || m < 0 || from < 0 || to > _obs.length) return null;
    final width = m + 1;
    final d = Float64List((n + 1) * width);
    final op = Uint8List(d.length);
    final ps = List<String>.filled(m + 1, '');
    final noise = Float64List(m + 1);
    final plain = Float64List(m + 1);
    for (var j = 1; j <= m; j++) {
      final p = _obs[from + j - 1].p;
      final prevP = (from + j - 2) >= 0 ? _obs[from + j - 2].p : null;
      ps[j] = p;
      noise[j] = p == prevP ? _held.toDouble() : unitCost.toDouble();
      final c = insertionCost('', 0, p, 0).toDouble();
      plain[j] = c < noise[j] ? c : noise[j];
    }
    double ins(int at, int j) {
      final p = ps[j];
      if (!((at > 0 && reference[at - 1] == p) ||
          (at < n && reference[at] == p))) {
        return plain[j];
      }
      return math.min(insertionCost(reference, at, p, n).toDouble(), noise[j]);
    }

    double del(int at) {
      final ch = reference[at];
      return (ch == _at(reference, at - 1) || ch == _at(reference, at + 1))
          ? _held.toDouble()
          : deletionCost(reference, at).toDouble();
    }

    final subRows = <String, Float64List>{};
    for (var j = 1; j <= m; j++) {
      d[j] = d[j - 1] + ins(0, j);
      op[j] = _opIns;
    }
    for (var i = 1; i <= n; i++) {
      final row = i * width;
      final prev = row - width;
      final at = i - 1;
      final r = reference[at];
      var sub = subRows[r];
      if (sub == null) {
        sub = Float64List(m + 1);
        for (var j = 1; j <= m; j++) {
          sub[j] = subCost(r, ps[j]).toDouble();
        }
        subRows[r] = sub;
      }
      final removal = del(at);
      d[row] = d[prev] + removal;
      op[row] = _opDel;
      for (var j = 1; j <= m; j++) {
        var best = d[prev + j - 1] + sub[j];
        var o = _opDiag;
        final deletion = d[prev + j] + removal;
        if (deletion < best) {
          best = deletion;
          o = _opDel;
        }
        final insertion = d[row + j - 1] + ins(at + 1, j);
        if (insertion < best) {
          best = insertion;
          o = _opIns;
        }
        d[row + j] = best;
        op[row + j] = o;
      }
    }
    final matches = <({int refAt, int obs})>[];
    var i = n;
    var j = m;
    while (i > 0 || j > 0) {
      final o = op[i * width + j];
      if (o == _opDiag) {
        matches.add((refAt: --i, obs: from + --j));
      } else if (o == _opDel) {
        i--;
      } else if (j > 0) {
        j--;
      } else {
        break;
      }
    }
    return (cost: d[n * width + m], matches: matches);
  }

  bool _suffixUnspoken(int formLength, List<({int refAt, int obs})> matches) {
    if (_frameMs <= 0) return false;
    var stemEnd = -1;
    var onsetStart = 1 << 30;
    for (final m in matches) {
      final ph = _obs[m.obs];
      if (ph.conf < _minConfidence) continue;
      if (m.refAt < formLength) {
        stemEnd = math.max(stemEnd, ph.end);
      } else {
        onsetStart = math.min(onsetStart, ph.start);
      }
    }
    return stemEnd >= 0 &&
        onsetStart < (1 << 30) &&
        (onsetStart - stemEnd - 1) * _frameMs < _suffixHoldMs;
  }

  _JudgeResult? _judge(List<_Step> steps, [bool recoverAdditions = true]) {
    final visits = <_Visit>[];
    final added = <_Issue>[];
    _Visit? cur;
    var block = <int>[];
    var inner = <({int at, int obs})>[];
    var head = -1;
    final within = <({_Issue issue, _Visit v, bool after})>[];

    void flushInner() {
      final v = cur;
      if (v == null || inner.isEmpty) {
        inner = [];
        return;
      }
      if (inner.length >= _minAdded + 1 &&
          inner.where((k) => consonants.contains(_obs[k.obs].p)).length >= 2) {
        final w = _words[v.word];
        final after = inner.first.at - w.start >= (w.end - w.start) / 2.0;
        final word = after ? _nextWord(v.word) : v.word;
        final text = [for (final k in inner) _obs[k.obs].p].join();
        final issue = _Issue(
          cls: 'added_word',
          word: word,
          last: word,
          obsFrom: inner.first.obs,
          obsTo: inner.last.obs + 1,
          observed: text,
        );
        added.add(issue);
        within.add((issue: issue, v: v, after: after));
      } else {
        for (final k in inner) {
          final prevP = k.obs - 1 >= 0 ? _obs[k.obs - 1].p : null;
          _charge(v, _insCharge(k.at, _obs[k.obs].p, prevP));
        }
      }
      inner = [];
    }

    void close() {
      flushInner();
      if (cur != null) visits.add(cur!);
      cur = null;
    }

    for (var stepAt = 0; stepAt < steps.length; stepAt++) {
      final s = steps[stepAt];
      if (s.op == _StepKind.jump) {
        close();
        block = [];
        continue;
      }
      if (s.op == _StepKind.lead) continue;
      if (s.op == _StepKind.ins) {
        final inside = cur != null &&
            !_wordStarts.contains(s.at) &&
            s.at > _words[cur!.word].start &&
            s.at < _words[cur!.word].end;
        if (_obs[s.obs].junk) continue;
        if (inside) {
          inner.add((at: s.at, obs: s.obs));
          cur!.obsTo = s.obs + 1;
          cur!.stepTo = stepAt + 1;
        } else if (cur != null || visits.isNotEmpty) {
          block.add(s.obs);
        }
        continue;
      }
      final wi = _index.wordAt(s.ref);
      if (cur == null || cur!.word != wi) {
        final prev = cur;
        close();
        if (block.length >= _minAdded &&
            block.where((k) => consonants.contains(_obs[k].p)).length >= 2 &&
            prev != null &&
            _nextWord(prev.word) == wi) {
          final text = [for (final k in block) _obs[k].p].join();
          added.add(_Issue(
            cls: 'added_word',
            word: wi,
            last: wi,
            obsFrom: block.first,
            obsTo: block.last + 1,
            observed: text,
          ));
        }
        block = [];
        cur = _Visit(
            word: wi,
            obsFrom: s.op == _StepKind.diag ? s.obs : -1,
            obsTo: -1,
            stepFrom: stepAt);
      }
      flushInner();
      final v = cur!;
      v.stepTo = stepAt + 1;
      v.covered++;
      if (s.op == _StepKind.diag) {
        if (v.obsFrom < 0) v.obsFrom = s.obs;
        v.obsTo = s.obs + 1;
        v.consumed++;
        _charge(v, _subCharge(_ref[s.ref], _obs[s.obs].p));
        if (_ref[s.ref] == _obs[s.obs].p && consonants.contains(_ref[s.ref])) {
          v.kept++;
        }
        head = wi;
      } else {
        _charge(v, _delCharge(s.ref));
      }
    }
    close();
    for (final x in within) {
      _resplit(x.issue, x.v, x.after);
    }

    int length(int wi) => _words[wi].end - _words[wi].start;
    bool counts(_Visit v) =>
        v.consumed > 0 &&
        v.covered / length(v.word) >= _minCoverage &&
        (_hasConsonant(v.word)
            ? v.kept > 0 && v.consumed >= math.min(2, length(v.word))
            : true);

    final last = <int, _Visit>{};
    final right = <int>{};
    for (final v in visits) {
      if (!counts(v) || v.word < _anchor!) continue;
      last[v.word] = v;
      if (!_wrong(v)) right.add(v.word);
    }
    for (final v in visits) {
      if (!counts(v) ||
          _wrong(v) ||
          v.word < _anchor! ||
          v.obsFrom < 0 ||
          v.obsTo <= v.obsFrom) {
        continue;
      }
      _growSpan(_readAyah, _ayahOf[v.word], v.word, _obs[v.obsFrom].start,
          _obs[v.obsTo - 1].end + 1);
    }

    String sliceP(int a, int b) =>
        [for (var i = a; i < b; i++) _obs[i].p].join();

    if (recoverAdditions) {
      final original = [
        for (final v in visits)
          if (counts(v) && !_wrong(v)) v
      ];
      final intact = [
        for (final v in original)
          if (_lexical.matches(v.word, sliceP(v.obsFrom, v.obsTo))) v
      ];
      final repairs = <({int from, int to, List<_Step> path})>[];
      int weight(int wi) {
        var n = 0;
        for (var k = _words[wi].start; k < _words[wi].end; k++) {
          n += consonants.contains(_ref[k]) ? unitCost : _soft;
        }
        return n;
      }

      final pairs = <(_Visit, _Visit, bool)>[
        for (var i = 1; i < original.length; i++)
          (original[i - 1], original[i], false),
      ];
      for (var i = 1; i < intact.length; i++) {
        pairs.add((intact[i - 1], intact[i], true));
        if (i >= 2) {
          final left = intact[i - 2];
          final detour = intact[i - 1];
          final rightV = intact[i];
          if (_nextWord(left.word) == rightV.word &&
              detour.word > _nextWord(rightV.word) &&
              !visits.any((v) =>
                  v.word == detour.word &&
                  v.obsTo <= left.obsFrom &&
                  v.obsFrom >= 0 &&
                  _lexical.matches(v.word, sliceP(v.obsFrom, v.obsTo)))) {
            pairs.add((left, rightV, true));
          }
        }
      }

      for (final (left, rightV, strict) in pairs) {
        if (_nextWord(left.word) != rightV.word ||
            left.obsTo > rightV.obsFrom ||
            left.stepFrom == null ||
            rightV.stepTo == null) {
          continue;
        }
        if (repairs
            .any((r) => left.stepFrom! < r.to && rightV.stepTo! > r.from)) {
          continue;
        }
        if (strict &&
            _open[rightV.word]?.issue.cls != 'added_word' &&
            intact.where((v) => v.obsFrom >= rightV.obsTo).length > 1) {
          continue;
        }
        if (strict &&
            visits.any((v) =>
                v.word == left.word &&
                v.obsFrom >= left.obsTo &&
                v.obsTo <= rightV.obsFrom &&
                counts(v) &&
                !_wrong(v))) {
          continue;
        }
        if (_open[rightV.word]?.issue.cls == 'wrong_word' ||
            visits.any((v) =>
                v.word == rightV.word &&
                v.obsFrom >= left.obsTo &&
                v.obsFrom < rightV.obsFrom)) {
          continue;
        }
        if (added.any((a) =>
            a.word == rightV.word &&
            a.obsFrom >= left.obsFrom &&
            a.obsTo <= rightV.obsTo)) {
          continue;
        }
        final from = left.obsFrom;
        final to = rightV.obsTo;
        final represented = [
          for (var k = left.stepFrom!; k < rightV.stepTo!; k++)
            if (steps[k].hasObs) steps[k].obs,
        ];
        var exactObs = represented.length == to - from;
        if (exactObs) {
          for (var j = 0; j < represented.length; j++) {
            if (represented[j] != from + j) {
              exactObs = false;
              break;
            }
          }
        }
        if (!exactObs) continue;
        var hasJunk = false;
        for (var k = from; k < to; k++) {
          if (_obs[k].junk) {
            hasJunk = true;
            break;
          }
        }
        if (hasJunk) continue;
        final phones = [for (var k = from; k < to; k++) _obs[k].p];
        final n = phones.length;
        final leftLength = _words[left.word].end - _words[left.word].start;
        final rightLength = _words[rightV.word].end - _words[rightV.word].start;
        if (n < leftLength + rightLength + _minAdded) continue;
        final leftNow = phones.sublist(0, left.obsTo - from);
        final rightNow =
            phones.sublist(rightV.obsFrom - from).reversed.toList();
        final leftLimit = math.min(_wrongThreshold * weight(left.word),
            _edgeFit(left.word, leftNow, true, true)[leftNow.length]);
        final rightLimit = math.min(_wrongThreshold * weight(rightV.word),
            _edgeFit(rightV.word, rightNow, false, true)[rightNow.length]);
        final l = _edgeFit(left.word, phones, true, true);
        final r = _edgeFit(rightV.word, phones.reversed.toList(), false, true);
        var joined = _inf;
        for (var a = 0; a <= n; a++) {
          joined = math.min(joined, l[a] + r[n - a]);
        }
        final consPrefix = <int>[0];
        for (final p in phones) {
          consPrefix.add(consPrefix.last + (consonants.contains(p) ? 1 : 0));
        }
        ({int a, int b, double cost})? best;
        for (var a = 1; a + _minAdded < n; a++) {
          if (l[a] > leftLimit) continue;
          for (var b = a + _minAdded; b < n; b++) {
            if (consPrefix[b] - consPrefix[a] < 2 || r[n - b] > rightLimit) {
              continue;
            }
            final cost = l[a] + r[n - b];
            if (joined - cost < _minHard * unitCost) continue;
            if (best == null ||
                cost < best.cost ||
                (cost == best.cost && b - a < best.b - best.a)) {
              best = (a: a, b: b, cost: cost);
            }
          }
        }
        if (best == null) continue;
        final distinctCons = <String>{
          for (var k = best.a; k < best.b; k++)
            if (consonants.contains(phones[k])) phones[k],
        };
        if (distinctCons.length < 2) continue;
        final a = from + best.a;
        final b = from + best.b;
        final insertion = [
          for (var j = 0; j < b - a; j++)
            _Step.ins(_words[rightV.word].start, a + j)
        ];
        repairs.add((
          from: left.stepFrom!,
          to: rightV.stepTo!,
          path: [
            ..._wordSteps(left.word, from, a),
            ...insertion,
            ..._wordSteps(rightV.word, b, to)
          ],
        ));
      }
      if (repairs.isNotEmpty) {
        final repaired = List<_Step>.of(steps);
        mergeSort(repairs, compare: (a, b) => b.from - a.from);
        for (final r in repairs) {
          repaired.replaceRange(r.from, r.to, r.path);
        }
        return _judge(repaired, false);
      }
    }

    final stepEdits = <({int lo, int hi, List<_Step> path})>[];
    final seen = last.keys.toList();
    final issues = <int, _Issue>{};
    if (seen.isEmpty) return null;
    var minSeen = seen.first;
    var maxSeen = seen.first;
    for (final wi in seen) {
      if (wi < minSeen) minSeen = wi;
      if (wi > maxSeen) maxSeen = wi;
    }
    final first = minSeen + (_fromLock ? 1 : 0);
    var reached = first;
    for (final wi in seen) {
      if (right.contains(wi) && wi > reached) reached = wi;
    }
    _Issue? gap;

    void flush([_Visit? after]) {
      if (gap == null) return;
      final g = gap!;
      final said = (after != null && g.obsFrom < after.obsFrom)
          ? _obs.sublist(g.obsFrom, after.obsFrom)
          : const <_Heard>[];
      final expected = _words[g.last].end - _words[g.word].start;
      if (said.length >= math.max(_minAdded, expected / 2.0) &&
          said.any((p) => consonants.contains(p.p))) {
        if (_wrong(_scoreGap(g.word, g.last, said), g.last)) {
          issues[g.word] = g.copyWith(
            cls: 'wrong_word',
            obsTo: after!.obsFrom,
            observed: [for (final p in said) p.p].join(),
            stringPath: true,
          );
        }
        gap = null;
        return;
      }
      final was = _open[g.word]?.issue.cls;
      if (!(g.last < head ||
          was == 'omitted_word' ||
          was == 'skipped_passage')) {
        gap = null;
        return;
      }
      if (_rankOmission &&
          g.word == g.last &&
          after != null &&
          said.isEmpty &&
          !issues.containsKey(_prevWord(g.word))) {
        final y = g.word;
        final x = _prevWord(y);
        final leftW = _prevWord(x);
        final seg = last[x];
        final leftV = last[leftW];
        if (x >= 0 &&
            leftW >= 0 &&
            _ayahOf[x] == _ayahOf[y] &&
            seg != null &&
            right.contains(x) &&
            seg.obsTo == g.obsFrom &&
            seg.obsFrom >= 0 &&
            seg.stepFrom != null &&
            seg.stepTo != null &&
            leftV != null &&
            right.contains(leftW) &&
            leftV.obsTo >= 0 &&
            after.word == _nextWord(y)) {
          final from = leftV.obsTo;
          final to = seg.obsTo;
          final budget = _words[x].end -
              _words[x].start +
              (_words[y].end - _words[y].start);
          final heard = (to > from && to - from <= budget)
              ? collapseHeld([
                  for (var i = from; i < to; i++)
                    if (!_obs[i].junk) _obs[i].p
                ])
              : const <String>[];
          List<String> written(int wi) => collapseHeld([
                for (var i = _words[wi].start; i < _words[wi].end; i++) _ref[i]
              ]);
          if (heard.isNotEmpty &&
              spanLogP(heard, written(y), _omissionChannel) >
                  spanLogP(heard, written(x), _omissionChannel)) {
            final dels = [
              for (var k = _words[x].start; k < _words[x].end; k++) _Step.del(k)
            ];
            var editLo = seg.stepFrom!;
            var editHi = seg.stepTo!;
            for (var k = 0; k < steps.length; k++) {
              final s = steps[k];
              final o = s.hasObs ? s.obs : -1;
              final at = s.hasRef ? s.ref : (s.op == _StepKind.ins ? s.at : -1);
              final w = at >= 0 ? _index.wordAt(at) : -1;
              if ((o >= from && o < to) || w == x || w == y) {
                editLo = math.min(editLo, k);
                editHi = math.max(editHi, k + 1);
              }
            }
            if (editHi < steps.length && steps[editHi].op == _StepKind.jump) {
              var k = editHi + 1;
              while (k < steps.length &&
                  (steps[k].op == _StepKind.jump ||
                      steps[k].op == _StepKind.lead)) {
                k++;
              }
              if (k < steps.length) {
                final s = steps[k];
                final at =
                    s.hasRef ? s.ref : (s.op == _StepKind.ins ? s.at : -1);
                if (at >= 0 && _index.wordAt(at) == after.word) editHi++;
              }
            }
            stepEdits.add((
              lo: editLo,
              hi: editHi,
              path: [...dels, ..._chargeAlign(y, from, to)]
            ));
            right.remove(x);
            issues[x] = _Issue(
                cls: 'omitted_word',
                word: x,
                last: x,
                obsFrom: from,
                obsTo: from);
            gap = null;
            return;
          }
        }
      }

      bool onStart(_Issue i) => _ayahFirst[_ayahOf[i.word]] == i.word;
      bool alike(int a, int b) {
        final x = _skeleton(a);
        final y = _skeleton(b);
        if (x.isEmpty || y.isEmpty || x == y) return false;
        final longer = x.length >= y.length ? x : y;
        final shorter = x.length >= y.length ? y : x;
        return longer.length == shorter.length + 1 && longer.endsWith(shorter);
      }

      List<_Issue> slide(bool Function(int a, int b) match) {
        final out = <_Issue>[];
        var r = g;
        for (var v = after;
            v != null && _nextWord(r.last) == v.word && match(r.word, v.word);
            v = last[_nextWord(v.word)]) {
          r = r.copyWith(
              word: _nextWord(r.word),
              last: v.word,
              obsFrom: v.obsTo,
              obsTo: v.obsTo);
          out.add(r);
        }
        var l = g;
        for (var v = last[_prevWord(l.word)];
            v != null && match(v.word, l.last);
            v = last[_prevWord(v.word)]) {
          l = l.copyWith(
              word: v.word,
              last: _prevWord(l.last),
              obsFrom: v.obsFrom,
              obsTo: v.obsFrom);
          out.add(l);
        }
        return out;
      }

      bool blankOwned(int from, int to) {
        final fr = _frames;
        if (fr == null ||
            fr.startFrame < 0 ||
            from < fr.startFrame ||
            to > fr.endFrame) {
          return true;
        }
        final owns = math.log(0.5);
        for (var f = from; f < to; f++) {
          if (fr.row(f)[0] < owns) return false;
        }
        return true;
      }

      bool anchored(_Issue i) {
        final at = i.obsFrom;
        if (at > 0 && at < _obs.length && _frameMs > 0) {
          final a = _obs[at - 1].end + 1;
          final b = _obs[at].start;
          if (b - a >= minGapFrames(_frameMs) && blankOwned(a, b)) return true;
        }
        return visits.any((v) =>
            v.consumed > 0 &&
            v.obsFrom >= 0 &&
            v.covered / length(v.word) < _minCoverage &&
            v.obsFrom <= at &&
            at <= v.obsTo);
      }

      var curGap = g;
      if (!onStart(curGap)) {
        _Issue? today;
        for (final cand in slide((a, b) => _skeleton(a) == _skeleton(b))) {
          if (onStart(cand)) {
            today = cand;
            break;
          }
        }
        today ??= curGap;
        _Issue? pauseSeam;
        if (!onStart(today)) {
          for (final cand in slide(alike)) {
            if (onStart(cand) && anchored(cand)) {
              pauseSeam = cand;
              break;
            }
          }
        }
        curGap = pauseSeam ?? today;
      }
      var n = 0;
      for (var k = curGap.word; k <= curGap.last; k++) {
        if (_words[k].end > _words[k].start) n++;
      }
      issues[curGap.word] =
          curGap.copyWith(cls: n >= 3 ? 'skipped_passage' : 'omitted_word');
      gap = null;
    }

    for (var wi = first; wi <= maxSeen; wi++) {
      if (length(wi) == 0) continue;
      final v = last[wi];
      if (v == null) {
        var before = 0;
        for (final x in last.values) {
          if (x.word < wi && x.obsTo > before) before = x.obsTo;
        }
        if (gap != null) {
          gap!.last = wi;
        } else {
          gap = _Issue(
              cls: 'omitted_word',
              word: wi,
              last: wi,
              obsFrom: before,
              obsTo: before);
        }
        continue;
      }
      flush(v);
      if (wi == head && v.covered < length(wi)) continue;
      if (!right.contains(wi)) {
        issues[wi] = _Issue(
          cls: 'wrong_word',
          word: wi,
          last: wi,
          obsFrom: v.obsFrom,
          obsTo: v.obsTo,
          observed: sliceP(v.obsFrom, v.obsTo),
          stringPath: true,
        );
      }
    }
    flush();
    for (final a in added) {
      if (a.word >= first && !issues.containsKey(a.word)) issues[a.word] = a;
    }

    final candidates = <_Issue>[];
    String heard(_Visit v) => sliceP(v.obsFrom, v.obsTo);
    bool complete(_Visit v) =>
        v.covered == length(v.word) &&
        v.obsFrom >= 0 &&
        v.stepFrom != null &&
        v.stepTo != null &&
        _lexical.matches(v.word, heard(v));

    final intact = [
      for (final v in visits)
        if (counts(v) && !_wrong(v) && complete(v)) v
    ];
    for (var i = 1; i < intact.length; i++) {
      final left = intact[i - 1];
      final rightV = intact[i];
      final wi = _nextWord(left.word);
      if (wi < first ||
          _nextWord(wi) != rightV.word ||
          left.obsTo >= rightV.obsFrom ||
          issues.containsKey(wi)) {
        continue;
      }
      bool sameBorder(int at) =>
          at > 0 && at < _obs.length && _obs[at - 1].p == _obs[at].p;
      if (sameBorder(left.obsTo) || sameBorder(rightV.obsFrom)) continue;
      if (visits.any((v) => v.word == wi && complete(v))) continue;
      if (added
          .any((a) => a.obsFrom < rightV.obsTo && a.obsTo > left.obsFrom)) {
        continue;
      }
      final path = steps.sublist(left.stepFrom!, rightV.stepTo!);
      if (path.any((s) =>
          s.op == _StepKind.jump ||
          s.op == _StepKind.lead ||
          (s.hasRef &&
              (_index.wordAt(s.ref) < left.word ||
                  _index.wordAt(s.ref) > rightV.word)))) {
        continue;
      }
      final represented = [
        for (final s in path)
          if (s.hasObs) s.obs
      ];
      var exact = represented.length == rightV.obsTo - left.obsFrom;
      if (exact) {
        for (var j = 0; j < represented.length; j++) {
          if (represented[j] != left.obsFrom + j) {
            exact = false;
            break;
          }
        }
      }
      if (!exact) continue;
      var anyJunk = false;
      for (var k = left.obsFrom; k < rightV.obsTo; k++) {
        if (_obs[k].junk) {
          anyJunk = true;
          break;
        }
      }
      if (anyJunk) continue;
      final observed = sliceP(left.obsTo, rightV.obsFrom);
      if (_lexical.alternative(
        wi,
        observed,
        before: _ayahOf[left.word] == _ayahOf[wi] ? heard(left) : null,
        after: _ayahOf[rightV.word] == _ayahOf[wi] ? heard(rightV) : null,
      )) {
        candidates.add(_Issue(
          cls: 'wrong_word',
          word: wi,
          last: wi,
          obsFrom: left.obsTo,
          obsTo: rightV.obsFrom,
          observed: observed,
          supportRange: (left.obsFrom, rightV.obsTo),
        ));
      }
    }

    final settled = [
      for (final v in visits)
        if (counts(v) &&
            !_wrong(v) &&
            v.word >= first &&
            v.obsFrom >= 0 &&
            v.stepFrom != null &&
            v.stepTo != null)
          v,
    ];
    for (var i = 0; i < settled.length - 1; i++) {
      final left = settled[i];
      final rightV = settled[i + 1];
      if (_nextWord(left.word) != rightV.word ||
          left.obsTo > rightV.obsFrom ||
          rightV.stepFrom! < left.stepTo!) {
        continue;
      }
      if (issues.containsKey(left.word)) continue;
      if (settled.any((v) =>
          !identical(v, left) &&
          v.word == left.word &&
          _lexical.matches(v.word, heard(v)))) {
        continue;
      }
      final between = steps.sublist(left.stepTo!, rightV.stepFrom!);
      if (between.any((s) => s.op != _StepKind.ins)) continue;
      final gapObs = [
        for (final s in between)
          if (s.op == _StepKind.ins) s.obs
      ];
      var exact = gapObs.length == rightV.obsFrom - left.obsTo;
      if (exact) {
        for (var j = 0; j < gapObs.length; j++) {
          if (gapObs[j] != left.obsTo + j) {
            exact = false;
            break;
          }
        }
      }
      if (!exact) continue;
      var anyJunk = false;
      for (var k = left.obsFrom; k < rightV.obsFrom; k++) {
        if (_obs[k].junk) {
          anyJunk = true;
          break;
        }
      }
      if (anyJunk) continue;
      if (added
          .any((a) => a.obsFrom < rightV.obsFrom && a.obsTo > left.obsFrom)) {
        continue;
      }
      final observed = sliceP(left.obsFrom, rightV.obsFrom);
      final ending = _lexical.ending(left.word, observed);
      if (ending == null || !ending.observedConsonant) continue;
      candidates.add(_Issue(
        cls: 'wrong_word',
        word: left.word,
        last: left.word,
        obsFrom: left.obsFrom,
        obsTo: rightV.obsFrom,
        observed: observed,
        wordLocal: true,
      ));
    }

    for (var i = 0; i < settled.length - 1; i++) {
      final left = settled[i];
      final rightV = settled[i + 1];
      if (_nextWord(left.word) != rightV.word ||
          left.obsTo > rightV.obsFrom ||
          rightV.stepFrom! < left.stepTo!) {
        continue;
      }
      if (issues.containsKey(left.word) ||
          candidates.any((c) => c.word == left.word)) {
        continue;
      }
      if (settled.any((v) =>
          !identical(v, left) &&
          v.word == left.word &&
          _lexical.matches(v.word, heard(v)))) {
        continue;
      }
      final alts = _lexical.droppedSuffixes(left.word);
      if (alts.isEmpty) continue;
      final from = left.obsFrom;
      final to = rightV.obsTo;
      if (to <= from) continue;
      var anyJunk = false;
      for (var k = from; k < to; k++) {
        if (_obs[k].junk) {
          anyJunk = true;
          break;
        }
      }
      if (anyJunk) continue;
      if (visits.any((v) =>
          !identical(v, left) &&
          !identical(v, rightV) &&
          v.obsFrom < to &&
          v.obsTo > from)) {
        continue;
      }
      if (added.any((a) => a.obsFrom < to && a.obsTo > from)) continue;
      final next =
          _ref.substring(_words[rightV.word].start, _words[rightV.word].end);
      final written = _fitSpan(
          _ref.substring(_words[left.word].start, _words[left.word].end) + next,
          from,
          to);
      if (written == null) continue;
      ({String form, double cost, List<({int refAt, int obs})> matches})? best;
      for (final form in alts) {
        final fit = _fitSpan(form + next, from, to);
        if (fit != null && (best == null || fit.cost < best.cost)) {
          best = (form: form, cost: fit.cost, matches: fit.matches);
        }
      }
      if (best == null || written.cost - best.cost < unitCost) continue;
      if (!_suffixUnspoken(best.form.length, best.matches)) continue;
      candidates.add(_Issue(
        cls: 'wrong_word',
        word: left.word,
        last: left.word,
        obsFrom: from,
        obsTo: rightV.obsFrom > from ? rightV.obsFrom : left.obsTo,
        observed: best.form,
        supportRange: (from, to),
        pair: best.form + next,
      ));
    }

    for (final left in settled) {
      if (left.covered != length(left.word)) continue;
      if (issues.containsKey(left.word) ||
          candidates.any((c) => c.word == left.word)) {
        continue;
      }
      if (settled.any((v) =>
          !identical(v, left) &&
          v.word == left.word &&
          _lexical.matches(v.word, heard(v)))) {
        continue;
      }
      final partner = _nextWord(left.word);
      if (partner >= _words.length || settled.any((v) => v.word == partner)) {
        continue;
      }
      final alts = _lexical.droppedSuffixes(left.word);
      if (alts.isEmpty) continue;
      _Visit? later;
      for (final v in settled) {
        if (v.obsFrom >= left.obsTo && v.word > left.word) {
          later = v;
          break;
        }
      }
      final from = left.obsFrom;
      final to = later != null ? later.obsFrom : left.obsTo;
      if (to <= from) continue;
      var anyJunk = false;
      for (var k = from; k < to; k++) {
        if (_obs[k].junk) {
          anyJunk = true;
          break;
        }
      }
      if (anyJunk) continue;
      if (visits.any((v) =>
          !identical(v, left) &&
          v.word != partner &&
          v.obsFrom < to &&
          v.obsTo > from &&
          counts(v))) {
        continue;
      }
      if (added.any((a) => a.obsFrom < to && a.obsTo > from)) continue;
      final next = _ref.substring(_words[partner].start, _words[partner].end);
      if (next.isEmpty) continue;
      final written = _fitSpan(
          _ref.substring(_words[left.word].start, _words[left.word].end) + next,
          from,
          to);
      if (written == null) continue;
      ({String form, double cost, List<({int refAt, int obs})> matches})? best;
      for (final form in alts) {
        final fit = _fitSpan(form + next, from, to);
        if (fit != null && (best == null || fit.cost < best.cost)) {
          best = (form: form, cost: fit.cost, matches: fit.matches);
        }
      }
      if (best == null || written.cost - best.cost < unitCost) continue;
      final seq = best.form + next;
      var need = 0;
      var got = 0;
      for (var k = 0; k < next.length; k++) {
        if (consonants.contains(next[k])) {
          need++;
          final at = best.form.length + k;
          if (best.matches
              .any((m) => m.refAt == at && _obs[m.obs].p == seq[at])) {
            got++;
          }
        }
      }
      if (need == 0 || got < need) continue;
      if (!_suffixUnspoken(best.form.length, best.matches)) continue;
      var onsetObs = to;
      for (final m in best.matches) {
        if (m.refAt >= best.form.length) onsetObs = math.min(onsetObs, m.obs);
      }
      candidates.add(_Issue(
        cls: 'wrong_word',
        word: left.word,
        last: left.word,
        obsFrom: from,
        obsTo: onsetObs > from ? onsetObs : left.obsTo,
        observed: best.form,
        supportRange: (from, to),
        pair: seq,
        pairOnset: true,
      ));
    }

    bool phraseSpan(String s) => _phrases.any((p) {
          if ((p.length - s.length).abs() > (p.length * 0.6).ceil() + 4) {
            return false;
          }
          final hit = alignSubstring(s, 0, s.length, p, (_) => true);
          return hit != null &&
              hit.start == 0 &&
              hit.end >= s.length - 1 &&
              hit.cost / unitCost / p.length <= _phraseMaxCost;
        });

    final visitWords = <int>{for (final v in visits) v.word};
    for (final w1 in visitWords) {
      if (w1 < first ||
          _words[w1].end == _words[w1].start ||
          _ayahFirst[_ayahOf[w1]] != w1) {
        continue;
      }
      final prev = _prevWord(w1);
      if (prev < 0 || _ayahOf[prev] == _ayahOf[w1]) continue;
      final lefts = [
        for (final v in visits)
          if (v.word == prev && complete(v)) v
      ];
      final rights = [
        for (final v in visits)
          if (v.word == w1 && complete(v)) v
      ];
      ({_Visit left, _Visit right})? best;
      for (final rightV in rights) {
        for (final left in lefts) {
          if (left.obsTo > rightV.obsFrom) continue;
          if (left.stepTo != null &&
              rightV.stepFrom != null &&
              rightV.stepFrom! < left.stepTo!) {
            continue;
          }
          if (best == null ||
              rightV.obsFrom < best.right.obsFrom ||
              (rightV.obsFrom == best.right.obsFrom &&
                  left.obsTo > best.left.obsTo)) {
            best = (left: left, right: rightV);
          }
        }
      }
      if (best == null || best.right.obsFrom <= best.left.obsTo) continue;
      final raw = [
        for (var k = best.left.obsTo; k < best.right.obsFrom; k++)
          if (!_obs[k].junk) _obs[k].p,
      ].join();
      final said = _stripEdge(raw);
      if (said.isEmpty || phraseSpan(said)) continue;
      final spelled = _lexical.surplusWord(w1, said);
      if (spelled == null) continue;
      final existing = issues[w1];
      if (existing != null && existing.cls != 'added_word') continue;
      issues[w1] = _Issue(
        cls: 'added_word',
        word: w1,
        last: w1,
        obsFrom: best.left.obsTo,
        obsTo: best.right.obsFrom,
        observed: said,
        lexicon: true,
      );
    }

    String formed(String s) =>
        collapseHeld([for (var i = 0; i < s.length; i++) s[i]]).join();
    final fr = _frames;

    bool gapBlank(int from, int to) {
      if (fr == null ||
          fr.startFrame < 0 ||
          from < fr.startFrame ||
          to > fr.endFrame) {
        return true;
      }
      final owns = math.log(0.5);
      for (var f = from; f < to; f++) {
        if (fr.row(f)[0] < owns) return false;
      }
      return true;
    }

    int argmax(int frame) {
      final row = fr!.row(frame);
      var best = 0;
      for (var i = 1; i < row.length; i++) {
        if (row[i] > row[best]) best = i;
      }
      return best;
    }

    bool runEndPause(int prev) {
      if (_frameMs <= 0 || prev < 0 || prev + 1 >= _obs.length) return false;
      var a = _obs[prev].end + 1;
      final b = _obs[prev + 1].start;
      if (fr != null &&
          fr.startFrame >= 0 &&
          a >= fr.startFrame &&
          b <= fr.endFrame) {
        final id = _tokenId[_obs[prev].p];
        if (id != null && id != 0) {
          while (a < b && argmax(a) == id) {
            a++;
          }
        }
      }
      return b - a >= minGapFrames(_frameMs) && gapBlank(a, b);
    }

    bool pausalVisit(_Visit v) {
      final iso = (_index.isolatedWordForms != null &&
              v.word < _index.isolatedWordForms!.length)
          ? _index.isolatedWordForms![v.word]
          : '';
      if (iso.isEmpty ||
          v.obsFrom < 0 ||
          v.obsTo <= v.obsFrom ||
          v.stepFrom == null ||
          v.stepTo == null) {
        return false;
      }
      return formed(heard(v)) == formed(iso) ||
          formed(_stripEdge(heard(v))) == formed(_stripEdge(iso));
    }

    bool residueClear(int at) {
      if (fr == null || fr.startFrame < 0) return true;
      final a = _obs[at].start;
      final b = _obs[at].end + 1;
      if (a < fr.startFrame || b > fr.endFrame) return true;
      for (var f = a; f < b; f++) {
        final id = argmax(f);
        if (id != 0 &&
            id - 1 < _inventory.length &&
            _residueConsonant.contains(_inventory[id - 1])) {
          return false;
        }
      }
      return true;
    }

    int? procliticCut(_Visit v) {
      if (!procliticOnset(v.word) ||
          v.obsFrom < 0 ||
          v.obsTo <= v.obsFrom ||
          v.stepFrom == null ||
          v.stepTo == null) {
        return null;
      }
      final heardRaw = heard(v);
      final tails = <String>[];
      final iso = (_index.isolatedWordForms != null &&
              v.word < _index.isolatedWordForms!.length)
          ? _index.isolatedWordForms![v.word]
          : '';
      for (final full in [
        _ref.substring(_words[v.word].start, _words[v.word].end),
        iso
      ]) {
        if (full.isNotEmpty &&
            'وفبكل'.contains(full[0]) &&
            formed(heardRaw) != formed(full)) {
          tails.add(full.substring(1));
        }
      }
      for (final tail in tails) {
        final stem = (tail.isNotEmpty && _vowelSet.contains(tail[0]))
            ? tail.substring(1)
            : tail;
        final wantTail = formed(tail);
        final wantStem = formed(stem);
        if (wantStem.isEmpty) continue;
        for (var i = 0; i < heardRaw.length; i++) {
          final suf = formed(heardRaw.substring(i));
          if (suf != wantTail && suf != wantStem) continue;
          final keepsVowel =
              suf == wantTail && tail.isNotEmpty && _vowelSet.contains(tail[0]);
          if (keepsVowel && !residueClear(v.obsFrom + i)) return null;
          return v.obsFrom + i;
        }
      }
      return null;
    }

    for (final rightWord in visitWords) {
      if (rightWord < first ||
          _words[rightWord].end == _words[rightWord].start ||
          _ayahFirst[_ayahOf[rightWord]] == rightWord) {
        continue;
      }
      final prev = _prevWord(rightWord);
      if (prev < 0 ||
          _ayahOf[prev] != _ayahOf[rightWord] ||
          !waqfMarked(prev)) {
        continue;
      }
      final lefts = [
        for (final v in visits)
          if (v.word == prev && (complete(v) || pausalVisit(v))) v
      ];
      final rights = [
        for (final v in visits)
          if (v.word == rightWord && (complete(v) || procliticCut(v) != null)) v
      ];
      ({_Visit left, _Visit right})? best;
      for (final rightV in rights) {
        for (final left in lefts) {
          if (left.obsTo > rightV.obsFrom) continue;
          if (left.stepTo != null &&
              rightV.stepFrom != null &&
              rightV.stepFrom! < left.stepTo!) {
            continue;
          }
          if (best == null ||
              rightV.obsFrom < best.right.obsFrom ||
              (rightV.obsFrom == best.right.obsFrom &&
                  left.obsTo > best.left.obsTo)) {
            best = (left: left, right: rightV);
          }
        }
      }
      if (best == null) continue;
      final cut =
          complete(best.right) ? best.right.obsFrom : procliticCut(best.right)!;
      var pauseAt = best.left.obsTo - 1;
      while (pauseAt + 1 < cut && _waqfEdge.contains(_obs[pauseAt + 1].p)) {
        pauseAt++;
      }
      if (cut <= best.left.obsTo || !runEndPause(pauseAt)) continue;
      final raw = [
        for (var k = best.left.obsTo; k < cut; k++)
          if (!_obs[k].junk) _obs[k].p,
      ].join();
      final said = _stripEdge(raw);
      if (said.isEmpty || phraseSpan(said)) continue;
      final spelled = _lexical.surplusWord(rightWord, said);
      if (spelled == null) continue;
      final existing = issues[rightWord];
      if (existing != null && existing.cls != 'added_word') continue;
      issues[rightWord] = _Issue(
        cls: 'added_word',
        word: rightWord,
        last: rightWord,
        obsFrom: best.left.obsTo,
        obsTo: cut,
        observed: said,
        lexicon: true,
      );
    }

    final inspectSeams =
        _options.seamInsertion != null || _insertionEvidence.isNotEmpty;
    final seamPauses = <int>[0];
    final seamJunk = <int>[0];
    final seamUtterances = <({int from, int to})>[];
    var utteranceFrom = -1;
    if (_obs.isNotEmpty) {
      _seamExcisionCache.removeWhere((_, value) => value.until < _obs[0].start);
    }
    if (inspectSeams && fr != null && fr.startFrame >= 0) {
      for (var i = 0; i < _obs.length; i++) {
        seamPauses.add(seamPauses[i] + (runEndPause(i) ? 1 : 0));
        seamJunk.add(seamJunk[i] + (_obs[i].junk ? 1 : 0));
        if (seamPauses[i + 1] > seamPauses[i]) {
          if (utteranceFrom >= 0) {
            seamUtterances.add((from: utteranceFrom, to: i + 1));
          }
          utteranceFrom = i + 1;
        }
      }
    }
    mergeSort(
      seamUtterances,
      compare: (a, b) {
        final d = (b.to - b.from) - (a.to - a.from);
        return d != 0 ? d : a.from - b.from;
      },
    );

    if (inspectSeams && fr != null && fr.startFrame >= 0) {
      for (final w1 in visitWords) {
        if (w1 < first ||
            length(w1) == 0 ||
            _decided.contains(w1) ||
            (issues[w1]?.lexicon ?? false)) {
          continue;
        }
        final prev = _prevWord(w1);
        final w2 = _nextWord(w1);
        if (prev < 0 ||
            w2 >= _words.length ||
            _words[prev].surah != _words[w1].surah) {
          continue;
        }
        final innerAyah = _ayahOf[prev] == _ayahOf[w1];
        if (innerAyah ? !waqfMarked(prev) : _ayahFirst[_ayahOf[w1]] != w1) {
          continue;
        }
        final lefts = [
          for (final v in visits)
            if (v.word == prev && v.obsFrom >= 0 && v.obsTo > v.obsFrom) v
        ];
        final ends = [
          for (final v in visits)
            if (v.word == w2 && v.obsFrom >= 0 && v.obsTo > v.obsFrom) v
        ];
        _Issue? found;
        for (final left in lefts) {
          for (final end in ends) {
            if (found != null || left.obsTo > end.obsFrom) continue;
            final from = left.obsFrom;
            final to = end.obsTo;
            final f0 = _obs[from].start;
            final f1 = _obs[to - 1].end + 1;
            if (f0 < fr.startFrame || f1 > fr.endFrame) continue;
            if (innerAyah && seamPauses[end.obsFrom] == seamPauses[from]) {
              continue;
            }
            if (!seamUtterances
                .any((s) => s.from >= from && s.to <= end.obsFrom)) {
              continue;
            }
            final key = jsonEncode([
              w1,
              f0,
              f1,
              [
                for (var i = from; i < end.obsFrom; i++)
                  [_obs[i].p, _obs[i].start, _obs[i].end, _obs[i].junk]
              ],
            ]);
            final cached = _seamExcisionCache[key];
            if (cached != null) {
              if (cached.span != null) {
                found = _Issue(
                  cls: 'added_word',
                  word: w1,
                  last: w1,
                  obsFrom: from + cached.span!.from,
                  obsTo: from + cached.span!.to,
                  observed: cached.span!.said,
                  lexicon: true,
                );
              }
              continue;
            }
            final forms = <List<String>>[
              for (final wi in [prev, w1, w2])
                <String>{
                  if (_words[wi].end > _words[wi].start)
                    _ref.substring(_words[wi].start, _words[wi].end),
                  if (_index.isolatedWordForms != null &&
                      wi < _index.isolatedWordForms!.length &&
                      _index.isolatedWordForms![wi].isNotEmpty)
                    _index.isolatedWordForms![wi],
                }.toList(),
            ];
            for (final u in seamUtterances) {
              if (found != null) break;
              final a = u.from;
              final b = u.to;
              if (a < from || b > end.obsFrom) continue;
              if (seamJunk[b] != seamJunk[a]) continue;
              final said = _stripEdge(surplusNasal(sliceP(a, b)));
              if (said.isEmpty ||
                  _lexical.surplusWord(w1, said) == null ||
                  phraseSpan(said)) {
                continue;
              }
              if (_lexical.fragmentOfSeam(w1, said)) continue;
              final margins = excisedNeighbourMargins(
                fr,
                (p) => _tokenId[p] ?? 0,
                forms,
                f0,
                f1,
                (_obs[a].start, _obs[b - 1].end + 1),
              );
              if (margins == null || margins.any((m) => m < phraseSwitch)) {
                continue;
              }
              final preceding = _prevWord(prev);
              final prefixes = [
                for (final v in visits)
                  if (preceding >= 0 &&
                      v.word == preceding &&
                      _ayahOf[preceding] == _ayahOf[prev] &&
                      v.obsFrom >= 0 &&
                      v.obsTo <= left.obsFrom)
                    v,
              ];
              mergeSort(prefixes, compare: (x, y) => y.obsTo - x.obsTo);
              final prefix = prefixes.isNotEmpty ? prefixes.first : null;
              final candidate = SeamInsertionCandidate(
                word: w1,
                said: said,
                fromFrame: _obs[a].start,
                toFrame: _obs[b - 1].end + 1,
                seamFromFrame: f0,
                seamToFrame: f1,
                prefixFrame: prefix != null ? _obs[prefix.obsFrom].start : null,
              );
              final permitted = _options.seamInsertion != null
                  ? _options.seamInsertion!(candidate)
                  : (_insertionEvidence[_insertionKey(_words[w1], said,
                              candidate.fromFrame, candidate.toFrame)] ??
                          0.0) >
                      0.5;
              if (!permitted) continue;
              found = _Issue(
                  cls: 'added_word',
                  word: w1,
                  last: w1,
                  obsFrom: a,
                  obsTo: b,
                  observed: said,
                  lexicon: true);
              break;
            }
            _seamExcisionCache[key] = (
              until: f1,
              span: found != null
                  ? (
                      from: found.obsFrom - from,
                      to: found.obsTo - from,
                      said: found.observed!
                    )
                  : null,
            );
          }
        }
        if (found != null) issues[w1] = found;
      }
    }

    if (stepEdits.isNotEmpty) {
      mergeSort(stepEdits, compare: (a, b) => b.lo - a.lo);
      for (final e in stepEdits) {
        steps.replaceRange(e.lo, e.hi, e.path);
      }
    }

    if (_rankOmission && _trackerLocked) {
      for (final slot in visits) {
        final wi = slot.word;
        final fillers = _formulas[wi];
        if (fillers == null ||
            slot.obsFrom < 0 ||
            slot.obsTo <= slot.obsFrom ||
            slot.stepFrom == null) {
          continue;
        }
        if (wi < first || _decided.contains(wi)) continue;
        if (_cursor != wi && (_lockedAyah[_ayahOf[wi]]?.wordTo ?? -1) < wi) {
          continue;
        }
        _Visit? left;
        for (final v in visits) {
          if (v.word == wi - 1 &&
              v.obsTo <= slot.obsFrom &&
              counts(v) &&
              !_wrong(v)) {
            left = v;
            break;
          }
        }
        if (left == null) continue;
        _Visit? leadV;
        for (final v in visits) {
          if (v.word == wi - 2 &&
              v.obsTo <= left.obsFrom &&
              counts(v) &&
              !_wrong(v)) {
            leadV = v;
            break;
          }
        }
        if (leadV == null) continue;
        final from = slot.obsFrom;
        _Visit? nextV;
        for (final v in visits) {
          if (v.obsFrom >= slot.obsTo && v.word > wi) {
            nextV = v;
            break;
          }
        }
        final limit = nextV?.obsFrom ?? _obs.length;
        var to = slot.obsTo;
        while (to < limit && !_labelledPause(to - 1)) {
          to++;
        }
        if (!_labelledPause(to - 1)) continue;
        var anyJunk = false;
        for (var k = from; k < to; k++) {
          if (_obs[k].junk) {
            anyJunk = true;
            break;
          }
        }
        if (anyJunk) continue;
        final path = [
          for (var k = slot.stepFrom!; k < steps.length; k++)
            if (steps[k].hasObs && steps[k].obs >= from && steps[k].obs < to)
              steps[k],
        ];
        if (path.length != to - from ||
            path.any((s) =>
                (s.op != _StepKind.diag && s.op != _StepKind.ins) ||
                _index.wordAt(s.op == _StepKind.ins ? s.at : s.ref) != wi)) {
          continue;
        }
        final said = _stripEdge(sliceP(from, to));
        if (said.isEmpty) continue;
        List<String> phones(String s) {
          final st = _stripEdge(s);
          return collapseHeld([for (var i = 0; i < st.length; i++) st[i]]);
        }

        final written = _ref.substring(_words[wi].start, _words[wi].end);
        var best = spanLogP(phones(said), phones(written), _omissionChannel);
        String? alternative;
        for (final filler in fillers) {
          final score =
              spanLogP(phones(said), phones(filler), _omissionChannel);
          if (score > best) {
            best = score;
            alternative = filler;
          }
        }
        if (alternative == null) continue;
        candidates.add(_Issue(
            cls: 'wrong_word',
            word: wi,
            last: wi,
            obsFrom: from,
            obsTo: to,
            observed: said));
      }
    }

    for (final m in _maddNow(steps).flags) {
      if (issues.containsKey(m.word) || _decided.contains(m.word)) continue;
      final drop = _madd.drops[m.word]!;
      _Visit? visit;
      for (final v in visits) {
        if (v.word == m.word &&
            v.obsFrom >= 0 &&
            v.obsFrom <= m.consObs &&
            v.obsTo > m.consObs) {
          visit = v;
          break;
        }
      }
      issues[m.word] = _Issue(
        cls: 'wrong_word',
        word: m.word,
        last: m.word,
        obsFrom: visit?.obsFrom ?? m.consObs,
        obsTo: m.hamzaObs,
        observed: drop.alt,
        madd: true,
      );
      right.remove(m.word);
    }

    ({int from, int to})? closingSlot(int wi, int fallbackFrom) {
      if (_ayahLast[_ayahOf[wi]] != wi) return null;
      final ayah = _ayahOf[wi];
      final prev = _prevWord(wi);
      var anchored = -1;
      for (final v in visits) {
        if (v.word != prev || v.obsFrom < 0 || v.obsTo <= anchored) continue;
        if (visits.any((u) =>
            u.obsFrom >= 0 &&
            u.word > prev &&
            u.obsTo > 0 &&
            u.obsTo <= v.obsFrom)) {
          continue;
        }
        anchored = v.obsTo;
      }
      final start = anchored >= 0 ? anchored : fallbackFrom;
      if (start < 0 || start > _obs.length) return null;
      var limit = _obs.length;
      for (final v in visits) {
        if (v.obsFrom < start || _ayahOf[v.word] == ayah) continue;
        if (v.obsFrom < limit) limit = v.obsFrom;
      }
      if (limit <= start) return null;
      var to = -1;
      for (var i = start; i < limit; i++) {
        if (_pauseToken.contains(_obs[i].p)) {
          to = i;
          break;
        }
        if (i + 1 < _obs.length && runEndPause(i)) {
          to = i + 1;
          break;
        }
      }
      return to > start ? (from: start, to: to) : null;
    }

    List<String> slotText(int from, int to) => [
          for (var i = from; i < to; i++)
            if (!_obs[i].junk && !_pauseToken.contains(_obs[i].p)) _obs[i].p,
        ];

    bool mannerContradicts(int wi, List<String> phones) {
      final heardM = _lastManner(phones.join());
      final writtenM = _pausalManner(wi);
      return heardM != null && writtenM != null && heardM != writtenM;
    }

    for (final entry in issues.entries.toList()) {
      final wi = entry.key;
      final issue = entry.value;
      if (issue.phrase != null || issue.word != wi) continue;
      if (issue.cls != 'wrong_word' && issue.cls != 'omitted_word') continue;
      final slot = closingSlot(wi, issue.obsFrom);
      if (slot == null) continue;
      final phones = slotText(slot.from, slot.to);
      if (!mannerContradicts(wi, phones)) continue;
      if (issue.cls == 'wrong_word' && issue.last == wi) {
        issue.manner = true;
        continue;
      }
      if (issue.cls != 'omitted_word' || issue.word != wi) continue;
      final hasCons =
          phones.any((p) => consonants.contains(p) || _manner[p] == 'nasal');
      if (phones.length < 2 || !hasCons) continue;
      issues[wi] = _Issue(
        cls: 'wrong_word',
        word: wi,
        last: wi,
        obsFrom: slot.from,
        obsTo: slot.to,
        observed: phones.join(),
        stringPath: true,
        manner: true,
      );
    }

    return _JudgeResult(
      issues: issues,
      lexical: candidates,
      head: head,
      furthest: reached,
      steps: steps,
      right: right,
      bound: last.keys.toSet(),
      visits: [
        for (final v in visits)
          if (counts(v)) v
      ],
    );
  }

  bool _onset(List<_Step> steps, _Issue issue) {
    if (issue.phrase != null) return true;
    final next = _nextWord(issue.last);
    if (next >= _words.length) return false;
    var n = 0;
    for (final s in steps) {
      if (s.op == _StepKind.diag &&
          s.obs >= issue.obsTo &&
          _index.wordAt(s.ref) == next &&
          _ref[s.ref] == _obs[s.obs].p) {
        n++;
      }
    }
    return n >= math.min(_onsetCount, _words[next].end - _words[next].start);
  }

  bool _readOnPast(_Open o, List<_Visit> visits) {
    final c = _confirm;
    if (c is CheckerConfirmDelay && _nowMs - o.sinceMs < c.ms) return false;
    if (visits.isEmpty || visits.last.word <= o.issue.last) return false;
    final after = <int>{};
    for (final v in visits) {
      if (v.word <= o.issue.last ||
          v.obsFrom < 0 ||
          _obs[v.obsFrom].start * _frameMs < o.sinceMs ||
          _wrong(v)) {
        continue;
      }
      after.add(v.word);
    }
    return after.length >= 2 && _sureOf(o);
  }

  List<_Issue> _parallelCandidates(List<_Step> aligned) {
    final fr = _frames;
    if (fr == null || fr.startFrame < 0 || _parallels.isEmpty) return const [];
    var loW = 1 << 30;
    var hiW = -1;
    for (final s in aligned) {
      if (s.op == _StepKind.diag) {
        final wi = _index.wordAt(s.ref);
        if (wi < loW) loW = wi;
        if (wi > hiW) hiW = wi;
      }
    }
    if (hiW < loW) return const [];
    List<int> ids(String s) =>
        [for (var i = 0; i < s.length; i++) _tokenId[s[i]] ?? 0];

    ({int from, int to})? covered(int start, int length) {
      final w0 = _words[start].start;
      final w1 = _words[start + length - 1].end;
      final entry = start;
      final exit = start + length - 1;
      var from = -1;
      var to = -1;
      var entryDiag = false;
      var exitDiag = false;
      var run = false;
      void reset() {
        from = -1;
        to = -1;
        entryDiag = false;
        exitDiag = false;
        run = false;
      }

      for (final s in aligned) {
        if (s.op == _StepKind.jump || s.op == _StepKind.lead) {
          if (exitDiag) break;
          reset();
          continue;
        }
        final refAt = s.op == _StepKind.ins ? s.at : s.ref;
        if (refAt < w0 || refAt >= w1) {
          if (exitDiag) break;
          if (run) reset();
          continue;
        }
        run = true;
        final wi = _index.wordAt(math.min(refAt, w1 - 1));
        if (s.op == _StepKind.diag && wi == entry) entryDiag = true;
        if (s.op == _StepKind.diag && wi == exit) exitDiag = true;
        if (s.hasObs && entryDiag) {
          if (from < 0) from = s.obs;
          to = s.obs + 1;
        }
      }
      return entryDiag && exitDiag && to > from ? (from: from, to: to) : null;
    }

    String collapse(String t) =>
        collapseHeld([for (var i = 0; i < t.length; i++) t[i]]).join();

    double switchedClarity(ParallelPath path, ({int from, int to}) span) {
      final heard = _obs.sublist(span.from, span.to);
      final said = [for (final p in heard) p.p].join();
      final wCol = collapse(path.written);
      final aCol = collapse(path.alt);
      final sCol = collapse(said);
      final off = <int>{
        for (final o in edit_align.align(path.written, said))
          if (o.op == edit_align.AlignOpKind.sub ||
              o.op == edit_align.AlignOpKind.ins)
            o.obsAt,
      };
      final on = <double>[
        for (final o in edit_align.align(path.alt, said))
          if (o.op == edit_align.AlignOpKind.match && off.contains(o.obsAt))
            heard[o.obsAt].conf,
      ];
      if (on.isNotEmpty) {
        var sum = 0.0;
        for (final c in on) {
          sum += c;
        }
        return sum / on.length;
      }
      int edits(String a, String b) => edit_align
          .align(a, b)
          .where((o) => o.op != edit_align.AlignOpKind.match)
          .length;
      return edits(aCol, sCol) < edits(wCol, sCol) ? 1.0 : 0.0;
    }

    final out = <_Issue>[];
    final taken = <int>{};
    for (var w = loW; w <= hiW; w++) {
      final paths = _parallels[w];
      if (paths == null || taken.contains(w) || _decided.contains(w)) continue;
      ({
        ParallelPath path,
        ({int from, int to}) span,
        double margin,
        double need
      })? best;
      for (final path in paths) {
        final span = covered(path.start, 4);
        if (span == null) continue;
        final f0 = _obs[span.from].start;
        final f1 = _obs[span.to - 1].end + 1;
        if (f1 - f0 < 4 || f0 < fr.startFrame || f1 > fr.endFrame) continue;
        final altNll = fr.nll(ids(collapse(path.alt)), f0, f1);
        if (!altNll.isFinite) continue;
        var speech = 0.0;
        var heardN = 0;
        final blankOwns = math.log(0.5);
        for (var f = f0; f < f1; f++) {
          final row = fr.row(f);
          if (row[0] >= blankOwns) continue;
          var top = row[1];
          for (var i = 2; i < row.length; i++) {
            if (row[i] > top) top = row[i];
          }
          speech += math.exp(top);
          heardN++;
        }
        if (heardN < 4 || speech / heardN < phrasePeak) continue;
        final margin = fr.nll(ids(collapse(path.written)), f0, f1) - altNll;
        final need = switchedClarity(path, span) < _unsure
            ? 2.0 * _supportMargin
            : phraseSwitch;
        if (!(margin >= need) || (best != null && margin <= best.margin)) {
          continue;
        }
        best = (path: path, span: span, margin: margin, need: need);
      }
      if (best == null) continue;
      taken.add(w);
      out.add(_Issue(
        cls: 'wrong_word',
        word: w,
        last: w,
        obsFrom: best.span.from,
        obsTo: best.span.to,
        observed: best.path.altWord,
        supportRange: (best.span.from, best.span.to),
        phrase: _PhraseSpec(
            written: best.path.written, alt: best.path.alt, need: best.need),
      ));
    }
    return out;
  }

  void _evaluate(List<CheckerEvent> out, bool isFinal) {
    if (_watching.isNotEmpty &&
        (isFinal || (_cursor >= 0 && !_spanStillOpen(_cursor)))) {
      _resolveWatching();
      _releaseFrozen(out, false);
    }
    if (_anchor == null || _obs.isEmpty) return;
    _setWindow();
    _steps = _align();
    final judged = _judge(_steps);
    final beforeGap = _pendingGap;
    _noteLock();
    final issues = judged?.issues ?? <int, _Issue>{};
    if (beforeGap != null &&
        (_pendingGap == null ||
            beforeGap.left != _pendingGap!.left ||
            beforeGap.right != _pendingGap!.right)) {
      _closeGap(out, issues, beforeGap.left, beforeGap.right, true);
    }
    if (_pendingGap != null) {
      _closeGap(out, issues, _pendingGap!.left, _pendingGap!.right, isFinal);
    }
    _keepLedger(issues);

    final bound = judged?.bound ?? const <int>{};
    if (_ledgerSpans.isNotEmpty) {
      for (final entry in issues.entries.toList()) {
        final wi = entry.key;
        final issue = entry.value;
        if (issue.cls != 'skipped_passage' || _ledgerSpans.containsKey(wi)) {
          continue;
        }
        for (final last in _ledgerSpans.values) {
          if (issue.word <= last) continue;
          var same = true;
          for (var w = last + 1; w < issue.word; w++) {
            if (_words[w].end == _words[w].start) continue;
            if (!bound.contains(w) || !_copyText.contains(w)) {
              same = false;
              break;
            }
          }
          if (same) {
            issues.remove(wi);
            break;
          }
        }
      }
    }
    if (judged == null && issues.isEmpty) return;
    if (judged != null) _steps = judged.steps;
    final head = judged?.head ?? _cursor;
    final reached = judged?.furthest ?? _cursor;
    final right = judged?.right ?? <int>{};

    if (judged != null) {
      for (final candidate in judged.lexical) {
        if (_supported(candidate, true) == true) {
          issues[candidate.word] = candidate;
          right.remove(candidate.word);
        }
      }
    }
    for (final candidate in _parallelCandidates(_steps)) {
      _Issue? existing;
      for (final i in issues.values) {
        if (i.word <= candidate.word && candidate.word <= i.last) {
          existing = i;
          break;
        }
      }
      if (existing != null &&
          !(existing.cls == 'omitted_word' &&
              existing.word == candidate.word &&
              existing.last == candidate.word)) {
        continue;
      }
      if (_supported(candidate, true) != true) continue;
      issues[candidate.word] = candidate;
      right.remove(candidate.word);
    }

    if (judged != null) {
      final visitSpans = [
        for (final v in judged.visits) SwapTailSpan(v.obsFrom, v.obsTo)
      ];
      for (final entry in issues.entries.toList()) {
        final wi = entry.key;
        final added = entry.value;
        if (added.cls != 'added_word' ||
            added.lexicon ||
            _decided.contains(wi)) {
          continue;
        }
        final wrong = issues[_prevWord(wi)];
        if (wrong == null || wrong.cls != 'wrong_word') continue;
        final location = _toRef(wrong.word);
        CheckerEvent? confirmed;
        if (_decided.contains(wrong.word)) {
          for (final e in _emitted) {
            if (e.state == 'confirmed' &&
                e.errorClass == 'wrong_word' &&
                e.location == location) {
              confirmed = e;
              break;
            }
          }
        }
        if (_decided.contains(wrong.word) && confirmed == null) continue;
        final union = swapTailUnion(
          SwapTailAccusation(
            cls: wrong.cls,
            word: wrong.word,
            last: wrong.last,
            obsFrom: wrong.obsFrom,
            obsTo: wrong.obsTo,
            lexicon: wrong.lexicon,
          ),
          SwapTailAccusation(
            cls: added.cls,
            word: added.word,
            last: added.last,
            obsFrom: added.obsFrom,
            obsTo: added.obsTo,
            lexicon: added.lexicon,
          ),
          nextWord: _nextWord,
          visits: visitSpans,
          labelledPause: _labelledPause,
          heard: (f, t) => _heardSpan(wrong.copyWith(obsFrom: f, obsTo: t)),
          spellsWord: _lexical.surplusWord,
        );
        if (union == null) continue;
        issues[wrong.word] = wrong.copyWith(heardUnion: union);
        issues.remove(wi);
        if (confirmed != null) confirmed.observed = union.observed;
      }
    }

    issues.removeWhere((wi, _) => wi >= _words.length);
    _furthest = math.max(_furthest, reached);

    for (final entry in _open.entries.toList()) {
      final wi = entry.key;
      final o = entry.value;
      final now = issues[wi];
      if (now == null) {
        if (_heldSlot(wi) && wi < _anchor!) {
          _freezeSlot(wi, o);
          continue;
        }
        _open.remove(wi);
        out.add(_event(o, 'resolved'));
        _ledgerSpans.remove(wi);
      } else {
        final moved = now.cls != o.issue.cls;
        o.issue = now;
        if (moved) out.add(_event(o, 'suspected'));
      }
    }

    for (final entry in issues.entries) {
      final wi = entry.key;
      final issue = entry.value;
      if (_open.containsKey(wi) || _decided.contains(wi)) continue;
      if (issue.cls == 'skipped_passage' &&
          _overlapsConfirmedSkip(issue.word, issue.last)) {
        continue;
      }
      final o = _Open(
        id: '${_words[wi].surah}:${_words[wi].ayah}:${_words[wi].word}#${++_seq}',
        issue: issue,
        sinceMs: _nowMs,
        occurrence: _occurrencesOn ? _occurrence : null,
      );
      _open[wi] = o;
      out.add(_event(o, 'suspected'));
    }

    for (final o in _open.values.toList()) {
      final issue = o.issue;
      final omission =
          issue.cls == 'omitted_word' || issue.cls == 'skipped_passage';
      final followed = issue.pairOnset || _onset(_steps, issue);
      final past = head != issue.word || (issue.pairOnset && isFinal);
      final bool confirmReady;
      final c = _confirm;
      if (c is CheckerConfirmNextWord) {
        confirmReady = true;
      } else {
        final delayMs = (c as CheckerConfirmDelay).ms;
        confirmReady = _nowMs - o.sinceMs >= delayMs ||
            (isFinal &&
                _declared &&
                (!_latched || _policy.finaliseFree) &&
                right.any((wi) => wi > issue.last));
      }
      final due = omission
          ? isFinal || _ayahOf[reached] >= _ayahOf[issue.last] + 2
          : past && followed && confirmReady;
      if (_heldSlot(issue.word)) continue;
      if (due) {
        _decide(o, out);
      } else if (isFinal) {
        _decide(o, out, 'uncertain');
      } else if (omission &&
          _omissionDue &&
          !o.due &&
          _declared &&
          !_latched &&
          judged != null &&
          _readOnPast(o, judged.visits)) {
        o.due = true;
        out.add(_event(o, 'suspected'));
      }
    }

    if (_latched && _passage != null) {
      _passage!.from = math.max(
          _passage!.from, _ayahFirst[math.max(0, _ayahOf[_anchor!] - 1)]);
      _passage!.to = math.max(_passage!.to, math.max(_furthest, _anchor!));
    }
    if (!isFinal && _obs.length > _maxWindow) _commit(_steps, out);
  }

  void _commit(List<_Step> steps, List<CheckerEvent> out) {
    final limit = _obs.length - _keep;
    var cut = -1;
    var at = -1;
    for (var k = 0; k < steps.length; k++) {
      final s = steps[k];
      if (s.op != _StepKind.diag || s.obs >= limit) continue;
      final next = k + 1 < steps.length ? steps[k + 1] : null;
      if (_wordStarts.contains(s.ref + 1) &&
          next != null &&
          next.op == _StepKind.diag &&
          next.ref == s.ref + 1) {
        cut = s.obs + 1;
        at = s.ref + 1;
      }
    }
    if (cut < 0) return;
    final floor = _obs[cut].start;
    for (final b in _maddNow(steps).baseline) {
      if (b.frame < floor && !_pastMadd.any((p) => p.frame == b.frame)) {
        _pastMadd.add(b);
      }
    }
    final word = _index.wordAt(at);
    for (final o in _open.values.toList()) {
      if (o.issue.word < word && _heldSlot(o.issue.word)) {
        _freezeSlot(o.issue.word, o);
      }
    }
    for (final o in _open.values.toList()) {
      if (o.issue.word < word && !_heldSlot(o.issue.word)) _decide(o, out);
    }
    for (final o in _open.values) {
      final range = o.issue.supportRange;
      final union = o.issue.heardUnion;
      o.issue = o.issue.copyWith(
        obsFrom: math.max(0, o.issue.obsFrom - cut),
        obsTo: math.max(0, o.issue.obsTo - cut),
        heardUnion: union != null
            ? (
                obsFrom: math.max(0, union.obsFrom - cut),
                obsTo: math.max(0, union.obsTo - cut),
                observed: union.observed,
              )
            : null,
        supportRange: range != null
            ? (math.max(0, range.$1 - cut), math.max(0, range.$2 - cut))
            : null,
      );
    }
    _obs = _obs.sublist(cut);
    _anchor = word;
    _lead = 0;
    _fromLock = false;
  }

  int? _track(List<EngineEvent> events, List<CheckerEvent> out) {
    int? next;
    for (final e in events) {
      if (e is! PositionEvent) continue;
      if (e.relocated != null) {
        _trackerLocked = true;
        final from = _wordIndex(e.relocated!.from);
        final to = _wordIndex(e.relocated!.to);
        _resolveWatching();
        if (from >= 0 && to >= 0 && from != to) {
          _rebase(from, to, out);
        } else {
          _releaseFrozen(out, false);
        }
        continue;
      }
      if (e.state == 'locked' && e.observed.isNotEmpty) {
        _cursor = _wordIndex(e.observed.first.word);
        if (e.spanHold) {
          _noteSpan(_cursor);
          _noteSpan(_wordIndex(e.observed.first.spanStart));
        }
      }
      if (e.holdStart) {
        final skip = _slotWords();
        _resolveWatching();
        _releaseFrozen(out, false);
        _sealOpen(out, skip);
      }
      if (e.state != 'locked') {
        _trackerLocked = false;
        if (_latched && _passage != null) {
          _passage = null;
          _declared = false;
        }
        if (_declared) continue;
        if (_anchor != null) _dropAnchor(out);
        next = null;
        continue;
      }
      _trackerLocked = true;
      final start = _wordIndex(e.observed.first.spanStart);
      final end = _wordIndex(e.observed.first.word);
      if (_latched && _passage == null) {
        _passage = _PassageRange(start, end);
        _declared = true;
        next = start;
        continue;
      }
      if (_declared) {
        if (end - start + 1 < _jumpWords ||
            !_offPassage(start) ||
            !_offPassage(end) ||
            _fitsPassage(start, end)) {
          continue;
        }
        if (_latched) {
          _passage = _PassageRange(start, end);
        } else {
          _declared = false;
        }
        if (_anchor != null) _dropAnchor(out);
        next = start;
        continue;
      }
      if (_passage != null && !_offPassage(end)) {
        _declared = true;
        if (_anchor != null) _dropAnchor(out);
        next = start;
        continue;
      }
      if (_anchor == null) {
        next ??= start;
      } else if (_words[end].start < _lo || _words[end].start >= _hi) {
        _dropAnchor(out);
        next = start;
      }
    }
    return next;
  }

  void _newOccurrencePass(int from) {
    var again = false;
    for (final wi in _decided.toList()) {
      if (wi >= from) {
        _decided.remove(wi);
        again = true;
      }
    }
    if (!again) return;
    _occurrence++;
    for (var i = _confirmedSkips.length - 1; i >= 0; i--) {
      if (_confirmedSkips[i].last >= from) _confirmedSkips.removeAt(i);
    }
    for (final a in _ledgerDone.toList()) {
      if (a >= _ayahOf[from]) _ledgerDone.remove(a);
    }
  }

  void _measureDurations() {
    final dur = _durations;
    final aux = _index.aux;
    if (dur == null || !_heads.hasTiming || aux == null) return;
    for (final s in _steps) {
      if (s.op != _StepKind.diag ||
          s.obs + 1 >= _obs.length ||
          _ref[s.ref] != _obs[s.obs].p) {
        continue;
      }
      final p = _ref[s.ref];
      final token = _tokenId[p];
      if (token == null || token == 0) continue;
      final from = 2 * _obs[s.obs].start;
      final to = 2 * _obs[s.obs + 1].start;
      DurationKind? kind;
      if ('aiu'.contains(p) && aux.madd[s.ref] == '0') {
        kind = DurationKind.short;
      } else if ('AIU'.contains(p) && aux.madd[s.ref] != '0') {
        kind = DurationKind.madd;
      } else if (aux.gem[s.ref] == '1') {
        kind = DurationKind.gem;
      }
      if (kind != null) {
        dur.add(DurationSite(
          kind: kind,
          ref: s.ref,
          token: token,
          from: from,
          to: to,
          maddClass:
              kind == DurationKind.madd ? int.tryParse(aux.madd[s.ref]) : null,
        ));
      }
    }
    dur.flush();
  }

  void _anchorOn(int? next, List<EngineEvent> events) {
    if (_anchor == null && next == null && _declared && _obs.isNotEmpty) {
      _anchor = _passage!.from;
      _lead = _obs.length;
      _fromLock = false;
      _furthest = -1;
    } else if (_anchor == null && next != null) {
      if (_occurrencesOn) _newOccurrencePass(next);
      _anchor = next;
      PositionEvent? lastPos;
      for (final e in events) {
        if (e is PositionEvent) lastPos = e;
      }
      final end = lastPos!.observed.first.word;
      final endWord = _wordIndex(end);
      final span = _words[endWord].end - _words[next].start;
      _lead = math.max(0, _obs.length - span - 4);
      _fromLock = true;
      _furthest = _v3 ? math.max(next, endWord) : -1;
    }
  }

  /// Processes one evidence chunk paired with the [PositionEvent]s returned by [Tracker].
  List<CheckerEvent> push(PhonemeEvidence evidence, List<EngineEvent> events) {
    var ev = evidence;
    if (_boundaryToken != null) {
      final split = splitBoundaries(ev, _boundaryToken);
      ev = split.evidence;
      if (split.boundaries.isNotEmpty) {
        _boundaryFrames = [..._boundaryFrames, ...split.boundaries];
        if (_boundaryFrames.length > 512) {
          _boundaryFrames =
              _boundaryFrames.sublist(_boundaryFrames.length - 512);
        }
      }
    }
    if (ev.heads != null) _heads.append(ev.heads!);
    for (final p in ev.phonemes) {
      final seams = p.seamInsertions;
      if (seams == null) continue;
      for (final m in seams) {
        if (m.marginal.isFinite &&
            m.marginal >= 0.0 &&
            m.marginal <= 1.0 &&
            m.toFrame > m.fromFrame) {
          final key = _insertionKey(m.word, m.observed, m.fromFrame, m.toFrame);
          _insertionEvidence[key] =
              math.max(_insertionEvidence[key] ?? 0.0, m.marginal);
        }
      }
    }
    final out = <CheckerEvent>[];
    _frameMs = ev.frameMs;
    if (_frames != null && ev.posteriors != null) {
      _frames.append(ev.posteriors!);
    }
    final next = _track(events, out);
    final before = _obs.length;
    for (final p in ev.phonemes) {
      _obs.add(_Heard(p.p, p.start, p.end, p.conf));
    }
    _chunkFrom = before;
    _markPhrases(before);
    if (_obs.isNotEmpty) {
      _nowMs = math.max(_nowMs, (_obs.last.end + 1) * _frameMs);
    }
    _anchorOn(next, events);
    if (_anchor == null) {
      if (_obs.length > _history) _obs = _obs.sublist(_obs.length - _history);
    } else {
      _evaluate(out, false);
      _measureDurations();
    }
    if (_frames != null && _obs.isNotEmpty) {
      final floor = _ledgerFloor();
      final dropAt =
          floor == null ? _obs[0].start : math.min(_obs[0].start, floor);
      _frames.dropBefore(dropAt);
      if (_heads.hasAny) _heads.dropBefore(dropAt);
    }
    return out;
  }

  /// Finalizes all open suspicions when the recitation session ends.
  List<CheckerEvent> end([List<EngineEvent> events = const []]) {
    final out = <CheckerEvent>[];
    final next = _track(events, out);
    _anchorOn(next, events);
    _evaluate(out, true);
    return out;
  }

  /// Confirmed mistakes (plus resolved ones if `policy.countResolved` is enabled).
  List<CheckerEvent> mistakes() => [
        for (final e in _emitted)
          if (e.state == 'confirmed' ||
              (_policy.countResolved && e.state == 'resolved'))
            e,
      ];

  /// Tilawa-v2: speaker-rate-normalized madd/gemination duration ratios measured so far.
  List<DurationRatio> durations() => _durations?.all() ?? const [];
}
