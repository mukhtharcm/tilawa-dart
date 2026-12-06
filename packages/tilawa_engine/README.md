# tilawa_engine

Pure-Dart port of [Tilawa](https://github.com/yazinsai/tilawa) (`@tilawa/core 2.1.0`) for real-time Quran recitation tracking and mistake checking — zero Flutter or native dependencies.

> **Building a Flutter app?** Install [`tilawa_flutter`](https://pub.dev/packages/tilawa_flutter) instead (`flutter pub add tilawa_flutter`), which bundles the Flutter ONNX Runtime backend and re-exports `tilawa_engine`.

## Features

- **Audio DSP:** 80-bin Kaldi fbank (`Fbank`), PCM16 conversion & resampling, SNR estimator (`SnrEstimator`).
- **Streaming Listener:** Multi-head Zipformer CTC decoder (`TilawaListener`) with v3 tajweed head hooks (`tafkheem`, `ghunna`, `qalqalah`).
- **Tracker v2:** Whole-Quran free recitation search and passage-scoped memorization tracking (`Tracker`).
- **Mistake Checker v2:** Lexical and pronunciation mistake detection (`Checker`, `defaultCheckerFactory`) with gating, boundary windows, ayah ledger, seam excision, and delayed durations.
- **Model Store:** Mirror-capable, SHA-256 verified ONNX model downloader (`TilawaModelStore`, `TilawaModelRegistry`).
- **100% Golden Parity:** Passes all 12 upstream `@tilawa/core 2.1.0` golden parity scenarios.

## Usage

Pair `tilawa_engine` with an `OrtSessionBackend`:
- Flutter apps: [`tilawa_flutter`](https://pub.dev/packages/tilawa_flutter) (`FlutterOrtSessionBackend`)
- Pure-Dart CLI / server / `dart test`: [`tilawa_ort_ffi`](https://pub.dev/packages/tilawa_ort_ffi) (`FfiOrtSessionBackend`)

See [`example/example.dart`](example/example.dart) for a standalone pure-Dart example.

## Attribution & Licensing

- **Code:** MIT License.
- **Model weights:** Downloaded at runtime under **CC BY 4.0** by Tilawa (`tilawa.dev`). See `TilawaCredits.v2Attribution`.
