// Streaming windowed-sinc resampler, adaptive energy VAD, and PCM16/WAV helpers.
// Direct Dart port of `@tilawa/core` `src/runtime/audio.ts` + `wav.ts`.
import 'dart:math' as math;
import 'dart:typed_data';

/// Streaming windowed-sinc resampler, low-passed just under the output Nyquist.
class Resampler {
  final int from;
  final int to;
  final double _ratio;
  final double _cutoff;
  Float32List _history = Float32List(0);
  double _pos = 0.0;
  static const int _tapsBase = 16;

  Resampler(this.from, this.to)
      : _ratio = from / to,
        _cutoff = math.min(1.0, to / from) * 0.95;

  Float32List push(Float32List input) {
    if (from == to) return input;
    final buf = Float32List(_history.length + input.length);
    buf.setRange(0, _history.length, _history);
    buf.setRange(_history.length, buf.length, input);
    final taps = (_tapsBase / _cutoff).ceil();
    final out = <double>[];
    for (; _pos + taps < buf.length; _pos += _ratio) {
      final c = _pos.floor();
      var s = 0.0;
      var norm = 0.0;
      for (var k = c - taps + 1; k <= c + taps; k++) {
        final x = (k - _pos) * _cutoff;
        final w = 0.5 + 0.5 * math.cos((math.pi * (k - _pos)) / (taps + 1));
        final sinc = x == 0.0 ? 1.0 : math.sin(math.pi * x) / (math.pi * x);
        final h = sinc * w;
        norm += h;
        if (k >= 0) s += buf[k] * h;
      }
      out.add(s / norm);
    }
    final keep = math.max(0, _pos.floor() - taps);
    _history = buf.sublist(keep);
    _pos -= keep;
    return Float32List.fromList(out);
  }

  /// Drains samples still held back for the filter's right half.
  Float32List flush() {
    if (from == to) return Float32List(0);
    final taps = (_tapsBase / _cutoff).ceil();
    return push(Float32List(taps + 1));
  }
}

class VadOptions {
  final double marginDb;
  final int hangMs;
  final int preRollMs;
  const VadOptions(
      {this.marginDb = 12.0, this.hangMs = 4000, this.preRollMs = 300});
}

/// Adaptive-floor energy VAD on 16 kHz audio in 20 ms (320-sample) frames.
class EnergyVad {
  double _floorDb = -60.0;
  bool _speaking = false;
  int _silentMs = 0;
  final List<Float32List> _pre = [];
  Float32List _rest = Float32List(0);
  final double _margin;
  final int _hang;
  final int _preRoll;
  static const int _frame = 320;
  static const double _ln10 = math.ln10;

  EnergyVad([VadOptions options = const VadOptions()])
      : _margin = options.marginDb,
        _hang = options.hangMs,
        _preRoll = options.preRollMs;

  bool get active => _speaking;

  Float32List push(Float32List samples) {
    final buf = Float32List(_rest.length + samples.length);
    buf.setRange(0, _rest.length, _rest);
    buf.setRange(_rest.length, buf.length, samples);

    final out = <Float32List>[];
    var off = 0;
    for (; off + _frame <= buf.length; off += _frame) {
      var e = 0.0;
      for (var i = 0; i < _frame; i++) {
        final v = buf[off + i];
        e += v * v;
      }
      final db = 10.0 * math.log(e / _frame + 1e-12) / _ln10;
      final loud = db > _floorDb + _margin;
      if (!loud) {
        _floorDb += (db - _floorDb) * (db < _floorDb ? 0.2 : 0.01);
      }
      if (loud) {
        if (!_speaking) out.addAll(_pre);
        _pre.clear();
        _speaking = true;
        _silentMs = 0;
      } else if (_speaking) {
        _silentMs += 20;
        if (_silentMs > _hang) _speaking = false;
      }
      final copy = buf.sublist(off, off + _frame);
      if (_speaking) {
        out.add(copy);
      } else {
        _pre.add(copy);
        if (_pre.length * 20 > _preRoll) _pre.removeAt(0);
      }
    }
    _rest = buf.sublist(off);
    final total = out.fold<int>(0, (acc, f) => acc + f.length);
    final res = Float32List(total);
    var pos = 0;
    for (final f in out) {
      res.setRange(pos, pos + f.length, f);
      pos += f.length;
    }
    return res;
  }
}

/// Converts 16-bit little-endian PCM bytes into normalized float samples in `[-1, 1]`.
Float32List pcm16ToFloat(Uint8List bytes) {
  final n = bytes.length ~/ 2;
  final bd = ByteData.sublistView(bytes);
  final out = Float32List(n);
  for (var i = 0; i < n; i++) {
    out[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
  }
  return out;
}

/// Minimal PCM16 WAV reader (any channel count, mixed down to mono).
({Float32List samples, int sampleRate}) readWav(Uint8List bytes) {
  final bd = ByteData.sublistView(bytes);
  var p = 12;
  var channels = 1;
  var rate = 16000;
  var bits = 16;
  while (p + 8 <= bytes.length) {
    final id = String.fromCharCodes(bytes.sublist(p, p + 4));
    final size = bd.getUint32(p + 4, Endian.little);
    if (id == 'fmt ') {
      channels = bd.getUint16(p + 10, Endian.little);
      rate = bd.getUint32(p + 12, Endian.little);
      bits = bd.getUint16(p + 22, Endian.little);
    } else if (id == 'data') {
      if (bits != 16) {
        throw UnsupportedError(
            'Only 16-bit PCM WAV is supported (got $bits-bit)');
      }
      final end = (p + 8 + size) > bytes.length ? bytes.length : p + 8 + size;
      final frames = (end - p - 8) ~/ (2 * channels);
      final out = Float32List(frames);
      for (var i = 0; i < frames; i++) {
        var s = 0.0;
        for (var c = 0; c < channels; c++) {
          s += bd.getInt16(p + 8 + (i * channels + c) * 2, Endian.little) /
              32768.0;
        }
        out[i] = s / channels;
      }
      return (samples: out, sampleRate: rate);
    }
    p += 8 + size + (size & 1);
  }
  throw const FormatException('WAV file has no data chunk');
}

/// Encodes 16 kHz mono PCM16 chunks into a RIFF/WAVE byte buffer.
Uint8List writeWav16k(List<Uint8List> pcmChunks) {
  final n = pcmChunks.fold<int>(0, (a, c) => a + c.length);
  final out = Uint8List(44 + n);
  final bd = ByteData.sublistView(out);
  void tag(int o, String t) => out.setRange(o, o + 4, t.codeUnits);
  tag(0, 'RIFF');
  bd.setUint32(4, 36 + n, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little);
  bd.setUint16(22, 1, Endian.little);
  bd.setUint32(24, 16000, Endian.little);
  bd.setUint32(28, 32000, Endian.little);
  bd.setUint16(32, 2, Endian.little);
  bd.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  bd.setUint32(40, n, Endian.little);
  var o = 44;
  for (final c in pcmChunks) {
    out.setRange(o, o + c.length, c);
    o += c.length;
  }
  return out;
}
