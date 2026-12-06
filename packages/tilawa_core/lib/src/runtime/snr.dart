// Local SNR estimator per fbank frame.
// Direct Dart port of `@tilawa/core` `src/runtime/snr.ts`.
import 'dart:math' as math;
import 'dart:typed_data';

const double _dbFactor = 10.0 / math.ln10;

/// Estimates local SNR per 10 ms fbank frame from its natural-log mel energies.
class SnrEstimator {
  final double riseDb;
  final double maxDb;
  double _floor = double.infinity;

  SnrEstimator({this.riseDb = 0.02, this.maxDb = 60.0});

  /// Accepts one fbank frame (natural-log mel energies) and returns SNR in dB.
  double push(Float32List logMel) {
    var m = double.negativeInfinity;
    for (var i = 0; i < logMel.length; i++) {
      if (logMel[i] > m) m = logMel[i];
    }
    var s = 0.0;
    for (var i = 0; i < logMel.length; i++) {
      s += math.exp(logMel[i] - m);
    }
    final db = _dbFactor * (m + math.log(s / logMel.length));
    _floor = math.min(db, _floor + riseDb);
    return math.min(maxDb, math.max(0.0, db - _floor));
  }

  void reset() {
    _floor = double.infinity;
  }
}
