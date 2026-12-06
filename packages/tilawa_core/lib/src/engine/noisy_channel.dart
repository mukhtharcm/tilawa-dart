// Port of `@tilawa/core` `src/engine/noisy-channel.ts` (v2.1.0).
import 'dart:math' as math;
import 'dart:typed_data';

class ChannelCounts {
  final List<String> phones;
  final List<List<int>> sub;
  final List<int> del;
  final List<int> ins;
  final int nWritten;
  final double cut;

  const ChannelCounts({
    required this.phones,
    required this.sub,
    required this.del,
    required this.ins,
    required this.nWritten,
    required this.cut,
  });

  factory ChannelCounts.fromJson(Map<String, dynamic> j) => ChannelCounts(
        phones: (j['phones'] as List).cast<String>(),
        sub: [
          for (final row in j['sub'] as List)
            [for (final v in row as List) (v as num).toInt()],
        ],
        del: [for (final v in j['del'] as List) (v as num).toInt()],
        ins: [for (final v in j['ins'] as List) (v as num).toInt()],
        nWritten: (j['nWritten'] as num).toInt(),
        cut: (j['cut'] as num).toDouble(),
      );
}

const double _alpha = 0.5;
const double _neg = -1e9;

class Channel {
  final List<String> phones;
  final Map<String, int> index;
  final List<Float64List> logSub;
  final Float64List logDel;
  final Float64List logIns;
  final double cut;

  const Channel({
    required this.phones,
    required this.index,
    required this.logSub,
    required this.logDel,
    required this.logIns,
    required this.cut,
  });
}

Channel channelFromCounts(ChannelCounts c) {
  final n = c.phones.length;
  final index = <String, int>{for (var i = 0; i < n; i++) c.phones[i]: i};
  final logSub = <Float64List>[];
  final logDel = Float64List(n);
  for (var w = 0; w < n; w++) {
    var total = w < c.del.length ? c.del[w] : 0;
    final rowCounts = w < c.sub.length ? c.sub[w] : const <int>[];
    for (var h = 0; h < n; h++) {
      total += h < rowCounts.length ? rowCounts[h] : 0;
    }
    final z = total + _alpha * (n + 1);
    final row = Float64List(n);
    for (var h = 0; h < n; h++) {
      row[h] =
          math.log(((h < rowCounts.length ? rowCounts[h] : 0) + _alpha) / z);
    }
    logDel[w] = math.log(((w < c.del.length ? c.del[w] : 0) + _alpha) / z);
    logSub.add(row);
  }
  final logIns = Float64List(n);
  final zIns = math.max(1, c.nWritten) + _alpha * n;
  for (var h = 0; h < n; h++) {
    logIns[h] = math.log(((h < c.ins.length ? c.ins[h] : 0) + _alpha) / zIns);
  }
  return Channel(
    phones: c.phones,
    index: index,
    logSub: logSub,
    logDel: logDel,
    logIns: logIns,
    cut: c.cut,
  );
}

double spanLogP(List<String> heard, List<String> written, Channel ch) {
  final n = heard.length;
  final m = written.length;
  final hi = [for (final p in heard) ch.index[p] ?? -1];
  final wi = [for (final p in written) ch.index[p] ?? -1];
  final w = m + 1;
  final dp = Float64List((n + 1) * w)..fillRange(0, (n + 1) * w, _neg);
  dp[0] = 0.0;
  final unkIns = math.log(_alpha / (_alpha * ch.phones.length));
  final unkSub = math.log(_alpha / (_alpha * (ch.phones.length + 1)));
  for (var i = 0; i <= n; i++) {
    for (var j = 0; j <= m; j++) {
      final cur = dp[i * w + j];
      if (cur <= _neg / 2.0) continue;
      if (i < n) {
        final h = hi[i];
        final add = h < 0 ? unkIns : ch.logIns[h];
        final to = (i + 1) * w + j;
        if (cur + add > dp[to]) dp[to] = cur + add;
      }
      if (j < m) {
        final wr = wi[j];
        final add = wr < 0 ? unkSub : ch.logDel[wr];
        final to = i * w + (j + 1);
        if (cur + add > dp[to]) dp[to] = cur + add;
      }
      if (i < n && j < m) {
        final h = hi[i];
        final wr = wi[j];
        final add = h < 0 || wr < 0 ? unkSub : ch.logSub[wr][h];
        final to = (i + 1) * w + (j + 1);
        if (cur + add > dp[to]) dp[to] = cur + add;
      }
    }
  }
  return dp[n * w + m];
}
