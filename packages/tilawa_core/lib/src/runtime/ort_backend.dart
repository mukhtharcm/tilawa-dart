import 'dart:typed_data';

/// Supported ONNX Runtime tensor element types required by Tilawa models.
enum OrtTensorDType {
  float32,
  int64,
}

/// An opaque tensor owned by an [OrtSessionBackend].
///
/// Keeping Zipformer encoder state tensors as backend-owned handles avoids
/// copying all 74 state tensors across FFI or MethodChannel boundaries on every
/// 320 ms audio chunk. Only the small output heads (`log_probs`, `inter1`,
/// `timing`, `gem`, `boundary`, `conf`, etc.) need to be read into Dart.
abstract interface class OrtTensorHandle {
  OrtTensorDType get dtype;
  List<int> get shape;

  /// Copies this tensor's float32 data into a Dart [Float32List].
  Future<Float32List> readFloat32();

  /// Copies this tensor's int64 data into a Dart [Int64List].
  Future<Int64List> readInt64();

  /// Releases the underlying native tensor memory.
  Future<void> dispose();
}

/// Minimal ONNX Runtime session contract required by `tilawa_core`.
///
/// Implemented by `tilawa_ort_flutter` (mobile/web via `flutter_onnxruntime`)
/// and `tilawa_ort_ffi` (pure-Dart `dart:ffi` for host `dart test` and CLI).
abstract interface class OrtSessionBackend {
  /// Human-readable backend identifier (e.g. `ort_ffi-1.28.2`, `flutter_onnxruntime`).
  String get backendName;

  /// Output tensor names exposed by the loaded ONNX graph.
  List<String> get outputNames;

  /// Allocates a float32 tensor in the backend.
  Future<OrtTensorHandle> createFloat32Tensor(
      Float32List data, List<int> shape);

  /// Allocates an int64 tensor in the backend.
  Future<OrtTensorHandle> createInt64Tensor(Int64List data, List<int> shape);

  /// Executes one inference pass.
  ///
  /// Returned handles are owned by the caller and must be disposed once no
  /// longer needed (e.g. after reading head outputs or replacing carried state).
  Future<Map<String, OrtTensorHandle>> run(Map<String, OrtTensorHandle> feeds);

  /// Releases the session and any backend resources it owns.
  Future<void> dispose();
}
