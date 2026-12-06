// Mirror-capable, pure-Dart ONNX model store with HTTP Range resume, strict sha256
// verification, atomic commit, and legacy v1 cache cleanup.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'model_manifest.dart';

enum ModelSetupPhase { idle, downloading, verifying, ready, failed }

class ModelSetupProgress {
  final ModelSetupPhase phase;
  final int received;
  final int total;
  final String? mirrorUrl;
  final String? message;

  const ModelSetupProgress(
    this.phase, {
    this.received = 0,
    this.total = 0,
    this.mirrorUrl,
    this.message,
  });

  double get fraction => total > 0 ? received / total : 0.0;
}

/// Pure-Dart model downloader & cache manager.
///
/// Supports an ordered list of mirror URLs (e.g. app-owned Cloudflare R2 ->
/// GitHub Releases `models-v2` -> `tilawa.dev/v2/`), HTTP Range resume on `.part`
/// files, and strict sha256 verification before atomically moving the model into place.
class TilawaModelStore {
  final Directory root;
  final HttpClient Function()? httpClientFactory;

  TilawaModelStore(this.root, {this.httpClientFactory});

  Directory _dir(ModelTierSpec spec) =>
      Directory('${root.path}/tilawa/${spec.cacheKey}');
  File _modelFile(ModelTierSpec spec) =>
      File('${_dir(spec).path}/${spec.manifest.file}');
  File _markerFile(ModelTierSpec spec) => File('${_dir(spec).path}/ready.json');

  /// Returns the verified local model file if already cached, else `null`.
  File? cached(ModelTierSpec spec) {
    final marker = _markerFile(spec);
    final model = _modelFile(spec);
    if (!marker.existsSync() || !model.existsSync()) return null;
    try {
      final j = jsonDecode(marker.readAsStringSync()) as Map<String, dynamic>;
      if (j['sha256'] != spec.sha256 || model.lengthSync() != spec.bytes) {
        return null;
      }
    } catch (_) {
      return null;
    }
    return model;
  }

  /// Deletes the cached files for [spec].
  Future<void> clear(ModelTierSpec spec) async {
    final d = _dir(spec);
    if (d.existsSync()) await d.delete(recursive: true);
  }

  /// Removes legacy v1 sherpa-onnx cache folders (`tilawa/lite`, `tilawa/full`)
  /// so upgraded apps do not leak ~25-68 MB of orphaned storage.
  Future<void> cleanupLegacyV1Caches() async {
    for (final legacy in ['lite', 'full']) {
      final dir = Directory('${root.path}/tilawa/$legacy');
      if (dir.existsSync()) {
        await dir.delete(recursive: true);
      }
    }
  }

  /// Ensures [spec] is downloaded, sha256-verified, and cached locally.
  ///
  /// [mirrorUrls] overrides or prepends to [spec.defaultMirrors].
  Future<File> ensure(
    ModelTierSpec spec, {
    void Function(ModelSetupProgress)? onProgress,
    List<String>? mirrorUrls,
    bool Function()? isCancelled,
    bool cleanupLegacyV1 = true,
  }) async {
    final existing = cached(spec);
    if (existing != null) {
      onProgress?.call(const ModelSetupProgress(ModelSetupPhase.ready));
      return existing;
    }

    final mirrors = [
      if (mirrorUrls != null) ...mirrorUrls,
      ...spec.defaultMirrors,
    ];
    if (mirrors.isEmpty) {
      throw StateError('No download mirrors configured for ${spec.cacheKey}');
    }

    final dir = _dir(spec)..createSync(recursive: true);
    final part = File('${dir.path}/${spec.manifest.file}.part');

    Object? lastError;
    for (final url in mirrors) {
      if (isCancelled?.call() ?? false) throw const _CancelledException();
      try {
        await _downloadWithResume(
          url: url,
          part: part,
          expectedBytes: spec.bytes,
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
        if (part.existsSync() && part.lengthSync() == spec.bytes) {
          lastError = null;
          break;
        }
      } on _CancelledException {
        rethrow;
      } catch (e) {
        lastError = e;
        // If the partial file grew past expectedBytes, discard it before next mirror.
        if (part.existsSync() && part.lengthSync() > spec.bytes) {
          await part.delete();
        }
      }
    }

    if (lastError != null ||
        !part.existsSync() ||
        part.lengthSync() != spec.bytes) {
      throw StateError(
        'Failed to download ${spec.cacheKey} from all ${mirrors.length} mirrors: $lastError',
      );
    }

    onProgress?.call(ModelSetupProgress(
      ModelSetupPhase.verifying,
      received: spec.bytes,
      total: spec.bytes,
    ));

    final digest = await sha256.bind(part.openRead()).first;
    if (digest.toString() != spec.sha256) {
      await part.delete();
      throw StateError(
        'sha256 mismatch for ${spec.cacheKey}: got $digest, expected ${spec.sha256}',
      );
    }

    final target = _modelFile(spec);
    await part.rename(target.path);
    await _markerFile(spec).writeAsString(jsonEncode({
      'id': spec.id,
      'tier': spec.tier,
      'version': spec.version,
      'sha256': spec.sha256,
      'bytes': spec.bytes,
    }));

    if (cleanupLegacyV1) {
      await cleanupLegacyV1Caches();
    }

    onProgress?.call(ModelSetupProgress(
      ModelSetupPhase.ready,
      received: spec.bytes,
      total: spec.bytes,
    ));
    return target;
  }

  Future<void> _downloadWithResume({
    required String url,
    required File part,
    required int expectedBytes,
    void Function(ModelSetupProgress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    var existingLen = part.existsSync() ? part.lengthSync() : 0;
    if (existingLen == expectedBytes) return;
    if (existingLen > expectedBytes) {
      await part.delete();
      existingLen = 0;
    }

    final client = httpClientFactory?.call() ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.getUrl(Uri.parse(url));
      if (existingLen > 0) {
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=$existingLen-');
      }
      final res = await req.close();

      if (res.statusCode != HttpStatus.ok &&
          res.statusCode != HttpStatus.partialContent) {
        await res.drain<void>();
        throw HttpException('HTTP ${res.statusCode} fetching $url',
            uri: Uri.parse(url));
      }

      final resuming =
          res.statusCode == HttpStatus.partialContent && existingLen > 0;
      var received = resuming ? existingLen : 0;
      final sink =
          part.openWrite(mode: resuming ? FileMode.append : FileMode.write);
      try {
        onProgress?.call(ModelSetupProgress(
          ModelSetupPhase.downloading,
          received: received,
          total: expectedBytes,
          mirrorUrl: url,
        ));
        await for (final chunk in res) {
          if (isCancelled?.call() ?? false) {
            throw const _CancelledException();
          }
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(ModelSetupProgress(
            ModelSetupPhase.downloading,
            received: received,
            total: expectedBytes,
            mirrorUrl: url,
          ));
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
    } finally {
      client.close(force: true);
    }
  }
}

class _CancelledException implements Exception {
  const _CancelledException();
  @override
  String toString() => 'Model download cancelled';
}
