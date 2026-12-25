// Small JavaScript helpers for extractors, written from the public packed
// script algorithm (Dean Edwards' p.a.c.k.e.r.): no JS engine needed.

/// The eval(...) block of a p.a.c.k.e.r.-packed script, or null.
String? getPacked(String source) {
  final match = RegExp(r'eval\(function\(p,a,c,k,e,[rd]\).*\)\)',
          dotAll: true)
      .firstMatch(source);
  return match?.group(0);
}

/// Unpacks a p.a.c.k.e.r.-packed script, or returns null when [source] is not
/// packed.
String? unpackPacker(String source) {
  final match = RegExp(
    r"\}\s*\(\s*'((?:\\.|[^'])*)'\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*'((?:\\.|[^'])*)'\.split\('\|'\)",
    dotAll: true,
  ).firstMatch(source);
  if (match == null) return null;
  final payload = match.group(1)!.replaceAll(r"\'", "'");
  final radix = int.tryParse(match.group(2)!) ?? 36;
  final rawSymbols = match.group(4)!.replaceAll(r"\'", "'");
  final symbols = rawSymbols.split('|');
  final out = StringBuffer();
  var last = 0;
  for (final word in RegExp(r'[A-Za-z0-9_]+').allMatches(payload)) {
    out.write(payload.substring(last, word.start));
    final token = word.group(0)!;
    final index = _unbase(token, radix);
    final replacement =
        index >= 0 && index < symbols.length ? symbols[index] : '';
    out.write(replacement.isNotEmpty ? replacement : token);
    last = word.end;
  }
  out.write(payload.substring(last));
  return out.toString();
}

/// Unpacks [source] in place when it holds a packed block, else returns it.
String getAndUnpack(String source) => unpackPacker(source) ?? source;

const String _digits = '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';

int _unbase(String word, int radix) {
  if (radix < 2 || radix > _digits.length) return -1;
  final alphabet = _digits.substring(0, radix);
  var result = 0;
  for (var i = 0; i < word.length; i++) {
    var digit = alphabet.indexOf(word[i]);
    if (digit < 0) digit = alphabet.indexOf(word[i].toLowerCase());
    if (digit < 0) return -1;
    result = result * radix + digit;
  }
  return result;
}
