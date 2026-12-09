/// Baseline profanity mask for rendered chat (#271, Apple 1.2 "filtering").
///
/// Launch scope is a wordlist mask at render time for the two launch
/// languages (English + Hindi incl. romanized Hindi): matched words show as
/// asterisks, the message still arrives. This is deliberately a display
/// filter, not a send blocker — blocking sends invites "creative" spelling
/// wars, while masking keeps tables family-friendly with zero false-positive
/// frustration for the sender. Reports + human review stay the real teeth.
class ProfanityFilter {
  ProfanityFilter._();

  // Kept short on purpose: obvious slurs/expletives only. A longer list
  // mostly manufactures false positives (the classic Scunthorpe problem).
  static const List<String> _words = [
    // English
    'fuck', 'fucking', 'fucker', 'shit', 'bitch', 'asshole', 'bastard',
    'cunt', 'dick', 'pussy', 'slut', 'whore', 'motherfucker', 'nigger',
    'nigga', 'faggot', 'retard',
    // Hindi (devanagari)
    'चूतिया', 'भोसड़ी', 'मादरचोद', 'बहनचोद', 'रंडी', 'हरामी', 'गांडू',
    // Hindi (romanized — common spellings)
    'chutiya', 'chutiye', 'bhosdi', 'bhosdike', 'madarchod', 'behenchod',
    'bhenchod', 'randi', 'harami', 'gandu', 'lauda', 'lavda', 'gaand',
  ];

  static final RegExp _pattern = RegExp(
    r'(?<![\p{L}\p{N}])(' +
        _words.map(RegExp.escape).join('|') +
        r')(?![\p{L}\p{N}])',
    caseSensitive: false,
    unicode: true,
  );

  /// Returns [text] with each listed word replaced by asterisks of the
  /// same length. Non-matching text passes through untouched.
  static String mask(String text) {
    return text.replaceAllMapped(_pattern, (m) => '*' * m[0]!.length);
  }
}
