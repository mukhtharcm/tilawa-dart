// Streaming 80-dim log-mel fbank at 16 kHz, identical to Tilawa's training features:
// `torchaudio.compliance.kaldi.fbank(w, num_mel_bins=80, dither=0, energy_floor=1e-10, high_freq=-400)`
// on float samples in [-1, 1]: 25 ms Povey window, 10 ms shift, snip_edges, per-frame DC removal,
// pre-emphasis 0.97.
//
// Direct Dart port of `@tilawa/core` `src/runtime/fbank.ts`.
import 'dart:math' as math;
import 'dart:typed_data';

const int tilawaSampleRate = 16000;
const int _win = 400;
const int _hop = 160;
const int _nfft = 512;
const int _mels = 80;
const double _eps = 1.1920928955078125e-7;

double _mel(double hz) => 1127.0 * math.log(1.0 + hz / 700.0);

final Float64List _povey = () {
  final out = Float64List(_win);
  for (var i = 0; i < _win; i++) {
    out[i] = math
        .pow(0.5 - 0.5 * math.cos((2.0 * math.pi * i) / (_win - 1)), 0.85)
        .toDouble();
  }
  return out;
}();

class _MelFilter {
  final int start;
  final Float64List weights;
  const _MelFilter(this.start, this.weights);
}

List<_MelFilter> _makeMelBank(double highFrequency) {
  final lo = _mel(20.0);
  final hi = _mel(highFrequency);
  final step = (hi - lo) / (_mels + 1);
  return List<_MelFilter>.generate(_mels, (m) {
    final l = lo + m * step;
    final c = lo + (m + 1) * step;
    final r = lo + (m + 2) * step;
    final bins = <int>[];
    final weights = <double>[];
    for (var k = 0; k < _nfft ~/ 2; k++) {
      final f = _mel((k * tilawaSampleRate) / _nfft);
      final v = math.min((f - l) / (c - l), (r - f) / (r - c));
      if (v > 0) {
        bins.add(k);
        weights.add(v);
      }
    }
    return _MelFilter(
        bins.isEmpty ? 0 : bins.first, Float64List.fromList(weights));
  });
}

final List<_MelFilter> _defaultMelBank =
    _makeMelBank(tilawaSampleRate / 2.0 - 400.0);

final Float64List _cosTable = () {
  final out = Float64List(_nfft ~/ 2);
  for (var k = 0; k < _nfft ~/ 2; k++) {
    out[k] = math.cos((-2.0 * math.pi * k) / _nfft);
  }
  return out;
}();

final Float64List _sinTable = () {
  final out = Float64List(_nfft ~/ 2);
  for (var k = 0; k < _nfft ~/ 2; k++) {
    out[k] = math.sin((-2.0 * math.pi * k) / _nfft);
  }
  return out;
}();

final Uint16List _reversed = () {
  final out = Uint16List(_nfft);
  for (var i = 0; i < _nfft; i++) {
    var r = 0;
    var x = i;
    for (var b = 1; b < _nfft; b <<= 1, x >>= 1) {
      r = (r << 1) | (x & 1);
    }
    out[i] = r;
  }
  return out;
}();

/// In-place radix-2 FFT matching `@tilawa/core`'s `fbank.ts`.
///
/// Only bins `0 .. _nfft/2 - 1` are read afterwards; [im] must be all `+0.0` on entry.
void _fft(Float64List re, Float64List im) {
  for (var i = 0; i < _nfft; i++) {
    final j = _reversed[i];
    if (i < j) {
      final r = re[i];
      re[i] = re[j];
      re[j] = r;
    }
  }
  for (var a = 0; a < _nfft; a += 2) {
    final xr = re[a + 1];
    re[a + 1] = re[a] - xr;
    re[a] += xr;
  }
  {
    final wr = _cosTable[_nfft ~/ 4];
    final wi = _sinTable[_nfft ~/ 4];
    for (var a = 0; a < _nfft; a += 4) {
      final b = a + 2;
      final xr = re[b];
      re[b] = re[a] - xr;
      re[a] += xr;
      final c = a + 1;
      final e = a + 3;
      final yr = re[e] * wr;
      final yi = re[e] * wi;
      re[e] = re[c] - yr;
      im[e] = -yi;
      re[c] += yr;
      im[c] = yi;
    }
  }
  for (var len = 8; len < _nfft; len <<= 1) {
    final half = len >> 1;
    final stride = _nfft ~/ len;
    for (var a = 0; a < _nfft; a += len) {
      final b = a + half;
      final xr = re[b];
      final xi = im[b];
      re[b] = re[a] - xr;
      im[b] = im[a] - xi;
      re[a] += xr;
      im[a] += xi;
    }
    for (var k = 1; k < half; k++) {
      final wr = _cosTable[k * stride];
      final wi = _sinTable[k * stride];
      for (var a = k; a < _nfft; a += len) {
        final b = a + half;
        final xr = re[b] * wr - im[b] * wi;
        final xi = re[b] * wi + im[b] * wr;
        re[b] = re[a] - xr;
        im[b] = im[a] - xi;
        re[a] += xr;
        im[a] += xi;
      }
    }
  }
  final half = _nfft >> 1;
  re[0] += re[half];
  im[0] += im[half];
  for (var a = 1; a < half; a++) {
    final b = a + half;
    final wr = _cosTable[a];
    final wi = _sinTable[a];
    re[a] += re[b] * wr - im[b] * wi;
    im[a] += re[b] * wi + im[b] * wr;
  }
}

/// Streaming Kaldi-compatible 80-bin log-mel filterbank extractor at 16 kHz.
class Fbank {
  late final Int32List _starts;
  late final Int32List _ends;
  late final Float64List _weights;

  Float32List _pending = Float32List(0);
  final Float64List _re = Float64List(_nfft);
  final Float64List _im = Float64List(_nfft);

  Fbank({double? highFrequency}) {
    final bank =
        highFrequency == null ? _defaultMelBank : _makeMelBank(highFrequency);
    _starts = Int32List(bank.length);
    _ends = Int32List(bank.length);
    var totalWeights = 0;
    for (var i = 0; i < bank.length; i++) {
      _starts[i] = bank[i].start;
      _ends[i] = bank[i].start + bank[i].weights.length;
      totalWeights += bank[i].weights.length;
    }
    _weights = Float64List(totalWeights);
    var at = 0;
    for (final b in bank) {
      _weights.setRange(at, at + b.weights.length, b.weights);
      at += b.weights.length;
    }
  }

  /// Accepts 16 kHz float samples in `[-1, 1]`; returns every newly complete 80-dim frame.
  List<Float32List> push(Float32List samples) {
    final buf = Float32List(_pending.length + samples.length);
    buf.setRange(0, _pending.length, _pending);
    buf.setRange(_pending.length, buf.length, samples);

    final out = <Float32List>[];
    var off = 0;
    for (; off + _win <= buf.length; off += _hop) {
      _re.fillRange(_win, _nfft, 0.0);
      _im.fillRange(0, _nfft, 0.0);

      var mean = 0.0;
      for (var i = 0; i < _win; i++) {
        mean += buf[off + i];
      }
      mean /= _win;

      var prev = buf[off] - mean;
      for (var i = 0; i < _win; i++) {
        final x = buf[off + i] - mean;
        _re[i] = (x - 0.97 * prev) * _povey[i];
        prev = x;
      }

      _fft(_re, _im);

      final frame = Float32List(_mels);
      var w = 0;
      for (var m = 0; m < _mels; m++) {
        var e = 0.0;
        final end = _ends[m];
        for (var k = _starts[m]; k < end; k++, w++) {
          final rk = _re[k];
          final ik = _im[k];
          e += _weights[w] * (rk * rk + ik * ik);
        }
        frame[m] = math.log(e > _eps ? e : _eps);
      }
      out.add(frame);
    }

    _pending = buf.sublist(off);
    return out;
  }

  void reset() {
    _pending = Float32List(0);
  }
}
