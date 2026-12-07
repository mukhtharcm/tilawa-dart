import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:tilawa_flutter/tilawa_flutter.dart';

void main() => runApp(const TilawaExampleApp());

class TilawaExampleApp extends StatelessWidget {
  const TilawaExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tilawa Flutter Demo',
      theme: ThemeData(
        colorSchemeSeed: const Color(0xFF1B5E20),
        useMaterial3: true,
      ),
      home: const ReciteDemoPage(),
    );
  }
}

class ReciteDemoPage extends StatefulWidget {
  const ReciteDemoPage({super.key});

  @override
  State<ReciteDemoPage> createState() => _ReciteDemoPageState();
}

class _ReciteDemoPageState extends State<ReciteDemoPage> {
  final AudioRecorder _recorder = AudioRecorder();
  TilawaWorker? _worker;
  StreamSubscription<TilawaWorkerEvent>? _eventSub;
  StreamSubscription<Uint8List>? _micSub;

  bool _busy = false;
  bool _listening = false;
  bool _checkMistakes = true;
  double? _downloadProgress;
  String _status = 'Tap the mic to download the model and start reciting.';
  String? _positionLabel;
  final Map<String, TilawaMistakeUpdate> _mistakes = {};

  Future<void> _toggleListening() async {
    if (_busy) return;
    if (_listening) {
      await _stop();
    } else {
      await _start();
    }
  }

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _status = 'Preparing Tilawa v2 Lite model…';
      _mistakes.clear();
    });

    try {
      // 1. Download & SHA-256 verify the ONNX weights once (~24 MB).
      final dir = await getApplicationSupportDirectory();
      final store = TilawaModelStore(dir);
      final modelFile = await store.ensure(
        TilawaModelRegistry.v2Lite,
        onProgress: (p) {
          if (!mounted) return;
          setState(() {
            _downloadProgress =
                p.phase == ModelSetupPhase.downloading ? p.fraction : null;
            _status = switch (p.phase) {
              ModelSetupPhase.downloading =>
                'Downloading model… ${(p.fraction * 100).round()}%',
              ModelSetupPhase.verifying => 'Verifying model integrity…',
              _ => 'Loading ONNX session…',
            };
          });
        },
      );

      // 2. Spawn the background isolate worker (keeps UI at 60/120 fps).
      if (_worker == null) {
        final refGz = (await rootBundle.load('assets/ref-v3.json.gz'))
            .buffer
            .asUint8List();
        String? phrases;
        try {
          phrases = await rootBundle.loadString('assets/phrases-v1.json');
        } catch (_) {
          // Optional: phrases-v1.json improves ambiguous-opening disambiguation.
        }
        _worker = await TilawaWorker.spawn(
          modelPath: modelFile.path,
          refV3JsonGz: refGz,
          phrasesJson: phrases,
        );
        _eventSub = _worker!.events.listen(_onWorkerEvent);
      }

      // 3. Request microphone permission and stream 16 kHz mono PCM16 audio.
      if (!await _recorder.hasPermission()) {
        setState(() => _status = 'Microphone permission denied.');
        return;
      }

      _worker!.startFreeRecitation(checkMistakes: _checkMistakes);
      final stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          androidConfig: AndroidRecordConfig(
            audioSource: AndroidAudioSource.voiceRecognition,
          ),
        ),
      );
      _micSub = stream.listen((pcm) => _worker?.pushPcm16(pcm));

      setState(() {
        _listening = true;
        _downloadProgress = null;
        _status = 'Listening… recite any ayah.';
      });
    } catch (e) {
      setState(() => _status = 'Error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    await _micSub?.cancel();
    _micSub = null;
    await _recorder.stop();
    _worker?.stop();
    if (mounted) {
      setState(() {
        _listening = false;
        _status = 'Stopped.';
      });
    }
  }

  void _onWorkerEvent(TilawaWorkerEvent event) {
    if (!mounted) return;
    switch (event) {
      case TilawaPositionUpdate(:final state, :final candidates):
        if (candidates.isNotEmpty) {
          final top = candidates.first;
          setState(() {
            _positionLabel =
                'Surah ${top.surah}, Ayah ${top.ayah} · word ${top.word}';
            _status = state == 'locked' ? 'Following' : 'Listening ($state)…';
          });
        }
      case TilawaMistakeUpdate():
        setState(() {
          if (event.isResolved) {
            _mistakes.remove(event.id);
          } else {
            _mistakes[event.id] = event;
          }
        });
      case TilawaSessionEnded(:final audioSeconds, :final realTimeFactor):
        final rtf = realTimeFactor == null
            ? ''
            : ' · RTF ${realTimeFactor.toStringAsFixed(3)}';
        setState(() {
          _status = 'Processed ${audioSeconds.toStringAsFixed(1)}s$rtf';
        });
      case TilawaWorkerError(:final message):
        setState(() => _status = 'Worker error: $message');
    }
  }

  @override
  void dispose() {
    _micSub?.cancel();
    _eventSub?.cancel();
    _recorder.dispose();
    _worker?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeMistakes = _mistakes.values.toList(growable: false);
    return Scaffold(
      appBar: AppBar(title: const Text('Tilawa Flutter Demo')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Follow')),
                ButtonSegment(value: true, label: Text('Check mistakes')),
              ],
              selected: {_checkMistakes},
              onSelectionChanged: _listening
                  ? null
                  : (v) => setState(() => _checkMistakes = v.first),
            ),
            const SizedBox(height: 20),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _positionLabel ?? 'No lock yet',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 6),
                    Text(_status),
                    if (_downloadProgress != null) ...[
                      const SizedBox(height: 12),
                      LinearProgressIndicator(value: _downloadProgress),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (activeMistakes.isNotEmpty) ...[
              Text(
                'Mistakes (${activeMistakes.length})',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  itemCount: activeMistakes.length,
                  itemBuilder: (_, i) {
                    final m = activeMistakes[i];
                    return ListTile(
                      dense: true,
                      leading: Icon(
                        m.isConfirmed ? Icons.error : Icons.warning_amber,
                        color: m.isConfirmed ? Colors.red : Colors.amber,
                      ),
                      title: Text(
                          '${m.errorClass} @ ${m.surah}:${m.ayah}:${m.word}'),
                      subtitle: m.expectedWord != null
                          ? Text('Expected: ${m.expectedWord}')
                          : null,
                    );
                  },
                ),
              ),
            ] else
              const Spacer(),
            FilledButton.icon(
              onPressed: _busy ? null : _toggleListening,
              icon: Icon(_listening ? Icons.stop : Icons.mic),
              label: Text(_listening ? 'Stop listening' : 'Start reciting'),
            ),
          ],
        ),
      ),
    );
  }
}
