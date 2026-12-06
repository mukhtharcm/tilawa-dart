import 'dart:typed_data';

import 'package:tilawa_engine/tilawa_engine.dart';

/// Pure-Dart DSP & model registry inspection using `tilawa_engine`.
void main() {
  final manifest = TilawaModelRegistry.v2LiteManifest;
  print('Model: ${manifest.id} (${manifest.frameMs} ms/frame)');

  // Extract 80-bin Kaldi log-mel filterbank features from 1 second of 16 kHz audio.
  final fbank = Fbank();
  final silence = Float32List(16000);
  final frames = fbank.push(silence);
  print('Extracted ${frames.length} fbank frames (80 bins each).');

  // Inspect CC BY 4.0 model attribution text for your app's credits screen.
  print('Attribution: ${TilawaCredits.v2Attribution.split('\n').first}');
}
