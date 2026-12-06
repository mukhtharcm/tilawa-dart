import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../tilawa_flutter.dart';

/// Base class for events emitted by [TilawaWorker.events].
sealed class TilawaWorkerEvent {
  /// Monotonic session id matching the active recitation run.
  final int sessionId;
  const TilawaWorkerEvent(this.sessionId);
}

/// A word-level tracking position update from [Tracker].
final class TilawaPositionUpdate extends TilawaWorkerEvent {
  /// Tracker state: `'acquiring'`, `'locked'`, `'ambiguous'`, or `'lost'`.
  final String state;

  /// Session clock in milliseconds.
  final int timeMs;

  /// True when a misfit hold starts on the current locked ayah.
  final bool holdStart;

  /// Total number of matching candidate positions.
  final int totalMatches;

  /// Top candidate word positions, best first.
  final List<TilawaCandidate> candidates;

  const TilawaPositionUpdate({
    required int sessionId,
    required this.state,
    required this.timeMs,
    required this.holdStart,
    required this.totalMatches,
    required this.candidates,
  }) : super(sessionId);
}

/// One candidate word position in the Quran.
final class TilawaCandidate {
  final int surah;
  final int ayah;
  final int word;
  final double confidence;

  const TilawaCandidate({
    required this.surah,
    required this.ayah,
    required this.word,
    required this.confidence,
  });

  @override
  String toString() => '$surah:$ayah:$word (${(confidence * 100).round()}%)';
}

/// A recitation mistake update from Tilawa v2 [Checker].
final class TilawaMistakeUpdate extends TilawaWorkerEvent {
  /// Stable mistake id updated as it moves from suspected -> confirmed -> resolved.
  final String id;

  /// Session clock in milliseconds.
  final int timeMs;

  /// `'suspected'`, `'confirmed'`, `'resolved'`, or `'uncertain'`.
  final String state;

  /// Error class such as `'wrong_word'`, `'omitted_word'`, `'added_word'`,
  /// `'skipped_passage'`, `'short_vowel'`, `'missing_shadda'`, or `'madd_natural'`.
  final String errorClass;

  final int surah;
  final int ayah;
  final int word;

  /// Raw Tilawa phoneme sequence expected at this word (for display, use [expectedWord]).
  final String? expected;

  /// Human-readable Uthmani Arabic word(s) expected at this location (from `ref-v3.json`).
  final String? expectedWord;

  /// Raw Tilawa phoneme sequence observed from the reciter, if available.
  final String? observed;
  final double confidence;

  const TilawaMistakeUpdate({
    required int sessionId,
    required this.id,
    required this.timeMs,
    required this.state,
    required this.errorClass,
    required this.surah,
    required this.ayah,
    required this.word,
    this.expected,
    this.expectedWord,
    this.observed,
    required this.confidence,
  }) : super(sessionId);

  bool get isConfirmed => state == 'confirmed';
  bool get isResolved => state == 'resolved';
}

/// Emitted after [TilawaWorker.stop] drains the audio tail and flushes final events.
final class TilawaSessionEnded extends TilawaWorkerEvent {
  /// Total audio duration fed during this session, in seconds.
  final double audioSeconds;

  /// Real-time factor (`decodeSeconds / audioSeconds`), or `null` if no audio was fed.
  final double? realTimeFactor;

  const TilawaSessionEnded({
    required int sessionId,
    required this.audioSeconds,
    this.realTimeFactor,
  }) : super(sessionId);
}

/// Emitted when an error occurs inside the background isolate.
final class TilawaWorkerError extends TilawaWorkerEvent {
  final String message;
  final String stackTrace;

  const TilawaWorkerError({
    required int sessionId,
    required this.message,
    required this.stackTrace,
  }) : super(sessionId);
}

/// Runs Tilawa v2 feature extraction, ONNX Runtime inference, [Tracker], and
/// [Checker] in a dedicated background Dart [Isolate] so UI rendering stays at
/// 60/120 fps.
///
/// Automatically initializes [BackgroundIsolateBinaryMessenger] so
/// `flutter_onnxruntime` platform calls work cleanly from the worker isolate.
class TilawaWorker {
  final Isolate _isolate;
  final SendPort _send;
  final ReceivePort _rx;
  final StreamController<TilawaWorkerEvent> _events =
      StreamController<TilawaWorkerEvent>.broadcast();
  final Completer<void> _ready = Completer<void>();

  int _sessionId = 0;
  bool _disposed = false;

  TilawaWorker._(this._isolate, this._send, this._rx, Stream<dynamic> stream) {
    stream.listen(_onMessage);
  }

  /// Broadcast stream of position, mistake, session-end, and error events.
  Stream<TilawaWorkerEvent> get events => _events.stream;

  /// Current active session id.
  int get currentSessionId => _sessionId;

  /// Spawns a background isolate, loads the Quran reference index and ONNX
  /// model from [modelPath], and resolves once ready for audio streaming.
  static Future<TilawaWorker> spawn({
    required String modelPath,
    required Uint8List refV3JsonGz,
    String? phrasesJson,
    String tier = 'lite',
    int intraOpNumThreads = 2,
    RootIsolateToken? rootToken,
    Duration initTimeout = const Duration(seconds: 60),
  }) async {
    final rx = ReceivePort();
    final token = rootToken ?? RootIsolateToken.instance;
    final isolate = await Isolate.spawn(
      _workerMain,
      (port: rx.sendPort, rootToken: token),
      debugName: 'tilawa-worker',
    );
    final broadcast = rx.asBroadcastStream();
    final send = await broadcast.first as SendPort;
    final worker = TilawaWorker._(isolate, send, rx, broadcast);
    send.send({
      'cmd': 'init',
      'modelPath': modelPath,
      'refGz': TransferableTypedData.fromList([refV3JsonGz]),
      if (phrasesJson != null) 'phrases': phrasesJson,
      'tier': tier,
      'threads': intraOpNumThreads,
    });
    await worker._ready.future.timeout(initTimeout);
    return worker;
  }

  /// Starts a whole-Quran free-recitation session.
  ///
  /// Set [checkMistakes] to `true` to also emit [TilawaMistakeUpdate] events.
  int startFreeRecitation({bool checkMistakes = true}) {
    _checkNotDisposed();
    _sessionId++;
    _send.send({
      'cmd': 'start',
      'mode': 'free',
      'session': _sessionId,
      'checkMistakes': checkMistakes,
    });
    return _sessionId;
  }

  /// Starts a memorization (Hifz) session scoped to [passage].
  int startMemorization(
    MemorizationPassage passage, {
    bool checkMistakes = true,
  }) {
    _checkNotDisposed();
    _sessionId++;
    _send.send({
      'cmd': 'start',
      'mode': 'memorization',
      'surah': passage.surah,
      'fromAyah': passage.fromAyah,
      'toAyah': passage.toAyah,
      'session': _sessionId,
      'checkMistakes': checkMistakes,
    });
    return _sessionId;
  }

  /// Feeds raw 16-bit signed little-endian mono PCM audio bytes (typically 16 kHz).
  void pushPcm16(Uint8List pcm16, {int sampleRate = 16000}) {
    if (_disposed) return;
    _send.send({
      'cmd': 'audio_pcm16',
      'pcm': TransferableTypedData.fromList([pcm16]),
      'sampleRate': sampleRate,
    });
  }

  /// Feeds normalized float32 mono audio samples (`-1.0..1.0`).
  void pushFloat32(Float32List samples, {int sampleRate = 16000}) {
    if (_disposed) return;
    _send.send({
      'cmd': 'audio_f32',
      'samples': TransferableTypedData.fromList([
        samples.buffer.asUint8List(
          samples.offsetInBytes,
          samples.lengthInBytes,
        )
      ]),
      'sampleRate': sampleRate,
    });
  }

  /// Stops the current session, drains any buffered audio, and emits [TilawaSessionEnded].
  void stop() {
    if (_disposed) return;
    _send.send({'cmd': 'stop'});
  }

  /// Releases the native ONNX session and terminates the background isolate.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _send.send({'cmd': 'dispose'});
    await Future<void>.delayed(const Duration(milliseconds: 150));
    _isolate.kill(priority: Isolate.immediate);
    _rx.close();
    await _events.close();
  }

  void _checkNotDisposed() {
    if (_disposed) throw StateError('TilawaWorker has already been disposed');
  }

  void _onMessage(dynamic raw) {
    if (raw is! Map) return;
    final m = raw.cast<String, dynamic>();
    switch (m['type']) {
      case 'ready':
        if (!_ready.isCompleted) _ready.complete();
      case 'error':
        final msg = m['message'] as String? ?? 'Unknown worker error';
        final st = m['stack'] as String? ?? '';
        if (!_ready.isCompleted) {
          _ready.completeError(StateError(msg));
        } else if (!_events.isClosed) {
          _events.add(TilawaWorkerError(
            sessionId: m['session'] as int? ?? _sessionId,
            message: msg,
            stackTrace: st,
          ));
        }
      case 'position':
        final sid = m['session'] as int? ?? 0;
        if (sid != _sessionId || _events.isClosed) return;
        final rawCandidates = (m['candidates'] as List?) ?? const [];
        _events.add(TilawaPositionUpdate(
          sessionId: sid,
          state: m['state'] as String? ?? 'acquiring',
          timeMs: m['timeMs'] as int? ?? 0,
          holdStart: m['hold'] == true,
          totalMatches: m['count'] as int? ?? rawCandidates.length,
          candidates: [
            for (final c in rawCandidates)
              TilawaCandidate(
                surah: (c as List)[0] as int,
                ayah: c[1] as int,
                word: c[2] as int,
                confidence: (c[3] as num).toDouble(),
              ),
          ],
        ));
      case 'mistake':
        final sid = m['session'] as int? ?? 0;
        if (sid != _sessionId || _events.isClosed) return;
        _events.add(TilawaMistakeUpdate(
          sessionId: sid,
          id: m['id'] as String,
          timeMs: m['timeMs'] as int? ?? 0,
          state: m['state'] as String? ?? 'suspected',
          errorClass: m['errorClass'] as String? ?? 'wrong_word',
          surah: m['surah'] as int? ?? 0,
          ayah: m['ayah'] as int? ?? 0,
          word: m['word'] as int? ?? 0,
          expected: m['expected'] as String?,
          expectedWord: m['expectedWord'] as String?,
          observed: m['observed'] as String?,
          confidence: (m['confidence'] as num?)?.toDouble() ?? 0,
        ));
      case 'stopped':
        if (_events.isClosed) return;
        _events.add(TilawaSessionEnded(
          sessionId: m['session'] as int? ?? _sessionId,
          audioSeconds: (m['audioSec'] as num?)?.toDouble() ?? 0,
          realTimeFactor: (m['rtf'] as num?)?.toDouble(),
        ));
    }
  }
}

void _workerMain(({SendPort port, RootIsolateToken? rootToken}) args) {
  if (args.rootToken != null) {
    BackgroundIsolateBinaryMessenger.ensureInitialized(args.rootToken!);
  }
  final rx = ReceivePort();
  args.port.send(rx.sendPort);
  final host = _IsolateHost(args.port);
  rx.listen((m) {
    if (m is Map) host.enqueue(m.cast<String, dynamic>());
  });
}

class _IsolateHost {
  final SendPort out;
  TilawaEngine? engine;
  TilawaSession? session;
  StreamSubscription<EngineEvent>? sessionSub;
  int sessionId = 0;
  int fedSamples = 0;
  double decodeSeconds = 0;
  Future<void> _queue = Future<void>.value();

  _IsolateHost(this.out);

  void enqueue(Map<String, dynamic> m) {
    _queue = _queue.then((_) async {
      try {
        await _handle(m);
      } catch (e, st) {
        out.send({
          'type': 'error',
          'session': sessionId,
          'message': '$e',
          'stack': '$st',
        });
      }
    });
  }

  Future<void> _handle(Map<String, dynamic> m) async {
    switch (m['cmd']) {
      case 'init':
        await _closeSession();
        await engine?.dispose();
        engine = null;

        final gz =
            (m['refGz'] as TransferableTypedData).materialize().asUint8List();
        final refJson =
            jsonDecode(utf8.decode(gzip.decode(gz))) as Map<String, dynamic>;
        final reference = loadReferenceIndex(refJson);
        final phrasesRaw = m['phrases'] as String?;
        final phrases = phrasesRaw != null
            ? parsePhrases(jsonDecode(phrasesRaw) as Map<String, dynamic>)
            : const <Phrase>[];
        final tier = m['tier'] as String? ?? 'lite';
        final manifest = tier == 'full'
            ? TilawaModelRegistry.v2FullManifest
            : TilawaModelRegistry.v2LiteManifest;
        final backend = await FlutterOrtSessionBackend.loadFile(
          m['modelPath'] as String,
          intraOpNumThreads: m['threads'] as int? ?? 2,
        );
        engine = TilawaEngine(
          backend: backend,
          manifest: manifest,
          reference: reference,
          phrases: phrases,
        );
        out.send({'type': 'ready'});

      case 'start':
        await _closeSession();
        final eng = engine;
        if (eng == null) throw StateError('TilawaWorker not initialized');
        sessionId = m['session'] as int? ?? 0;
        fedSamples = 0;
        decodeSeconds = 0;
        final checkMistakes = m['checkMistakes'] != false;
        final mode = m['mode'] as String? ?? 'free';
        final activeEngine = checkMistakes
            ? eng
            : TilawaEngine(
                backend: eng.backend,
                manifest: eng.manifest,
                reference: eng.reference,
                phrases: eng.phrases,
                enableChecker: false,
              );
        final s = mode == 'memorization'
            ? activeEngine.startMemorization(
                MemorizationPassage(
                  surah: m['surah'] as int,
                  fromAyah: m['fromAyah'] as int,
                  toAyah: m['toAyah'] as int,
                ),
              )
            : activeEngine.startFreeRecitation();
        session = s;
        sessionSub = s.events.listen(_forwardEvent);

      case 'audio_pcm16':
        final s = session;
        if (s == null) return;
        final pcm =
            (m['pcm'] as TransferableTypedData).materialize().asUint8List();
        final samples = pcm16ToFloat(pcm);
        final rate = m['sampleRate'] as int? ?? 16000;
        final sw = Stopwatch()..start();
        await s.pushAudio(samples, sampleRate: rate);
        decodeSeconds += sw.elapsedMicroseconds / 1e6;
        fedSamples += samples.length;

      case 'audio_f32':
        final s = session;
        if (s == null) return;
        final bytes =
            (m['samples'] as TransferableTypedData).materialize().asUint8List();
        final samples = bytes.buffer.asFloat32List(
          bytes.offsetInBytes,
          bytes.lengthInBytes ~/ 4,
        );
        final rate = m['sampleRate'] as int? ?? 16000;
        final sw = Stopwatch()..start();
        await s.pushAudio(samples, sampleRate: rate);
        decodeSeconds += sw.elapsedMicroseconds / 1e6;
        fedSamples += samples.length;

      case 'stop':
        final s = session;
        if (s == null) return;
        await s.end();
        await _closeSession();
        final sec = fedSamples / 16000.0;
        out.send({
          'type': 'stopped',
          'session': sessionId,
          'audioSec': sec,
          'rtf': sec > 0 ? decodeSeconds / sec : null,
        });

      case 'dispose':
        await _closeSession();
        await engine?.dispose();
        engine = null;
    }
  }

  void _forwardEvent(EngineEvent e) {
    if (e is PositionEvent) {
      out.send({
        'type': 'position',
        'session': sessionId,
        'state': e.state,
        'timeMs': e.timeMs,
        'count': e.observed.length,
        if (e.holdStart) 'hold': true,
        'candidates': [
          for (final c in e.observed.take(5))
            [c.word.surah, c.word.ayah, c.word.word, c.confidence],
        ],
      });
    } else if (e is CheckerEvent) {
      out.send({
        'type': 'mistake',
        'session': sessionId,
        'id': e.id,
        'timeMs': e.timeMs,
        'state': e.state,
        'errorClass': e.errorClass,
        'surah': e.location.surah,
        'ayah': e.location.ayah,
        'word': e.location.word,
        if (e.expected != null) 'expected': e.expected,
        if (e.expectedWord != null) 'expectedWord': e.expectedWord,
        if (e.observed != null) 'observed': e.observed,
        'confidence': e.confidence,
      });
    }
  }

  Future<void> _closeSession() async {
    await sessionSub?.cancel();
    sessionSub = null;
    await session?.dispose();
    session = null;
  }
}
