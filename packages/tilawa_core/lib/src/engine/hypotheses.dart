// Port of `@tilawa/core` `src/engine/hypotheses.ts` (v2.1.0).
import 'package:collection/collection.dart' show mergeSort;

class HypothesisOptions {
  final int k;
  final int resolveAfter;
  final double minLeadShare;
  final int dropAfter;

  const HypothesisOptions({
    this.k = 3,
    this.resolveAfter = 2,
    this.minLeadShare = 0.5,
    this.dropAfter = 2,
  });
}

class HypothesisCandidate {
  final int firstWord;
  final int lastWord;
  final double score;

  const HypothesisCandidate({
    required this.firstWord,
    required this.lastWord,
    required this.score,
  });
}

class Hypothesis {
  int firstWord;
  int lastWord;
  double score;
  int led;
  final List<double> leads;
  int missed;
  bool extended;

  Hypothesis({
    required this.firstWord,
    required this.lastWord,
    required this.score,
    this.led = 0,
    List<double>? leads,
    this.missed = 0,
    this.extended = true,
  }) : leads = leads ?? [];
}

/// Top-K competing tracker hypotheses across ambiguous (mutashabihat) phrases.
class Hypotheses {
  final int k;
  final int resolveAfter;
  final double minLeadShare;
  final int dropAfter;
  List<Hypothesis> _list = [];

  Hypotheses([HypothesisOptions options = const HypothesisOptions()])
      : k = options.k,
        resolveAfter = options.resolveAfter,
        minLeadShare = options.minLeadShare,
        dropAfter = options.dropAfter;

  List<Hypothesis> get retained => _list;

  void reset() => _list = [];

  ({bool resolved}) update(List<HypothesisCandidate> pool, double required) {
    final top = pool.length > k ? pool.sublist(0, k) : pool;
    final seen = <Hypothesis>{};
    for (final c in top) {
      Hypothesis? match;
      for (final x in _list) {
        if (!seen.contains(x) &&
            x.firstWord <= c.lastWord &&
            c.firstWord <= x.lastWord) {
          match = x;
          break;
        }
      }
      if (match != null) {
        match.extended = c.lastWord > match.lastWord;
        match.firstWord = c.firstWord;
        match.lastWord = c.lastWord;
        match.score = c.score;
        match.missed = 0;
        seen.add(match);
      } else {
        final h = Hypothesis(
          firstWord: c.firstWord,
          lastWord: c.lastWord,
          score: c.score,
        );
        _list.add(h);
        seen.add(h);
      }
    }
    for (final h in _list) {
      if (!seen.contains(h)) {
        h.missed++;
        h.extended = false;
      }
    }
    final filtered = _list.where((h) => h.missed < dropAfter).toList();
    mergeSort(filtered, compare: (a, b) {
      final ma = a.missed > 0 ? 1 : 0;
      final mb = b.missed > 0 ? 1 : 0;
      if (ma != mb) return ma - mb;
      return a.score.compareTo(b.score);
    });
    _list = filtered.length > k ? filtered.sublist(0, k) : filtered;

    if (_list.isEmpty || _list.first.missed > 0) return (resolved: false);
    final leader = _list.first;
    final runner = _list.length > 1 ? _list[1] : null;
    final lead = runner != null && runner.missed == 0
        ? runner.score - leader.score
        : double.infinity;

    for (final h in _list) {
      if (!identical(h, leader)) {
        h.led = 0;
        h.leads.clear();
      }
    }
    if (lead > 0) {
      leader.led++;
      leader.leads.add(lead);
    } else {
      leader.led = 0;
      leader.leads.clear();
    }

    var steady = true;
    for (var i = 1; i < leader.leads.length; i++) {
      if (leader.leads[i] < leader.leads[i - 1]) {
        steady = false;
        break;
      }
    }
    final resolved = runner != null &&
        leader.led >= resolveAfter &&
        steady &&
        lead >= minLeadShare * required &&
        leader.extended &&
        !runner.extended;
    return (resolved: resolved);
  }
}
