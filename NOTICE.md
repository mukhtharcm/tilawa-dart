# Notices

This repository's Dart code (`tilawa_engine`, `tilawa_ort_ffi`, `tilawa_ort_flutter`) is MIT-licensed (`LICENSE`).

It is a Dart port of [`@tilawa/core`](https://github.com/yazinsai/tilawa) (`v2.1.0`, engine commit `9ac9e4a0`), which is MIT-licensed by Yazin Alirhayim / Tilawa (`tilawa.dev`).

## Model Weights (NOT bundled — downloaded at runtime)

The Tilawa v2 listener weights (`tilawa-v2-lite-c16-l128-int8@1`, `tilawa-v2-full-c16-l128-int8@1`) are released by Tilawa (`tilawa.dev`, `github.com/yazinsai/tilawa`) under **CC BY 4.0**. Their attribution terms apply whenever you distribute or use the weights:

- **Tilawa** (`tilawa.dev`, `github.com/yazinsai/tilawa`), licensed **CC BY 4.0** (weights) and **MIT** (SDK).
- **tlog** (`tarteel-ai/tlog`), by Tarteel, licensed **CC-BY-4.0**.
- `Salama1429/tarteel-ai-everyayah-Quran`, `azizbekphd/ikhlas_recitations`, `obadx/muaalem-annotated-v3`, `obadx/qdat`, and `sobolev210/quran-recitation-errors`, licensed **MIT**.
- `fawazahmed0/quran-audio`, licensed **CC0-1.0**.
- `rabah2026/Quran-Ayah-Corpus` and `zaibihassan/Quranic-Recitation-Data`, licensed **Apache-2.0**.
- Consented contributor recordings from `tilawa.dev` (`help/v1`, `field-dev-v2`), not redistributed.
- **k2-fsa icefall** (`k2-fsa/icefall`), licensed **Apache-2.0**: streaming Zipformer architecture, training recipe, and ONNX export.
- **ONNX Runtime** (`microsoft/onnxruntime`), licensed **MIT**: neural network inference.

### Model Card Benchmark Note (4 Dec 2026, `yazinsai/tilawa@844c703`)

Three reciters held out by Quran-Lab's `quranic-asr-benchmark` (Sahl Yassin, Akram AlAlaqimy, Abdul Muhsin Al-Qasim; ~70 hours from Apache-2.0/MIT/CC0 datasets above) were not filtered out of the v2 training corpus. Tilawa v2 scores on that benchmark's EveryAyah clips are therefore inflated; those reciters are blocked for v3. Quran-Lab / Muno459 models, weights, lexicons, and NPL datasets remain excluded from Tilawa v1 and v2.

## Reference Text (`ref-v3.json`, `ref-v2.json`, `phrases-v1.json`)

- **Tanzil** (`tanzil.net`): Uthmani Quran text (Hafs riwayah). Tanzil's terms ask that the text be reproduced verbatim with Tanzil credited as its source and a link to `tanzil.net`.
- **quran-transcript** (`obadx/quran-transcript` `0.6.4`), licensed **MIT**: phonemization of the reference text.
