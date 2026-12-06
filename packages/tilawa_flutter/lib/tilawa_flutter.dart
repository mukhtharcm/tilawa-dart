/// On-device Quran recitation tracking and mistake checking for Flutter,
/// powered by `tilawa_core` and `flutter_onnxruntime`.
///
/// Re-exports `package:tilawa_core/tilawa_core.dart` so Flutter apps only
/// need a single dependency (`tilawa_flutter`) and a single import.
///
/// Keeps all 74 Zipformer encoder state tensors resident in native memory via
/// `OrtValue` handles so state data never crosses the Flutter MethodChannel.
library;

import 'dart:typed_data';

import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:tilawa_core/tilawa_core.dart';

export 'package:tilawa_core/tilawa_core.dart';
export 'src/tilawa_worker.dart';

class _FlutterOrtTensorHandle implements OrtTensorHandle {
  final OrtValue _value;
  @override
  final OrtTensorDType dtype;
  @override
  final List<int> shape;
  bool _disposed = false;

  _FlutterOrtTensorHandle(this._value, this.dtype, this.shape);

  @override
  Future<Float32List> readFloat32() async {
    if (_disposed) throw StateError('OrtTensorHandle already disposed');
    final flat = await _value.asFlattenedList();
    if (flat is Float32List) return flat;
    final out = Float32List(flat.length);
    for (var i = 0; i < flat.length; i++) {
      out[i] = (flat[i] as num).toDouble();
    }
    return out;
  }

  @override
  Future<Int64List> readInt64() async {
    if (_disposed) throw StateError('OrtTensorHandle already disposed');
    final flat = await _value.asFlattenedList();
    if (flat is Int64List) return flat;
    final out = Int64List(flat.length);
    for (var i = 0; i < flat.length; i++) {
      out[i] = (flat[i] as num).toInt();
    }
    return out;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _value.dispose();
  }
}

/// `OrtSessionBackend` backed by `flutter_onnxruntime` (Android, iOS CocoaPods & SPM,
/// macOS, Linux, Windows, Web).
class FlutterOrtSessionBackend implements OrtSessionBackend {
  final OrtSession _session;
  bool _disposed = false;

  FlutterOrtSessionBackend._(this._session);

  @override
  String get backendName => 'flutter_onnxruntime';

  @override
  List<String> get outputNames => _session.outputNames;

  /// Loads an ONNX model from a file path on disk (recommended for downloaded Tilawa weights).
  static Future<FlutterOrtSessionBackend> loadFile(
    String modelPath, {
    int intraOpNumThreads = 2,
    List<OrtProvider>? providers,
  }) async {
    final ort = OnnxRuntime();
    final session = await ort.createSession(
      modelPath,
      options: OrtSessionOptions(
        intraOpNumThreads: intraOpNumThreads,
        providers: providers ?? [OrtProvider.CPU],
      ),
    );
    return FlutterOrtSessionBackend._(session);
  }

  /// Loads an ONNX model bundled as a Flutter asset.
  static Future<FlutterOrtSessionBackend> loadAsset(
    String assetKey, {
    int intraOpNumThreads = 2,
    List<OrtProvider>? providers,
  }) async {
    final ort = OnnxRuntime();
    final session = await ort.createSessionFromAsset(
      assetKey,
      options: OrtSessionOptions(
        intraOpNumThreads: intraOpNumThreads,
        providers: providers ?? [OrtProvider.CPU],
      ),
    );
    return FlutterOrtSessionBackend._(session);
  }

  @override
  Future<OrtTensorHandle> createFloat32Tensor(
      Float32List data, List<int> shape) async {
    final val = await OrtValue.fromList(data, shape);
    return _FlutterOrtTensorHandle(
        val, OrtTensorDType.float32, List<int>.unmodifiable(shape));
  }

  @override
  Future<OrtTensorHandle> createInt64Tensor(
      Int64List data, List<int> shape) async {
    final val = await OrtValue.fromList(data, shape);
    return _FlutterOrtTensorHandle(
        val, OrtTensorDType.int64, List<int>.unmodifiable(shape));
  }

  @override
  Future<Map<String, OrtTensorHandle>> run(
      Map<String, OrtTensorHandle> feeds) async {
    if (_disposed) {
      throw StateError('FlutterOrtSessionBackend already disposed');
    }
    final nativeFeeds = <String, OrtValue>{};
    for (final entry in feeds.entries) {
      final h = entry.value;
      if (h is! _FlutterOrtTensorHandle) {
        throw ArgumentError(
            'Feed "${entry.key}" is not a FlutterOrtSessionBackend handle');
      }
      nativeFeeds[entry.key] = h._value;
    }
    final rawOutputs = await _session.run(nativeFeeds);
    final result = <String, OrtTensorHandle>{};
    for (final entry in rawOutputs.entries) {
      final v = entry.value;
      final dtype = v.dataType == OrtDataType.int64
          ? OrtTensorDType.int64
          : OrtTensorDType.float32;
      result[entry.key] =
          _FlutterOrtTensorHandle(v, dtype, List<int>.unmodifiable(v.shape));
    }
    return result;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _session.close();
  }
}
