# tilawa_ort_ffi

Pure-Dart `dart:ffi` ONNX Runtime C API (`OrtApi` vtable) backend for [`tilawa_engine`](https://pub.dev/packages/tilawa_engine).

Runs synchronously inside standalone `dart test`, CLI tools, desktop apps, and Dart backend servers with **zero Flutter dependency**.

> **Building a Flutter app?** Use [`tilawa_flutter`](https://pub.dev/packages/tilawa_flutter) (`flutter pub add tilawa_flutter`) instead, which bundles native ONNX Runtime binaries via `flutter_onnxruntime`.

## Requirements

Provide a shared `libonnxruntime` library (ONNX Runtime 1.17 – 1.29+) via `libraryPath`, the `ORT_LIB_PATH` environment variable, or your OS library search path (`libonnxruntime.so`, `libonnxruntime.dylib`, `onnxruntime.dll`).

## Usage

```dart
import 'package:tilawa_engine/tilawa_engine.dart';
import 'package:tilawa_ort_ffi/tilawa_ort_ffi.dart';

final backend = FfiOrtSessionBackend.loadFile(
  '/path/to/lite-v2.onnx',
  libraryPath: '/path/to/libonnxruntime.so',
  threads: 2,
);

final engine = TilawaEngine(
  backend: backend,
  manifest: TilawaModelRegistry.v2LiteManifest,
  reference: reference,
  phrases: phrases,
);
```

See [`example/example.dart`](example/example.dart) for a complete CLI snippet.
