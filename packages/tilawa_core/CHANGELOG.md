## 0.1.4

* This port is no longer maintained. For Flutter apps, see the official
  [`tilawa_sdk`](https://pub.dev/packages/tilawa_sdk). Its API differs from this port.
* Documentation and package metadata only. No runtime changes.

## 0.1.3

* Added `CheckerEvent.expectedWord` exposing the human-readable Uthmani Arabic word(s) from `ref-v3.json` alongside raw phonemes in `expected` (preserving 100% golden JSON parity).

## 0.1.2

* Added `analysis_options.yaml` (`package:lints/recommended.yaml`) and resolved all static analysis lints.
* Tightened public barrel exports (`lib/tilawa_core.dart`) and improved dartdoc coverage for pub.dev.
* Added prominent attribution to Yazin Alirhayim (`tilawa.dev` / `yazinsai/tilawa`) in README.

## 0.1.1

* Improved documentation, README badges/guides, and consistent Dart formatting across all files.

## 0.1.0

* Initial pure-Dart release of `tilawa_core` aligned with `@tilawa/core 2.1.0`.
* Includes 80-bin Kaldi fbank, SNR estimator, streaming multi-head Zipformer CTC `TilawaListener` (with v3 tajweed head hooks), mirror-capable `TilawaModelStore`, **Tracker v2**, and **Mistake Checker v2**.
* Verified 100% golden parity across all 12 upstream `@tilawa/core 2.1.0` test scenarios.
