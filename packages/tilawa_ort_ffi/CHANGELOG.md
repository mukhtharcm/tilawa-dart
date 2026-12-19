## 0.1.3

* This port is no longer maintained. For Flutter apps, see the official
  [`tilawa_sdk`](https://pub.dev/packages/tilawa_sdk). Its API differs from this port.
* Documentation and package metadata only. No runtime changes.

## 0.1.2

* Added `analysis_options.yaml` (`package:lints/recommended.yaml`) and resolved all static analysis lints.
* Updated `tilawa_core` to `^0.1.2` and added attribution to Yazin Alirhayim (`tilawa.dev` / `yazinsai/tilawa`) in README.

## 0.1.1

* Improved README badges/guides and formatted all Dart sources for full pub.dev score compliance.

## 0.1.0

* Initial release of `tilawa_ort_ffi`: pure-Dart `dart:ffi` ONNX Runtime C API (`OrtApi` vtable) backend for `tilawa_core`.
* Supports standalone `dart test`, CLI tools, desktop apps, and server-side recitation validation without Flutter.
