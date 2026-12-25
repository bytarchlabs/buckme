// String helpers for extractor routing and fuzzy host mirror matching.

/// Classic Levenshtein edit distance between [a] and [b].
int levenshtein(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 0; i < a.length; i++) {
    final cur = <int>[i + 1];
    for (var j = 0; j < b.length; j++) {
      final cost = a.codeUnitAt(i) == b.codeUnitAt(j) ? 0 : 1;
      final insertion = cur[j] + 1;
      final deletion = prev[j + 1] + 1;
      final substitution = prev[j] + cost;
      var value = insertion < deletion ? insertion : deletion;
      if (substitution < value) value = substitution;
      cur.add(value);
    }
    prev = cur;
  }
  return prev[b.length];
}

/// Normalized similarity in [0, 1] (1 means equal).
double similarity(String a, String b) {
  if (a == b) return 1.0;
  if (a.isEmpty || b.isEmpty) return 0.0;
  final maxLen = a.length > b.length ? a.length : b.length;
  return 1.0 - levenshtein(a, b) / maxLen;
}

/// Best similarity between the shorter string and any same-length window of
/// the longer one, like CloudStream's partial ratio for mirror URLs.
double partialRatio(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0.0;
  if (a == b) return 1.0;
  final shorter = a.length <= b.length ? a : b;
  final longer = a.length <= b.length ? b : a;
  if (shorter.length == longer.length) return similarity(shorter, longer);
  var best = 0.0;
  for (var i = 0; i + shorter.length <= longer.length; i++) {
    final score = similarity(shorter, longer.substring(i, i + shorter.length));
    if (score > best) best = score;
  }
  return best;
}
