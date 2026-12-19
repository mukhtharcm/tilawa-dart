# tilawa_ort_ffi

**This community port is no longer maintained.** For new Flutter apps, use
[**`tilawa_sdk`**](https://pub.dev/packages/tilawa_sdk), the official Flutter plugin from the [Tilawa team](https://github.com/yazinsai/tilawa).

The official plugin requires Flutter. Pure Dart CLI and server projects cannot
use it directly. See the [upstream SDKs](https://github.com/yazinsai/tilawa#install)
for other integration options.

---

## Reference for existing users

[![pub package](https://img.shields.io/pub/v/tilawa_ort_ffi.svg)](https://pub.dev/packages/tilawa_ort_ffi)
[![CI](https://github.com/mukhtharcm/tilawa-dart/actions/workflows/ci.yml/badge.svg)](https://github.com/mukhtharcm/tilawa-dart/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Pure-Dart `dart:ffi` ONNX Runtime C API (`OrtApi` vtable) backend for [`tilawa_core`](https://pub.dev/packages/tilawa_core) (an unofficial Dart port of [Tilawa](https://tilawa.dev) by [Yazin Alirhayim](https://github.com/yazinsai/tilawa)).

Runs synchronously inside standalone `dart test`, CLI tools, desktop apps, and Dart backend servers (e.g. server-side recitation validation) with **zero Flutter dependency**.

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
