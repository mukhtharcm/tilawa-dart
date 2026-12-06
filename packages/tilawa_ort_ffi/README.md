# tilawa_ort_ffi

[![pub package](https://img.shields.io/pub/v/tilawa_ort_ffi.svg)](https://pub.dev/packages/tilawa_ort_ffi)
[![CI](https://github.com/mukhtharcm/tilawa-dart/actions/workflows/ci.yml/badge.svg)](https://github.com/mukhtharcm/tilawa-dart/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Pure-Dart `dart:ffi` ONNX Runtime C API (`OrtApi` vtable) backend for [`tilawa_core`](https://pub.dev/packages/tilawa_core) (an unofficial Dart port of [Tilawa](https://tilawa.dev) by [Yazin Alirhayim](https://github.com/yazinsai/tilawa)).

Runs synchronously inside standalone `dart test`, CLI tools, desktop apps, and Dart backend servers (e.g. server-side recitation validation) with **zero Flutter dependency**.

> **Building a Flutter app?** Use [`tilawa_flutter`](https://pub.dev/packages/tilawa_flutter) (`flutter pub add tilawa_flutter`) instead, which bundles native ONNX Runtime binaries via `flutter_onnxruntime`.

## Requirements

Provide a shared `libonnxruntime` library (ONNX Runtime 1.17 – 1.29+) via `libraryPath`, the `ORT_LIB_PATH` environment variable, or your OS library search path (`libonnxruntime.so`, `libonnxruntime.dylib`, `onnxruntime.dll`).

## Usage

```dart
import 'package:tilawa_core/tilawa_core.dart';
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

See [`example/example.dart`](example/example.dart) for a complete CLI WAV-decoding example.
