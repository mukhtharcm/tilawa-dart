/// Pure-Dart `dart:ffi` ONNX Runtime backend for `tilawa_core`.
///
/// Binds directly to Microsoft's ABI-stable `OrtApi` C function table (slots 0..100,
/// compatible with ONNX Runtime 1.17 through 1.29+). Runs synchronously inside
/// standalone `dart test`, CLI tools, desktop apps, and background Dart isolates
/// with zero Flutter dependency.
library;

import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:tilawa_core/tilawa_core.dart';

const int _ortApiVersion = 17;
const int _ortLoggingWarning = 2;
const int _ortTensorFloat = 1;
const int _ortTensorInt64 = 7;
const int _ortArenaAllocator = 1;
const int _ortMemTypeDefault = 0;
const int _ortEnableAll = 99;

// Verified OrtApi vtable slot indices (ABI-stable across ORT 1.17..1.29+).
const int _slotGetErrorMessage = 2;
const int _slotCreateEnv = 3;
const int _slotCreateSession = 7;
const int _slotCreateSessionFromArray = 8;
const int _slotRun = 9;
const int _slotCreateSessionOptions = 10;
const int _slotSetGraphOptLevel = 23;
const int _slotSetIntraOpNumThreads = 24;
const int _slotSessionGetOutputCount = 31;
const int _slotSessionGetOutputName = 37;
const int _slotCreateTensorWithData = 49;
const int _slotGetTensorMutableData = 51;
const int _slotGetTensorElementType = 60;
const int _slotGetDimensionsCount = 61;
const int _slotGetDimensions = 62;
const int _slotGetTensorTypeAndShape = 65;
const int _slotCreateCpuMemoryInfo = 69;
const int _slotAllocatorFree = 76;
const int _slotGetAllocatorWithDefaultOptions = 78;
const int _slotReleaseEnv = 92;
const int _slotReleaseStatus = 93;
const int _slotReleaseMemoryInfo = 94;
const int _slotReleaseSession = 95;
const int _slotReleaseValue = 96;
const int _slotReleaseTensorTypeAndShapeInfo = 99;
const int _slotReleaseSessionOptions = 100;

final class _OrtApiBase extends ffi.Struct {
  external ffi.Pointer<
      ffi.NativeFunction<
          ffi.Pointer<ffi.Pointer<ffi.Void>> Function(ffi.Uint32)>> getApi;
  external ffi.Pointer<ffi.NativeFunction<ffi.Pointer<Utf8> Function()>>
      getVersionString;
}

typedef _GetApiBaseNative = ffi.Pointer<_OrtApiBase> Function();
typedef _GetApiBaseDart = ffi.Pointer<_OrtApiBase> Function();

typedef _GetErrorMessageNative = ffi.Pointer<Utf8> Function(
    ffi.Pointer<ffi.Void>);
typedef _GetErrorMessageDart = ffi.Pointer<Utf8> Function(
    ffi.Pointer<ffi.Void>);

typedef _CreateEnvNative = ffi.Pointer<ffi.Void> Function(
  ffi.Int32,
  ffi.Pointer<Utf8>,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);
typedef _CreateEnvDart = ffi.Pointer<ffi.Void> Function(
  int,
  ffi.Pointer<Utf8>,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);

typedef _CreateSessionNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);
typedef _CreateSessionDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<Utf8>,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);

typedef _CreateSessionFromArrayNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
  ffi.Size,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);
typedef _CreateSessionFromArrayDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);

typedef _RunNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<Utf8>>,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
  ffi.Size,
  ffi.Pointer<ffi.Pointer<Utf8>>,
  ffi.Size,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);
typedef _RunDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<Utf8>>,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
  int,
  ffi.Pointer<ffi.Pointer<Utf8>>,
  int,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);

typedef _CreateSessionOptionsNative = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Pointer<ffi.Void>>);
typedef _CreateSessionOptionsDart = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Pointer<ffi.Void>>);

typedef _SetInt32OptNative = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Void>, ffi.Int32);
typedef _SetInt32OptDart = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Void>, int);

typedef _SetIntOptNative = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Void>, ffi.Int);
typedef _SetIntOptDart = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Void>, int);

typedef _SessionGetCountNative = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<ffi.Size>);
typedef _SessionGetCountDart = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<ffi.Size>);

typedef _SessionGetNameNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Size,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<Utf8>>,
);
typedef _SessionGetNameDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<Utf8>>,
);

typedef _CreateTensorWithDataNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
  ffi.Size,
  ffi.Pointer<ffi.Int64>,
  ffi.Size,
  ffi.Int32,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);
typedef _CreateTensorWithDataDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Void>,
  int,
  ffi.Pointer<ffi.Int64>,
  int,
  int,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);

typedef _GetTensorMutableDataNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);
typedef _GetTensorMutableDataDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);

typedef _GetTensorElementTypeNative = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<ffi.Int32>);
typedef _GetTensorElementTypeDart = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<ffi.Int32>);

typedef _GetDimensionsCountNative = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<ffi.Size>);
typedef _GetDimensionsCountDart = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<ffi.Size>);

typedef _GetDimensionsNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Int64>,
  ffi.Size,
);
typedef _GetDimensionsDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Int64>,
  int,
);

typedef _GetTensorTypeAndShapeNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);
typedef _GetTensorTypeAndShapeDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void>,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);

typedef _CreateCpuMemoryInfoNative = ffi.Pointer<ffi.Void> Function(
  ffi.Int32,
  ffi.Int32,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);
typedef _CreateCpuMemoryInfoDart = ffi.Pointer<ffi.Void> Function(
  int,
  int,
  ffi.Pointer<ffi.Pointer<ffi.Void>>,
);

typedef _AllocatorFreeNative = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<ffi.Void>);
typedef _AllocatorFreeDart = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<ffi.Void>);

typedef _GetDefaultAllocatorNative = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Pointer<ffi.Void>>);
typedef _GetDefaultAllocatorDart = ffi.Pointer<ffi.Void> Function(
    ffi.Pointer<ffi.Pointer<ffi.Void>>);

typedef _ReleaseNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _ReleaseDart = void Function(ffi.Pointer<ffi.Void>);

class _OrtApiTable {
  final String version;
  final ffi.Pointer<ffi.Pointer<ffi.Void>> _table;

  late final _GetErrorMessageDart getErrorMessage = _slot(_slotGetErrorMessage)
      .cast<ffi.NativeFunction<_GetErrorMessageNative>>()
      .asFunction();
  late final _CreateEnvDart createEnv = _slot(_slotCreateEnv)
      .cast<ffi.NativeFunction<_CreateEnvNative>>()
      .asFunction();
  late final _CreateSessionDart createSession = _slot(_slotCreateSession)
      .cast<ffi.NativeFunction<_CreateSessionNative>>()
      .asFunction();
  late final _CreateSessionFromArrayDart createSessionFromArray =
      _slot(_slotCreateSessionFromArray)
          .cast<ffi.NativeFunction<_CreateSessionFromArrayNative>>()
          .asFunction();
  late final _RunDart run =
      _slot(_slotRun).cast<ffi.NativeFunction<_RunNative>>().asFunction();
  late final _CreateSessionOptionsDart createSessionOptions =
      _slot(_slotCreateSessionOptions)
          .cast<ffi.NativeFunction<_CreateSessionOptionsNative>>()
          .asFunction();
  late final _SetInt32OptDart setGraphOptLevel = _slot(_slotSetGraphOptLevel)
      .cast<ffi.NativeFunction<_SetInt32OptNative>>()
      .asFunction();
  late final _SetIntOptDart setIntraOpNumThreads =
      _slot(_slotSetIntraOpNumThreads)
          .cast<ffi.NativeFunction<_SetIntOptNative>>()
          .asFunction();
  late final _SessionGetCountDart sessionGetOutputCount =
      _slot(_slotSessionGetOutputCount)
          .cast<ffi.NativeFunction<_SessionGetCountNative>>()
          .asFunction();
  late final _SessionGetNameDart sessionGetOutputName =
      _slot(_slotSessionGetOutputName)
          .cast<ffi.NativeFunction<_SessionGetNameNative>>()
          .asFunction();
  late final _CreateTensorWithDataDart createTensorWithData =
      _slot(_slotCreateTensorWithData)
          .cast<ffi.NativeFunction<_CreateTensorWithDataNative>>()
          .asFunction();
  late final _GetTensorMutableDataDart getTensorMutableData =
      _slot(_slotGetTensorMutableData)
          .cast<ffi.NativeFunction<_GetTensorMutableDataNative>>()
          .asFunction();
  late final _GetTensorElementTypeDart getTensorElementType =
      _slot(_slotGetTensorElementType)
          .cast<ffi.NativeFunction<_GetTensorElementTypeNative>>()
          .asFunction();
  late final _GetDimensionsCountDart getDimensionsCount =
      _slot(_slotGetDimensionsCount)
          .cast<ffi.NativeFunction<_GetDimensionsCountNative>>()
          .asFunction();
  late final _GetDimensionsDart getDimensions = _slot(_slotGetDimensions)
      .cast<ffi.NativeFunction<_GetDimensionsNative>>()
      .asFunction();
  late final _GetTensorTypeAndShapeDart getTensorTypeAndShape =
      _slot(_slotGetTensorTypeAndShape)
          .cast<ffi.NativeFunction<_GetTensorTypeAndShapeNative>>()
          .asFunction();
  late final _CreateCpuMemoryInfoDart createCpuMemoryInfo =
      _slot(_slotCreateCpuMemoryInfo)
          .cast<ffi.NativeFunction<_CreateCpuMemoryInfoNative>>()
          .asFunction();
  late final _AllocatorFreeDart allocatorFree = _slot(_slotAllocatorFree)
      .cast<ffi.NativeFunction<_AllocatorFreeNative>>()
      .asFunction();
  late final _GetDefaultAllocatorDart getAllocatorWithDefaultOptions =
      _slot(_slotGetAllocatorWithDefaultOptions)
          .cast<ffi.NativeFunction<_GetDefaultAllocatorNative>>()
          .asFunction();
  late final _ReleaseDart releaseEnv = _slot(_slotReleaseEnv)
      .cast<ffi.NativeFunction<_ReleaseNative>>()
      .asFunction();
  late final _ReleaseDart releaseStatus = _slot(_slotReleaseStatus)
      .cast<ffi.NativeFunction<_ReleaseNative>>()
      .asFunction();
  late final _ReleaseDart releaseMemoryInfo = _slot(_slotReleaseMemoryInfo)
      .cast<ffi.NativeFunction<_ReleaseNative>>()
      .asFunction();
  late final _ReleaseDart releaseSession = _slot(_slotReleaseSession)
      .cast<ffi.NativeFunction<_ReleaseNative>>()
      .asFunction();
  late final _ReleaseDart releaseValue = _slot(_slotReleaseValue)
      .cast<ffi.NativeFunction<_ReleaseNative>>()
      .asFunction();
  late final _ReleaseDart releaseTensorTypeAndShapeInfo =
      _slot(_slotReleaseTensorTypeAndShapeInfo)
          .cast<ffi.NativeFunction<_ReleaseNative>>()
          .asFunction();
  late final _ReleaseDart releaseSessionOptions =
      _slot(_slotReleaseSessionOptions)
          .cast<ffi.NativeFunction<_ReleaseNative>>()
          .asFunction();

  _OrtApiTable(this.version, this._table);

  ffi.Pointer<ffi.Void> _slot(int slot) {
    final p = (_table + slot).value;
    if (p == ffi.nullptr) {
      throw StateError('OrtApi slot $slot is null (ORT version $version)');
    }
    return p;
  }

  void check(ffi.Pointer<ffi.Void> status, String context) {
    if (status == ffi.nullptr) return;
    final msgPtr = getErrorMessage(status);
    final msg =
        msgPtr == ffi.nullptr ? 'unknown ORT error' : msgPtr.toDartString();
    releaseStatus(status);
    throw StateError('ONNX Runtime $context failed: $msg');
  }
}

class _FfiTensorHandle implements OrtTensorHandle {
  final _OrtApiTable _api;
  final ffi.Pointer<ffi.Void> _value;
  final ffi.Pointer<ffi.Void>? _ownedBuffer;
  @override
  final OrtTensorDType dtype;
  @override
  final List<int> shape;
  bool _disposed = false;

  _FfiTensorHandle(
      this._api, this._value, this._ownedBuffer, this.dtype, this.shape);

  int get _elementCount => shape.fold<int>(1, (a, b) => a * b);

  @override
  Future<Float32List> readFloat32() async {
    if (_disposed) throw StateError('Tensor already disposed');
    if (dtype != OrtTensorDType.float32) {
      throw StateError('Expected float32 tensor, got $dtype');
    }
    final outPtr = calloc<ffi.Pointer<ffi.Void>>();
    try {
      _api.check(
          _api.getTensorMutableData(_value, outPtr), 'GetTensorMutableData');
      final data = outPtr.value.cast<ffi.Float>().asTypedList(_elementCount);
      return Float32List.fromList(data);
    } finally {
      calloc.free(outPtr);
    }
  }

  @override
  Future<Int64List> readInt64() async {
    if (_disposed) throw StateError('Tensor already disposed');
    if (dtype != OrtTensorDType.int64) {
      throw StateError('Expected int64 tensor, got $dtype');
    }
    final outPtr = calloc<ffi.Pointer<ffi.Void>>();
    try {
      _api.check(
          _api.getTensorMutableData(_value, outPtr), 'GetTensorMutableData');
      final data = outPtr.value.cast<ffi.Int64>().asTypedList(_elementCount);
      return Int64List.fromList(data);
    } finally {
      calloc.free(outPtr);
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _api.releaseValue(_value);
    if (_ownedBuffer != null) {
      calloc.free(_ownedBuffer);
    }
  }
}

/// Pure-Dart `dart:ffi` ONNX Runtime session backend.
class FfiOrtSessionBackend implements OrtSessionBackend {
  final _OrtApiTable _api;
  final ffi.Pointer<ffi.Void> _env;
  final ffi.Pointer<ffi.Void> _session;
  final ffi.Pointer<ffi.Void> _memInfo;
  @override
  final List<String> outputNames;
  final List<ffi.Pointer<Utf8>> _outputNamePtrs;
  final ffi.Pointer<ffi.Pointer<Utf8>> _outputNameArray;
  bool _disposed = false;

  FfiOrtSessionBackend._(
    this._api,
    this._env,
    this._session,
    this._memInfo,
    this.outputNames,
    this._outputNamePtrs,
    this._outputNameArray,
  );

  @override
  String get backendName => 'ort_ffi-${_api.version}';

  /// Loads `libonnxruntime` from [libraryPath] (or `ORT_LIB_PATH` env var / OS default).
  static ffi.DynamicLibrary openLibrary({String? libraryPath}) {
    final explicit = libraryPath ?? Platform.environment['ORT_LIB_PATH'];
    if (explicit != null && explicit.isNotEmpty) {
      return ffi.DynamicLibrary.open(explicit);
    }
    if (Platform.isIOS) return ffi.DynamicLibrary.process();
    if (Platform.isMacOS) {
      return ffi.DynamicLibrary.open('libonnxruntime.dylib');
    }
    if (Platform.isWindows) return ffi.DynamicLibrary.open('onnxruntime.dll');
    return ffi.DynamicLibrary.open('libonnxruntime.so');
  }

  static _OrtApiTable _loadApi(ffi.DynamicLibrary lib) {
    final getBase =
        lib.lookupFunction<_GetApiBaseNative, _GetApiBaseDart>('OrtGetApiBase');
    final basePtr = getBase();
    if (basePtr == ffi.nullptr) throw StateError('OrtGetApiBase returned null');
    final base = basePtr.ref;
    final ver = base.getVersionString
        .asFunction<ffi.Pointer<Utf8> Function()>()()
        .toDartString();
    final table = base.getApi
            .asFunction<ffi.Pointer<ffi.Pointer<ffi.Void>> Function(int)>()(
        _ortApiVersion);
    if (table == ffi.nullptr) {
      throw StateError(
          'ONNX Runtime $ver does not support ORT_API_VERSION $_ortApiVersion');
    }
    return _OrtApiTable(ver, table);
  }

  /// Opens an ONNX model file on disk.
  static FfiOrtSessionBackend loadFile(
    String modelPath, {
    String? libraryPath,
    int threads = 2,
  }) {
    final lib = openLibrary(libraryPath: libraryPath);
    final api = _loadApi(lib);
    return _create(api, modelPath: modelPath, threads: threads);
  }

  /// Loads an ONNX model from an in-memory byte buffer.
  static FfiOrtSessionBackend loadBytes(
    Uint8List modelBytes, {
    String? libraryPath,
    int threads = 2,
  }) {
    final lib = openLibrary(libraryPath: libraryPath);
    final api = _loadApi(lib);
    return _create(api, modelBytes: modelBytes, threads: threads);
  }

  static FfiOrtSessionBackend _create(
    _OrtApiTable api, {
    String? modelPath,
    Uint8List? modelBytes,
    required int threads,
  }) {
    final envOut = calloc<ffi.Pointer<ffi.Void>>();
    final optsOut = calloc<ffi.Pointer<ffi.Void>>();
    final sessOut = calloc<ffi.Pointer<ffi.Void>>();
    final memOut = calloc<ffi.Pointer<ffi.Void>>();
    final logId = 'tilawa_ort_ffi'.toNativeUtf8();
    try {
      api.check(api.createEnv(_ortLoggingWarning, logId, envOut), 'CreateEnv');
      final env = envOut.value;
      api.check(api.createSessionOptions(optsOut), 'CreateSessionOptions');
      final opts = optsOut.value;
      try {
        api.check(
            api.setIntraOpNumThreads(opts, threads), 'SetIntraOpNumThreads');
        api.check(api.setGraphOptLevel(opts, _ortEnableAll),
            'SetSessionGraphOptimizationLevel');
        if (modelPath != null) {
          final pathPtr = modelPath.toNativeUtf8();
          try {
            api.check(api.createSession(env, pathPtr, opts, sessOut),
                'CreateSession');
          } finally {
            calloc.free(pathPtr);
          }
        } else if (modelBytes != null) {
          final buf = calloc<ffi.Uint8>(modelBytes.length);
          buf.asTypedList(modelBytes.length).setAll(0, modelBytes);
          try {
            api.check(
              api.createSessionFromArray(
                  env, buf.cast(), modelBytes.length, opts, sessOut),
              'CreateSessionFromArray',
            );
          } finally {
            calloc.free(buf);
          }
        } else {
          throw ArgumentError(
              'Either modelPath or modelBytes must be provided');
        }
      } finally {
        api.releaseSessionOptions(opts);
      }

      final session = sessOut.value;
      api.check(
          api.createCpuMemoryInfo(
              _ortArenaAllocator, _ortMemTypeDefault, memOut),
          'CreateCpuMemoryInfo');
      final memInfo = memOut.value;

      // Query output names once and cache C strings for Run().
      final countOut = calloc<ffi.Size>();
      final allocOut = calloc<ffi.Pointer<ffi.Void>>();
      final nameOut = calloc<ffi.Pointer<Utf8>>();
      final outputNames = <String>[];
      try {
        api.check(api.getAllocatorWithDefaultOptions(allocOut),
            'GetAllocatorWithDefaultOptions');
        final alloc = allocOut.value;
        api.check(api.sessionGetOutputCount(session, countOut),
            'SessionGetOutputCount');
        final count = countOut.value;
        for (var i = 0; i < count; i++) {
          api.check(api.sessionGetOutputName(session, i, alloc, nameOut),
              'SessionGetOutputName');
          outputNames.add(nameOut.value.toDartString());
          api.check(
              api.allocatorFree(alloc, nameOut.value.cast()), 'AllocatorFree');
        }
      } finally {
        calloc.free(countOut);
        calloc.free(allocOut);
        calloc.free(nameOut);
      }

      final namePtrs = [for (final n in outputNames) n.toNativeUtf8()];
      final nameArray = calloc<ffi.Pointer<Utf8>>(namePtrs.length);
      for (var i = 0; i < namePtrs.length; i++) {
        nameArray[i] = namePtrs[i];
      }

      return FfiOrtSessionBackend._(
          api, env, session, memInfo, outputNames, namePtrs, nameArray);
    } finally {
      calloc.free(logId);
      calloc.free(envOut);
      calloc.free(optsOut);
      calloc.free(sessOut);
      calloc.free(memOut);
    }
  }

  @override
  Future<OrtTensorHandle> createFloat32Tensor(
      Float32List data, List<int> shape) async {
    final buf = calloc<ffi.Float>(data.length);
    buf.asTypedList(data.length).setAll(0, data);
    final shapePtr = calloc<ffi.Int64>(shape.length);
    for (var i = 0; i < shape.length; i++) {
      shapePtr[i] = shape[i];
    }
    final outVal = calloc<ffi.Pointer<ffi.Void>>();
    try {
      _api.check(
        _api.createTensorWithData(
          _memInfo,
          buf.cast(),
          data.lengthInBytes,
          shapePtr,
          shape.length,
          _ortTensorFloat,
          outVal,
        ),
        'CreateTensorWithDataAsOrtValue(float32)',
      );
      return _FfiTensorHandle(_api, outVal.value, buf.cast(),
          OrtTensorDType.float32, List<int>.unmodifiable(shape));
    } catch (_) {
      calloc.free(buf);
      rethrow;
    } finally {
      calloc.free(shapePtr);
      calloc.free(outVal);
    }
  }

  @override
  Future<OrtTensorHandle> createInt64Tensor(
      Int64List data, List<int> shape) async {
    final buf = calloc<ffi.Int64>(data.length);
    buf.asTypedList(data.length).setAll(0, data);
    final shapePtr = calloc<ffi.Int64>(shape.length);
    for (var i = 0; i < shape.length; i++) {
      shapePtr[i] = shape[i];
    }
    final outVal = calloc<ffi.Pointer<ffi.Void>>();
    try {
      _api.check(
        _api.createTensorWithData(
          _memInfo,
          buf.cast(),
          data.lengthInBytes,
          shapePtr,
          shape.length,
          _ortTensorInt64,
          outVal,
        ),
        'CreateTensorWithDataAsOrtValue(int64)',
      );
      return _FfiTensorHandle(_api, outVal.value, buf.cast(),
          OrtTensorDType.int64, List<int>.unmodifiable(shape));
    } catch (_) {
      calloc.free(buf);
      rethrow;
    } finally {
      calloc.free(shapePtr);
      calloc.free(outVal);
    }
  }

  @override
  Future<Map<String, OrtTensorHandle>> run(
      Map<String, OrtTensorHandle> feeds) async {
    if (_disposed) throw StateError('Session already disposed');
    final inEntries = feeds.entries.toList(growable: false);
    final inCount = inEntries.length;
    final outCount = outputNames.length;

    final inNamePtrs = <ffi.Pointer<Utf8>>[];
    final inNameArr = calloc<ffi.Pointer<Utf8>>(inCount);
    final inValArr = calloc<ffi.Pointer<ffi.Void>>(inCount);
    final outValArr = calloc<ffi.Pointer<ffi.Void>>(outCount);

    try {
      for (var i = 0; i < inCount; i++) {
        final namePtr = inEntries[i].key.toNativeUtf8();
        inNamePtrs.add(namePtr);
        inNameArr[i] = namePtr;
        final handle = inEntries[i].value;
        if (handle is! _FfiTensorHandle) {
          throw ArgumentError(
              'Feed "${inEntries[i].key}" is not an FfiOrtSessionBackend handle');
        }
        inValArr[i] = handle._value;
      }

      _api.check(
        _api.run(
          _session,
          ffi.nullptr,
          inNameArr,
          inValArr,
          inCount,
          _outputNameArray,
          outCount,
          outValArr,
        ),
        'Run',
      );

      final result = <String, OrtTensorHandle>{};
      for (var i = 0; i < outCount; i++) {
        final val = outValArr[i];
        final meta = _readTypeAndShape(val);
        result[outputNames[i]] =
            _FfiTensorHandle(_api, val, null, meta.dtype, meta.shape);
      }
      return result;
    } finally {
      for (final p in inNamePtrs) {
        calloc.free(p);
      }
      calloc.free(inNameArr);
      calloc.free(inValArr);
      calloc.free(outValArr);
    }
  }

  ({OrtTensorDType dtype, List<int> shape}) _readTypeAndShape(
      ffi.Pointer<ffi.Void> val) {
    final infoOut = calloc<ffi.Pointer<ffi.Void>>();
    final elemTypeOut = calloc<ffi.Int32>();
    final dimsCountOut = calloc<ffi.Size>();
    try {
      _api.check(
          _api.getTensorTypeAndShape(val, infoOut), 'GetTensorTypeAndShape');
      final info = infoOut.value;
      try {
        _api.check(_api.getTensorElementType(info, elemTypeOut),
            'GetTensorElementType');
        _api.check(
            _api.getDimensionsCount(info, dimsCountOut), 'GetDimensionsCount');
        final rank = dimsCountOut.value;
        final dimsPtr = calloc<ffi.Int64>(rank == 0 ? 1 : rank);
        try {
          if (rank > 0) {
            _api.check(
                _api.getDimensions(info, dimsPtr, rank), 'GetDimensions');
          }
          final shape = [for (var i = 0; i < rank; i++) dimsPtr[i]];
          final dtype = elemTypeOut.value == _ortTensorInt64
              ? OrtTensorDType.int64
              : OrtTensorDType.float32;
          return (dtype: dtype, shape: List<int>.unmodifiable(shape));
        } finally {
          calloc.free(dimsPtr);
        }
      } finally {
        _api.releaseTensorTypeAndShapeInfo(info);
      }
    } finally {
      calloc.free(infoOut);
      calloc.free(elemTypeOut);
      calloc.free(dimsCountOut);
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final p in _outputNamePtrs) {
      calloc.free(p);
    }
    calloc.free(_outputNameArray);
    _api.releaseMemoryInfo(_memInfo);
    _api.releaseSession(_session);
    _api.releaseEnv(_env);
  }
}
