import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:tilawa_core/tilawa_core.dart';

void main() {
  test(
      'TilawaModelStore handles mirror fallback, Range resume, sha256 verification, and legacy v1 cleanup',
      () async {
    final tmp = await Directory.systemTemp.createTemp('tilawa_store_test_');
    final payload = Uint8List.fromList(
        List<int>.generate(4096, (i) => (i * 31 + 7) & 0xff));
    final expectedSha = sha256.convert(payload).toString();

    var brokenHits = 0;
    var resumeHits = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      if (req.uri.path == '/broken') {
        brokenHits++;
        req.response.statusCode = HttpStatus.serviceUnavailable;
        await req.response.close();
        return;
      }
      if (req.uri.path == '/model.onnx') {
        final range = req.headers.value(HttpHeaders.rangeHeader);
        if (range != null && range.startsWith('bytes=')) {
          resumeHits++;
          final start = int.parse(range.substring(6, range.indexOf('-')));
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-${payload.length - 1}/${payload.length}',
          );
          req.response.contentLength = payload.length - start;
          req.response.add(payload.sublist(start));
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      }
    });

    try {
      final base = 'http://${server.address.address}:${server.port}';
      final spec = ModelTierSpec(
        id: 'test-v2-lite',
        tier: 'lite',
        version: 'v2',
        basePath: 'test/v2-lite',
        bytes: payload.length,
        sha256: expectedSha,
        supported: memorizationErrorClasses,
        defaultMirrors: ['$base/broken', '$base/model.onnx'],
        manifest: TilawaModelRegistry.v2LiteManifest,
      );

      // Seed legacy v1 cache directory and a partial `.part` file to verify resume + cleanup.
      final legacyLite = Directory('${tmp.path}/tilawa/lite')
        ..createSync(recursive: true);
      File('${legacyLite.path}/model.int8.onnx').writeAsBytesSync([1, 2, 3]);
      final partFile =
          File('${tmp.path}/tilawa/${spec.cacheKey}/${spec.manifest.file}.part')
            ..createSync(recursive: true);
      partFile.writeAsBytesSync(payload.sublist(0, 1024));

      final store = TilawaModelStore(tmp);
      final progress = <ModelSetupProgress>[];
      final modelFile = await store.ensure(spec, onProgress: progress.add);

      expect(modelFile.existsSync(), isTrue);
      expect(modelFile.lengthSync(), payload.length);
      expect(brokenHits, 1);
      expect(resumeHits, 1);
      expect(
          progress.map((p) => p.phase),
          containsAll([
            ModelSetupPhase.downloading,
            ModelSetupPhase.verifying,
            ModelSetupPhase.ready
          ]));
      expect(progress.last.received, payload.length);
      expect(legacyLite.existsSync(), isFalse);
      expect(store.cached(spec)?.path, modelFile.path);
    } finally {
      await server.close(force: true);
      await tmp.delete(recursive: true);
    }
  });
}
