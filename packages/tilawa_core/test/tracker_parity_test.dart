import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tilawa_core/tilawa_core.dart';

void main() {
  test(
      'Tracker v2 + Checker v2 match upstream golden.json across all 12 scenarios',
      () {
    final goldenPath = Platform.environment['TILAWA_PARITY_GOLDEN'];
    final refV2Path = Platform.environment['TILAWA_REF_V2'];
    final refV3Path = Platform.environment['TILAWA_REF_V3'];
    final phrasesPath = Platform.environment['TILAWA_PHRASES'];
    if (goldenPath == null ||
        refV2Path == null ||
        refV3Path == null ||
        phrasesPath == null ||
        !File(goldenPath).existsSync() ||
        !File(refV2Path).existsSync() ||
        !File(refV3Path).existsSync() ||
        !File(phrasesPath).existsSync()) {
      markTestSkipped(
        'Set TILAWA_PARITY_GOLDEN, TILAWA_REF_V2, TILAWA_REF_V3, and TILAWA_PHRASES to run upstream parity tests',
      );
      return;
    }
    final goldenFile = File(goldenPath);
    final refV2File = File(refV2Path);
    final refV3File = File(refV3Path);
    final phrasesFile = File(phrasesPath);

    final golden =
        jsonDecode(goldenFile.readAsStringSync()) as Map<String, dynamic>;
    final results = golden['results'] as Map<String, dynamic>;
    final refV2 = loadReferenceIndex(
        jsonDecode(refV2File.readAsStringSync()) as Map<String, dynamic>);
    final refV3 = loadReferenceIndex(
        jsonDecode(refV3File.readAsStringSync()) as Map<String, dynamic>);
    final phrases = parsePhrases(
        jsonDecode(phrasesFile.readAsStringSync()) as Map<String, dynamic>);

    var totalPos = 0;
    var totalChk = 0;
    var totalMistakes = 0;

    for (final entry in results.entries) {
      final name = entry.key;
      final res = entry.value as Map<String, dynamic>;
      final rawEvidence =
          (res['evidence'] as List).cast<Map<String, dynamic>>();
      final rawReturned =
          (res['returned'] as List).cast<Map<String, dynamic>>();
      final expectedMistakes =
          (res['mistakes'] as List).cast<Map<String, dynamic>>();

      final isV3 = rawEvidence.isNotEmpty &&
          rawEvidence.first['inventory'] == 'tilawa-atomic-v3';
      final index = isV3 ? refV3 : refV2;
      final isMem = name.contains('memorization') ||
          name.contains('self-correction') ||
          name.contains('next-word');
      final passage = isMem
          ? (
              from: index.words
                  .firstWhere(
                      (w) => w.surah == 2 && w.ayah == 255 && w.end > w.start)
                  .plain(),
              to: index.words
                  .lastWhere(
                      (w) => w.surah == 2 && w.ayah == 256 && w.end > w.start)
                  .plain(),
            )
          : null;

      final isNextWord = name.contains('next-word');
      final checkerPolicy = CheckerPolicy(
        confirm: isNextWord
            ? const CheckerConfirmNextWord()
            : const CheckerConfirmDelay(2500),
        countResolved: isNextWord,
      );

      final tracker = Tracker(
        index,
        TrackerOptions(
          mode: isMem ? 'memorization' : 'free',
          acquireMs: trackerAcquireMs,
          phrases: phrases,
          passage: passage,
        ),
      );
      final checker = Checker(
        index,
        CheckerOptions(
          phrases: phrases,
          passage: passage,
          policy: checkerPolicy,
        ),
      );

      final actual = <EngineEvent>[];
      for (final rawEv in rawEvidence) {
        final ev = PhonemeEvidence.fromJson(rawEv);
        final posEvents = tracker.push(trackerInput(ev));
        final chkEvents = checker.push(ev, posEvents);
        actual.addAll(posEvents);
        actual.addAll(chkEvents);
      }
      final endPos = tracker.end();
      final endChk = checker.end(endPos);
      actual.addAll(endPos);
      actual.addAll(endChk);

      expect(
        actual.length,
        rawReturned.length,
        reason:
            'Scenario $name: event count mismatch (actual ${actual.length} vs expected ${rawReturned.length})',
      );

      for (var i = 0; i < rawReturned.length; i++) {
        final got = actual[i].toJson();
        final exp = rawReturned[i];
        expect(got['type'], exp['type'], reason: '$name[$i] type');
        if (exp['type'] == 'position') {
          expect(got['state'], exp['state'], reason: '$name[$i] state');
          expect(got['timeMs'], exp['timeMs'], reason: '$name[$i] timeMs');
          expect(got['expected'], exp['expected'],
              reason: '$name[$i] expected');
          expect(got['hold'], exp['hold'], reason: '$name[$i] hold');
          expect(got['relocated'], exp['relocated'],
              reason: '$name[$i] relocated');
          expect(got['withdrawn'], exp['withdrawn'],
              reason: '$name[$i] withdrawn');
          final gotWords = [
            for (final c in got['observed'] as List) (c as Map)['word']
          ];
          final expWords = [
            for (final c in exp['observed'] as List) (c as Map)['word']
          ];
          expect(gotWords, expWords, reason: '$name[$i] observed words');
          totalPos++;
        } else if (exp['type'] == 'checker') {
          expect(got['id'], exp['id'], reason: '$name[$i] id');
          expect(got['timeMs'], exp['timeMs'], reason: '$name[$i] timeMs');
          expect(got['state'], exp['state'], reason: '$name[$i] state');
          expect(got['errorClass'], exp['errorClass'],
              reason: '$name[$i] errorClass');
          expect(got['location'], exp['location'],
              reason: '$name[$i] location');
          expect(got['expected'], exp['expected'],
              reason: '$name[$i] expected');
          expect(got['observed'], exp['observed'],
              reason: '$name[$i] observed');
          expect(got['occurrence'], exp['occurrence'],
              reason: '$name[$i] occurrence');
          expect(got['due'], exp['due'], reason: '$name[$i] due');
          expect(
            (got['confidence'] as num).toDouble(),
            closeTo((exp['confidence'] as num).toDouble(), 1e-6),
            reason: '$name[$i] confidence',
          );
          totalChk++;
        }
      }

      final gotMistakes = checker.mistakes().map((e) => e.toJson()).toList();
      expect(gotMistakes.length, expectedMistakes.length,
          reason: '$name mistakes count');
      for (var i = 0; i < expectedMistakes.length; i++) {
        expect(gotMistakes[i]['id'], expectedMistakes[i]['id'],
            reason: '$name mistake[$i] id');
        expect(gotMistakes[i]['state'], expectedMistakes[i]['state'],
            reason: '$name mistake[$i] state');
        expect(gotMistakes[i]['errorClass'], expectedMistakes[i]['errorClass'],
            reason: '$name mistake[$i] errorClass');
        expect(gotMistakes[i]['location'], expectedMistakes[i]['location'],
            reason: '$name mistake[$i] location');
        expect(gotMistakes[i]['expected'], expectedMistakes[i]['expected'],
            reason: '$name mistake[$i] expected');
        expect(gotMistakes[i]['observed'], expectedMistakes[i]['observed'],
            reason: '$name mistake[$i] observed');
        expect(gotMistakes[i]['occurrence'], expectedMistakes[i]['occurrence'],
            reason: '$name mistake[$i] occurrence');
        totalMistakes++;
      }
    }

    expect(totalPos, greaterThan(300));
    expect(totalChk, greaterThan(0));
    expect(totalMistakes, greaterThan(0));
    // ignore: avoid_print
    print(
        'FULL PARITY PASS: ${results.length}/${results.length} upstream scenarios, '
        '$totalPos/$totalPos position events, $totalChk/$totalChk checker events, '
        '$totalMistakes/$totalMistakes mistakes matched 100%!');
  });
}
