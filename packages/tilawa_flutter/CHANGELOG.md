## 0.2.3

* This port is no longer maintained. For Flutter apps, see the official
  [`tilawa_sdk`](https://pub.dev/packages/tilawa_sdk). Its API differs from this port.
* Documentation and package metadata only. No runtime changes.

## 0.2.2

* Added `TilawaMistakeUpdate.expectedWord` (human-readable Uthmani Arabic word(s) from `ref-v3.json`) and updated `example/lib/main.dart` to display Arabic words instead of raw phoneme tokens.

## 0.2.1

* Added `analysis_options.yaml` (`package:flutter_lints/flutter.yaml`) and resolved all static analysis lints.
* Updated `tilawa_core` to `^0.1.2` with tighter public API docs and added prominent attribution to Yazin Alirhayim (`tilawa.dev` / `yazinsai/tilawa`) in README.

## 0.2.0

* Added `TilawaWorker`, a built-in background Dart `Isolate` helper (with automatic `BackgroundIsolateBinaryMessenger` setup, `startFreeRecitation`, `startMemorization`, zero-copy `pushPcm16`/`pushFloat32`, and typed `TilawaWorkerEvent` streams).
* Added a complete runnable Flutter Material 3 example app (`example/lib/main.dart`) showing model download progress, Follow vs Check mistakes mode, and live tracking/mistakes UI.
* Upgraded README with badges, quickstart recipes, and Android R8 / iOS 16 setup guides.
* Formatted all Dart sources for full pub.dev score compliance.

## 0.1.0

* Initial release of `tilawa_flutter` for Flutter (`flutter_onnxruntime` backend + full re-export of `tilawa_core`).
* Keeps all 74 streaming Zipformer encoder state tensors resident in native memory via `OrtValue` handles.
* Supports Android, iOS (CocoaPods & SwiftPM), macOS, Linux, Windows, and Web.
