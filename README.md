# tilawa-dart

MIT-licensed, pure-Dart port of [Tilawa](https://github.com/yazinsai/tilawa) (`@tilawa/core 2.1.0`) for real-time Quran recitation tracking and mistake checking on Dart and Flutter.

## Packages

| Package | Dependencies | Purpose |
| :--- | :--- | :--- |
| `packages/tilawa_engine` | Pure Dart (`collection`, `crypto`, `meta`) | Complete Tilawa v2 runtime (80-bin Kaldi fbank, SNR estimator, streaming multi-head Zipformer CTC listener with v3 tajweed head hooks, mirror-capable model store), **Tracker v2**, and **Mistake Checker v2** (gating, boundary windows, ayah ledger, seam excision, madd drops, noisy channel, delayed durations). |
| `packages/tilawa_ort_ffi` | `dart:ffi` + `tilawa_engine` | Direct C API (`OrtApi` vtable) ONNX Runtime backend for host `dart test`, CLI tools, desktop, and fallback runtimes. |
| `packages/tilawa_ort_flutter` | `flutter_onnxruntime ^1.10.0` + `tilawa_engine` | Flutter mobile/desktop ONNX Runtime adapter (ORT 1.28.0 on Android & iOS CocoaPods/SPM) keeping streaming Zipformer state tensors native-resident. |

## Verification

- **Golden parity:** 12/12 upstream `@tilawa/core 2.1.0` parity scenarios (`golden.json`) pass 100% — 361/361 position events, 12/12 checker events, and 4/4 mistakes.
- **Audio DSP parity:** `Fbank` and `SnrEstimator` match the Node `@tilawa/core 2.1.0` oracle within `1e-5`.
- **Real Quran audio (`lite-v2.onnx` + `ref-v3.json`):** decodes 28.60 s of Surah Ya-Sin (`yasin.wav`) in ~1.4 s on CPU (~0.05× real-time) with 0 false positives.

## Attribution & Licensing

- **Code:** MIT License (see [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md)).
- **Model weights:** NOT bundled in this repository. Tilawa v2 ONNX weights (`lite-v2.onnx`, `full-v2.onnx`) are downloaded at runtime via `TilawaModelStore` and are licensed under CC BY 4.0 by Tilawa (derived from QDAT / QuranMB / EveryAyah / Tarteel / Retasy / Quran-MD). Use `TilawaCredits.v2Attribution` in your app's credits screen.
