// Port of `@tilawa/core` `src/engine/align.ts` (v2.1.0).
import 'dart:typed_data';

enum AlignOpKind { match, sub, del, ins }

class AlignmentOp {
  final AlignOpKind op;
  final String? ref;
  final String? obs;
  int refAt;
  final int obsAt;

  AlignmentOp.match(this.ref, this.refAt, this.obsAt)
      : op = AlignOpKind.match,
        obs = null;

  AlignmentOp.sub(this.ref, this.obs, this.refAt, this.obsAt)
      : op = AlignOpKind.sub;

  AlignmentOp.del(this.ref, this.refAt)
      : op = AlignOpKind.del,
        obs = null,
        obsAt = -1;

  AlignmentOp.ins(this.obs, this.obsAt)
      : op = AlignOpKind.ins,
        ref = null,
        refAt = -1;
}

/// Unit-cost Levenshtein alignment of observed phonemes against a reference span.
List<AlignmentOp> align(String ref, String obs) {
  final n = ref.length;
  final m = obs.length;
  final w = m + 1;
  final d = Uint32List((n + 1) * w);
  for (var i = 0; i <= n; i++) {
    d[i * w] = i;
  }
  for (var j = 0; j <= m; j++) {
    d[j] = j;
  }
  for (var i = 1; i <= n; i++) {
    final ri = ref.codeUnitAt(i - 1);
    final row = i * w;
    final prev = row - w;
    for (var j = 1; j <= m; j++) {
      final diag = d[prev + j - 1] + (ri == obs.codeUnitAt(j - 1) ? 0 : 1);
      final del = d[prev + j] + 1;
      final ins = d[row + j - 1] + 1;
      var best = diag;
      if (del < best) best = del;
      if (ins < best) best = ins;
      d[row + j] = best;
    }
  }

  final ops = <AlignmentOp>[];
  var i = n;
  var j = m;
  while (i > 0 || j > 0) {
    final cur = d[i * w + j];
    if (i > 0 && j > 0) {
      final same = ref.codeUnitAt(i - 1) == obs.codeUnitAt(j - 1);
      if (cur == d[(i - 1) * w + (j - 1)] + (same ? 0 : 1)) {
        ops.add(same
            ? AlignmentOp.match(ref[i - 1], i - 1, j - 1)
            : AlignmentOp.sub(ref[i - 1], obs[j - 1], i - 1, j - 1));
        i--;
        j--;
        continue;
      }
    }
    if (i > 0 && cur == d[(i - 1) * w + j] + 1) {
      ops.add(AlignmentOp.del(ref[i - 1], i - 1));
      i--;
    } else {
      ops.add(AlignmentOp.ins(obs[j - 1], j - 1));
      j--;
    }
  }
  return ops.reversed.toList();
}
