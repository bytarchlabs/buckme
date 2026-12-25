// Small JavaScript helpers for extractors, written from the public packed
// script algorithm (Dean Edwards' p.a.c.k.e.r.) and the H.U.N.T.E.R decoder:
// no JS engine needed.

import 'dart:math';

/// The eval(...) block of a p.a.c.k.e.r.-packed script, or null.
String? getPacked(String source) {
  final start = source.indexOf('eval(function(p,a,c,k,e,');
  if (start < 0) return null;
  final open = source.indexOf('(', start);
  final end = _matchingParenEnd(source, open);
  if (end < 0) return null;
  return source.substring(start, end);
}

int _matchingParenEnd(String source, int open) {
  if (open < 0 || open >= source.length || source[open] != '(') return -1;
  var depth = 0;
  var quote = '';
  for (var i = open; i < source.length; i++) {
    final ch = source[i];
    if (quote.isNotEmpty) {
      if (ch == '\\') {
        i++;
        continue;
      }
      if (ch == quote) quote = '';
      continue;
    }
    if (ch == '"' || ch == "'") {
      quote = ch;
      continue;
    }
    if (ch == '(') {
      depth++;
    } else if (ch == ')') {
      depth--;
      if (depth == 0) return i + 1;
    }
  }
  return -1;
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
    final replacement = index >= 0 && index < symbols.length
        ? symbols[index]
        : '';
    out.write(replacement.isNotEmpty ? replacement : token);
    last = word.end;
  }
  out.write(payload.substring(last));
  return out.toString();
}

/// Unpacks the packed eval block in [source], keeping any surrounding text,
/// or returns [source] unchanged when it is not packed.
String getAndUnpack(String source) {
  final start = source.indexOf('eval(function(p,a,c,k,e,');
  if (start < 0) return source;
  final open = source.indexOf('(', start);
  final end = _matchingParenEnd(source, open);
  if (end < 0) return source;
  final block = source.substring(start, end);
  final unpacked = unpackPacker(block) ?? block;
  return source.replaceRange(start, end, unpacked);
}

/// Evaluates a small JavaScript string expression: string literals joined
/// with `+` and chained `.substring/.substr/.slice/.replace/.trim` calls.
/// Returns null when the expression uses anything else (no JS engine here).
String? evalJsString(String source) {
  final parser = _JsStringParser(source);
  try {
    final value = parser.parseExpr();
    parser.skipSpace();
    return parser.atEnd ? value : null;
  } on FormatException {
    return null;
  }
}

class _JsStringParser {
  _JsStringParser(this.source);

  final String source;
  int pos = 0;

  bool get atEnd => pos >= source.length;

  void skipSpace() {
    while (!atEnd && ' \t\r\n'.contains(source[pos])) {
      pos++;
    }
  }

  String parseExpr() {
    var value = parseTerm();
    skipSpace();
    while (!atEnd && source[pos] == '+') {
      pos++;
      value += parseTerm();
      skipSpace();
    }
    return value;
  }

  String parseTerm() {
    var value = parsePrimary();
    skipSpace();
    while (!atEnd && source[pos] == '.') {
      pos++;
      skipSpace();
      final method = parseIdentifier();
      skipSpace();
      if (atEnd || source[pos] != '(') {
        throw const FormatException('call expected');
      }
      pos++;
      final args = parseArgs();
      value = _apply(value, method, args);
      skipSpace();
    }
    return value;
  }

  String parsePrimary() {
    skipSpace();
    if (atEnd) throw const FormatException('unexpected end');
    final ch = source[pos];
    if (ch == "'" || ch == '"') return parseString(ch);
    if (ch == '(') {
      pos++;
      final value = parseExpr();
      skipSpace();
      if (atEnd || source[pos] != ')') {
        throw const FormatException('unbalanced parentheses');
      }
      pos++;
      return value;
    }
    if (_isDigit(ch)) return parseNumber();
    if (ch == '-') {
      pos++;
      return '-' + parseNumber();
    }
    throw const FormatException('unsupported token');
  }

  List<String> parseArgs() {
    final args = <String>[];
    skipSpace();
    if (!atEnd && source[pos] == ')') {
      pos++;
      return args;
    }
    while (true) {
      args.add(parseExpr());
      skipSpace();
      if (atEnd) throw const FormatException('unclosed call');
      if (source[pos] == ',') {
        pos++;
        continue;
      }
      if (source[pos] == ')') {
        pos++;
        return args;
      }
      throw const FormatException('bad argument list');
    }
  }

  String parseString(String quote) {
    pos++;
    final out = StringBuffer();
    while (!atEnd) {
      final ch = source[pos];
      pos++;
      if (ch == quote) return out.toString();
      if (ch != r'\') {
        out.write(ch);
        continue;
      }
      if (atEnd) break;
      final escaped = source[pos];
      pos++;
      switch (escaped) {
        case 'n':
          out.write('\n');
        case 't':
          out.write('\t');
        case 'r':
          out.write('\r');
        default:
          out.write(escaped);
      }
    }
    throw const FormatException('unterminated string');
  }

  String parseNumber() {
    final start = pos;
    while (!atEnd && _isDigit(source[pos])) {
      pos++;
    }
    return source.substring(start, pos);
  }

  String parseIdentifier() {
    final start = pos;
    while (!atEnd && _isIdentifierChar(source[pos])) {
      pos++;
    }
    if (start == pos) throw const FormatException('identifier expected');
    return source.substring(start, pos);
  }

  static bool _isDigit(String ch) =>
      ch.codeUnitAt(0) >= 48 && ch.codeUnitAt(0) <= 57;

  static bool _isIdentifierChar(String ch) {
    final code = ch.codeUnitAt(0);
    return (code >= 48 && code <= 57) ||
        (code >= 65 && code <= 90) ||
        (code >= 97 && code <= 122) ||
        ch == r'$' ||
        ch == '_';
  }

  static int _arg(List<String> args, int index, int fallback) =>
      index < args.length
      ? int.tryParse(args[index].trim()) ?? fallback
      : fallback;

  static String _apply(String value, String method, List<String> args) {
    final length = value.length;
    switch (method) {
      case 'substring':
        var start = _arg(args, 0, 0).clamp(0, length);
        var end = _arg(args, 1, length).clamp(0, length);
        if (start > end) {
          final swap = start;
          start = end;
          end = swap;
        }
        return value.substring(start, end);
      case 'substr':
        var start = _arg(args, 0, 0);
        if (start < 0) start = (length + start).clamp(0, length);
        start = start.clamp(0, length);
        final count = _arg(args, 1, length - start);
        final end = (start + count).clamp(start, length);
        return value.substring(start, end);
      case 'slice':
        var start = _arg(args, 0, 0);
        var end = _arg(args, 1, length);
        if (start < 0) start = (length + start).clamp(0, length);
        if (end < 0) end = (length + end).clamp(0, length);
        start = start.clamp(0, length);
        end = end.clamp(0, length);
        return start >= end ? '' : value.substring(start, end);
      case 'replace':
        if (args.length < 2) return value;
        return value.replaceFirst(args[0], args[1]);
      case 'replaceAll':
        if (args.length < 2) return value;
        return value.replaceAll(args[0], args[1]);
      case 'toString':
        return value;
      case 'trim':
        return value.trim();
      case 'toLowerCase':
        return value.toLowerCase();
      case 'toUpperCase':
        return value.toUpperCase();
      default:
        throw const FormatException('unsupported method');
    }
  }
}

/// Whether [source] is H.U.N.T.E.R-coded JavaScript.
bool isHunterCoded(String source) =>
    RegExp(r'eval\(function\(h,u,n,t,e,r\)').hasMatch(source);

/// Decodes H.U.N.T.E.R-coded JavaScript (author: daarkdemon), or null.
String? dehunt(String source) {
  try {
    final match = RegExp(
      r'''\}\("([^"]+)",[^,]+,\s*"([^"]+)",\s*(\d+),\s*(\d+)''',
      dotAll: true,
    ).firstMatch(source);
    if (match == null) return null;
    return _hunter(
      match.group(1)!,
      match.group(2)!,
      int.parse(match.group(3)!),
      int.parse(match.group(4)!),
    );
  } catch (_) {
    return null;
  }
}

const String _hunterAlphabet =
    '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ+/';

int _hunterBase(String value, int radix, [int outputRadix = 10]) {
  final alphabet = _hunterAlphabet.split('');
  final input = alphabet.take(radix).toList();
  final output = alphabet.take(outputRadix).toList();
  var total = 0.0;
  final chars = value.split('').reversed.toList();
  for (var c = 0; c < chars.length; c++) {
    final index = input.indexOf(chars[c]);
    if (index >= 0) total += index * pow(radix, c);
  }
  var result = '';
  while (total > 0) {
    result = output[(total % outputRadix).toInt()] + result;
    total = (total - total % outputRadix) / outputRadix;
  }
  return int.tryParse(result) ?? 0;
}

String _hunter(String h, String n, int t, int e) {
  final out = StringBuffer();
  var i = 0;
  while (i < h.length) {
    var j = 0;
    var s = '';
    while (i < h.length && h[i] != n[e]) {
      s += h[i];
      i++;
    }
    while (j < n.length) {
      s = s.replaceAll(n[j], _digitToChar(j));
      j++;
    }
    out.writeCharCode(_hunterBase(s, e) - t);
    i++;
  }
  return out.toString();
}

/// A digit as one character, like Kotlin's Int.digitToChar.
String _digitToChar(int value) {
  if (value < 10) return '$value';
  if (value < 36) return String.fromCharCode(87 + value);
  return String.fromCharCode(29 + value);
}

const String _digits =
    '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';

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
