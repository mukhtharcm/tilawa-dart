# tilawa-dart

MIT-licensed Dart & Flutter port of [Tilawa](https://github.com/yazinsai/tilawa) (`@tilawa/core 2.1.0`) for **on-device, real-time Quran recitation tracking and mistake checking**.

## Quick Start (Flutter — 1 package)

```bash
flutter pub add tilawa_flutter
```

`tilawa_flutter` re-exports everything from `tilawa_engine` plus the Flutter ONNX Runtime backend (`FlutterOrtSessionBackend`), so Flutter apps only need a single dependency and a single import:

```dart
import 'package:tilawa_flutter/tilawa_flutter.dart';
```

### Android Release Builds (R8 / ProGuard)

`onnxruntime-android` resolves `ai.onnxruntime.*` classes from JNI at runtime. Add these two lines to your app's `android/app/proguard-rules.pro` so Android release builds do not strip them:

```proguard
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**
```

## Packages

| Package | Audience | Purpose |
| :--- | :--- | :--- |
| [`tilawa_flutter`](packages/tilawa_flutter) | **Flutter apps** (1-line install) | Flutter ONNX Runtime backend (`flutter_onnxruntime ^1.10.0`) + full re-export of `tilawa_engine`. Keeps streaming Zipformer state tensors native-resident across Android, iOS, macOS, Linux, Windows, and Web. |
| [`tilawa_engine`](packages/tilawa_engine) | Pure Dart / custom backends | Complete Tilawa v2 runtime (80-bin Kaldi fbank, SNR estimator, streaming multi-head Zipformer CTC listener with v3 tajweed hooks, mirror-capable model store), **Tracker v2**, and **Mistake Checker v2**. |
| [`tilawa_ort_ffi`](packages/tilawa_ort_ffi) | Pure-Dart CLI / Server / `dart test` | Direct C API (`OrtApi` vtable) `dart:ffi` ONNX Runtime backend with zero Flutter dependency. |

## Verification

- **Golden parity:** 12/12 upstream `@tilawa/core 2.1.0` parity scenarios (`golden.json`) pass 100% — 361/361 position events, 12/12 checker events, and 4/4 mistakes.
- **Audio DSP parity:** `Fbank` and `SnrEstimator` match the Node `@tilawa/core 2.1.0` oracle within `1e-5`.
- **Real Quran audio (`lite-v2.onnx` + `ref-v3.json`):** decodes 28.60 s of Surah Ya-Sin (`yasin.wav`) in ~1.4 s on CPU (~0.05× real-time) with 0 false positives.

## Attribution & Licensing

- **Code:** MIT License (see [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md)).
- **Model weights:** NOT bundled in this repository. Tilawa v2 ONNX weights (`lite-v2.onnx`, `full-v2.onnx`) are downloaded at runtime via `TilawaModelStore` and are licensed under CC BY 4.0 by Tilawa (`tilawa.dev`). Use `TilawaCredits.v2Attribution` in your app's credits screen.
