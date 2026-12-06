import 'ort_backend.dart';

class FbankConfig {
  final int mels;
  final int frameShiftMs;
  final int frameLengthMs;
  final double highFreq;
  final bool snipEdges;
  final double padValue;

  const FbankConfig({
    this.mels = 80,
    this.frameShiftMs = 10,
    this.frameLengthMs = 25,
    this.highFreq = -400.0,
    this.snipEdges = true,
    this.padValue = -23.0259,
  });

  factory FbankConfig.fromJson(Map<String, dynamic> j) => FbankConfig(
        mels: (j['mels'] as num?)?.toInt() ?? 80,
        frameShiftMs: (j['frameShiftMs'] as num?)?.toInt() ?? 10,
        frameLengthMs: (j['frameLengthMs'] as num?)?.toInt() ?? 25,
        highFreq: (j['highFreq'] as num?)?.toDouble() ?? -400.0,
        snipEdges: j['snipEdges'] as bool? ?? true,
        padValue: (j['padValue'] as num?)?.toDouble() ?? -23.0259,
      );
}

class StateSpec {
  final String name;
  final List<int> shape;
  final OrtTensorDType dtype;

  const StateSpec(this.name, this.shape, this.dtype);

  int get elementCount => shape.fold<int>(1, (a, b) => a * b);

  factory StateSpec.fromJson(Map<String, dynamic> j) => StateSpec(
        j['name'] as String,
        [for (final d in j['shape'] as List) (d as num).toInt()],
        j['dtype'] == 'int64' ? OrtTensorDType.int64 : OrtTensorDType.float32,
      );
}

class ModelManifest {
  final int schema;
  final String id;
  final String arch;
  final String inventory;

  /// One token character per non-blank CTC id (`1 .. tokens.length`).
  final List<String> tokens;

  /// Optional human-readable symbol names (`blank`, `|`, ..., `aa`, `ii`, `uu`, `foreign`).
  final List<String> symbols;
  final int blank;
  final int? wordBoundary;
  final int sampleRate;
  final int frameMs;
  final int? auxFrameMs;
  final FbankConfig fbank;
  final int window;
  final int shift;
  final int leftContext;
  final List<StateSpec> states;
  final String file;
  final int bytes;
  final String sha256;
  final List<String> supported;

  const ModelManifest({
    required this.schema,
    required this.id,
    required this.arch,
    required this.inventory,
    required this.tokens,
    this.symbols = const [],
    this.blank = 0,
    this.wordBoundary,
    this.sampleRate = 16000,
    this.frameMs = 40,
    this.auxFrameMs,
    this.fbank = const FbankConfig(),
    this.window = 45,
    this.shift = 32,
    this.leftContext = 128,
    required this.states,
    required this.file,
    required this.bytes,
    required this.sha256,
    this.supported = const [],
  });

  int get vocabSize => tokens.length + 1;

  factory ModelManifest.fromJson(Map<String, dynamic> j) {
    final rawTokens = j['tokens'];
    final List<String> tokens;
    if (rawTokens is String) {
      // One code point per token (same as JS string indexing / spread on BMP chars).
      tokens = [for (final r in rawTokens.runes) String.fromCharCode(r)];
    } else if (rawTokens is List) {
      tokens = rawTokens.cast<String>();
    } else {
      throw const FormatException('Manifest missing tokens');
    }
    return ModelManifest(
      schema: (j['schema'] as num?)?.toInt() ?? 1,
      id: j['id'] as String,
      arch: j['arch'] as String? ?? 'zipformer2-streaming-v2-multihead',
      inventory: j['inventory'] as String,
      tokens: tokens,
      symbols: (j['symbols'] as List?)?.cast<String>() ?? const [],
      blank: (j['blank'] as num?)?.toInt() ?? 0,
      wordBoundary: (j['wordBoundary'] as num?)?.toInt(),
      sampleRate: (j['sampleRate'] as num?)?.toInt() ?? 16000,
      frameMs: (j['frameMs'] as num?)?.toInt() ?? 40,
      auxFrameMs: (j['auxFrameMs'] as num?)?.toInt(),
      fbank: j['fbank'] is Map<String, dynamic>
          ? FbankConfig.fromJson(j['fbank'] as Map<String, dynamic>)
          : const FbankConfig(),
      window: (j['window'] as num?)?.toInt() ?? 45,
      shift: (j['shift'] as num?)?.toInt() ?? 32,
      leftContext: (j['leftContext'] as num?)?.toInt() ?? 128,
      states: [
        for (final s in j['states'] as List)
          StateSpec.fromJson(s as Map<String, dynamic>),
      ],
      file: j['file'] as String? ?? 'model.onnx',
      bytes: (j['bytes'] as num?)?.toInt() ?? 0,
      sha256: j['sha256'] as String? ?? '',
      supported: (j['supported'] as List?)?.cast<String>() ?? const [],
    );
  }
}

class ModelTierSpec {
  final String tier; // 'lite' | 'full'
  final String id;
  final String version;
  final String basePath;
  final int bytes;
  final String sha256;
  final List<String> supported;
  final List<String> defaultMirrors;
  final ModelManifest manifest;

  const ModelTierSpec({
    required this.tier,
    required this.id,
    required this.version,
    required this.basePath,
    required this.bytes,
    required this.sha256,
    required this.supported,
    required this.defaultMirrors,
    required this.manifest,
  });

  String get cacheKey => '$id@$version';
}
