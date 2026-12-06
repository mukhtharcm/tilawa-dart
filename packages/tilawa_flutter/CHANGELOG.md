## 0.1.0

* Initial release of `tilawa_flutter` for Flutter (`flutter_onnxruntime` backend + full re-export of `tilawa_engine`).
* Keeps all 74 streaming Zipformer encoder state tensors resident in native memory via `OrtValue` handles.
* Supports Android, iOS (CocoaPods & SwiftPM), macOS, Linux, Windows, and Web.
