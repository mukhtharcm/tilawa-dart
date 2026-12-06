# tilawa_flutter Example App

A minimal Flutter demo showing:
1. Downloading & SHA-256 verifying the Tilawa v2 Lite ONNX model with `TilawaModelStore` and a progress bar.
2. Running ONNX inference, Tracker v2, and Mistake Checker v2 off the UI thread via `TilawaWorker`.
3. Switching between **Follow** (free recitation) and **Check mistakes** (Hifz mistake checking).

## Setup

1. Place `ref-v3.json.gz` (and optionally `phrases-v1.json`) from [yazinsai/tilawa](https://github.com/yazinsai/tilawa) in `example/assets/`.
2. On iOS, ensure `platform :ios, '16.0'` and `NSMicrophoneUsageDescription` are configured.
3. On Android, add `RECORD_AUDIO` permission and `-keep class ai.onnxruntime.** { *; }` to `proguard-rules.pro`.
4. Run `flutter pub get && flutter run`.
