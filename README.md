# tilawa-dart

**This community port is no longer maintained.** For new Flutter apps, use
[**`tilawa_sdk`**](https://pub.dev/packages/tilawa_sdk), the official Flutter plugin from the [Tilawa team](https://github.com/yazinsai/tilawa).

```sh
flutter pub add tilawa_sdk
```

**Already using this port?** Existing versions remain available. Migration
requires changes to session setup and event handling. Review the
[official setup guide](https://pub.dev/packages/tilawa_sdk#install) first,
especially the Swift Package Manager requirement on iOS.

---

## Reference for existing users

[![CI](https://github.com/mukhtharcm/tilawa-dart/actions/workflows/ci.yml/badge.svg)](https://github.com/mukhtharcm/tilawa-dart/actions/workflows/ci.yml)
[![pub package](https://img.shields.io/pub/v/tilawa_flutter.svg?label=tilawa_flutter)](https://pub.dev/packages/tilawa_flutter)
[![pub package](https://img.shields.io/pub/v/tilawa_core.svg?label=tilawa_core)](https://pub.dev/packages/tilawa_core)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

MIT-licensed Dart & Flutter port of **[Tilawa](https://tilawa.dev)** (`@tilawa/core 2.1.0`) by **[Yazin Alirhayim](https://github.com/yazinsai/tilawa)** for **100% on-device, offline Quran recitation tracking and mistake checking**.

> **Credits:** All credit for the Tilawa architecture, `@tilawa/core` tracking & mistake-checking algorithms, and the open **CC BY 4.0** Quran acoustic models goes to **Yazin Alirhayim** ([tilawa.dev](https://tilawa.dev) · [github.com/yazinsai/tilawa](https://github.com/yazinsai/tilawa)). This repository is an unofficial community Dart & Flutter port.

- **Audio never leaves the device** — runs on CPU at ~0.05× real-time (~20× faster than live speech).
- **12/12 upstream `@tilawa/core 2.1.0` golden parity** — 361/361 position events, 12/12 checker events, 4/4 mistakes.
- **Modular & zero lock-in** — bring your own microphone package (`record`, `flutter_sound`, etc.) and UI.
- **Built-in background isolate helper (`TilawaWorker`)** — keeps UI rendering smooth at 60/120 fps.

## Legacy Flutter example

`tilawa_flutter` re-exports everything from `tilawa_core` plus `FlutterOrtSessionBackend` and `TilawaWorker`:

```dart
import 'package:tilawa_flutter/tilawa_flutter.dart';

// 1. Download & SHA-256 verify the Tilawa v2 Lite ONNX model once (~24 MB).
final store = TilawaModelStore(appSupportDir);
final modelFile = await store.ensure(TilawaModelRegistry.v2Lite);

// 2. Spawn the background isolate worker (off the UI thread).
final worker = await TilawaWorker.spawn(
  modelPath: modelFile.path,
  refV3JsonGz: refGzBytes,
  phrasesJson: phrasesJsonString,
);

// 3. Listen for live Surah:Ayah:Word locks and recitation mistakes.
worker.events.listen((event) {
  switch (event) {
    case TilawaPositionUpdate(:final state, :final candidates):
      if (state == 'locked' && candidates.isNotEmpty) {
        final w = candidates.first;
        print('Locked: ${w.surah}:${w.ayah} word ${w.word}');
      }
    case TilawaMistakeUpdate(:final errorClass, :final surah, :final ayah, :final expected):
      print('Mistake ($errorClass) at $surah:$ayah — expected: $expected');
    default:
      break;
  }
});

// 4. Start tracking (whole Quran or a specific Hifz passage) and stream 16 kHz PCM16 audio.
worker.startFreeRecitation(checkMistakes: true);
// or: worker.startMemorization(const MemorizationPassage(surah: 36, fromAyah: 1, toAyah: 12));
micPcm16Stream.listen((chunk) => worker.pushPcm16(chunk));
```

See the full runnable demo in [`packages/tilawa_flutter/example/lib/main.dart`](packages/tilawa_flutter/example/lib/main.dart).

## Platform Setup

### Android Release Builds (R8 / ProGuard)

`onnxruntime-android` resolves `ai.onnxruntime.*` classes via JNI at runtime. Add these two lines to `android/app/proguard-rules.pro` so Android release builds do not strip them:

```proguard
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**
```

### iOS

- Set minimum deployment target to **iOS 16.0** (`platform :ios, '16.0'` in `ios/Podfile`).

## Packages

| Package | Pub | Audience | Purpose |
| :--- | :--- | :--- | :--- |
| [`tilawa_flutter`](packages/tilawa_flutter) | [![pub](https://img.shields.io/pub/v/tilawa_flutter.svg)](https://pub.dev/packages/tilawa_flutter) | **Flutter apps** (1-line install) | `FlutterOrtSessionBackend` (`flutter_onnxruntime ^1.10.0`), `TilawaWorker` background isolate helper, and full re-export of `tilawa_core`. |
| [`tilawa_core`](packages/tilawa_core) | [![pub](https://img.shields.io/pub/v/tilawa_core.svg)](https://pub.dev/packages/tilawa_core) | Pure Dart / custom backends | Complete Tilawa v2 runtime (80-bin Kaldi fbank, SNR estimator, streaming multi-head Zipformer CTC listener with v3 tajweed head hooks, mirror-capable `TilawaModelStore`), **Tracker v2**, and **Mistake Checker v2**. |
| [`tilawa_ort_ffi`](packages/tilawa_ort_ffi) | [![pub](https://img.shields.io/pub/v/tilawa_ort_ffi.svg)](https://pub.dev/packages/tilawa_ort_ffi) | Pure-Dart CLI / Server / `dart test` | Direct C API (`OrtApi` vtable) `dart:ffi` ONNX Runtime backend with zero Flutter dependency. |

## Attribution & Licensing

- **Code:** MIT License (see [LICENSE](LICENSE) and [NOTICE.md](NOTICE.md)).
- **Model weights:** NOT bundled in this repository. Tilawa v2 ONNX weights (`lite-v2.onnx`, `full-v2.onnx`) are downloaded at runtime via `TilawaModelStore` and are licensed under **CC BY 4.0** by Tilawa (`tilawa.dev`). Display `TilawaCredits.v2Attribution` in your app's credits/licenses screen.
