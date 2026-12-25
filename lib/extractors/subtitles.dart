// Subtitle language helpers for the native extractors: normalize labels like
// "English - CC" or "es" to a short code and back to a readable name.

const Map<String, String> _languageCodes = {
  'en': 'en',
  'eng': 'en',
  'english': 'en',
  'es': 'es',
  'spa': 'es',
  'spanish': 'es',
  'español': 'es',
  'espanol': 'es',
  'fr': 'fr',
  'fra': 'fr',
  'fre': 'fr',
  'french': 'fr',
  'français': 'fr',
  'francais': 'fr',
  'de': 'de',
  'deu': 'de',
  'ger': 'de',
  'german': 'de',
  'it': 'it',
  'ita': 'it',
  'italian': 'it',
  'pt': 'pt',
  'por': 'pt',
  'portuguese': 'pt',
  'ru': 'ru',
  'rus': 'ru',
  'russian': 'ru',
  'ar': 'ar',
  'ara': 'ar',
  'arabic': 'ar',
  'hi': 'hi',
  'hin': 'hi',
  'hindi': 'hi',
  'ja': 'ja',
  'jpn': 'ja',
  'japanese': 'ja',
  'ko': 'ko',
  'kor': 'ko',
  'korean': 'ko',
  'zh': 'zh',
  'zho': 'zh',
  'chi': 'zh',
  'chinese': 'zh',
  'nl': 'nl',
  'nld': 'nl',
  'dut': 'nl',
  'dutch': 'nl',
  'tr': 'tr',
  'tur': 'tr',
  'turkish': 'tr',
};

const Map<String, String> _languageNames = {
  'en': 'English',
  'es': 'Spanish',
  'fr': 'French',
  'de': 'German',
  'it': 'Italian',
  'pt': 'Portuguese',
  'ru': 'Russian',
  'ar': 'Arabic',
  'hi': 'Hindi',
  'ja': 'Japanese',
  'ko': 'Korean',
  'zh': 'Chinese',
  'nl': 'Dutch',
  'tr': 'Turkish',
};

/// Normalizes a language label or code to a lowercase short code, or ''.
String normalizeLanguage(String? label) {
  if (label == null) return '';
  final text = label.trim().toLowerCase();
  if (text.isEmpty) return '';
  final direct = _languageCodes[text];
  if (direct != null) return direct;
  final first = text.split(RegExp(r'[\s\-_,(\[\]]+')).first;
  final mapped = _languageCodes[first];
  if (mapped != null) return mapped;
  if (RegExp(r'^[a-z]{2}$').hasMatch(first)) return first;
  if (RegExp(r'^[a-z]{3}$').hasMatch(first)) {
    return first.substring(0, 2);
  }
  return '';
}

/// The English display name for a language code, or the input when unknown.
String languageName(String? code) {
  final clean = (code ?? '').trim().toLowerCase();
  if (clean.isEmpty) return '';
  return _languageNames[clean] ?? clean.toUpperCase();
}
