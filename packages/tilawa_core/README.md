# tilawa_core

**This community port is no longer maintained.** For new Flutter apps, use
[**`tilawa_sdk`**](https://pub.dev/packages/tilawa_sdk), the official Flutter plugin from the [Tilawa team](https://github.com/yazinsai/tilawa).

The official plugin requires Flutter. Pure Dart CLI and server projects cannot
use it directly. See the [upstream SDKs](https://github.com/yazinsai/tilawa#install)
for other integration options.

---

## Reference for existing users

[![pub package](https://img.shields.io/pub/v/tilawa_core.svg)](https://pub.dev/packages/tilawa_core)
[![CI](https://github.com/mukhtharcm/tilawa-dart/actions/workflows/ci.yml/badge.svg)](https://github.com/mukhtharcm/tilawa-dart/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Pure-Dart port of **[Tilawa](https://tilawa.dev)** (`@tilawa/core 2.1.0`) by **[Yazin Alirhayim](https://github.com/yazinsai/tilawa)** for real-time Quran recitation tracking and mistake checking — **zero Flutter or native dependencies**.

> **Credits:** Unofficial community Dart port of [Tilawa](https://tilawa.dev) (`@tilawa/core`) and its open **CC BY 4.0** Quran acoustic models by **Yazin Alirhayim** ([github.com/yazinsai/tilawa](https://github.com/yazinsai/tilawa)).

## Features

- **Audio DSP:** 80-bin Kaldi fbank (`Fbank`), PCM16 conversion & resampling (`pcm16ToFloat`), SNR estimator (`SnrEstimator`).
- **Streaming Listener:** Multi-head Zipformer CTC decoder (`TilawaListener`) with v3 tajweed head hooks (`tafkheem`, `ghunna`, `qalqalah`).
- **Tracker v2:** Whole-Quran free recitation search and passage-scoped memorization tracking (`Tracker`).
- **Mistake Checker v2:** Lexical and pronunciation mistake detection (`Checker`, `defaultCheckerFactory`) with gating, boundary windows, ayah ledger, seam excision, madd drops, noisy channel, and delayed durations.
- **Model Store:** Mirror-capable, HTTP Range-resumable, SHA-256 verified ONNX model downloader (`TilawaModelStore`, `TilawaModelRegistry`).
- **100% Golden Parity:** Passes all 12 upstream `@tilawa/core 2.1.0` golden parity scenarios (361/361 position events, 12/12 checker events, 4/4 mistakes).

## Backends

Pair `tilawa_core` with any `OrtSessionBackend`:
- **Flutter (Android, iOS, macOS, Linux, Windows, Web):** [`tilawa_flutter`](https://pub.dev/packages/tilawa_flutter) (`FlutterOrtSessionBackend`)
- **Pure-Dart CLI / Server / `dart test`:** [`tilawa_ort_ffi`](https://pub.dev/packages/tilawa_ort_ffi) (`FfiOrtSessionBackend`)

See [`example/example.dart`](example/example.dart) for a standalone pure-Dart example.

## Attribution & Licensing

- **Code:** MIT License.
- **Model weights:** Downloaded at runtime under **CC BY 4.0** by Tilawa (`tilawa.dev`). Display `TilawaCredits.v2Attribution` in your app's credits screen.
