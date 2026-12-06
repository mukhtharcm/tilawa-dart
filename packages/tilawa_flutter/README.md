# tilawa_flutter

On-device, real-time Quran recitation tracking and mistake checking for **Flutter** — powered by [Tilawa v2](https://github.com/yazinsai/tilawa) (`@tilawa/core 2.1.0`) and ONNX Runtime.

Re-exports `tilawa_engine` completely, so Flutter apps only need **one dependency** and **one import**.

## Installation

```bash
flutter pub add tilawa_flutter
```

## Quick Start

```dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tilawa_flutter/tilawa_flutter.dart';

Future<void> runRecitation({
  required String modelPath,
  required Uint8List refV3JsonGz,
  required String phrasesJson,
  required Stream<Uint8List> pcm16MicStream,
}) async {
  // 1. Load reference index + ONNX model (keeps 74 Zipformer state tensors native-resident).
  final refJson = jsonDecode(utf8.decode(gzip.decode(refV3JsonGz))) as Map<String, dynamic>;
  final reference = loadReferenceIndex(refJson);
  final phrases = parsePhrases(jsonDecode(phrasesJson) as Map<String, dynamic>);

  final backend = await FlutterOrtSessionBackend.loadFile(modelPath, intraOpNumThreads: 2);
  final engine = TilawaEngine(
    backend: backend,
    manifest: TilawaModelRegistry.v2LiteManifest,
    reference: reference,
    phrases: phrases,
  );

  // 2. Start a free-recitation or memorization session.
  final session = engine.startFreeRecitation();
  session.events.listen((event) {
    if (event is PositionEvent && event.state == 'locked' && event.observed.isNotEmpty) {
      final w = event.observed.first.word;
      print('Locked at ${w.surah}:${w.ayah} word ${w.word}');
    } else if (event is CheckerEvent) {
      print('Mistake (${event.state}): ${event.errorClass} at ${event.location.surah}:${event.location.ayah}');
    }
  });

  // 3. Stream 16 kHz mono PCM16 audio chunks from the microphone.
  await for (final pcm in pcm16MicStream) {
    await session.pushAudio(pcm16ToFloat(pcm), sampleRate: 16000);
  }

  await session.end();
  await session.dispose();
  await engine.dispose();
}
```

## Android Release Builds (R8 / ProGuard)

`onnxruntime-android` resolves `ai.onnxruntime.*` classes from JNI at runtime. Add these lines to `android/app/proguard-rules.pro` so Android release builds do not strip them:

```proguard
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**
```

## iOS Setup

- Set minimum deployment target to **iOS 16.0** (`platform :ios, '16.0'` in `ios/Podfile`).
- Run `FlutterOrtSessionBackend` inside a background Dart isolate (using `BackgroundIsolateBinaryMessenger.ensureInitialized`) so audio feature extraction and tracking never block the UI thread.

## Attribution & Licensing

- **Code:** MIT License.
- **Model weights:** Not bundled — downloaded at runtime via `TilawaModelStore` and licensed under **CC BY 4.0** by Tilawa (`tilawa.dev`). Display `TilawaCredits.v2Attribution` in your app's credits/licenses screen.
