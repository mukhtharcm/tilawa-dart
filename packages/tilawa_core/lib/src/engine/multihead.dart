// Port of `@tilawa/core` `src/engine/multihead.ts` (v2.1.0).
import 'dart:math' as math;
import 'dart:typed_data';

import 'ctc.dart';
import 'evidence.dart';

/// Merges the word-boundary token into blank in one log-probability row and renormalizes in float64.
Float64List mergeBoundaryIntoBlank(List<double> row, int boundaryId) {
  final out = Float64List.fromList(row);
  if (boundaryId <= 0 || boundaryId >= out.length) return out;
  out[0] = logAdd(out[0], out[boundaryId]);
  out[boundaryId] = double.negativeInfinity;
  var lse = double.negativeInfinity;
  for (var i = 0; i < out.length; i++) {
    lse = logAdd(lse, out[i]);
  }
  if (lse.isFinite && lse != 0.0) {
    for (var i = 0; i < out.length; i++) {
      out[i] -= lse;
    }
  }
  return out;
}

/// Shannon entropy, in nats, of one log-probability row.
double rowEntropy(List<double> row) {
  var h = 0.0;
  for (var i = 0; i < row.length; i++) {
    final lp = row[i];
    if (lp > double.negativeInfinity) {
      h -= math.exp(lp) * lp;
    }
  }
  return h;
}

/// Splits `ref-v3` word-boundary tokens (`|`) out of decoded phonemes.
({PhonemeEvidence evidence, List<int> boundaries}) splitBoundaries(
  PhonemeEvidence evidence,
  String? boundary,
) {
  if (boundary == null || !evidence.phonemes.any((p) => p.p == boundary)) {
    return (evidence: evidence, boundaries: const []);
  }
  final phonemes = <DecodedPhoneme>[];
  final boundaries = <int>[];
  for (final p in evidence.phonemes) {
    if (p.p == boundary) {
      boundaries.add(p.start);
    } else {
      phonemes.add(p);
    }
  }
  return (
    evidence: evidence.copyWith(phonemes: phonemes),
    boundaries: boundaries
  );
}

class FrameStats {
  final double? entropy;
  final double? confMean;
  final double? confMin;
  final double? snr;

  const FrameStats({this.entropy, this.confMean, this.confMin, this.snr});
}

/// Multi-head rows accumulated across a session, indexed by absolute frame.
class HeadFrames {
  final int? boundaryId;
  final Map<int, Float64List> _inter1 = {};
  final Map<int, double> _snr = {};
  final Map<int, double> _conf = {};
  final Map<int, double> _gem = {};
  final Map<int, double> _boundary = {};
  final Map<int, Float64List> _timing = {};
  int _vocab = 0;

  bool _seenInter1 = false;
  bool _seenConf = false;
  bool _seenSnr = false;
  bool _seenTiming = false;
  bool _seenGem = false;

  int auxEnd = 0;
  int end = 0;

  HeadFrames({this.boundaryId});

  bool get hasInter1 => _seenInter1;
  bool get hasConf => _seenConf;
  bool get hasSnr => _seenSnr;
  bool get hasTiming => _seenTiming;
  bool get hasAny =>
      _seenInter1 || _seenConf || _seenSnr || _seenTiming || _seenGem;

  void append(MultiHeadPosteriors h) {
    if (_vocab != 0 && h.vocab != _vocab) {
      throw EvidenceError(
          'Head vocab changed from $_vocab to ${h.vocab} within a session');
    }
    _vocab = h.vocab;
    final v = h.vocab;
    if (h.inter1 != null && h.inter1!.isNotEmpty) _seenInter1 = true;
    if (h.snr != null && h.snr!.isNotEmpty) _seenSnr = true;
    if (h.aux?.conf != null && h.aux!.conf!.isNotEmpty) _seenConf = true;
    if (h.aux?.timing != null && h.aux!.timing!.isNotEmpty) _seenTiming = true;
    if (h.aux?.gem != null && h.aux!.gem!.isNotEmpty) _seenGem = true;
    if (h.inter1 != null && h.inter1!.length != h.nFrames * v) {
      throw EvidenceError(
        'inter1 holds ${h.inter1!.length} values, expected nFrames x vocab = ${h.nFrames * v}',
      );
    }
    for (var t = 0; t < h.nFrames; t++) {
      final f = h.startFrame + t;
      if (h.inter1 != null) {
        final row = Float64List(v);
        for (var i = 0; i < v; i++) {
          row[i] = h.inter1![t * v + i];
        }
        _inter1[f] =
            boundaryId == null ? row : mergeBoundaryIntoBlank(row, boundaryId!);
      }
      if (h.snr != null && t < h.snr!.length) {
        _snr[f] = h.snr![t];
      }
    }
    if (h.startFrame + h.nFrames > end) end = h.startFrame + h.nFrames;

    final a = h.aux;
    if (a == null) return;
    for (var t = 0; t < a.nFrames; t++) {
      final f = a.startFrame + t;
      if (a.conf != null && t < a.conf!.length) _conf[f] = a.conf![t];
      if (a.gem != null && t < a.gem!.length) _gem[f] = a.gem![t];
      if (a.boundary != null && t < a.boundary!.length) {
        _boundary[f] = a.boundary![t];
      }
      if (a.timing != null && a.timing!.length >= (t + 1) * v) {
        final row = Float64List(v);
        for (var i = 0; i < v; i++) {
          row[i] = a.timing![t * v + i];
        }
        _timing[f] = row;
      }
    }
    if (a.startFrame + a.nFrames > auxEnd) auxEnd = a.startFrame + a.nFrames;
  }

  void dropBefore(int frame) {
    _inter1.removeWhere((f, _) => f < frame);
    _snr.removeWhere((f, _) => f < frame);
    final auxCut = 2 * frame;
    _conf.removeWhere((f, _) => f < auxCut);
    _gem.removeWhere((f, _) => f < auxCut);
    _boundary.removeWhere((f, _) => f < auxCut);
    _timing.removeWhere((f, _) => f < auxCut);
  }

  Float64List? inter1Row(int frame) => _inter1[frame];

  double? inter1Nll(List<int> labels, int from, int to) {
    for (var f = from; f < to; f++) {
      if (!_inter1.containsKey(f)) return null;
    }
    return ctcNll((f) => _inter1[f]!, labels, from, to);
  }

  Float64List? timingRow(int auxFrame) => _timing[auxFrame];
  double? gemAt(int auxFrame) => _gem[auxFrame];
  double? boundaryAt(int auxFrame) => _boundary[auxFrame];

  FrameStats stats(int from, int to) {
    var n = 0;
    var sum = 0.0;
    var minConf = double.infinity;
    for (var f = 2 * from; f < 2 * to; f++) {
      final c = _conf[f];
      if (c == null) continue;
      n++;
      sum += c;
      if (c < minConf) minConf = c;
    }
    var m = 0;
    var s = 0.0;
    for (var f = from; f < to; f++) {
      final v = _snr[f];
      if (v == null) continue;
      m++;
      s += v;
    }
    return FrameStats(
      confMean: n > 0 ? sum / n : null,
      confMin: n > 0 ? minConf : null,
      snr: m > 0 ? s / m : null,
    );
  }
}

/// Contiguous multi-head rows buffered per 40 ms frame (and paired 20 ms aux frames).
class HeadsBuffer {
  int startFrame = -1;
  int vocab = 0;
  List<double>? _inter1;
  List<double>? _snr;
  List<double>? _timing;
  List<double>? _gem;
  List<double>? _boundary;
  List<double>? _conf;
  List<double>? _tafkheem;
  List<double>? _ghunna;
  List<double>? _qalqalah;
  int _frames = 0;

  int get length => _frames;

  void add(MultiHeadPosteriors h) {
    if (startFrame < 0) startFrame = h.startFrame;
    vocab = h.vocab;
    if (h.inter1 != null) (_inter1 ??= []).addAll(h.inter1!);
    if (h.snr != null) (_snr ??= []).addAll(h.snr!);
    final a = h.aux;
    if (a != null) {
      if (a.timing != null) (_timing ??= []).addAll(a.timing!);
      if (a.gem != null) (_gem ??= []).addAll(a.gem!);
      if (a.boundary != null) (_boundary ??= []).addAll(a.boundary!);
      if (a.conf != null) (_conf ??= []).addAll(a.conf!);
      if (a.tafkheem != null) (_tafkheem ??= []).addAll(a.tafkheem!);
      if (a.ghunna != null) (_ghunna ??= []).addAll(a.ghunna!);
      if (a.qalqalah != null) (_qalqalah ??= []).addAll(a.qalqalah!);
    }
    _frames += h.nFrames;
  }

  List<double>? _take(List<double>? buf, int count) {
    if (buf == null) return null;
    final take = count > buf.length ? buf.length : count;
    final slice = buf.sublist(0, take);
    buf.removeRange(0, take);
    return slice;
  }

  MultiHeadPosteriors? take(int count) {
    if (startFrame < 0 || _frames == 0) return null;
    final n = math.max(0, math.min(count, _frames));
    final v = vocab;
    final inter1 = _take(_inter1, n * v);
    final snr = _take(_snr, n);

    AuxHeadPosteriors? aux;
    final hasAux = _timing != null ||
        _gem != null ||
        _boundary != null ||
        _conf != null ||
        _tafkheem != null ||
        _ghunna != null ||
        _qalqalah != null;
    if (hasAux) {
      var nAux = 2 * n;
      final timing = _take(_timing, 2 * n * v);
      if (timing != null) nAux = math.min(nAux, timing.length ~/ v);
      final gem = _take(_gem, 2 * n);
      if (gem != null) nAux = math.min(nAux, gem.length);
      final boundary = _take(_boundary, 2 * n);
      if (boundary != null) nAux = math.min(nAux, boundary.length);
      final conf = _take(_conf, 2 * n);
      if (conf != null) nAux = math.min(nAux, conf.length);
      final tafkheem = _take(_tafkheem, 2 * n * 3);
      if (tafkheem != null) nAux = math.min(nAux, tafkheem.length ~/ 3);
      final ghunna = _take(_ghunna, 2 * n * 3);
      if (ghunna != null) nAux = math.min(nAux, ghunna.length ~/ 3);
      final qalqalah = _take(_qalqalah, 2 * n * 3);
      if (qalqalah != null) nAux = math.min(nAux, qalqalah.length ~/ 3);

      aux = AuxHeadPosteriors(
        startFrame: 2 * startFrame,
        nFrames: nAux,
        timing: timing,
        gem: gem,
        boundary: boundary,
        conf: conf,
        tafkheem: tafkheem,
        ghunna: ghunna,
        qalqalah: qalqalah,
      );
    }

    final out = MultiHeadPosteriors(
      startFrame: startFrame,
      nFrames: n,
      vocab: v,
      inter1: inter1,
      snr: snr,
      aux: aux,
    );
    startFrame += n;
    _frames -= n;
    return out;
  }
}
