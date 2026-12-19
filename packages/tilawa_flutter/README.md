# tilawa_flutter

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

[![pub package](https://img.shields.io/pub/v/tilawa_flutter.svg)](https://pub.dev/packages/tilawa_flutter)
[![CI](https://github.com/mukhtharcm/tilawa-dart/actions/workflows/ci.yml/badge.svg)](https://github.com/mukhtharcm/tilawa-dart/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

On-device, offline Quran recitation tracking and mistake checking for **Flutter** — an unofficial Dart/Flutter port of **[Tilawa](https://tilawa.dev)** (`@tilawa/core 2.1.0`) by **[Yazin Alirhayim](https://github.com/yazinsai/tilawa)**, powered by ONNX Runtime.

> **Credits:** Created on top of [Tilawa](https://tilawa.dev) by **Yazin Alirhayim** ([github.com/yazinsai/tilawa](https://github.com/yazinsai/tilawa)), who built `@tilawa/core` (MIT) and released the open Tilawa v2 Quran acoustic models under **CC BY 4.0**.

Re-exports [`tilawa_core`](https://pub.dev/packages/tilawa_core) completely, so Flutter apps only need **one dependency** and **one import**.

## Features

- **Whole-Quran Free Recitation ("Find by reciting"):** recite from anywhere in the Quran and lock onto the exact `Surah:Ayah:Word` in seconds.
- **Memorization / Hifz Mistake Checker v2:** flags wrong words, omitted words, added words, skipped passages, and vowel/shadda/madd issues as `suspected` → `confirmed` → `resolved`.
- **Smooth UI with `TilawaWorker`:** built-in background Dart `Isolate` helper that keeps fbank, ONNX inference, tracking, and checking completely off the UI thread.
- **Native-resident Zipformer states:** keeps all 74 encoder state tensors in native memory via `flutter_onnxruntime` (ORT 1.28.0) across Android, iOS, macOS, Linux, Windows, and Web.
- **Bring your own mic & UI:** no forced dependency on a specific audio recorder or Mushaf renderer.
- **12/12 upstream `@tilawa/core 2.1.0` golden parity** verified against the Node reference engine.

## Legacy Flutter example

```dart
import 'package:tilawa_flutter/tilawa_flutter.dart';

// 1. Download & SHA-256 verify the Tilawa v2 Lite model once (~24 MB).
final store = TilawaModelStore(appSupportDir);
final modelFile = await store.ensure(
  TilawaModelRegistry.v2Lite,
  onProgress: (p) => print('${p.phase.name}: ${(p.fraction * 100).round()}%'),
);

// 2. Spawn the background isolate worker.
final worker = await TilawaWorker.spawn(
  modelPath: modelFile.path,
  refV3JsonGz: refGzBytes, // ref-v3.json.gz from yazinsai/tilawa
  phrasesJson: phrasesJsonString, // optional phrases-v1.json
);

// 3. Subscribe to position locks & mistake updates.
worker.events.listen((event) {
  switch (event) {
    case TilawaPositionUpdate(:final state, :final candidates):
      if (state == 'locked' && candidates.isNotEmpty) {
        final top = candidates.first;
        print('Locked at ${top.surah}:${top.ayah} word ${top.word}');
      }
    case TilawaMistakeUpdate():
      print('${event.errorClass} (${event.state}) @ ${event.surah}:${event.ayah}');
    case TilawaSessionEnded(:final audioSeconds, :final realTimeFactor):
      print('Done: ${audioSeconds.toStringAsFixed(1)}s, RTF $realTimeFactor');
    case TilawaWorkerError(:final message):
      print('Worker error: $message');
  }
});

// 4. Start free recitation or passage memorization and stream 16 kHz mono PCM16 audio.
worker.startFreeRecitation(checkMistakes: true);
// Or for Hifz checking on a specific passage:
// worker.startMemorization(const MemorizationPassage(surah: 36, fromAyah: 1, toAyah: 12));

micPcm16Stream.listen((pcm16) => worker.pushPcm16(pcm16));
```

See the full Flutter demo app in [`example/lib/main.dart`](example/lib/main.dart).

## Platform Setup

### Android Release Builds (R8 / ProGuard)

`onnxruntime-android` resolves `ai.onnxruntime.*` classes from JNI at runtime. Add these two lines to your app's `android/app/proguard-rules.pro` so Android release builds do not strip them:

```proguard
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**
```

### iOS

- Set minimum deployment target to **iOS 16.0** (`platform :ios, '16.0'` in `ios/Podfile`).

## Low-Level API

If you manage your own isolate or custom session loop, `FlutterOrtSessionBackend` and all `tilawa_core` types (`TilawaEngine`, `TilawaSession`, `TilawaListener`, `Tracker`, `Checker`) are exported directly from `package:tilawa_flutter/tilawa_flutter.dart`.

## Attribution & Licensing

- **Code:** MIT License.
- **Model weights:** Not bundled — downloaded at runtime via `TilawaModelStore` and licensed under **CC BY 4.0** by Tilawa (`tilawa.dev`). Display `TilawaCredits.v2Attribution` in your app's credits/licenses screen.
