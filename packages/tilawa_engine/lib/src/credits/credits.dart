/// Ready-to-display licence and attribution notices for apps embedding Tilawa.
class TilawaCredits {
  const TilawaCredits._();

  /// Complete attribution for Tilawa v2 (`tilawa-v2-lite/full-c16-l128-int8@1`),
  /// derived from `@tilawa/core` 2.1.0 `NOTICE.md` and `docs/model-card.md` (incl. 4 Dec 2026 note).
  static const String v2Attribution =
      'Recitation engine: tilawa_engine (MIT), a pure-Dart port of @tilawa/core '
      '(github.com/yazinsai/tilawa, MIT).\n\n'
      'Recitation model: Tilawa v2 (tilawa-v2-lite-c16-l128-int8 / tilawa-v2-full-c16-l128-int8), '
      'Tilawa (tilawa.dev, github.com/yazinsai/tilawa), licensed CC BY 4.0.\n'
      'Training sources: tlog (tarteel-ai/tlog, Tarteel, CC BY 4.0); '
      'Salama1429/tarteel-ai-everyayah-Quran, azizbekphd/ikhlas_recitations, '
      'obadx/muaalem-annotated-v3, obadx/qdat, and sobolev210/quran-recitation-errors (MIT); '
      'fawazahmed0/quran-audio (CC0-1.0); '
      'rabah2026/Quran-Ayah-Corpus and zaibihassan/Quranic-Recitation-Data (Apache-2.0); '
      'and consented contributor recordings from tilawa.dev.\n\n'
      'Architecture & runtime: streaming Zipformer architecture and ONNX export follow '
      'k2-fsa/icefall (Apache-2.0); neural inference runs on ONNX Runtime '
      '(microsoft/onnxruntime, MIT).\n\n'
      'Reference text: Uthmani Quran text (Hafs) from Tanzil (tanzil.net), '
      'phonemized with obadx/quran-transcript 0.6.4 (MIT).\n\n'
      'Model card note (4 Dec 2026): Three reciters held out by Quran-Lab\'s '
      'quranic-asr-benchmark (Sahl Yassin, Akram AlAlaqimy, Abdul Muhsin Al-Qasim) were '
      'present in the v2 training data via the open datasets above (blocked for v3); '
      'Quran-Lab / Muno459 models and NPL data remain excluded.';

  /// Attribution for Tilawa v1 (`spliced-clean` / `spliced-clean-lite`), if used.
  static const String v1Attribution =
      'Recitation model: Tilawa v1 (spliced-clean / spliced-clean-lite weights), '
      'tilawa.dev, github.com/yazinsai/tilawa, licensed CC BY 4.0. '
      'Distilled from muaalem (obadx/muaalem-model-v3_2, MIT) using the '
      'quran-transcript phoneme inventory (MIT). Training/eval audio and alignments: '
      'tlog (Tarteel, CC BY 4.0) and Quranic Universal Ayahs / QUD alignment benchmark '
      '(QUD Technologies, CC BY). Architecture and ONNX export follow k2-fsa/icefall (Apache-2.0). '
      'Tracker: Tilawa tracker (MIT), ported to Dart. '
      'Quran text: Tanzil (tanzil.net), phonemized with quran-transcript.';
}
