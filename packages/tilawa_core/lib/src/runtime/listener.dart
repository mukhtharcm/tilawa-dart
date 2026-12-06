// Streaming multi-head Zipformer2 phoneme listener.
// Direct Dart port of `@tilawa/core` `src/runtime/listener.ts` (v2.1.0),
// keeping all encoder state tensors as opaque backend handles between chunks.
import 'dart:math' as math;
import 'dart:typed_data';

import '../engine/evidence.dart';
import '../engine/multihead.dart';
import 'audio.dart';
import 'fbank.dart';
import 'model_manifest.dart';
import 'ort_backend.dart';
import 'snr.dart';

/// Known v2 and future v3 multi-head output names in Tilawa streaming ONNX graphs.
const List<String> tilawaV2Heads = [
  'inter1_log_probs',
  'timing_log_probs',
  'gem',
  'boundary',
  'conf',
  'tafkheem',
  'ghunna',
  'qalqalah',
];

bool isMultiHeadOutputs(Map<String, Object?> outputs) =>
    tilawaV2Heads.any(outputs.containsKey);

double _sigmoid(double x) => 1.0 / (1.0 + math.exp(-x));
double _round4(double x) => (x * 1e4).roundToDouble() / 1e4;

List<(int, double)> topKLogProbs(List<double> row, int k) {
  final best = <(int, double)>[];
  for (var i = 0; i < row.length; i++) {
    final v = row[i];
    if (best.length < k || v > best.last.$2) {
      var j = best.length < k ? best.length : k - 1;
      if (best.length < k) {
        best.add((i, v));
      }
      while (j > 0 && best[j - 1].$2 < v) {
        best[j] = best[j - 1];
        j--;
      }
      best[j] = (i, v);
    }
  }
  return [for (final (i, v) in best) (i, math.exp(v))];
}

class ListenerOptions {
  final bool posteriors;
  final bool? heads;
  final int topK;

  const ListenerOptions({
    this.posteriors = true,
    this.heads,
    this.topK = 5,
  });
}

/// Streaming phoneme listener: fbank -> Zipformer2 ONNX window loop -> greedy CTC + top-K + multi-head outputs.
class TilawaListener {
  final OrtSessionBackend backend;
  final ModelManifest manifest;
  final ListenerOptions options;

  final Fbank _fbank;
  final SnrEstimator _snr = SnrEstimator();
  final HeadsBuffer _heads = HeadsBuffer();

  Resampler? _resampler;
  Map<String, OrtTensorHandle>? _states;

  List<Float32List> _feats = [];
  int _consumed = 0;
  int _fbankFrames = 0;
  int _outFrames = 0;
  int _emitted = 0;
  int _prev = 0;
  DecodedPhoneme? _open;
  bool _carried = false;

  List<DecodedPhoneme> _done = [];
  List<int> _ids = [];
  List<double> _probs = [];

  bool _multi = false;
  List<double> _snrFrames = [];
  int _snrFrom = 0;

  bool get _wantHeads => options.heads ?? options.posteriors;
  int get frames => _fbankFrames;
  int get decoded => _emitted;
  bool get isMultiHead => _multi;

  TilawaListener({
    required this.backend,
    required this.manifest,
    this.options = const ListenerOptions(),
  }) : _fbank = Fbank(
          highFrequency: manifest.fbank.highFreq < 0
              ? manifest.sampleRate / 2.0 + manifest.fbank.highFreq
              : manifest.fbank.highFreq,
        );

  Future<Map<String, OrtTensorHandle>> _ensureStates() async {
    final existing = _states;
    if (existing != null) return existing;
    final init = <String, OrtTensorHandle>{};
    for (final s in manifest.states) {
      final n = s.elementCount;
      init[s.name] = s.dtype == OrtTensorDType.int64
          ? await backend.createInt64Tensor(Int64List(n), s.shape)
          : await backend.createFloat32Tensor(Float32List(n), s.shape);
    }
    _states = init;
    return init;
  }

  /// Resets the streaming state for a fresh utterance on the same loaded ONNX session.
  Future<void> reset() async {
    final old = _states;
    _states = null;
    if (old != null) {
      for (final h in old.values) {
        await h.dispose();
      }
    }
    _fbank.reset();
    _snr.reset();
    _resampler = null;
    _feats = [];
    _consumed = 0;
    _fbankFrames = 0;
    _outFrames = 0;
    _emitted = 0;
    _prev = 0;
    _open = null;
    _carried = false;
    _done = [];
    _ids = [];
    _probs = [];
    _multi = false;
    _snrFrames = [];
    _snrFrom = 0;
  }

  /// Releases carried state handles (does NOT dispose the shared [backend]).
  Future<void> dispose() async {
    final old = _states;
    _states = null;
    if (old != null) {
      for (final h in old.values) {
        await h.dispose();
      }
    }
  }

  static List<double> _softmax3(Float32List d, int limit) {
    final out = <double>[];
    final len = math.min(limit, d.length);
    for (var i = 0; i + 3 <= len; i += 3) {
      final m = math.max(d[i], math.max(d[i + 1], d[i + 2]));
      final e0 = math.exp(d[i] - m);
      final e1 = math.exp(d[i + 1] - m);
      final e2 = math.exp(d[i + 2] - m);
      final z = e0 + e1 + e2;
      out.add(e0 / z);
      out.add(e1 / z);
      out.add(e2 / z);
    }
    return out;
  }

  Future<void> _collectHeads(
      Map<String, OrtTensorHandle> out, int n, int at) async {
    final vocab = manifest.vocabSize;

    Future<List<double>?> readRows(
      String name,
      int width,
      int frames, {
      List<double> Function(Float32List d, int limit)? map,
    }) async {
      final h = out[name];
      if (h == null) return null;
      final d = await h.readFloat32();
      final limit = math.min(frames * width, d.length);
      if (map != null) return map(d, limit);
      return [for (var i = 0; i < limit; i++) d[i].toDouble()];
    }

    final inter1 = await readRows('inter1_log_probs', vocab, n);
    final snr = List<double>.generate(n, (t) {
      final a = 4 * (at + t) - _snrFrom;
      final start = a < 0 ? 0 : a;
      final end = math.min(_snrFrames.length, math.max(0, a + 4));
      if (end <= start) return 0.0;
      var sum = 0.0;
      for (var i = start; i < end; i++) {
        sum += _snrFrames[i];
      }
      return sum / (end - start);
    });
    final drop = 4 * (at + n) - _snrFrom;
    if (drop > 0) {
      final clamped = math.min(drop, _snrFrames.length);
      _snrFrames = _snrFrames.sublist(clamped);
      _snrFrom += clamped;
    }

    final nAux = 2 * n;
    final timing = await readRows('timing_log_probs', vocab, nAux);
    final gem = await readRows('gem', 2, nAux, map: (d, limit) {
      final o = <double>[];
      for (var i = 0; i + 2 <= limit; i += 2) {
        o.add(_sigmoid(d[i + 1] - d[i]));
      }
      return o;
    });
    final boundary = await readRows('boundary', 1, nAux, map: (d, limit) {
      return [for (var i = 0; i < limit; i++) _sigmoid(d[i])];
    });
    final conf = await readRows('conf', 1, nAux, map: (d, limit) {
      return [for (var i = 0; i < limit; i++) _sigmoid(d[i])];
    });
    final tafkheem = await readRows('tafkheem', 3, nAux, map: _softmax3);
    final ghunna = await readRows('ghunna', 3, nAux, map: _softmax3);
    final qalqalah = await readRows('qalqalah', 3, nAux, map: _softmax3);

    final aux = AuxHeadPosteriors(
      startFrame: 2 * at,
      nFrames: nAux,
      timing: timing,
      gem: gem,
      boundary: boundary,
      conf: conf,
      tafkheem: tafkheem,
      ghunna: ghunna,
      qalqalah: qalqalah,
    );

    _heads.add(MultiHeadPosteriors(
      startFrame: at,
      nFrames: n,
      vocab: vocab,
      inter1: inter1,
      snr: snr,
      aux: aux.hasAny ? aux : null,
    ));
  }

  Future<void> _step(List<Float32List> window, int keep) async {
    final m = manifest;
    final vocab = m.vocabSize;
    final mels = m.fbank.mels;
    final xData = Float32List(m.window * mels);
    for (var i = 0; i < window.length; i++) {
      xData.setRange(i * mels, (i + 1) * mels, window[i]);
    }

    final oldStates = await _ensureStates();
    final xTensor =
        await backend.createFloat32Tensor(xData, [1, m.window, mels]);
    final feeds = <String, OrtTensorHandle>{'x': xTensor, ...oldStates};

    Map<String, OrtTensorHandle> out;
    try {
      out = await backend.run(feeds);
    } finally {
      await xTensor.dispose();
    }

    // Transfer new state ownership and dispose old states immediately.
    final nextStates = <String, OrtTensorHandle>{};
    final stateOutputNames = <String>{};
    for (final s in m.states) {
      final outName = 'new_${s.name}';
      final h = out[outName];
      if (h == null) {
        throw StateError(
            'ONNX model did not return expected state output "$outName"');
      }
      nextStates[s.name] = h;
      stateOutputNames.add(outName);
    }
    _states = nextStates;
    for (final h in oldStates.values) {
      await h.dispose();
    }

    try {
      final lpHandle = out['log_probs'];
      if (lpHandle == null) {
        throw StateError('ONNX model did not return "log_probs" output');
      }
      final lp = await lpHandle.readFloat32();
      final available = lp.length ~/ vocab;
      final n = keep < available ? keep : available;

      _multi = _multi || isMultiHeadOutputs(out);
      if (_multi && _wantHeads) {
        await _collectHeads(out, n, _outFrames);
      } else {
        _snrFrames = [];
      }

      for (var t = 0; t < n; t++) {
        final row = Float32List.sublistView(lp, t * vocab, (t + 1) * vocab);
        final top = topKLogProbs(row, options.topK);
        if (options.posteriors) {
          for (final (id, p) in top) {
            _ids.add(id);
            _probs.add(_round4(p));
          }
        }
        final (id, p) = top.first;
        final frame = _outFrames + t;
        if (id != 0 && id == _prev && _open != null) {
          _open = DecodedPhoneme(
            _open!.p,
            _open!.start,
            frame,
            math.max(_open!.conf, _round4(p)),
          );
        } else if (!(id != 0 && id == _prev && _carried)) {
          if (_open != null) _done.add(_open!);
          _open = id != 0
              ? DecodedPhoneme(m.tokens[id - 1], frame, frame, _round4(p))
              : null;
          _carried = false;
        }
        if (id != _prev) _carried = false;
        _prev = id;
      }

      _outFrames += n;
      if (_open != null) {
        _done.add(_open!);
        _open = null;
        _carried = true;
      }
    } finally {
      // Dispose all non-state output handles (log_probs + aux heads).
      for (final entry in out.entries) {
        if (!stateOutputNames.contains(entry.key)) {
          await entry.value.dispose();
        }
      }
    }
  }

  PhonemeEvidence? _flush(bool isFinal) {
    if (isFinal && _open != null) {
      _done.add(_open!);
      _open = null;
    }
    final until = _open?.start ?? _outFrames;
    if (until <= _emitted && _done.isEmpty) return null;

    TopKPosteriors? posteriors;
    if (options.posteriors) {
      final n = until - _emitted;
      final k = options.topK;
      final count = n * k;
      posteriors = TopKPosteriors(
        k: k,
        startFrame: _emitted,
        nFrames: n,
        ids: _ids.sublist(0, count),
        probs: _probs.sublist(0, count),
      );
      _ids = _ids.sublist(count);
      _probs = _probs.sublist(count);
    }

    MultiHeadPosteriors? heads;
    if (_multi && _wantHeads) {
      heads = _heads.take(until - _emitted);
    }

    final phonemes = _done;
    _done = [];
    _emitted = until;

    return PhonemeEvidence(
      manifest.inventory,
      manifest.frameMs,
      phonemes,
      posteriors: posteriors,
      heads: heads,
    );
  }

  static int _outputsFor(int fbankFrames) =>
      (((fbankFrames - 7) ~/ 2) + 1) ~/ 2;

  Future<void> _drain() async {
    while (_feats.length - _consumed >= manifest.window) {
      await _step(
          _feats.sublist(_consumed, _consumed + manifest.window), 1 << 30);
      _consumed += manifest.shift;
    }
    if (_consumed > 4 * manifest.window) {
      _feats = _feats.sublist(_consumed);
      _consumed = 0;
    }
  }

  /// Pushes mono float audio samples at [sampleRate] Hz and returns any newly decoded evidence.
  Future<PhonemeEvidence?> push(Float32List samples, {int? sampleRate}) async {
    final sr = sampleRate ?? manifest.sampleRate;
    var input = samples;
    if (sr != manifest.sampleRate) {
      if (_resampler == null || _resampler!.from != sr) {
        _resampler = Resampler(sr, manifest.sampleRate);
      }
      input = _resampler!.push(samples);
    }
    final f = _fbank.push(input);
    _fbankFrames += f.length;
    _feats.addAll(f);
    if (_wantHeads && (_multi || _outFrames == 0)) {
      for (final x in f) {
        _snrFrames.add(_snr.push(x));
      }
    }
    await _drain();
    return _flush(false);
  }

  /// Flushes resampler + right-pads the final window and emits remaining decoded evidence.
  Future<PhonemeEvidence?> end() async {
    if (_resampler != null) {
      final f = _fbank.push(_resampler!.flush());
      _fbankFrames += f.length;
      _feats.addAll(f);
      if (_wantHeads && (_multi || _outFrames == 0)) {
        for (final x in f) {
          _snrFrames.add(_snr.push(x));
        }
      }
    }
    final total = _outputsFor(_fbankFrames);
    final pad = Float32List(manifest.fbank.mels)
      ..fillRange(0, manifest.fbank.mels, manifest.fbank.padValue);
    while (_outFrames < total) {
      while (_feats.length - _consumed < manifest.window) {
        _feats.add(pad);
      }
      await _step(_feats.sublist(_consumed, _consumed + manifest.window),
          total - _outFrames);
      _consumed += manifest.shift;
    }
    return _flush(true);
  }
}
