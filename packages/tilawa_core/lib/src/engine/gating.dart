// Port of `@tilawa/core` `src/engine/gating.ts` (v2.1.0).
import 'dart:math' as math;

import 'events.dart';
import 'multihead.dart';

class GatingConfig {
  /// `true` forces on, `false` off, `null` = `'auto'` (on once evidence carries inter1, conf or SNR).
  final bool? enabled;
  final Map<ErrorClass, double>? alpha;
  final ({double clean, double noisy}) entropy;
  final ({double clean, double noisy}) conf;
  final ({double clean, double noisy}) confMin;
  final ({double clean, double noisy}) snr;
  final bool absenceSpanQuality;
  final double marginGain;
  final double agreeAbove;
  final double agreeShare;
  final double suppressAbove;

  const GatingConfig({
    this.enabled,
    this.alpha,
    this.entropy = const (clean: 0.5, noisy: 1.5),
    this.conf = const (clean: 0.85, noisy: 0.45),
    this.confMin = const (clean: 0.6, noisy: 0.15),
    this.snr = const (clean: 25.0, noisy: 5.0),
    this.absenceSpanQuality = false,
    this.marginGain = 1.0,
    this.agreeAbove = 0.35,
    this.agreeShare = 0.5,
    this.suppressAbove = 0.95,
  });

  GatingConfig copyWith({bool? enabled, bool? absenceSpanQuality}) =>
      GatingConfig(
        enabled: enabled ?? this.enabled,
        alpha: alpha,
        entropy: entropy,
        conf: conf,
        confMin: confMin,
        snr: snr,
        absenceSpanQuality: absenceSpanQuality ?? this.absenceSpanQuality,
        marginGain: marginGain,
        agreeAbove: agreeAbove,
        agreeShare: agreeShare,
        suppressAbove: suppressAbove,
      );
}

const Map<ErrorClass, double> defaultGatingAlpha = {
  'wrong_word': 0.5,
  'omitted_word': 0.8,
  'skipped_passage': 0.8,
  'added_word': 0.8,
};

class GateInput {
  final ErrorClass cls;
  final double llrFinal;
  final double? llrInter1;
  final double need;
  final FrameStats stats;

  const GateInput({
    required this.cls,
    required this.llrFinal,
    required this.llrInter1,
    required this.need,
    required this.stats,
  });
}

class GateResult {
  final bool pass;
  final double fused;
  final double required;
  final double uncertainty;
  final bool agree;

  const GateResult({
    required this.pass,
    required this.fused,
    required this.required,
    required this.uncertainty,
    required this.agree,
  });
}

double _ramp(double? x, double good, double bad) {
  if (x == null || !x.isFinite || good == bad) return 0.0;
  final t = math.min(1.0, math.max(0.0, (x - good) / (bad - good)));
  return t * t * (3.0 - 2.0 * t);
}

double gatingUncertainty(FrameStats stats,
    [GatingConfig cfg = const GatingConfig(), ErrorClass? cls]) {
  final entropy = _ramp(stats.entropy, cfg.entropy.clean, cfg.entropy.noisy);
  final mean = _ramp(stats.confMean, cfg.conf.clean, cfg.conf.noisy);
  final snr = _ramp(stats.snr, cfg.snr.clean, cfg.snr.noisy);
  if (cfg.absenceSpanQuality &&
      (cls == 'omitted_word' || cls == 'skipped_passage')) {
    return math.max(entropy,
        stats.confMean != null && stats.confMean!.isFinite ? mean : snr);
  }
  final minC = _ramp(stats.confMin, cfg.confMin.clean, cfg.confMin.noisy);
  return 1.0 - (1.0 - entropy) * (1.0 - mean) * (1.0 - minC) * (1.0 - snr);
}

GateResult gate(GateInput input, [GatingConfig cfg = const GatingConfig()]) {
  final alpha = cfg.alpha?[input.cls] ?? defaultGatingAlpha[input.cls] ?? 0.8;
  final inter1 = input.llrInter1 != null && input.llrInter1!.isFinite
      ? input.llrInter1
      : null;
  final fused = inter1 == null || !input.llrFinal.isFinite
      ? input.llrFinal
      : alpha * input.llrFinal + (1.0 - alpha) * inter1;
  final u = gatingUncertainty(input.stats, cfg, input.cls);
  final required = input.need * (1.0 + cfg.marginGain * u);
  final agree = u <= cfg.agreeAbove ||
      inter1 == null ||
      inter1 >= cfg.agreeShare * input.need;
  final pass = u < cfg.suppressAbove && fused >= required && agree;
  return GateResult(
      pass: pass,
      fused: fused,
      required: required,
      uncertainty: u,
      agree: agree);
}
