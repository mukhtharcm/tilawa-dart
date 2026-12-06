// High-level TilawaEngine & TilawaSession API aligned with `@tilawa/core` 2.1.0.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import '../engine/checker.dart';
import '../engine/duration.dart';
import '../engine/events.dart';
import '../engine/evidence.dart';
import '../engine/multihead.dart';
import '../engine/reference.dart';
import '../engine/tracker.dart';
import '../runtime/listener.dart';
import '../runtime/model_manifest.dart';
import '../runtime/ort_backend.dart';

/// Pluggable mistake checker interface for [TilawaSession].
abstract interface class SessionChecker {
  List<CheckerEvent> push(
      PhonemeEvidence evidence, List<EngineEvent> positionEvents);
  List<CheckerEvent> end([List<EngineEvent> positionEvents = const []]);
  List<CheckerEvent> mistakes();
  List<DurationRatio> durations();
}

class _DefaultSessionChecker implements SessionChecker {
  final Checker _inner;
  _DefaultSessionChecker(this._inner);

  @override
  List<CheckerEvent> push(
          PhonemeEvidence evidence, List<EngineEvent> positionEvents) =>
      _inner.push(evidence, positionEvents);

  @override
  List<CheckerEvent> end([List<EngineEvent> positionEvents = const []]) =>
      _inner.end(positionEvents);

  @override
  List<CheckerEvent> mistakes() => _inner.mistakes();

  @override
  List<DurationRatio> durations() => _inner.durations();
}

typedef SessionCheckerFactory = SessionChecker Function(
  ReferenceIndex index, {
  List<Phrase> phrases,
  ({WordRef from, WordRef to})? passage,
  SessionPolicy policy,
});

/// Default factory wiring the full Tilawa v2 [Checker].
SessionChecker defaultCheckerFactory(
  ReferenceIndex index, {
  List<Phrase> phrases = const [],
  ({WordRef from, WordRef to})? passage,
  SessionPolicy policy = const SessionPolicy(),
}) {
  final confirm = switch (policy.confirm) {
    ConfirmAfterDelay(:final delay) =>
      CheckerConfirmDelay(delay.inMilliseconds),
    ConfirmAfterNextWord() => const CheckerConfirmNextWord(),
  };
  return _DefaultSessionChecker(
    Checker(
      index,
      CheckerOptions(
        phrases: phrases,
        passage: passage,
        policy: CheckerPolicy(
          confirm: confirm,
          countResolved: policy.countSelfCorrections,
          minConfidence: policy.minConfidence,
          refinements: policy.checkerRefinements,
        ),
        v2: policy.checkerV2,
      ),
    ),
  );
}

sealed class ConfirmPolicy {
  const ConfirmPolicy();
}

class ConfirmAfterDelay extends ConfirmPolicy {
  final Duration delay;
  const ConfirmAfterDelay([this.delay = const Duration(milliseconds: 2500)]);
}

class ConfirmAfterNextWord extends ConfirmPolicy {
  const ConfirmAfterNextWord();
}

class SessionPolicy {
  final bool countSelfCorrections;
  final ConfirmPolicy confirm;
  final double minConfidence;
  final int? evidenceMs;
  final TrackerRefinements trackerRefinements;
  final CheckerRefinements checkerRefinements;
  final CheckerV2Options checkerV2;

  const SessionPolicy({
    this.countSelfCorrections = false,
    this.confirm = const ConfirmAfterDelay(),
    this.minConfidence = 0.6,
    this.evidenceMs,
    this.trackerRefinements = const TrackerRefinements(),
    this.checkerRefinements = const CheckerRefinements(),
    this.checkerV2 = const CheckerV2Options(),
  });
}

class MemorizationPassage {
  final int surah;
  final int fromAyah;
  final int toAyah;

  const MemorizationPassage({
    required this.surah,
    required this.fromAyah,
    required this.toAyah,
  });
}

class DeclaredPassage {
  final int surah;
  final int fromAyah;
  final int toAyah;
  final WordRef from;
  final WordRef to;

  const DeclaredPassage({
    required this.surah,
    required this.fromAyah,
    required this.toAyah,
    required this.from,
    required this.to,
  });
}

enum SessionState { active, ending, ended, disposed }

/// Cuts an evidence stream into cells of [cellMs] ms of audio by phoneme start,
/// matching `@tilawa/core` `src/runtime/session.ts` `evidenceGrid`.
class EvidenceGrid {
  final int cellMs;
  List<DecodedPhoneme> _held = [];
  int _frameMs = 0;
  String _inventory = '';
  int? _postK;
  int _postStartFrame = 0;
  final List<int> _postIds = [];
  final List<double> _postProbs = [];
  final HeadsBuffer _heads = HeadsBuffer();

  EvidenceGrid(this.cellMs);

  int _cellOf(int frame) => (frame * _frameMs) ~/ cellMs;

  PhonemeEvidence _cut(int n, int until, {int? decodedTo}) {
    final slice = _held.sublist(0, n);
    _held = _held.sublist(n);
    TopKPosteriors? posteriors;
    MultiHeadPosteriors? heads;
    final k = _postK;
    if (k != null) {
      final avail = _postIds.length ~/ k;
      final endAvail = _postStartFrame + avail;
      final targetEnd = until < endAvail ? until : endAvail;
      final take = math.max(0, targetEnd - _postStartFrame);
      final count = take * k;
      posteriors = TopKPosteriors(
        k: k,
        startFrame: _postStartFrame,
        nFrames: take,
        ids: _postIds.sublist(0, count),
        probs: _postProbs.sublist(0, count),
      );
      _postIds.removeRange(0, count);
      _postProbs.removeRange(0, count);
      _postStartFrame += take;
      if (_heads.length > 0) {
        heads = _heads.take(take);
      }
    }
    return PhonemeEvidence(
      _inventory,
      _frameMs,
      slice,
      posteriors: posteriors,
      heads: heads,
      decodedTo: decodedTo,
    );
  }

  void add(PhonemeEvidence e) {
    _frameMs = e.frameMs;
    _inventory = e.inventory;
    _held.addAll(e.phonemes);
    final p = e.posteriors;
    if (p != null) {
      if (_postK == null) {
        _postK = p.k;
        _postStartFrame = p.startFrame;
      }
      _postIds.addAll(p.ids);
      _postProbs.addAll(p.probs);
    }
    if (e.heads != null) {
      _heads.add(e.heads!);
    }
  }

  List<PhonemeEvidence> ready([int? decoded]) {
    final out = <PhonemeEvidence>[];
    while (_held.isNotEmpty) {
      final c = _cellOf(_held.first.start);
      final n = _held.indexWhere((p) => _cellOf(p.start) > c);
      if (n < 0 && !(decoded != null && _cellOf(decoded) > c)) break;
      final end = (((c + 1) * cellMs) / _frameMs).ceil();
      out.add(_cut(n < 0 ? _held.length : n, n < 0 ? end : _held[n].start,
          decodedTo: end));
    }
    return out;
  }

  List<PhonemeEvidence> rest() {
    final out = ready();
    if (_held.isNotEmpty || _postIds.isNotEmpty) {
      out.add(_cut(_held.length, 1 << 30));
    }
    return out;
  }
}

/// One live or replay Quran recitation session.
class TilawaSession {
  final String mode; // 'free' | 'memorization'
  final DeclaredPassage? passage;
  final SessionPolicy policy;
  final CapabilityEvent capabilities;
  final bool recordEvidence;

  final Tracker _tracker;
  final SessionChecker? _checker;
  final TilawaListener? _listener;
  final EvidenceGrid _cells;

  final StreamController<EngineEvent> _events =
      StreamController<EngineEvent>.broadcast();
  final List<PhonemeEvidence> _recorded = [];
  SessionState _state = SessionState.active;
  Future<void> _queue = Future<void>.value();
  Future<List<EngineEvent>>? _endingFuture;

  TilawaSession._({
    required this.mode,
    required this.passage,
    required this.policy,
    required this.capabilities,
    required this.recordEvidence,
    required Tracker tracker,
    required SessionChecker? checker,
    required TilawaListener? listener,
    required int cellMs,
  })  : _tracker = tracker,
        _checker = checker,
        _listener = listener,
        _cells = EvidenceGrid(cellMs);

  SessionState get state => _state;

  /// Stream of [PositionEvent] and [CheckerEvent] emissions.
  Stream<EngineEvent> get events => _events.stream;

  List<EngineEvent> _emit(List<EngineEvent> batch) {
    if (_state != SessionState.disposed) {
      for (final e in batch) {
        _events.add(e);
      }
    }
    return batch;
  }

  List<EngineEvent> _step(PhonemeEvidence e) {
    if (recordEvidence) _recorded.add(e);
    final posEvents = _tracker.push(trackerInput(e));
    final chkEvents = _checker?.push(e, posEvents) ?? const <CheckerEvent>[];
    return _emit(<EngineEvent>[...posEvents, ...chkEvents]);
  }

  List<EngineEvent> _finish() {
    final posEvents = _tracker.end();
    final chkEvents = _checker?.end(posEvents) ?? const <CheckerEvent>[];
    return _emit(<EngineEvent>[...posEvents, ...chkEvents]);
  }

  Future<T> _serial<T>(Future<T> Function() fn) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await fn());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  /// Feeds raw audio samples (resampled automatically to 16 kHz) in strict call order.
  Future<List<EngineEvent>> pushAudio(Float32List samples, {int? sampleRate}) {
    final listener = _listener;
    if (listener == null) {
      throw StateError(
          'Session has no audio listener backend; use pushEvidence() instead');
    }
    if (_state != SessionState.active) {
      return Future.error(StateError('Session is $_state'));
    }
    return _serial(() async {
      if (_state != SessionState.active) return const <EngineEvent>[];
      final ev = await listener.push(samples, sampleRate: sampleRate);
      if (ev != null) _cells.add(ev);
      final out = <EngineEvent>[];
      for (final cell in _cells.ready(listener.decoded)) {
        out.addAll(_step(cell));
      }
      return out;
    });
  }

  /// Drains the audio listener and finalizes open tracker/checker state. Idempotent.
  Future<List<EngineEvent>> end() {
    if (_endingFuture != null) return _endingFuture!;
    _state = SessionState.ending;
    _endingFuture = _serial(() async {
      final out = <EngineEvent>[];
      final listener = _listener;
      if (listener != null) {
        final ev = await listener.end();
        if (ev != null) _cells.add(ev);
      }
      for (final cell in _cells.rest()) {
        out.addAll(_step(cell));
      }
      out.addAll(_finish());
      if (_state != SessionState.disposed) _state = SessionState.ended;
      await listener?.dispose();
      return out;
    });
    return _endingFuture!;
  }

  /// Bypasses the ONNX listener and feeds pre-decoded evidence directly (tests/replays).
  List<EngineEvent> pushEvidence(PhonemeEvidence evidence) {
    if (_state != SessionState.active) throw StateError('Session is $_state');
    _cells.add(evidence);
    final decoded = evidence.posteriors != null
        ? evidence.posteriors!.startFrame + evidence.posteriors!.nFrames
        : evidence.decodedTo;
    final out = <EngineEvent>[];
    for (final cell in _cells.ready(decoded)) {
      out.addAll(_step(cell));
    }
    return out;
  }

  List<EngineEvent> endEvidence() {
    final out = <EngineEvent>[];
    for (final cell in _cells.rest()) {
      out.addAll(_step(cell));
    }
    out.addAll(_finish());
    if (_state != SessionState.disposed) _state = SessionState.ended;
    return out;
  }

  List<CheckerEvent> mistakes() => _checker?.mistakes() ?? const [];

  List<DurationRatio> durations() => _checker?.durations() ?? const [];

  List<PhonemeEvidence> evidence() =>
      recordEvidence ? List.unmodifiable(_recorded) : const [];

  Future<void> dispose() async {
    if (_state == SessionState.disposed) return;
    _state = SessionState.disposed;
    await _listener?.dispose();
    await _events.close();
  }
}

/// Entry point holding a shared ONNX model session + Quran [ReferenceIndex].
class TilawaEngine {
  final OrtSessionBackend? backend;
  final ModelManifest manifest;
  final ReferenceIndex reference;
  final List<Phrase> phrases;
  final SessionCheckerFactory? checkerFactory;
  final bool recordEvidence;
  final CapabilityEvent capabilities;

  TilawaEngine({
    this.backend,
    required this.manifest,
    required this.reference,
    this.phrases = const [],
    SessionCheckerFactory? checkerFactory,
    bool enableChecker = true,
    this.recordEvidence = false,
    String? tier,
    String? modelRelease,
  })  : checkerFactory =
            checkerFactory ?? (enableChecker ? defaultCheckerFactory : null),
        capabilities = CapabilityEvent.forSupported(
          modelVersion: manifest.id,
          referenceVersion: reference.version,
          supportedClasses: (checkerFactory != null || enableChecker)
              ? manifest.supported
              : const [],
          sdkVersion: '0.2.0',
          modelRelease: modelRelease,
          modelSha256: manifest.sha256.isEmpty ? null : manifest.sha256,
          tier: tier,
          backend: backend?.backendName,
        ) {
    if (manifest.inventory != reference.inventoryId) {
      throw ArgumentError(
        'Model inventory "${manifest.inventory}" does not match reference "${reference.inventoryId}"',
      );
    }
  }

  DeclaredPassage _declare(MemorizationPassage p) {
    final firstWords = reference.words
        .where((w) =>
            w.surah == p.surah && w.ayah == p.fromAyah && w.end > w.start)
        .toList();
    final lastWords = reference.words
        .where(
            (w) => w.surah == p.surah && w.ayah == p.toAyah && w.end > w.start)
        .toList();
    if (firstWords.isEmpty || lastWords.isEmpty || p.toAyah < p.fromAyah) {
      throw RangeError('No passage ${p.surah}:${p.fromAyah}-${p.toAyah}');
    }
    return DeclaredPassage(
      surah: p.surah,
      fromAyah: p.fromAyah,
      toAyah: p.toAyah,
      from: firstWords.first.plain(),
      to: lastWords.last.plain(),
    );
  }

  TilawaSession _start(
      String mode, DeclaredPassage? passage, SessionPolicy policy) {
    final range = passage == null ? null : (from: passage.from, to: passage.to);
    final tracker = Tracker(
      reference,
      TrackerOptions(
        mode: mode,
        acquireMs: trackerAcquireMs,
        phrases: phrases,
        passage: range,
        refinements: policy.trackerRefinements,
      ),
    );
    final checker = checkerFactory?.call(
      reference,
      phrases: phrases,
      passage: range,
      policy: policy,
    );
    final listener = backend == null
        ? null
        : TilawaListener(
            backend: backend!,
            manifest: manifest,
            options: const ListenerOptions(posteriors: true, heads: true),
          );
    return TilawaSession._(
      mode: mode,
      passage: passage,
      policy: policy,
      capabilities: capabilities,
      recordEvidence: recordEvidence,
      tracker: tracker,
      checker: checker,
      listener: listener,
      cellMs: policy.evidenceMs ?? manifest.frameMs,
    );
  }

  /// Starts a free-recitation session searching the entire Quran.
  TilawaSession startFreeRecitation(
          [SessionPolicy policy = const SessionPolicy()]) =>
      _start('free', null, policy);

  /// Starts a memorization session scoped to [passage].
  TilawaSession startMemorization(
    MemorizationPassage passage, [
    SessionPolicy policy = const SessionPolicy(),
  ]) =>
      _start('memorization', _declare(passage), policy);

  Future<void> dispose() async {
    await backend?.dispose();
  }
}
