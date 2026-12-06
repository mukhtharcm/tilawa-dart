// Faithful Dart port of `@tilawa/core` `src/engine/tracker.ts` (v2.1.0, engine 9ac9e4a0).
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:collection/collection.dart' show mergeSort;

import 'align.dart';
import 'ctc.dart';
import 'events.dart';
import 'evidence.dart';
import 'fuzzy.dart';
import 'gap_decode.dart';
import 'hypotheses.dart';
import 'local.dart';
import 'multihead.dart';
import 'parallel_phrases.dart';
import 'reference.dart';
import 'slot_spans.dart';

const int trackerAcquireMs = 1000;
const double misfitMaxCost = 0.35;
const double commitMinSeparation = 1.0;
const double commitSeparationScale = 30.0;

const double _maxBasmalaPer = 0.25;
const double _maxPriorBonus = unitCost / 2.0;
const double _natsPerEdit = 3.0;
const double _minListed = 0.5;
const int _maxHistory = 96;
const double _weakCost = 0.3;
const int _lookback = 6;
const int _window = 48;
const int _lostAfter = 24;
const int _nearAyahs = 2;
const int _leadAyahs = _nearAyahs;
const int _weakLag = 8;
const int _confirm = 3;
const double _confirmCost = 0.34;
const int _declaredMin = 5;
const int _fitReach = 2 * _window;
const double _distinct = unitCost / 2.0;
const int _heldRival = -2;
const int _advanceMatches = 2;
const int _confirmConsonants = _advanceMatches;
const int _rivalMatches = 2 * _confirmConsonants;
const double _breathConfidence = 0.6;
const double _fatihaBonus = 2.0 * unitCost;
const double _phraseMaxCost = 0.3;
const double _phraseLocalCost = 0.25;
const int _heardMax = 64;
const int _phrasePrefix = 12;
const int _restartPrefix = 6;
const int _minRepeat = 8;
const int _maxRepeat = 40;
const double _repeatMaxCost = 0.15;

final RegExp _writtenMarksRe = RegExp(r'[\u0640\u0653\u06D6-\u06ED]');

int _ayahCompare(int s1, int a1, int s2, int a2) =>
    s1 != s2 ? s1 - s2 : a1 - a2;
int _refOrder(WordRef a, WordRef b) {
  final c = _ayahCompare(a.surah, a.ayah, b.surah, b.ayah);
  return c != 0 ? c : a.word - b.word;
}

double commitMargin(
  int n, [
  double minSeparation = commitMinSeparation,
  double separationScale = commitSeparationScale,
]) =>
    math.max(minSeparation, separationScale / math.max(1, n));

class IssueDropFit {
  final int n;
  final double unedited;
  final double edited;
  final double gain;
  final double margin;
  final bool explains;

  const IssueDropFit({
    required this.n,
    required this.unedited,
    required this.edited,
    required this.gain,
    required this.margin,
    required this.explains,
  });
}

int? anchorFitCost(String reference, String heard) {
  if (reference.isEmpty || heard.isEmpty) return null;
  final fit = alignSubstring(
      reference, 0, reference.length, heard, (offset) => offset == 0,
      strictStart: true);
  return fit?.cost;
}

IssueDropFit? issueDropFit(
  String written,
  String edited,
  String heard, {
  double maxCost = misfitMaxCost,
  double minSeparation = commitMinSeparation,
  double separationScale = commitSeparationScale,
}) {
  final uneditedCost = anchorFitCost(written, heard);
  final editedCost = anchorFitCost(edited, heard);
  if (uneditedCost == null || editedCost == null) return null;
  final n = heard.length;
  final gain = (uneditedCost - editedCost) / unitCost;
  final margin = commitMargin(n, minSeparation, separationScale);
  final unedited = uneditedCost / unitCost / n;
  final editedPer = editedCost / unitCost / n;
  return IssueDropFit(
    n: n,
    unedited: unedited,
    edited: editedPer,
    gain: gain,
    margin: margin,
    explains: gain >= margin && editedPer < maxCost,
  );
}

IssueDropFit? insertionDropFit(
  String reference,
  String heard,
  String kept, {
  double maxCost = misfitMaxCost,
  double minSeparation = commitMinSeparation,
  double separationScale = commitSeparationScale,
}) {
  if (reference.isEmpty || heard.isEmpty || kept.isEmpty) return null;
  final uneditedCost = anchorFitCost(reference, heard);
  final editedCost = anchorFitCost(reference, kept);
  if (uneditedCost == null || editedCost == null) return null;
  final n = heard.length;
  final gain = (uneditedCost - editedCost) / unitCost;
  final margin = commitMargin(n, minSeparation, separationScale);
  final unedited = uneditedCost / unitCost / n;
  final editedPer = editedCost / unitCost / n;
  return IssueDropFit(
    n: n,
    unedited: unedited,
    edited: editedPer,
    gain: gain,
    margin: margin,
    explains: gain >= margin && editedPer < maxCost,
  );
}

class DestinationWord {
  final String destination;
  final String heard;
  const DestinationWord(this.destination, this.heard);
}

({int count, double total})? relocationSupport(
  List<String> anchorWords,
  List<DestinationWord> heard, [
  double minSeparation = commitMinSeparation,
  double separationScale = commitSeparationScale,
]) {
  final words = heard
      .where((h) => h.heard.isNotEmpty && h.destination.isNotEmpty)
      .toList();
  if (words.isEmpty || anchorWords.isEmpty) return null;
  ({int count, double total})? best;
  for (var ins = 0; ins < words.length; ins++) {
    var ai = 0;
    var total = 0.0;
    var count = 0;
    var placed = true;
    for (var i = 0; i < words.length; i++) {
      final h = words[i];
      final dest = anchorFitCost(h.destination, h.heard);
      int? hyp;
      if (i == ins) {
        var c = 0;
        for (var k = 0; k < h.heard.length; k++) {
          c += insertionCost('', 0, h.heard[k]);
        }
        hyp = c;
      } else if (ai < anchorWords.length) {
        hyp = anchorFitCost(anchorWords[ai], h.heard);
        ai++;
      }
      if (dest == null || hyp == null) {
        placed = false;
        break;
      }
      final gain = (hyp - dest) / unitCost;
      final margin =
          commitMargin(h.heard.length, minSeparation, separationScale);
      if (gain >= margin || (dest == 0 && gain >= minSeparation)) count++;
      total += hyp;
    }
    if (placed && (best == null || total < best.total)) {
      best = (count: count, total: total);
    }
  }
  return best;
}

/// Strips posteriors from listener evidence before feeding the tracker.
PhonemeEvidence trackerInput(PhonemeEvidence evidence) =>
    evidence.copyWith(clearPosteriors: true);

class TrackerPrior {
  final int surah;
  final int ayah;
  final double weight;
  const TrackerPrior(
      {required this.surah, required this.ayah, required this.weight});
}

class TrackerPriorRange {
  final List<({AyahRef from, AyahRef to})> ranges;
  final double weight;
  const TrackerPriorRange({required this.ranges, required this.weight});
}

class TrackerRefinements {
  final bool declaredStart;
  final bool declaredLeadIn;
  final bool declaredMove;
  final bool noLostBeforeLock;
  final bool consonantConfirm;
  final bool rivalHold;
  final bool passageWindow;
  final bool restartNoEntry;

  const TrackerRefinements({
    this.declaredStart = true,
    this.declaredLeadIn = true,
    this.declaredMove = true,
    this.noLostBeforeLock = true,
    this.consonantConfirm = true,
    this.rivalHold = true,
    this.passageWindow = true,
    this.restartNoEntry = true,
  });
}

class TrackerOptions {
  final String mode; // 'free' | 'memorization'
  final int maxGramOccurrences;
  final int maxCandidates;
  final double maxPer;
  final double maxCost;
  final int minPhonemes;
  final int minWords;
  final double minSeparation;
  final double separationScale;
  final double minLockConfidence;
  final TrackerPrior? prior;
  final TrackerPriorRange? priorRange;
  final ({WordRef from, WordRef to})? passage;
  final int jumpPhonemes;
  final List<Phrase>? phrases;
  final int? acquireMs;
  final bool? hypothesesEnabled;
  final HypothesisOptions? hypothesisOptions;
  final double boundaryCost;
  final TrackerRefinements refinements;

  const TrackerOptions({
    this.mode = 'free',
    this.maxGramOccurrences = 5000,
    this.maxCandidates = 64,
    this.maxPer = 0.35,
    this.maxCost = misfitMaxCost,
    this.minPhonemes = 10,
    this.minWords = 2,
    this.minSeparation = commitMinSeparation,
    this.separationScale = commitSeparationScale,
    this.minLockConfidence = 0.08,
    this.prior,
    this.priorRange,
    this.passage,
    this.jumpPhonemes = 8,
    this.phrases,
    this.acquireMs,
    this.hypothesesEnabled,
    this.hypothesisOptions,
    this.boundaryCost = unitCost / 4.0,
    this.refinements = const TrackerRefinements(),
  });
}

final Expando<Int32List> _openingsByText = Expando<Int32List>('ayahOpenings');

Int32List _ayahOpenings(ReferenceIndex index) {
  final hit = _openingsByText[index];
  if (hit != null) return hit;
  final openings = <({int offset, String text})>[];
  ReferenceWord? last;
  for (final w in index.words) {
    if (w.end <= w.start ||
        (last != null && last.surah == w.surah && last.ayah == w.ayah)) {
      continue;
    }
    last = w;
    final end = math.min(index.phonemes.length, w.start + _fitReach);
    openings
        .add((offset: w.start, text: index.phonemes.substring(w.start, end)));
  }
  mergeSort(openings, compare: (a, b) {
    final c = a.text.compareTo(b.text);
    return c != 0 ? c : a.offset - b.offset;
  });
  final arr = Int32List(openings.length);
  for (var i = 0; i < openings.length; i++) {
    arr[i] = openings[i].offset;
  }
  _openingsByText[index] = arr;
  return arr;
}

class _Match {
  final int offset;
  final int length;
  final double cost;
  final double per;
  final int votes;
  final List<AlignmentOp> path;
  final bool basmala;
  final double? decodedCost;
  final int? prefixEnd;
  final double? prefixCost;

  const _Match({
    required this.offset,
    required this.length,
    required this.cost,
    required this.per,
    required this.votes,
    required this.path,
    this.basmala = false,
    this.decodedCost,
    this.prefixEnd,
    this.prefixCost,
  });

  _Match copyWith({
    double? cost,
    double? decodedCost,
    bool? basmala,
    int? prefixEnd,
    double? prefixCost,
    List<AlignmentOp>? path,
  }) =>
      _Match(
        offset: offset,
        length: length,
        cost: cost ?? this.cost,
        per: per,
        votes: votes,
        path: path ?? this.path,
        basmala: basmala ?? this.basmala,
        decodedCost: decodedCost ?? this.decodedCost,
        prefixEnd: prefixEnd ?? this.prefixEnd,
        prefixCost: prefixCost ?? this.prefixCost,
      );
}

class _Twin {
  final SlotSpan span;
  final int memberStart;
  final int endPhone;
  String buf = '';
  _Twin(this.span, this.memberStart, this.endPhone);
}

class _Excursion {
  final int home;
  final int dest;
  final int length;
  final int entry;
  String phones = '';
  bool trimmed = false;
  _Excursion(this.home, this.dest, this.length, this.entry);
}

class _OnsetFits {
  final int cut;
  final GrowingFit declared;
  final List<GrowingFit> phrases;
  final Map<int, GrowingFit> rivals = {};
  bool? other;

  _OnsetFits(
      {required this.cut, required this.declared, required this.phrases});
}

class _OpeningContest {
  final _OnsetFits fits;
  String text;
  final List<({int start, int end, double conf})> frames;
  int shows;
  final Set<int> lit = {};
  bool held = false;

  _OpeningContest({
    required this.fits,
    required this.text,
    required this.frames,
    required this.shows,
  });
}

typedef _HeardAt = ({int start, int end, double conf})? Function(int at);

/// Tilawa v2 streaming Quran recitation tracker.
class Tracker {
  final ReferenceIndex index;
  final TrackerOptions options;

  late final bool _memorization;
  late final ({int from, int to})? _passage;
  late final bool _declaredStart;
  late final bool _declaredLeadIn;
  late final bool _declaredMove;
  late final bool _noLostBeforeLock;
  late final bool _consonantConfirm;
  late final bool _rivalHold;
  late final bool _passageWindow;
  late final bool _restartNoEntry;
  late final ({int from, int to, ({int from, int to}) phonemes})? _bounds;

  late final Set<int> _wordStarts;
  late final int _fatihaStart;
  late final String _basmala;
  late final int _fatihaAyah2;
  late final int _fatihaRabbi;

  late final Map<String, int> _tokenIds;
  late final String? _boundaryToken;
  late final int? _boundaryId;
  late final Hypotheses? _hyps;
  late final List<SlotSpan> _allSpans;
  late final List<Phrase> _phraseList;
  late final List<Phrase> _openingPhrases;
  late final int _longestPhrase;

  late final int _declaredOffset;
  late final int _declaredAyah;
  late final int _declaredFirst;
  late final int _declaredFloor;
  late final ({int from, int to})? _leadTail;
  late final List<int> _leadStarts;
  late final int _nearEnd;

  String _observed = '';
  List<double> _observedConf = [];
  final List<({int start, int end})> _observedFrames = [];
  List<int> _boundaryFrames = [];

  PosteriorFrames? _posteriors;
  bool _decodedOnly = false;
  bool _withPosteriors = false;
  int? _frameMs;
  int _lastFrame = 0;
  PositionEvent? _last;
  LocalSearch? _local;
  _Match? _lockedOn;
  PositionEvent? _lockEvent;
  bool _emittedSinceLock = false;
  bool _weak = false;
  ({_Match m, int held})? _pending;
  bool _reacquiring = false;
  PositionEvent? _holding;
  bool _everLocked = false;
  _Twin? _twin;
  _Excursion? _excursion;
  bool _arm = false;
  final Set<String> _twinSettled = {};

  int _heardEnd = -1;
  bool _breath = false;
  int _runWord = -1;
  bool _weakEntry = false;
  ({int word, String heard}) _wordHeard = (word: -1, heard: '');

  String _raw = '';
  List<double> _rawConf = [];
  int _onsetCut = 0;
  WordRef? _frozen;
  WordRef? _steady;
  final List<WordRef?> _expectedHistory = [];
  final List<double> _stepCosts = [];

  String _heard = '';
  List<double> _heardCost = [];
  List<LocalSearchSnapshot?> _heardState = [];
  int _phraseCut = 0;
  bool _surahStart = false;
  bool _basmalaHeard = false;
  bool _fatihaNext = false;
  ({WordRef from, int held})? _afterBasmala;
  bool _takbirHeard = false;
  bool _afterPhrase = false;
  int _pushes = 0;

  final Map<String, int> _phraseLeads = {};
  final Map<int, int> _sharedWords = {};

  List<DecodedPhoneme> _cell = [];
  int _cellAt = 0;

  _OpeningContest? _openingContest;
  String? _rejudge; // 'after' | 'on' | null
  ({int start, int word}) _moved = (start: -1, word: -1);
  String _opening = '';
  List<({int start, int end, double conf})> _openingFrames = [];
  List<int> _onsets = [];
  List<_OnsetFits?> _onsetFits = [];
  int _openingEnd = -1;

  Tracker(this.index, [this.options = const TrackerOptions()]) {
    _memorization = options.mode == 'memorization';
    int findWord(WordRef r) => index.words.indexWhere(
        (w) => w.surah == r.surah && w.ayah == r.ayah && w.word == r.word);
    _passage = options.passage == null
        ? null
        : (
            from: findWord(options.passage!.from),
            to: findWord(options.passage!.to)
          );
    final refOpt = options.refinements;
    _declaredStart = _memorization && refOpt.declaredStart;
    _declaredLeadIn = _declaredStart && refOpt.declaredLeadIn;
    _declaredMove = _declaredStart && refOpt.declaredMove;
    _noLostBeforeLock = _memorization && refOpt.noLostBeforeLock;
    _consonantConfirm = refOpt.consonantConfirm;
    _rivalHold = refOpt.rivalHold;
    _passageWindow = _memorization && refOpt.passageWindow;
    _restartNoEntry = refOpt.restartNoEntry;

    if (_passageWindow &&
        _passage != null &&
        _passage.from >= 0 &&
        _passage.to >= _passage.from) {
      _bounds = (
        from: _passage.from,
        to: _passage.to,
        phonemes: (
          from: index.words[_passage.from].start,
          to: index.words[_passage.to].end,
        ),
      );
    } else {
      _bounds = null;
    }

    _wordStarts = {for (final w in index.words) w.start};
    final fatiha =
        index.words.where((w) => w.surah == 1 && w.ayah == 1).toList();
    _fatihaStart = fatiha.isNotEmpty ? fatiha.first.start : -1;
    _basmala = fatiha.isNotEmpty
        ? index.phonemes.substring(fatiha.first.start, fatiha.last.end)
        : '';
    final f2Idx = index.words.indexWhere((w) => w.surah == 1 && w.ayah == 2);
    _fatihaAyah2 = f2Idx >= 0 ? index.words[f2Idx].start : -1;
    _fatihaRabbi = index.words
        .indexWhere((w) => w.surah == 1 && w.ayah == 2 && w.word == 3);

    _tokenIds = {};
    var tid = 1;
    for (final t in index.tokens) {
      _tokenIds[t] = tid++;
    }
    _boundaryToken = index.boundary;
    _boundaryId = _boundaryToken != null ? _tokenIds[_boundaryToken] : null;
    final useHyps = options.hypothesesEnabled ?? (_boundaryToken != null);
    _hyps = useHyps
        ? Hypotheses(options.hypothesisOptions ?? const HypothesisOptions())
        : null;
    _allSpans = slotSpans(index);

    if (options.phrases != null) {
      _phraseList = [
        for (final ph in options.phrases!)
          Phrase(ph.name, ph.text, normalizePhonemesForReference(ph.p, index)),
        if (!(_passage != null && _passage.from == 0) && _basmala.isNotEmpty)
          Phrase('basmala', '', _basmala),
      ];
    } else {
      _phraseList = const [];
    }

    if (_declaredStart && options.passage != null) {
      final p = options.passage!.from;
      final wi = index.words.indexWhere(
          (x) => x.surah == p.surah && x.ayah == p.ayah && x.word == p.word);
      _declaredOffset = wi >= 0 && index.words[wi].end > index.words[wi].start
          ? index.words[wi].start
          : -1;
    } else {
      _declaredOffset = -1;
    }

    _openingPhrases = _declaredOffset >= 0 && _declaredOffset == _fatihaStart
        ? _phraseList.where((ph) => ph.name != 'basmala').toList()
        : _phraseList;
    _longestPhrase =
        _openingPhrases.fold<int>(0, (m, ph) => math.max(m, ph.p.length));

    if (_declaredOffset >= 0 && options.passage != null) {
      final p = options.passage!.from;
      final wi = index.words.indexWhere(
          (x) => x.surah == p.surah && x.ayah == p.ayah && x.end > x.start);
      _declaredAyah = wi >= 0 ? index.words[wi].start : -1;
    } else {
      _declaredAyah = -1;
    }
    _declaredFirst = _declaredOffset < 0 ? -1 : index.wordAt(_declaredOffset);
    _declaredFloor = _declaredFirst < 0
        ? _declaredMin
        : math.max(
            _confirm,
            math.min(
                _declaredMin,
                index.words[_declaredFirst].end -
                    index.words[_declaredFirst].start),
          );

    if (_declaredFirst < 0) {
      _leadTail = null;
    } else {
      final d = index.words[_declaredFirst];
      var from = _declaredFirst;
      var ayahs = 0;
      var ayahKey = '${d.surah}:${d.ayah}';
      for (var wi = _declaredFirst - 1; wi >= 0; wi--) {
        final w = index.words[wi];
        if (w.end <= w.start) continue;
        final at = '${w.surah}:${w.ayah}';
        if (at != ayahKey && ++ayahs > _leadAyahs) break;
        ayahKey = at;
        from = wi;
      }
      _leadTail = (from: from, to: _declaredFirst);
    }

    _leadStarts = [];
    if (_declaredLeadIn && _leadTail != null) {
      for (var wi = _leadTail.from; wi < _leadTail.to; wi++) {
        if (index.words[wi].end > index.words[wi].start && !_opensAyah(wi)) {
          _leadStarts.add(index.words[wi].start);
        }
      }
    }

    if (_declaredMove && options.passage != null) {
      final to = options.passage!.to;
      var end = index.words.indexWhere(
          (w) => w.surah == to.surah && w.ayah == to.ayah && w.word == to.word);
      if (end >= 0) {
        while (end + 1 < index.words.length &&
            index.words[end + 1].surah == to.surah &&
            index.words[end + 1].ayah <= to.ayah + _nearAyahs) {
          end++;
        }
      }
      _nearEnd = end;
    } else {
      _nearEnd = -1;
    }
  }

  bool _isWordStart(int offset) => _wordStarts.contains(offset);
  bool _boundedAt(int offset) =>
      _bounds != null &&
      offset >= _bounds.phonemes.from &&
      offset <= _bounds.phonemes.to;
  bool _isPause(int end, int start) =>
      _frameMs != null &&
      _frameMs! > 0 &&
      start - end - 1 >= minGapFrames(_frameMs!);

  WordRef _ref(int i) {
    final w = index.words[i];
    return WordRef(w.surah, w.ayah, w.word);
  }

  int _firstWord(_Match m) => index.wordAt(m.offset);
  int _lastWord(_Match m) => index.wordAt(m.offset + math.max(0, m.length - 1));
  double _normCost(_Match m) => m.cost / unitCost / _observed.length;
  double _fitCost(_Match m) =>
      math.min(m.cost, m.decodedCost ?? m.cost) / unitCost / _observed.length;

  int _spoken(int wi) {
    var k = wi;
    while (
        k < index.words.length && index.words[k].end == index.words[k].start) {
      k++;
    }
    return k;
  }

  int _spokenStep(int wi, int dir) {
    if (wi < 0) return -1;
    for (var k = wi + dir; k >= 0 && k < index.words.length; k += dir) {
      if (index.words[k].end > index.words[k].start) return k;
    }
    return -1;
  }

  int _ayahStartOf(int wi) {
    var k = wi;
    final w = index.words[wi];
    while (k > 0 &&
        index.words[k - 1].surah == w.surah &&
        index.words[k - 1].ayah == w.ayah) {
      k--;
    }
    return k;
  }

  int _ayahEndOf(int wi) {
    var k = wi + 1;
    final w = index.words[wi];
    while (k < index.words.length &&
        index.words[k].surah == w.surah &&
        index.words[k].ayah == w.ayah) {
      k++;
    }
    return k;
  }

  bool _opensAyah(int wi) => _spoken(_ayahStartOf(wi)) == wi;

  int _wordOf(WordRef r) {
    var lo = 0;
    var hi = index.words.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_refOrder(index.words[mid], r) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  void _validate(PhonemeEvidence e) {
    if (e.inventory != index.inventoryId) {
      throw EvidenceError(
        'Evidence inventory "${e.inventory}" does not match index inventory "${index.inventoryId}"',
      );
    }
    if (_frameMs != null && e.frameMs != _frameMs) {
      throw EvidenceError(
          'Frame stride changed from $_frameMs ms to ${e.frameMs} ms within a session');
    }
    for (final ph in e.phonemes) {
      if (!index.tokens.contains(ph.p)) {
        throw EvidenceError(
            'Phoneme "${ph.p}" is not in inventory "${index.inventoryId}"');
      }
    }
    if (e.posteriors != null ? _decodedOnly : _withPosteriors) {
      throw const EvidenceError(
          'Every chunk in a session must carry posteriors, or none');
    }
    final p = e.posteriors;
    if (p == null) return;
    if (p.ids.length != p.nFrames * p.k || p.probs.length != p.nFrames * p.k) {
      throw EvidenceError(
        'Posterior rows hold ${p.ids.length} ids and ${p.probs.length} probs, '
        'expected nFrames x k = ${p.nFrames * p.k}',
      );
    }
    var listed = 0;
    for (final ph in e.phonemes) {
      if (ph.start < p.startFrame || ph.end >= p.startFrame + p.nFrames) {
        throw EvidenceError(
          'Phoneme frames ${ph.start}..${ph.end} fall outside posterior frames '
          '${p.startFrame}..${p.startFrame + p.nFrames - 1}; check the frame stride',
        );
      }
      final id = _tokenIds[ph.p]!;
      var found = false;
      for (var f = ph.start; f <= ph.end && !found; f++) {
        for (var c = 0; c < p.k; c++) {
          if (p.ids[(f - p.startFrame) * p.k + c] == id) found = true;
        }
      }
      if (found) listed++;
    }
    if (e.phonemes.isNotEmpty && listed < _minListed * e.phonemes.length) {
      throw EvidenceError(
        'Only $listed of ${e.phonemes.length} decoded phonemes appear in their frames\' top-k; '
        'posterior ids don\'t follow the inventory order',
      );
    }
  }

  List<_Match> _exactScan(String query) {
    final found = <_Match>[];
    for (var at = index.phonemes.indexOf(query);
        at != -1 && found.length < options.maxCandidates;
        at = index.phonemes.indexOf(query, at + 1)) {
      final path = [
        for (var k = 0; k < query.length; k++) AlignmentOp.match(query[k], k, k)
      ];
      found.add(_Match(
          offset: at,
          length: query.length,
          cost: 0,
          per: 0,
          votes: 0,
          path: path));
    }
    return found;
  }

  List<_Match> _fuzzyMatches(String query, List<double> queryConf) {
    if (query.length < index.gramSize) return _exactScan(query);
    final votes = <int, int>{};
    for (var q = 0; q + index.gramSize <= query.length; q++) {
      final hits = index.grams[query.substring(q, q + index.gramSize)];
      if (hits == null || hits.length > options.maxGramOccurrences) continue;
      for (final pos in hits) {
        final diag = pos > q ? pos - q : 0;
        votes[diag] = (votes[diag] ?? 0) + 1;
      }
    }
    if (votes.isEmpty) return _exactScan(query);

    final slack = math.max(4, (query.length * 0.25).ceil());
    final diagonals = votes.keys.toList()..sort();
    final prefix = List<int>.filled(diagonals.length + 1, 0);
    for (var i = 0; i < diagonals.length; i++) {
      prefix[i + 1] = prefix[i] + votes[diagonals[i]]!;
    }
    int firstAtLeast(int x) {
      var a = 0;
      var b = diagonals.length;
      while (a < b) {
        final mid = (a + b) >> 1;
        if (diagonals[mid] < x) {
          a = mid + 1;
        } else {
          b = mid;
        }
      }
      return a;
    }

    final windowed = <({int k, int lo, int hi, int votes})>[];
    for (var k = 0; k < diagonals.length; k++) {
      final d = diagonals[k];
      final a = firstAtLeast(d - slack);
      final b = firstAtLeast(d + slack + 1);
      windowed.add((
        k: k,
        lo: diagonals[a],
        hi: diagonals[b - 1],
        votes: prefix[b] - prefix[a]
      ));
    }
    mergeSort(windowed, compare: (x, y) {
      final c = y.votes - x.votes;
      return c != 0 ? c : diagonals[x.k] - diagonals[y.k];
    });

    final bins = <({int lo, int hi, int votes, int centre})>[];
    for (final c in windowed) {
      if (bins.length >= options.maxCandidates) break;
      final centre = diagonals[c.k];
      if (bins.any((b) => (b.centre - centre).abs() <= slack)) continue;
      bins.add((lo: c.lo, hi: c.hi, votes: c.votes, centre: centre));
    }

    final byStart = <int, _Match>{};
    for (final bin in bins) {
      final lo = math.max(0, bin.lo - slack);
      final hi = math.min(index.phonemes.length, bin.hi + query.length + slack);
      final a = alignSubstring(index.phonemes, lo, hi, query, _isWordStart,
          conf: queryConf);
      if (a == null || a.per > options.maxPer) continue;
      final prev = byStart[a.start];
      if (prev != null && prev.cost <= a.cost) continue;
      byStart[a.start] = _Match(
        offset: a.start,
        length: a.end - a.start,
        cost: a.cost.toDouble(),
        per: a.per,
        votes: bin.votes,
        path: a.path,
      );
    }
    final out = byStart.values.toList();
    mergeSort(out, compare: (a, b) {
      final c = a.cost.compareTo(b.cost);
      return c != 0 ? c : a.offset - b.offset;
    });
    return out;
  }

  List<_Match> _locate() {
    final plain = _fuzzyMatches(_observed, _observedConf);
    if (_basmala.isEmpty) return plain;
    final prefix = alignSubstring(
        _observed, 0, _observed.length, _basmala, (o) => o == 0,
        strictStart: true);
    if (prefix == null ||
        prefix.per > _maxBasmalaPer ||
        _observed.length - prefix.end < index.gramSize) {
      return plain;
    }
    final k = prefix.end;
    final after =
        _fuzzyMatches(_observed.substring(k), _observedConf.sublist(k))
            .where((m) => m.offset != _fatihaAyah2)
            .map((m) => _Match(
                  offset: m.offset,
                  length: m.length,
                  cost: m.cost + prefix.cost,
                  per: m.per,
                  votes: m.votes,
                  basmala: true,
                  prefixEnd: k,
                  prefixCost: prefix.cost.toDouble(),
                  path: [
                    for (final o in m.path)
                      o.op == AlignOpKind.del
                          ? AlignmentOp.del(o.ref, o.refAt)
                          : o.op == AlignOpKind.match
                              ? AlignmentOp.match(o.ref, o.refAt, o.obsAt + k)
                              : o.op == AlignOpKind.sub
                                  ? AlignmentOp.sub(
                                      o.ref, o.obs, o.refAt, o.obsAt + k)
                                  : AlignmentOp.ins(o.obs, o.obsAt + k),
                  ],
                ));
    final byStart = <int, _Match>{};
    for (final m in [...plain, ...after]) {
      final cur = byStart[m.offset];
      if (cur == null || cur.cost > m.cost) byStart[m.offset] = m;
    }
    final out = byStart.values.toList();
    mergeSort(out, compare: (a, b) {
      final c = a.cost.compareTo(b.cost);
      return c != 0 ? c : a.offset - b.offset;
    });
    return out;
  }

  List<int> _toIds(List<String> tokens) =>
      [for (final t in collapseHeld(tokens)) _tokenIds[t]!];

  double _posteriorCost(PosteriorFrames frames, _Match m, double self) {
    final from = _observedFrames.first.start;
    final to = _observedFrames.last.end + 1;
    final labels = <String>[];
    final prefixEnd = m.basmala ? m.prefixEnd! : 0;
    for (var j = 0; j < prefixEnd; j++) {
      labels.add(_observed[j]);
    }
    var edits = (m.basmala ? m.prefixCost! : 0.0) +
        (_isWordStart(m.offset) ? 0.0 : midWordStart.toDouble());
    String? opToken(AlignmentOp? o) =>
        o == null ? null : (o.op == AlignOpKind.ins ? o.obs : o.ref);
    for (var i = 0; i < m.path.length; i++) {
      final o = m.path[i];
      if (o.op == AlignOpKind.ins) {
        final nextTok = i + 1 < m.path.length ? opToken(m.path[i + 1]) : null;
        final lengthens = isHeld(o.obs!) &&
            ((labels.isNotEmpty && labels.last == o.obs) || nextTok == o.obs);
        if (!lengthens) edits += unitCost * _observedConf[o.obsAt];
        labels.add(o.obs!);
      } else {
        labels.add(o.ref!);
      }
    }
    final nll = frames.nll(_toIds(labels), from, to);
    if (!nll.isFinite || !self.isFinite) return m.cost;
    return math.max(0.0, edits + ((nll - self) * unitCost) / _natsPerEdit);
  }

  ({int start, int end, double conf})? _observedAt(int j) {
    if (j < 0 || j >= _observedFrames.length) return null;
    final f = _observedFrames[j];
    return (start: f.start, end: f.end, conf: _observedConf[j]);
  }

  PositionCandidate _toCandidate(_Match m, double confidence) {
    final end = _ref(_lockWord(m, _observedAt));
    return PositionCandidate(
      end,
      _ref(_firstWord(m)),
      end,
      confidence,
      _normCost(m),
      m.per,
      basmalaPrefix: m.basmala,
    );
  }

  double _priorBonus(_Match m) {
    final fw = _firstWord(m);
    final lw = _lastWord(m);
    final first = index.words[fw];
    final opening = first.word == 1 &&
        (first.ayah == 1 || (first.surah == 1 && first.ayah == 2));
    final nextSurah = _afterBasmala != null &&
            opening &&
            first.ayah == 1 &&
            first.surah == _afterBasmala!.from.surah + 1
        ? _maxPriorBonus
        : 0.0;
    final openingBonus =
        (_surahStart && opening ? _maxPriorBonus : 0.0) + nextSurah;
    if (_fatihaNext &&
        first.surah == 1 &&
        first.word == 1 &&
        first.ayah <= 2 &&
        lw >= _fatihaRabbi) {
      return _fatihaBonus;
    }
    var bonus = openingBonus;
    final pr = options.priorRange;
    if (pr != null) {
      var inside = false;
      for (final rng in pr.ranges) {
        for (var i = fw; i <= lw; i++) {
          final w = index.words[i];
          if (_ayahCompare(w.surah, w.ayah, rng.from.surah, rng.from.ayah) >=
                  0 &&
              _ayahCompare(w.surah, w.ayah, rng.to.surah, rng.to.ayah) <= 0) {
            inside = true;
            break;
          }
        }
        if (inside) break;
      }
      if (inside) {
        bonus = math.max(bonus, _maxPriorBonus * pr.weight.clamp(0.0, 1.0));
      }
    }
    final prior = options.prior;
    if (prior == null) return bonus;
    var best = 0.0;
    for (var i = fw; i <= lw; i++) {
      final w = index.words[i];
      if (w.surah != prior.surah) continue;
      final d = (w.ayah - prior.ayah).abs();
      best = math.max(best, d == 0 ? 1.0 : (d == 1 ? 0.5 : 0.0));
    }
    return math.max(
        bonus, best * _maxPriorBonus * prior.weight.clamp(0.0, 1.0));
  }

  Set<int> _boundaryObs() {
    final out = <int>{};
    var j = 0;
    for (var k = 1; k < _observedFrames.length; k++) {
      final a = _observedFrames[k - 1].end;
      final b = _observedFrames[k].start;
      while (j < _boundaryFrames.length && _boundaryFrames[j] <= a) {
        j++;
      }
      if (j < _boundaryFrames.length && _boundaryFrames[j] <= b) out.add(k);
    }
    return out;
  }

  double _boundaryPenalty(_Match m, Set<int> heard) {
    var n = 0;
    for (final op in m.path) {
      if ((op.op == AlignOpKind.match || op.op == AlignOpKind.sub) &&
          heard.contains(op.obsAt) &&
          !_isWordStart(m.offset + op.refAt)) {
        n++;
      }
    }
    return n * options.boundaryCost;
  }

  bool _hasAcquisitionFlanks(_Match m, Set<int> boundaries) {
    if (!_isWordStart(m.offset)) return false;
    var left = 0;
    for (final op in m.path) {
      if (op.op != AlignOpKind.match) break;
      left++;
    }
    if (left < index.gramSize) return false;
    var right = 0;
    var rightBoundary = false;
    for (var i = left + 1; i < m.path.length; i++) {
      final op = m.path[i];
      if (op.op != AlignOpKind.match) {
        right = 0;
        rightBoundary = false;
        continue;
      }
      right++;
      if (_isWordStart(m.offset + op.refAt) && boundaries.contains(op.obsAt)) {
        rightBoundary = true;
      }
      if (rightBoundary &&
          right >= index.gramSize &&
          left + right >= options.minPhonemes) {
        return true;
      }
    }
    return false;
  }

  bool _sameLocation(_Match a, _Match b) =>
      a.offset <= b.offset + b.length && b.offset <= a.offset + a.length;

  int _ayahOrigin(int offset) {
    var i = index.wordAt(offset.clamp(0, index.phonemes.length - 1));
    final w = index.words[i];
    while (i > 0) {
      final prev = index.words[i - 1];
      if (prev.surah != w.surah || prev.ayah != w.ayah) break;
      i--;
    }
    return index.words[i].start;
  }

  int _previousAyahOrigin(int origin) {
    final i = index.wordAt(origin);
    if (i <= 0) return -1;
    return _ayahOrigin(index.words[i - 1].start);
  }

  int _leadEnd(String phrase, String rest, int hi) {
    final slice = rest.substring(0, hi);
    final key = '$phrase\x00$slice';
    final known = _phraseLeads[key];
    if (known != null) return known;
    final n = phrase.length;
    final a = alignSubstring(rest, 0, hi, phrase, (_) => true);
    var end = 0;
    if (a != null && a.start == 0 && a.cost / unitCost / n <= _phraseMaxCost) {
      var tailMatches = 0;
      for (final o in a.path) {
        if (o.op == AlignOpKind.match && o.obsAt >= n - 2) tailMatches++;
      }
      if (tailMatches >= 2) end = a.end;
    }
    if (_phraseLeads.length >= 4096) _phraseLeads.clear();
    _phraseLeads[key] = end;
    return end;
  }

  int _leadingPhrases(String text, List<Phrase> list) {
    var total = 0;
    for (var guard = 0; guard < 6 && total < text.length; guard++) {
      final rest = text.substring(total);
      var cut = 0;
      for (final phrase in list) {
        final n = phrase.p.length;
        if (n < 2 || rest.length < 2) continue;
        final hi = math.min(rest.length, (n * 1.6).ceil() + 4);
        final end = _leadEnd(phrase.p, rest, hi);
        if (end > cut) cut = end;
      }
      if (cut == 0) break;
      total += cut;
    }
    return total;
  }

  ({String text, List<double> conf}) _onsetSpeech() {
    final cut = _leadingPhrases(_raw.substring(_onsetCut), _phraseList);
    return (
      text: _raw.substring(_onsetCut + cut),
      conf: _rawConf.sublist(_onsetCut + cut)
    );
  }

  double _contiguousRunCost(_Match m, String speech, List<double> conf) {
    final int refEnd = math.min<int>(
        index.phonemes.length, m.offset + math.max<int>(m.length, 0));
    if (refEnd <= 0 || speech.isEmpty) return double.infinity;
    var lo = _ayahOrigin(math.min<int>(m.offset, refEnd - 1));
    for (var guard = 0; refEnd - lo < speech.length && guard < 30; guard++) {
      final prev = _previousAyahOrigin(lo);
      if (prev < 0 || prev >= lo) break;
      lo = prev;
    }
    final a = alignSubstring(
      index.phonemes,
      lo,
      refEnd,
      speech,
      _isWordStart,
      strictStart: true,
      conf: conf.length == speech.length ? conf : null,
    );
    return a != null ? a.cost.toDouble() : double.infinity;
  }

  ({PositionEvent event, _Match? lock, _Match? top}) _assess() {
    final frames = _posteriors;
    final self = frames != null
        ? frames.nll(
            _toIds([for (var i = 0; i < _observed.length; i++) _observed[i]]),
            _observedFrames.first.start,
            _observedFrames.last.end + 1,
          )
        : 0.0;
    final located = _locate();
    final matches = frames != null
        ? [
            for (final m in located)
              m.copyWith(
                  cost: _posteriorCost(frames, m, self), decodedCost: m.cost)
          ]
        : located;
    final heardBoundaries = _boundaryFrames.isNotEmpty ? _boundaryObs() : null;
    final scored = [
      for (final m in matches)
        (
          m: m,
          score: m.cost -
              _priorBonus(m) +
              (heardBoundaries != null
                  ? _boundaryPenalty(m, heardBoundaries)
                  : 0.0)
        ),
    ];
    mergeSort(scored, compare: (a, b) {
      final c = a.score.compareTo(b.score);
      return c != 0 ? c : a.m.offset - b.m.offset;
    });

    final distinct = <({_Match m, double score})>[];
    for (final c in scored) {
      if (!distinct.any((k) => _sameLocation(k.m, c.m))) distinct.add(c);
    }
    var fitting = distinct
        .where((c) =>
            c.m.per <= options.maxPer && _fitCost(c.m) <= options.maxCost)
        .toList();

    final n = _observed.length;
    final double required = unitCost *
        math.max<double>(options.minSeparation, options.separationScale / n);
    if (_passage != null) {
      bool inPassage(({_Match m, double score}) c) =>
          _lastWord(c.m) >= _passage.from && _firstWord(c.m) <= _passage.to;
      ({_Match m, double score})? best;
      for (final c in fitting) {
        if (inPassage(c)) {
          best = c;
          break;
        }
      }
      if (best != null) {
        fitting = fitting
            .where((c) =>
                inPassage(c) || (c.score - best!.score).abs() >= required)
            .toList();
      }
    }

    ({PositionEvent event, _Match? lock, _Match? top, TrackerState state})
        decide(
      List<({_Match m, double score})> pool, {
      bool resolved = false,
    }) {
      double leadOf(({_Match m, double score}) c) {
        var minDiff = double.infinity;
        for (final o in pool) {
          if (identical(o, c)) continue;
          final d = o.score - c.score;
          if (d < minDiff) minDiff = d;
        }
        return minDiff;
      }

      final top = pool.isNotEmpty ? pool.first : null;
      final separated = top != null && (resolved || leadOf(top) >= required);
      double confidence(({_Match m, double score}) c) {
        final perFit = math.max(0.0, 1.0 - c.m.per / options.maxPer);
        final flankSupport = !_everLocked &&
            heardBoundaries != null &&
            _hasAcquisitionFlanks(c.m, heardBoundaries);
        final fit = perFit *
            (flankSupport
                ? 1.0
                : math.max(0.0, 1.0 - _fitCost(c.m) / options.maxCost));
        final sep =
            math.min(1.0, math.max(0.0, 0.5 + leadOf(c) / (2.0 * required)));
        return fit * sep;
      }

      final enough = n >= options.minPhonemes &&
          top != null &&
          _lastWord(top.m) - _firstWord(top.m) + 1 >= options.minWords &&
          confidence(top) >= options.minLockConfidence;
      final TrackerState state = top == null
          ? 'lost'
          : !separated
              ? 'ambiguous'
              : !enough
                  ? 'acquiring'
                  : 'locked';
      final shown = top == null
          ? const <({_Match m, double score})>[]
          : separated
              ? [top]
              : pool.where((c) => c.score - top.score < required).toList();
      final candidates = [
        for (final c in shown) _toCandidate(c.m, confidence(c))
      ];
      final event = PositionEvent(
        timeMs: _lastFrame * (_frameMs ?? 0),
        referenceVersion: index.version,
        expected: state == 'locked' ? candidates.first.word : null,
        observed: candidates,
        state: state,
      );
      return (
        event: event,
        lock: state == 'locked' && top != null ? top.m : null,
        top: top != null && n >= options.minPhonemes && confidence(top) > 0
            ? top.m
            : null,
        state: state,
      );
    }

    var decision = decide(fitting);
    if (_hyps != null) {
      final res = _hyps.update(
        [
          for (final c in fitting)
            HypothesisCandidate(
                firstWord: _firstWord(c.m),
                lastWord: _lastWord(c.m),
                score: c.score),
        ],
        required,
      );
      if (decision.state == 'ambiguous' && res.resolved) {
        decision = decide(fitting, resolved: true);
      }
      if (decision.state == 'ambiguous') {
        final take =
            math.min(fitting.length, math.max(1, _hyps.retained.length));
        decision = (
          event: decision.event.copyWith(
            hypotheses: [
              for (var i = 0; i < take; i++) _toCandidate(fitting[i].m, 0.0)
            ],
          ),
          lock: decision.lock,
          top: decision.top,
          state: decision.state,
        );
      }
      if (decision.state == 'locked') _hyps.reset();
    }

    final ayahStart = decision.state == 'locked' &&
        fitting.isNotEmpty &&
        index.words[_firstWord(fitting.first.m)].word == 1;
    if (decision.state == 'locked' &&
        !_everLocked &&
        fitting.length > 1 &&
        !ayahStart) {
      final speech = _onsetSpeech();
      if (speech.text.length >= options.minPhonemes) {
        final costs = [
          for (final c in fitting)
            _contiguousRunCost(c.m, speech.text, speech.conf)
        ];
        final best = costs.reduce(math.min);
        if (costs.first - best >= required) {
          final kept = [
            for (var i = 0; i < fitting.length; i++)
              if (costs[i] - best < required) fitting[i],
          ];
          if (kept.isNotEmpty) decision = decide(kept);
        }
      }
    }
    return (event: decision.event, lock: decision.lock, top: decision.top);
  }

  PositionEvent _marked(PositionEvent event) =>
      _arm ? event.copyWith(spanHold: true) : event;

  PositionEvent _settled(PositionEvent event) =>
      event.withdrawn == null ? event : event.copyWith(withdrawn: null);

  PositionEvent _emit(PositionEvent event) {
    final out = _marked(event);
    if (_openingContest != null) _pageLit(_openingContest!, out);
    _last = out;
    return out;
  }

  String _bare(PositionEvent e) {
    final m = e.toJson()
      ..remove('spanHold')
      ..remove('timeMs')
      ..remove('withdrawn');
    return canonicalJson(m);
  }

  bool _unchanged(PositionEvent event) =>
      _last != null && _bare(_last!) == _bare(event);

  List<PositionEvent> _evaluate(bool isFinal) {
    if (_observed.isEmpty) return const [];
    final a = _assessOutsidePhrases();
    if (a.lock != null &&
        !_everLocked &&
        longestSpanAt(_allSpans, _lastWord(a.lock!)) != null) {
      _arm = true;
    }
    if (_unchanged(a.event) && !isFinal) return const [];
    if (a.lock != null && !isFinal) _lockedOn = a.lock;
    final out = _emit(a.event);
    if (_noLostBeforeLock && !_everLocked && out.state == 'lost' && !isFinal) {
      return [out.copyWith(state: 'acquiring')];
    }
    return [out];
  }

  void _observe(DecodedPhoneme ph) {
    _breath = _heardEnd >= 0 &&
        _isPause(_heardEnd, ph.start) &&
        ph.conf < _breathConfidence;
    _heardEnd = ph.end;
    _observedFrames.add((start: ph.start, end: ph.end));
    _observed += ph.p;
    _observedConf.add(ph.conf);
    if (!_everLocked) {
      _raw += ph.p;
      for (var i = 0; i < ph.p.length; i++) {
        _rawConf.add(ph.conf);
      }
    }
    if (ph.end + 1 > _lastFrame) _lastFrame = ph.end + 1;
    if (_excursion != null) {
      _excursion!.phones += ph.p;
      if (_excursion!.phones.length > 480) {
        _excursion!.phones =
            _excursion!.phones.substring(_excursion!.phones.length - 480);
        _excursion!.trimmed = true;
      }
    }
  }

  void _keepLast(int n) {
    final drop = _observed.length - n;
    if (drop <= 0) return;
    _observed = _observed.substring(drop);
    _observedConf = _observedConf.sublist(drop);
    _observedFrames.removeRange(0, drop);
  }

  ({String name, int length})? _hear(
      String p, LocalSearchSnapshot? state, double cost) {
    if (_phraseList.isEmpty) return null;
    _heard += p;
    _heardCost.add(cost);
    _heardState.add(state);
    if (_heard.length > _heardMax) {
      _heard = _heard.substring(1);
      _heardCost = _heardCost.sublist(1);
      _heardState = _heardState.sublist(1);
    }
    for (final phrase in _phraseList) {
      final n = phrase.p.length;
      final lo = math.max(0, _heard.length - (n * 1.6).ceil() - 4);
      final a =
          alignSubstring(_heard, lo, _heard.length, phrase.p, (_) => true);
      if (a == null ||
          a.end < _heard.length - 1 ||
          a.cost / unitCost / n > _phraseMaxCost) {
        continue;
      }
      var heardTail = 0;
      for (final o in a.path) {
        if (o.op == AlignOpKind.match && o.obsAt >= n - 2) heardTail++;
      }
      if (heardTail < 2) continue;
      return (name: phrase.name, length: _heard.length - a.start);
    }
    return null;
  }

  bool _phraseInProgress() {
    for (final phrase in _phraseList) {
      final n = phrase.p.length;
      for (var k = math.min(n - 2, _heard.length); k >= _phrasePrefix; k--) {
        final a = alignSubstring(
          phrase.p,
          0,
          n - 2,
          _heard.substring(_heard.length - k),
          (o) => o == 0,
          strictStart: true,
        );
        if (a != null && a.cost / unitCost / k <= _phraseMaxCost / 2.0) {
          return true;
        }
      }
    }
    return false;
  }

  bool _repeatInProgress() {
    for (var k = math.min(_maxRepeat, _observed.length >> 1);
        k >= _restartPrefix;
        k--) {
      final a = alignSubstring(
        _observed,
        0,
        _observed.length - k,
        _observed.substring(_observed.length - k),
        (o) => o == 0,
        strictStart: true,
      );
      if (a != null && a.cost / unitCost / k <= _repeatMaxCost) return true;
    }
    return false;
  }

  ({PositionEvent event, _Match? lock, _Match? top}) _assessOutsidePhrases() {
    final a = _assess();
    final phraseJustEnded =
        _phraseCut > 0 && _observed.length - _phraseCut < options.minPhonemes;
    if (a.lock == null ||
        _phraseList.isEmpty ||
        (!phraseJustEnded && !_phraseInProgress() && !_repeatInProgress())) {
      return a;
    }
    return (
      event: a.event.copyWith(state: 'acquiring', expected: null),
      lock: null,
      top: null,
    );
  }

  void _collapseRepeat() {
    for (var n = math.min(_maxRepeat, _observed.length >> 1);
        n >= _minRepeat;
        n--) {
      final tail = _observed.substring(_observed.length - n);
      final before =
          _observed.substring(_observed.length - 2 * n, _observed.length - n);
      final a =
          alignSubstring(before, 0, n, tail, (o) => o == 0, strictStart: true);
      if (a != null &&
          a.end >= n - 1 &&
          a.cost / unitCost / n <= _repeatMaxCost) {
        final at = _observed.length - 2 * n;
        final collapsed = _observed.substring(0, at) + tail;
        final conf = [
          ..._observedConf.sublist(0, at),
          ..._observedConf.sublist(_observedConf.length - n)
        ];
        double bestCost(String text, List<double> c) {
          final ms = _fuzzyMatches(text, c);
          if (ms.isEmpty) return double.infinity;
          return ms.map((m) => m.cost).reduce(math.min);
        }

        if (bestCost(_observed, _observedConf) <= bestCost(collapsed, conf)) {
          continue;
        }
        _observed = collapsed;
        _observedConf = conf;
        _observedFrames.removeRange(at, at + n);
        return;
      }
    }
  }

  void _forget() {
    _heard = '';
    _heardCost = [];
    _heardState = [];
  }

  void _dropLast(int n) {
    final keep = math.max(0, _observed.length - n);
    _observed = _observed.substring(0, keep);
    _observedConf = _observedConf.sublist(0, keep);
    _observedFrames.length = keep;
  }

  ({int matches, int consonants, bool weak}) _lockEntry(
      _Match m, _HeardAt heardAt) {
    final w = index.words[_lastWord(m)];
    final inWord = <AlignmentOp>[];
    for (final o in m.path) {
      if (o.op != AlignOpKind.ins &&
          m.offset + o.refAt >= w.start &&
          m.offset + o.refAt < w.end) {
        inWord.add(o);
      }
    }
    final first = inWord.isNotEmpty ? inWord.first : null;
    var risky = first == null || first.op != AlignOpKind.match;
    if (first != null && first.op == AlignOpKind.match) {
      final at = heardAt(first.obsAt);
      final before = heardAt(first.obsAt - 1);
      risky = at != null &&
          before != null &&
          _isPause(before.end, at.start) &&
          at.conf < _breathConfidence;
    }
    bool once(int refAt, String r) =>
        m.offset + refAt == w.start ||
        index.phonemes[m.offset + refAt - 1] != r;
    var cons = 0;
    var matches = 0;
    for (final o in inWord) {
      if (o.op == AlignOpKind.match) {
        matches++;
        if (consonants.contains(o.ref) && once(o.refAt, o.ref!)) cons++;
      }
    }
    var weak = first == null;
    if (first != null) {
      var h = 0;
      for (var k = m.path.indexOf(first); k >= 0 && h < _confirm; k--) {
        final o = m.path[k];
        if (o.op != AlignOpKind.del) h++;
        if (o.op != AlignOpKind.match) weak = true;
      }
    }
    return (matches: matches, consonants: cons, weak: weak || risky);
  }

  bool _fitsElsewhere(int wi, String heard, bool misheard) {
    if (heard.isEmpty) return false;
    int? fit(int start) {
      final f = GrowingFit(index.phonemes, start,
          math.min(index.phonemes.length, start + 2 * heard.length + 2));
      for (var i = 0; i < heard.length; i++) {
        f.push(heard[i]);
      }
      return f.cost();
    }

    final own = fit(index.words[wi].start);
    if (own == null || (misheard && own == 0)) return false;
    final end = _ayahEndOf(wi);
    var last = end < index.words.length &&
            index.words[end].surah == index.words[wi].surah
        ? _spoken(end)
        : -1;
    if (last < 0 || last >= index.words.length) last = end - 1;
    if (_boundedAt(index.words[wi].start)) last = math.min(last, _bounds!.to);
    for (var k = wi + 1; k <= last; k++) {
      if (index.words[k].end <= index.words[k].start) continue;
      final cost = fit(index.words[k].start);
      if (cost != null && cost <= own) return true;
    }
    return false;
  }

  String _heardIn(_Match m, int wi) {
    final w = index.words[wi];
    final sb = StringBuffer();
    for (final op in m.path) {
      if (op.op == AlignOpKind.del) continue;
      if (op.op == AlignOpKind.ins) {
        if (sb.isEmpty) continue;
        sb.write(op.obs);
      } else {
        if (m.offset + op.refAt < w.start) continue;
        sb.write(op.op == AlignOpKind.match ? op.ref : op.obs);
      }
    }
    return sb.toString();
  }

  int _consonantsOf(int wi) {
    final w = index.words[wi];
    var n = 0;
    for (var k = w.start; k < w.end; k++) {
      if (consonants.contains(index.phonemes[k]) &&
          (k == w.start || index.phonemes[k - 1] != index.phonemes[k])) {
        n++;
      }
    }
    return n;
  }

  int _lockWord(_Match m, _HeardAt heardAt) {
    final last = _lastWord(m);
    final before = _spokenStep(last, -1);
    if ((_consonantConfirm || _rivalHold) &&
        before >= _firstWord(m) &&
        !_opensAyah(last) &&
        m.offset + m.length < index.words[last].end) {
      final entry = _lockEntry(m, heardAt);
      final length = index.words[last].end - index.words[last].start;
      final h = _heardIn(m, last);
      if (_consonantConfirm &&
          entry.weak &&
          entry.consonants <
              math.min(_confirmConsonants, _consonantsOf(last)) &&
          _fitsElsewhere(last, h, false)) {
        return before;
      }
      if (_rivalHold &&
          entry.matches < math.min(_rivalMatches, length) &&
          _fitsElsewhere(last, h, true)) {
        return before;
      }
    }
    return last;
  }

  void _startLocal(_Match m, [_HeardAt? heardAt]) {
    _openingContest = null;
    _rejudge = null;
    final ha = heardAt ?? _observedAt;
    final entry = (_consonantConfirm || _rivalHold) && m.length > 0
        ? _lockEntry(m, ha)
        : (matches: 0, consonants: 0, weak: false);
    _runWord =
        m.length > 0 ? _lastWord(m) : index.wordAt(math.max(0, m.offset - 1));
    _weakEntry = _consonantConfirm && entry.weak;
    _wordHeard = (
      word: _runWord,
      heard: (_consonantConfirm || _rivalHold) && m.length > 0
          ? _heardIn(m, _runWord)
          : '',
    );
    _local = LocalSearch(
      index,
      offset: m.offset + m.length,
      origin: m.offset,
      edits: (m.per * m.length).round(),
      wordMatches: entry.matches,
      consonantMatches: entry.consonants,
      options: LocalSearchOptions(
        countMatches: _consonantConfirm || _rivalHold,
        countConsonants: _consonantConfirm || _rivalHold,
        restartNoEntry: _restartNoEntry,
        passage: _bounds?.phonemes,
      ),
    );
    _weak = false;
    _pending = null;
    _reacquiring = false;
    _holding = null;
    if (_everLocked) _arm = false;
    _everLocked = true;
    _raw = '';
    _rawConf = [];
    _phraseLeads.clear();
    _onsetCut = 0;
    _surahStart = false;
    _basmalaHeard = false;
    _fatihaNext = false;
    _takbirHeard = false;
    _afterBasmala = null;
    _afterPhrase = false;
    _twin = null;
    _keepLast(0);
  }

  WordRef _expectedFor(WordRef word) => _frozen ?? word;
  WordRef? _expectedWhileLost() => _frozen ?? _steady;

  bool _near(_Match m, int offset) {
    if (_boundedAt(offset) && _lastWord(m) > _bounds!.to) return false;
    final a = index.words[_lastWord(m)];
    final b = index.words[index.wordAt(math.max(0, offset - 1))];
    return a.surah == b.surah && (a.ayah - b.ayah).abs() <= _nearAyahs;
  }

  bool _nearWord(WordRef a, WordRef b) =>
      a.surah == b.surah && (a.ayah - b.ayah).abs() <= _nearAyahs;

  List<DestinationWord> _destinationWords(_Match m) {
    final groups = <({int wi, StringBuffer heard})>[];
    ({int wi, StringBuffer heard})? cur;
    final lead = StringBuffer();
    for (final op in m.path) {
      if (op.op == AlignOpKind.ins) {
        if (cur != null) {
          cur.heard.write(op.obs);
        } else {
          lead.write(op.obs);
        }
        continue;
      }
      final wi = index
          .wordAt((m.offset + op.refAt).clamp(0, index.phonemes.length - 1));
      if (cur == null || cur.wi != wi) {
        cur = (wi: wi, heard: StringBuffer(lead.toString()));
        lead.clear();
        groups.add(cur);
      }
      if (op.op == AlignOpKind.match) {
        cur.heard.write(op.ref);
      } else if (op.op == AlignOpKind.sub) {
        cur.heard.write(op.obs);
      }
    }
    if (lead.isNotEmpty) {
      if (groups.isNotEmpty) {
        final prev = groups.first.heard.toString();
        groups.first.heard
          ..clear()
          ..write(lead.toString())
          ..write(prev);
      }
    }
    return [
      for (final g in groups)
        if (g.wi >= 0 && g.heard.isNotEmpty)
          DestinationWord(
            index.phonemes
                .substring(index.words[g.wi].start, index.words[g.wi].end),
            g.heard.toString(),
          ),
    ];
  }

  List<String> _anchorWordsFrom(int wi, int n) {
    final out = <String>[];
    for (var k = wi; k < index.words.length && out.length < n; k++) {
      final w = index.words[k];
      if (w.end > w.start) out.add(index.phonemes.substring(w.start, w.end));
    }
    return out;
  }

  bool _relocationCommits(_Match m, int anchorWi) {
    final heard = _destinationWords(m);
    if (heard.length < options.minWords) return false;
    final seeds = [
      anchorWi,
      _spokenStep(anchorWi, -1),
      _spokenStep(anchorWi, 1),
      _spokenStep(_spokenStep(anchorWi, 1), 1),
    ].where((i) => i >= 0);
    ({int count, double total})? best;
    for (final seed in seeds) {
      final fit = relocationSupport(
        _anchorWordsFrom(seed, heard.length + 1),
        heard,
        options.minSeparation,
        options.separationScale,
      );
      if (fit != null && (best == null || fit.total < best.total)) best = fit;
    }
    return best != null && best.count >= options.minWords;
  }

  PositionEvent _beginHold() {
    if (_twin != null) {
      _twinSettled.add(spanId(_twin!.span));
      _twin = null;
    }
    if (_memorization) _frozen ??= _steady;
    final anchor = _settled(_last!);
    _holding = anchor;
    _local = null;
    _weak = false;
    _pending = null;
    _reacquiring = true;
    return anchor.copyWith(
        timeMs: _lastFrame * (_frameMs ?? 0), holdStart: true);
  }

  PositionEvent _lostEvent(int timeMs) => _emit(PositionEvent(
        timeMs: timeMs,
        referenceVersion: index.version,
        expected: _expectedWhileLost(),
        observed: const [],
        state: 'lost',
      ));

  String _phonesBetween(int from, int to) {
    if (from < 0 || to <= from || to > index.words.length) return '';
    return index.phonemes
        .substring(index.words[from].start, index.words[to - 1].end);
  }

  String _skeleton(int from, int to) {
    final sb = StringBuffer();
    for (var i = from; i < to; i++) {
      sb.write(letterSkeleton(index.wordText?[i] ?? ''));
      sb.write('\x00');
    }
    return sb.toString();
  }

  void _beginExcursion(int fromWi, _Match m) {
    final destWi = _firstWord(m);
    if (fromWi < 0 || destWi < 0) return;
    if (_excursion != null &&
        destWi >= _excursion!.dest &&
        destWi < _excursion!.dest + _excursion!.length) {
      return;
    }
    final at = _lastWord(m);
    final span = longestSpanAt(_allSpans, destWi);
    if (span != null) {
      int? dest;
      int? home;
      for (final st in span.starts) {
        if (destWi >= st && destWi < st + span.length) dest = st;
        if (fromWi >= st && fromWi < st + span.length) home = st;
      }
      if (dest != null && home != null && dest != home) {
        _excursion = _Excursion(
            home, dest, span.length, (at - dest).clamp(0, span.length - 1));
        return;
      }
    }
    final homeLo = fromWi < index.words.length ? _ayahEndOf(fromWi) : -1;
    final destLo = destWi < index.words.length ? _ayahStartOf(destWi) : -1;
    if (homeLo >= 0 &&
        homeLo < index.words.length &&
        destLo >= 0 &&
        destLo != homeLo) {
      final homeHi = _ayahEndOf(homeLo);
      final destHi = _ayahEndOf(destLo);
      final length = homeHi - homeLo;
      if (length > 0 &&
          destHi - destLo == length &&
          _skeleton(homeLo, homeHi) == _skeleton(destLo, destHi)) {
        _excursion = _Excursion(
            homeLo, destLo, length, (at - destLo).clamp(0, length - 1));
        return;
      }
    }
    _excursion = null;
  }

  PositionEvent? _finishExcursion(int destWi) {
    final ex = _excursion;
    if (ex == null || ex.trimmed || destWi < 0) return null;
    if (destWi >= ex.dest && destWi < ex.dest + ex.length) return null;
    final cont = _spoken(ex.home + ex.length);
    if (destWi < cont || destWi >= cont + 4) return null;
    final from = ex.entry;
    final homeText = _phonesBetween(ex.home + from, ex.home + ex.length);
    final destText = _phonesBetween(ex.dest + from, ex.dest + ex.length);
    final homeCost = anchorFitCost(homeText, ex.phones);
    final destCost = anchorFitCost(destText, ex.phones);
    if (homeCost == null || destCost == null || homeCost > destCost) {
      return null;
    }
    final end = ex.home + ex.length - 1;
    return _emit(PositionEvent(
      timeMs: _lastFrame * (_frameMs ?? 0),
      referenceVersion: index.version,
      expected: _expectedFor(_ref(ex.home)),
      observed: [
        PositionCandidate(_ref(end), _ref(ex.home), _ref(end), 1.0, 0.0, 0.0)
      ],
      state: 'locked',
      relocated: Relocation(_ref(ex.dest), _ref(ex.home)),
    ));
  }

  PositionEvent? _takeJump(int fromWi, _Match m) {
    final closing = _finishExcursion(_firstWord(m));
    if (closing != null) {
      _excursion = null;
      return closing;
    }
    _beginExcursion(fromWi, m);
    return null;
  }

  PositionEvent? _considerTwin(String p, LocalPosition pos) {
    final wi = index.wordAt(math.max(0, pos.offset - 1));
    final outside = longestSpanAt(_allSpans, wi) == null;
    if (_twin == null && !_arm) return null;
    if (_twin == null) {
      if (outside) {
        _arm = false;
        return null;
      }
      final span = longestSpanAt(_allSpans, wi);
      if (span == null || _twinSettled.contains(spanId(span))) return null;
      int? memberStart;
      for (final st in span.starts) {
        if (wi >= st && wi < st + span.length) {
          memberStart = st;
          break;
        }
      }
      if (memberStart == null) return null;
      final endWi = memberStart + span.length;
      if (endWi >= index.words.length) return null;
      _twin = _Twin(span, memberStart, index.words[endWi].start);
    }

    if (pos.offset <= _twin!.endPhone && pos.stepCost < 1.0) {
      _twin!.buf = '';
    } else {
      _twin!.buf += p;
      if (_twin!.buf.length > 96) {
        _twin!.buf = _twin!.buf.substring(_twin!.buf.length - 96);
      }
    }

    final span = _twin!.span;
    final candidates = [
      for (final st in span.starts)
        () {
          final w = _spoken(st + span.length);
          final word = w < index.words.length ? index.words[w] : null;
          return (
            id: st,
            phonemes: word != null
                ? index.phonemes.substring(word.start, word.end)
                : ''
          );
        }(),
    ];
    final pick = continuationDecision(
      _twin!.buf,
      candidates,
      _twin!.memberStart,
      (n) => commitMargin(n, options.minSeparation, options.separationScale),
      options.maxCost,
    );
    if (pick != null) _excursion = null;
    if (pick == null && wi < _twin!.memberStart + span.length + 4) return null;

    if (pick == null) {
      final fromWi = _twin!.memberStart;
      _twinSettled.add(spanId(span));
      _twin = null;
      if (outside) _arm = false;
      final word = _ref(wi);
      _emittedSinceLock = true;
      return _emit(PositionEvent(
        timeMs: _lastFrame * (_frameMs ?? 0),
        referenceVersion: index.version,
        expected: _expectedFor(word),
        observed: [
          PositionCandidate(word, _ref(index.wordAt(pos.origin)), word, 1.0,
              pos.recentCost, 0.0)
        ],
        state: 'locked',
        relocated: Relocation(_ref(fromWi), _ref(fromWi)),
      ));
    }

    final fromWi = _twin!.memberStart;
    final toWi = pick.id;
    _twinSettled.add(spanId(span));
    _twin = null;
    if (outside) _arm = false;
    final at = toWi == fromWi ? wi : _spoken(toWi + span.length);
    final origin = toWi == fromWi ? index.wordAt(pos.origin) : toWi;
    final word = _ref(at);
    final event = PositionEvent(
      timeMs: _lastFrame * (_frameMs ?? 0),
      referenceVersion: index.version,
      expected: _expectedFor(word),
      observed: [
        PositionCandidate(word, _ref(origin), word, 1.0, pos.recentCost, 0.0)
      ],
      state: 'locked',
      relocated: Relocation(_ref(fromWi), _ref(toWi)),
    );
    _emittedSinceLock = true;
    if (toWi != fromWi) {
      if (at >= index.words.length) return null;
      final dest = index.words[at];
      _stepCosts.clear();
      _startLocal(_Match(
          offset: dest.end,
          length: 0,
          cost: 0,
          per: 0,
          votes: 0,
          path: const []));
    }
    return _emit(event);
  }

  bool _unconfirmed(int wi, LocalPosition pos) =>
      _consonantConfirm &&
      _weakEntry &&
      pos.consonantMatches < math.min(_confirmConsonants, _consonantsOf(wi)) &&
      _wordHeard.word == wi &&
      _fitsElsewhere(wi, _wordHeard.heard, false);

  bool _contested(int wi, LocalPosition pos) =>
      _rivalHold &&
      pos.wordMatches <
          math.min(
              _rivalMatches, index.words[wi].end - index.words[wi].start) &&
      _wordHeard.word == wi &&
      _fitsElsewhere(wi, _wordHeard.heard, true);

  PositionEvent? _localEvent() {
    final pos = _local!.position();
    final at = index.wordAt(pos.offset - 1);
    final shown =
        _openingContest != null ? math.min(at, _openingContest!.shows) : at;
    final word = _ref(shown);
    final length = pos.offset - pos.origin;
    final per = length > 0 ? pos.edits / length : 0.0;
    final confidence = math.max(0.0, 1.0 - per / options.maxPer) *
        math.max(0.0, 1.0 - pos.recentCost / options.maxCost);
    final spanStart = _ref(index.wordAt(pos.origin));
    final candidate = PositionCandidate(
        word, spanStart, word, confidence, pos.recentCost, per);
    final prev = _last!.observed.first;
    if (_last!.state == 'locked' &&
        prev.word == word &&
        prev.spanStart == spanStart) {
      return null;
    }
    final newRun = prev.spanStart != spanStart;
    if ((_weak || (_openingContest?.held ?? false)) && newRun) return null;
    if (newRun &&
        _stepCosts.length >= _confirm &&
        _stepCosts
                    .sublist(_stepCosts.length - _confirm)
                    .fold<double>(0.0, (a, b) => a + b) /
                _confirm >
            _confirmCost) {
      return null;
    }
    if (at != _runWord) {
      _runWord = at;
      _weakEntry = _consonantConfirm &&
          (_breath || pos.stepCost > 0 || _stepCosts.any((c) => c > 0));
    }
    final later = !newRun &&
        _last!.state == 'locked' &&
        shown == at &&
        _refOrder(word, prev.word) > 0;
    var obs = candidate;
    if (later &&
        !_opensAyah(at) &&
        pos.offset < index.words[at].end &&
        (_unconfirmed(at, pos) || _contested(at, pos))) {
      final before = _spokenStep(at, -1);
      if (before < 0 || _refOrder(_ref(before), prev.word) <= 0) return null;
      if (pos.previousMatches <
          math.min(_advanceMatches,
              index.words[before].end - index.words[before].start)) {
        return null;
      }
      final bw = _ref(before);
      obs =
          PositionCandidate(bw, spanStart, bw, confidence, pos.recentCost, per);
    }
    final event = PositionEvent(
      timeMs: _lastFrame * (_frameMs ?? 0),
      referenceVersion: index.version,
      expected: _expectedFor(obs.word),
      observed: [obs],
      state: 'locked',
    );
    _emittedSinceLock = true;
    return _emit(event);
  }

  List<PositionEvent> _reacquire() {
    _keepLast(_window);
    if (_phraseList.isNotEmpty) _collapseRepeat();
    var a = _assessOutsidePhrases();
    if (a.lock == null &&
        _afterBasmala != null &&
        _afterBasmala!.from.surah != 1 &&
        a.top != null) {
      final first = index.words[_firstWord(a.top!)];
      if (first.surah == _afterBasmala!.from.surah + 1 && first.ayah == 1) {
        final c = _toCandidate(
            a.top!,
            a.event.observed.isNotEmpty
                ? a.event.observed.first.confidence
                : 0.0);
        a = (
          event: a.event
              .copyWith(state: 'locked', observed: [c], expected: c.word),
          lock: a.top,
          top: a.top,
        );
      }
    }
    if (a.lock != null) {
      final anchorWord = _holding != null && _holding!.observed.isNotEmpty
          ? _holding!.observed.first.word
          : null;
      final dest =
          a.event.observed.isNotEmpty ? a.event.observed.first.word : null;
      final release = _holding != null &&
          anchorWord != null &&
          dest != null &&
          !_nearWord(anchorWord, dest);
      final anchorWi = anchorWord != null
          ? index.words.indexWhere((w) =>
              w.surah == anchorWord.surah &&
              w.ayah == anchorWord.ayah &&
              w.word == anchorWord.word)
          : -1;
      if (!(release &&
          anchorWi >= 0 &&
          !_relocationCommits(a.lock!, anchorWi))) {
        if (_memorization && _afterBasmala != null) {
          final first = index.words[_firstWord(a.lock!)];
          if (!(first.surah == _afterBasmala!.from.surah + 1 &&
              first.ayah == 1)) {
            _frozen ??= _steady;
          }
        }
        _afterBasmala = null;
        final released =
            release ? [_lostEvent(a.event.timeMs)] : const <PositionEvent>[];
        final rebind = anchorWi >= 0 ? _takeJump(anchorWi, a.lock!) : null;
        _startLocal(a.lock!);
        return [
          ...released,
          if (rebind != null) rebind,
          _emit(a.event
              .copyWith(expected: _expectedFor(a.event.observed.first.word))),
        ];
      }
    }
    if (_afterBasmala != null) {
      _afterBasmala =
          (from: _afterBasmala!.from, held: _afterBasmala!.held + 1);
      if (_afterBasmala!.held < _window) return const [];
    }
    if (a.event.state == 'lost') _keepLast(_lookback);
    if (_holding != null) {
      final event = _holding!.copyWith(timeMs: _lastFrame * (_frameMs ?? 0));
      return _unchanged(event) ? const [] : [_emit(event)];
    }
    final event = a.event.copyWith(expected: _expectedWhileLost());
    return _unchanged(event) ? const [] : [_emit(event)];
  }

  List<PositionEvent> _follow(PhonemeEvidence evidence) {
    final events = <PositionEvent>[];
    for (final ph in evidence.phonemes) {
      final onset = _heardEnd >= 0 && _isPause(_heardEnd, ph.start);
      _observe(ph);
      if (onset &&
          (_rejudge == 'after' ||
              ((_openingContest?.held ?? false) && _declaredMove))) {
        if (_openingContest?.held ?? false) _openingContest = null;
        _rejudge = 'on';
        _opening = '';
        _openingFrames = [];
        _onsets = [];
        _onsetFits = [];
        _openingEnd = -1;
      }
      if (_openingContest != null) {
        final contest = _openingContest!;
        final rival = _hearContest(ph);
        if (rival != null) {
          _local = null;
          _weak = false;
          _pending = null;
          _reacquiring = true;
          final moved = rival >= 0 ? _rivalLock(rival, contest) : null;
          if (moved != null) {
            events.add(moved);
            continue;
          }
        }
      }
      if (_rejudge == 'on' && _local != null) {
        final moved = _rejudgeOnset(ph);
        if (moved != null) {
          events.add(moved);
          continue;
        }
      }
      if (_local == null) {
        final heardPhrase = _hear(ph.p, null, double.nan);
        if (heardPhrase != null) {
          _forget();
          _dropLast(heardPhrase.length);
          if (heardPhrase.name == 'basmala') _surahStart = true;
          if (heardPhrase.name == 'takbir') _fatihaNext = true;
          continue;
        }
        events.addAll(_reacquire());
        continue;
      }

      final before = _local!.save();
      _local!.step(ph.p);
      if (_consonantConfirm || _rivalHold) {
        final w = index.wordAt(math.max(0, _local!.position().offset - 1));
        _wordHeard = w == _wordHeard.word
            ? (word: w, heard: _wordHeard.heard + ph.p)
            : (word: w, heard: ph.p);
      }
      _stepCosts.add(_local!.position().stepCost);
      if (_stepCosts.length > _confirm) _stepCosts.removeAt(0);
      final heardPhrase = _hear(ph.p, before, _local!.position().stepCost);
      if (heardPhrase != null) {
        final from = _heardCost.length - heardPhrase.length;
        final cost =
            _heardCost.sublist(from).fold<double>(0.0, (a, b) => a + b) /
                heardPhrase.length;
        if (cost >= _phraseLocalCost) {
          if (heardPhrase.name == 'basmala') {
            _afterBasmala = (from: _last!.observed.first.word, held: 0);
            if (_memorization) _steady = _last!.expected;
            _local = null;
            _reacquiring = true;
            _surahStart = true;
            _forget();
            _keepLast(0);
            continue;
          }
          _local!.restore(_heardState[from]!);
          _wordHeard = (word: -1, heard: '');
          if (heardPhrase.name == 'takbir') _fatihaNext = true;
          _afterPhrase = true;
          _forget();
          _keepLast(0);
          final e = _localEvent();
          if (e != null) events.add(e);
          continue;
        }
      }

      final pos = _local!.position();
      final relocated = _considerTwin(ph.p, pos);
      if (relocated != null) {
        events.add(relocated);
        continue;
      }
      if (!_weak && pos.recentCost > _weakCost) {
        _weak = true;
        _steady = _expectedHistory.isNotEmpty
            ? _expectedHistory.first
            : _last!.expected;
      } else if (_weak && pos.recentCost <= _weakCost) {
        _weak = false;
        _pending = null;
        _afterPhrase = false;
      }
      if (!_weak) {
        _keepLast(_lookback);
      } else {
        _keepLast(_window);
        final a = _assessOutsidePhrases();
        if (a.lock != null && !_near(a.lock!, pos.offset)) {
          _pending = (
            m: a.lock!,
            held: _pending != null && _sameLocation(_pending!.m, a.lock!)
                ? _pending!.held + 1
                : 1,
          );
        } else {
          _pending = null;
        }
        if (_pending != null &&
            _pending!.held >= (_afterPhrase ? 1 : options.jumpPhonemes) &&
            _relocationCommits(
                _pending!.m, index.wordAt(math.max(0, pos.offset - 1)))) {
          if (_memorization) _frozen ??= _steady;
          final fromWi = index.wordAt(math.max(0, pos.offset - 1));
          final rebind = _takeJump(fromWi, _pending!.m);
          if (rebind != null) events.add(rebind);
          _startLocal(_pending!.m);
        } else if (_pending == null &&
            a.event.state == 'lost' &&
            pos.recentCost > options.maxCost &&
            _observed.length >= _lostAfter) {
          events.add(_beginHold());
          continue;
        }
      }
      final e = _localEvent();
      if (e != null) events.add(e);
      _expectedHistory.add(_last!.expected);
      if (_expectedHistory.length > _weakLag) _expectedHistory.removeAt(0);
    }
    return events;
  }

  void _trimHistory() {
    if (_phraseCut > 0) {
      if (!_everLocked) _onsetCut += _phraseCut;
      _keepLast(_observed.length - _phraseCut);
      _phraseCut = 0;
    }
    if (_basmalaHeard) _surahStart = true;
    if (_takbirHeard) _fatihaNext = true;
    final keep =
        _last?.state == 'lost' && (_boundaryToken == null || _everLocked)
            ? _lookback
            : _maxHistory;
    if (_observed.length <= keep) return;
    _keepLast(keep);
    if (_observedFrames.isNotEmpty) {
      _posteriors?.dropBefore(_observedFrames.first.start);
    }
  }

  List<PositionEvent> _evaluateSuffix(int fresh) {
    final keep = math.max(_window, fresh);
    if (_observed.length <= keep) return const [];
    final savedObs = _observed;
    final savedConf = List<double>.of(_observedConf);
    final savedFrames = List<({int start, int end})>.of(_observedFrames);
    _keepLast(keep);
    final a = _assessOutsidePhrases();
    if (a.lock != null) {
      _lockedOn = a.lock;
      if (!_everLocked &&
          longestSpanAt(_allSpans, _lastWord(a.lock!)) != null) {
        _arm = true;
      }
      return [_emit(a.event)];
    }
    _observed = savedObs;
    _observedConf = savedConf;
    _observedFrames
      ..clear()
      ..addAll(savedFrames);
    return const [];
  }

  List<PositionEvent> _acquire(List<DecodedPhoneme> phonemes) {
    _trimHistory();
    for (final ph in phonemes) {
      _observe(ph);
      final heardPhrase = _hear(ph.p, null, double.nan);
      if (heardPhrase != null) {
        _forget();
        _phraseCut = _observed.length;
        if (heardPhrase.name == 'basmala') _basmalaHeard = true;
        if (heardPhrase.name == 'takbir') _takbirHeard = true;
      }
    }
    if (_pushes++ > 0 && _phraseList.isNotEmpty) _collapseRepeat();
    final events = <PositionEvent>[..._evaluate(false)];
    if (_lockedOn == null) events.addAll(_evaluateSuffix(phonemes.length));
    if (_lockedOn != null) {
      _lockEvent = events.last;
      _startLocal(_lockedOn!);
      _posteriors = null;
    }
    return events;
  }

  List<PositionEvent> _endLocal() {
    final timeMs = _lastFrame * (_frameMs ?? 0);
    if (_holding != null) {
      _holding = null;
      return [_lostEvent(timeMs)];
    }
    if (_local != null && !_emittedSinceLock) {
      return [_settled(_lockEvent!).copyWith(timeMs: timeMs)];
    }
    return [_settled(_last!).copyWith(timeMs: timeMs)];
  }

  int _reachEnd(int offset) =>
      math.min(index.phonemes.length, offset + _fitReach);

  String? _writtenAs(int wi) => index.wordText?[wi]
      .replaceAll(_writtenMarksRe, '')
      .replaceAll('\u0670', '\u0627');

  String _soundsOf(int wi) =>
      index.phonemes.substring(index.words[wi].start, index.words[wi].end);

  int _sharedWith(int offset) {
    final cached = _sharedWords[offset];
    if (cached != null) return cached;
    final reach = _reachEnd(_declaredOffset);
    var n = 0;
    for (var a = _declaredFirst, b = index.wordAt(offset);
        a >= 0 && b >= 0 && index.words[a].start < reach;
        a = _spokenStep(a, 1), b = _spokenStep(b, 1)) {
      final text = _writtenAs(a);
      if ((text == null || text != _writtenAs(b)) &&
          _soundsOf(a) != _soundsOf(b)) {
        break;
      }
      n++;
    }
    var ours = '';
    var theirs = '';
    for (var a = _declaredFirst, b = index.wordAt(offset), k = 0;
        a >= 0 && index.words[a].start < reach;) {
      if (ours.length <= theirs.length) {
        ours += _soundsOf(a);
        a = _spokenStep(a, 1);
        k++;
      } else if (b >= 0) {
        theirs += _soundsOf(b);
        b = _spokenStep(b, 1);
      } else {
        break;
      }
      final length = math.min(ours.length, theirs.length);
      if (ours.substring(0, length) != theirs.substring(0, length)) break;
      if (ours.length == theirs.length && k > n) n = k;
    }
    _sharedWords[offset] = n;
    return n;
  }

  int _declaredWord(int k) {
    var wi = _declaredFirst;
    for (var i = 0; i < k && _spokenStep(wi, 1) >= 0; i++) {
      wi = _spokenStep(wi, 1);
    }
    return wi;
  }

  GrowingFit _rivalFit(_OnsetFits fits, int start) => fits.rivals.putIfAbsent(
      start, () => GrowingFit(index.phonemes, start, _reachEnd(start)));

  int? _grow(GrowingFit fit, String text, [double bar = double.infinity]) {
    final n = text.length;
    for (var cost = fit.cost(); fit.heard < n; cost = fit.cost()) {
      if (cost == null || cost >= bar) return cost;
      fit.push(text[fit.heard]);
    }
    return fit.cost();
  }

  double _contestLimit(_OnsetFits fits, double cost, String text, int floor) {
    final bar = cost + _distinct;
    var fewest = double.infinity;
    bool inPlay(int start, int shared) {
      if (start == _declaredAyah || shared >= fewest) return false;
      final rival = _grow(_rivalFit(fits, start), text, bar);
      if (rival == null || rival >= bar) return false;
      fewest = shared.toDouble();
      return fewest <= floor;
    }

    for (final entry in fitBounds(
        index.phonemes, _ayahOpenings(index), _reachEnd, text, bar)) {
      if (inPlay(entry.start, _sharedWith(entry.start))) return fewest;
    }
    for (final start in _leadStarts) {
      if (inPlay(start, 0)) return fewest;
    }
    return fewest;
  }

  bool _nearDeclared(int offset) {
    final wi = index.wordAt(offset);
    return _leadTail != null && wi >= _leadTail.from && wi <= _nearEnd;
  }

  int _rivalAhead(_OnsetFits fits, double cost, String text) {
    final bar = cost - options.minSeparation * unitCost;
    if (bar <= 0) return -1;
    var found = -1;
    final near = <({int start, int cost})>[];
    bool ahead(int start) {
      if (start == _declaredAyah) return false;
      final rival = _grow(_rivalFit(fits, start), text, bar);
      if (rival == null || rival >= bar) return false;
      if (!_declaredMove) return true;
      if (found < 0) found = start;
      if (_nearDeclared(start)) near.add((start: start, cost: rival));
      return false;
    }

    for (final entry in fitBounds(
        index.phonemes, _ayahOpenings(index), _reachEnd, text, bar)) {
      if (ahead(entry.start)) return entry.start;
    }
    for (final start in _leadStarts) {
      if (ahead(start)) return start;
    }
    if (near.isEmpty) return found;
    final best = near.map((r) => r.cost).reduce(math.min);
    final alike = [
      for (final r in near)
        if (r.cost < best + _distinct) r.start,
    ];
    if (alike.length == 1) return alike.first;
    if (text.length < _fitReach) return _heldRival;
    final before = alike.where((s) => s < _declaredOffset).toList();
    return before.isNotEmpty ? before.reduce(math.max) : alike.reduce(math.min);
  }

  int? _hearContest(DecodedPhoneme ph) {
    final c = _openingContest!;
    c.text += ph.p;
    for (var i = 0; i < ph.p.length; i++) {
      c.frames.add((start: ph.start, end: ph.end, conf: ph.conf));
    }
    final n = c.text.length;
    final cost = _grow(c.fits.declared, c.text);
    final fails = cost == null || cost / unitCost / n > _confirmCost;
    final rival = !fails
        ? _rivalAhead(c.fits, cost.toDouble(), c.text)
        : _declaredMove
            ? _rivalAhead(
                c.fits,
                math.min(
                    cost?.toDouble() ?? double.infinity,
                    _confirmCost * unitCost * n +
                        options.minSeparation * unitCost),
                c.text,
              )
            : -1;
    c.held = rival == _heldRival;
    if (c.held) return null;
    if (fails || rival >= 0) {
      _openingContest = null;
      return _declaredMove && rival >= 0 && _nearDeclared(rival) ? rival : -1;
    }
    final shared = n >= _fitReach
        ? double.infinity
        : _contestLimit(c.fits, cost.toDouble(), c.text, -1);
    if (shared.isInfinite) {
      _openingContest = null;
    } else {
      c.shows = math.max(c.shows, _declaredWord(shared.toInt() - 1));
    }
    return null;
  }

  SpanAlignment? _fitAt(int offset, String text) => alignSubstring(
      index.phonemes, offset, _reachEnd(offset), text, (o) => o == offset,
      strictStart: true);

  ({_Match m, int n, int base, _OpeningContest? contest})? _declaredLock() {
    for (var k = 0; k < _onsets.length; k++) {
      final said = _opening.substring(_onsets[k]);
      final cut = _leadingPhrases(said, _openingPhrases);
      final text = said.substring(cut);
      final n = text.length;
      if (n < _declaredFloor || n > _window) continue;
      var fits = _onsetFits[k];
      if (fits == null || fits.cut != cut) {
        fits = _onsetFits[k] = _OnsetFits(
          cut: cut,
          declared: GrowingFit(
              index.phonemes, _declaredOffset, _reachEnd(_declaredOffset)),
          phrases: [
            for (final ph in _openingPhrases) GrowingFit(ph.p, 0, ph.p.length)
          ],
        );
      }
      if (k + 1 < _onsets.length && fits.other == null) {
        final beforeLen = math.max(0, _onsets[k + 1] - _onsets[k] - cut);
        final before = text.substring(0, math.min(beforeLen, text.length));
        final lead = GrowingFit(
            index.phonemes, _declaredOffset, _reachEnd(_declaredOffset));
        for (var i = 0; i < before.length; i++) {
          lead.push(before[i]);
        }
        final c = lead.cost();
        fits.other = before.length >= _declaredMin &&
            (c == null || c / unitCost / before.length > _confirmCost);
      }
      if (fits.other == true) continue;
      final cost = _grow(fits.declared, text);
      if (cost == null || cost / unitCost / n > _confirmCost) continue;
      var phraseFits = false;
      for (final pfit in fits.phrases) {
        final b = _grow(pfit, text);
        if (b != null && b <= cost) {
          phraseFits = true;
          break;
        }
      }
      if (phraseFits) continue;
      final a = _fitAt(_declaredOffset, text);
      if (a == null || a.start != _declaredOffset || a.per > options.maxPer) {
        continue;
      }
      final shared = _contestLimit(fits, cost.toDouble(), text, 0);
      if (shared == 0) continue;
      final contest = shared.isInfinite
          ? null
          : _OpeningContest(
              fits: fits,
              text: text,
              frames: _openingFrames.sublist(_onsets[k] + cut),
              shows: _declaredWord(shared.toInt() - 1),
            );
      return (
        m: _Match(
          offset: a.start,
          length: a.end - a.start,
          cost: a.cost.toDouble(),
          per: a.per,
          votes: 0,
          path: a.path,
        ),
        n: n,
        base: _onsets[k] + cut,
        contest: contest,
      );
    }
    return null;
  }

  void _hearOpening(DecodedPhoneme ph) {
    if (_openingEnd < 0 || _isPause(_openingEnd, ph.start)) {
      _onsets.add(_opening.length);
      _onsetFits.add(null);
    }
    _openingEnd = ph.end;
    if (_onsets.isEmpty) return;
    _opening += ph.p;
    for (var i = 0; i < ph.p.length; i++) {
      _openingFrames.add((start: ph.start, end: ph.end, conf: ph.conf));
    }
    while (_onsets.isNotEmpty &&
        _opening.length - _onsets.first > _window + _longestPhrase) {
      _onsets.removeAt(0);
      _onsetFits.removeAt(0);
    }
    final keep = _onsets.isNotEmpty ? _onsets.first : _opening.length;
    if (keep > 0) {
      _opening = _opening.substring(keep);
      _openingFrames = _openingFrames.sublist(keep);
      _onsets = [for (final o in _onsets) o - keep];
    }
  }

  PositionEvent _openingLock(
      ({_Match m, int n, int base, _OpeningContest? contest}) lock,
      {bool midTake = false}) {
    final m = lock.m;
    final n = lock.n;
    final base = lock.base;
    final contest = lock.contest;
    final framesSnap =
        List<({int start, int end, double conf})>.of(_openingFrames);
    ({int start, int end, double conf})? heardAt(int j) {
      final idx = base + j;
      return idx >= 0 && idx < framesSnap.length ? framesSnap[idx] : null;
    }

    var word = _lockWord(m, heardAt);
    if (word > _declaredFirst &&
        word == _lastWord(m) &&
        _lockEntry(m, heardAt).matches < _advanceMatches &&
        _spokenStep(word, -1) >= _firstWord(m)) {
      word = _spokenStep(word, -1);
    }
    final shown = contest != null ? math.min(word, contest.shows) : word;
    final end = _ref(shown);
    final cost = m.cost / unitCost / n;
    final confidence = math.max(0.0, 1.0 - m.per / options.maxPer) *
        math.max(0.0, 1.0 - cost / options.maxCost);
    final event = PositionEvent(
      timeMs: _lastFrame * (_frameMs ?? 0),
      referenceVersion: index.version,
      expected: _expectedFor(end),
      observed: [
        PositionCandidate(
            end, _ref(_firstWord(m)), end, confidence, cost, m.per)
      ],
      state: 'locked',
    );
    if (longestSpanAt(_allSpans, _lastWord(m)) != null) _arm = true;
    _hyps?.reset();
    final out = _emit(event);
    _lockEvent = out;
    _startLocal(m, heardAt);
    _openingContest = contest;
    if (contest != null) _pageLit(contest, out);
    if (!midTake) {
      _heardEnd = _openingEnd;
      _posteriors = null;
    }
    _cell = [];
    _opening = '';
    _openingFrames = [];
    _onsets = [];
    _onsetFits = [];
    return out;
  }

  PositionEvent? _rivalLock(int offset, _OpeningContest contest) {
    final text = contest.text;
    final frames = contest.frames;
    final a = _fitAt(offset, text);
    if (a == null || a.start != offset || a.per > options.maxPer) return null;
    final m = _Match(
      offset: a.start,
      length: a.end - a.start,
      cost: a.cost.toDouble(),
      per: a.per,
      votes: 0,
      path: a.path,
    );
    ({int start, int end, double conf})? heardAt(int j) =>
        j >= 0 && j < frames.length ? frames[j] : null;
    final word = _lockWord(m, heardAt);
    final end = _ref(word);
    final cost = m.cost / unitCost / text.length;
    final confidence = math.max(0.0, 1.0 - m.per / options.maxPer) *
        math.max(0.0, 1.0 - cost / options.maxCost);
    final withdrawn = <WordRef>[];
    final sortedLit = contest.lit.toList()..sort();
    for (final wi in sortedLit) {
      if (wi >= _firstWord(m) && wi <= word) continue;
      withdrawn.add(_ref(wi));
    }
    final event = PositionEvent(
      timeMs: _lastFrame * (_frameMs ?? 0),
      referenceVersion: index.version,
      expected: _expectedFor(end),
      observed: [
        PositionCandidate(
            end, _ref(_firstWord(m)), end, confidence, cost, m.per)
      ],
      state: 'locked',
      withdrawn: withdrawn.isNotEmpty ? withdrawn : null,
    );
    final out = _emit(event);
    _lockEvent = out;
    _forget();
    _startLocal(m, heardAt);
    _rejudge = 'after';
    _moved = (start: _firstWord(m), word: word);
    return out;
  }

  PositionEvent? _rejudgeOnset(DecodedPhoneme ph) {
    _hearOpening(ph);
    final lock = _declaredLock();
    if (lock == null && _opening.length <= _window) return null;
    _rejudge = null;
    final shown =
        _last != null && _last!.state == 'locked' && _last!.observed.isNotEmpty
            ? _last!.observed.first
            : null;
    final covers = shown != null &&
        _wordOf(shown.spanStart) <= _declaredFirst &&
        _wordOf(shown.word) >= _declaredFirst;
    final readOn = shown != null &&
        _wordOf(shown.spanStart) == _moved.start &&
        _wordOf(shown.word) > _moved.word;
    if (lock != null && !covers && !readOn) {
      _local = null;
      _weak = false;
      _pending = null;
      return _openingLock(lock, midTake: true);
    }
    _opening = '';
    _openingFrames = [];
    _onsets = [];
    _onsetFits = [];
    return null;
  }

  void _pageLit(_OpeningContest contest, PositionEvent event) {
    if (event.state != 'locked' || event.observed.isEmpty) return;
    final c = event.observed.first;
    final endWi = _wordOf(c.word);
    for (var wi = _wordOf(c.spanStart);
        wi >= 0 && wi <= endWi;
        wi = _spokenStep(wi, 1)) {
      contest.lit.add(wi);
    }
  }

  List<PositionEvent> push(PhonemeEvidence evidence) {
    var ev = evidence;
    if (_boundaryToken != null) {
      final split = splitBoundaries(ev, _boundaryToken);
      ev = split.evidence;
      if (split.boundaries.isNotEmpty) {
        _boundaryFrames.addAll(split.boundaries);
        if (_boundaryFrames.length > 512) {
          _boundaryFrames =
              _boundaryFrames.sublist(_boundaryFrames.length - 512);
        }
      }
    }
    _validate(ev);
    _frameMs = ev.frameMs;
    if (ev.posteriors != null) {
      _withPosteriors = true;
    } else {
      _decodedOnly = true;
    }
    if (_local != null || _reacquiring) return _follow(ev);
    if (ev.posteriors != null) {
      (_posteriors ??=
              PosteriorFrames(index.tokens.length, boundaryId: _boundaryId))
          .append(ev.posteriors!);
    }
    final opens = _declaredOffset >= 0 && !_everLocked;
    final events = <PositionEvent>[];
    final phs = ev.phonemes;
    final acqMs = options.acquireMs;
    for (var i = 0; i < phs.length; i++) {
      if (acqMs != null) {
        final at = (phs[i].start * _frameMs!) ~/ acqMs;
        while (at > _cellAt && _local == null) {
          events.addAll(_acquire(_cell));
          _cell = [];
          _cellAt++;
        }
        if (_local != null) {
          events.addAll(_follow(
              ev.copyWith(phonemes: phs.sublist(i), clearPosteriors: true)));
          return events;
        }
      }
      if (opens && !_everLocked) {
        _hearOpening(phs[i]);
        final lock = _declaredLock();
        if (lock != null) {
          if (phs[i].end + 1 > _lastFrame) _lastFrame = phs[i].end + 1;
          events.add(_openingLock(lock));
          events.addAll(_follow(ev.copyWith(
              phonemes: phs.sublist(i + 1), clearPosteriors: true)));
          return events;
        }
      }
      if (acqMs != null) _cell.add(phs[i]);
    }
    if (acqMs == null) return _acquire(ev.phonemes);
    final complete =
        ev.decodedTo == null ? 0 : (ev.decodedTo! * _frameMs!) ~/ acqMs;
    while (complete > _cellAt && _local == null) {
      events.addAll(_acquire(_cell));
      _cell = [];
      _cellAt++;
    }
    return events;
  }

  List<PositionEvent> end() {
    if (_local == null && !_reacquiring) {
      final events = _cell.isNotEmpty ? _acquire(_cell) : <PositionEvent>[];
      _cell = [];
      return [...events, ...(_local != null ? _endLocal() : _evaluate(true))];
    }
    return _endLocal();
  }
}
