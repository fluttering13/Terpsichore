import 'package:flutter/services.dart';

import '../engagement/emotion_backmail_service.dart';

Future<String> formatDictationText(String text, AppLanguage language) async {
  if (language == AppLanguage.english || text.isEmpty) return text;
  var converted = text;
  for (final dictionary in await _taiwaneseDictionaries) {
    converted = dictionary.convert(converted);
  }
  return converted;
}

// OpenCC s2twp order: simplified words/characters, Taiwan phrases, Taiwan variants.
final _taiwaneseDictionaries = Future.wait([
  _Dictionary.load(['STPhrases', 'STCharacters']),
  _Dictionary.load(['TWPhrasesIT', 'TWPhrasesName', 'TWPhrasesOther']),
  _Dictionary.load(['TWVariants']),
]);

final class _Dictionary {
  const _Dictionary(this._words, this._maxLength);

  final Map<String, String> _words;
  final int _maxLength;

  static Future<_Dictionary> load(List<String> names) async {
    final words = <String, String>{};
    var maxLength = 0;
    for (final name in names) {
      final text = await rootBundle.loadString(
        'asset/localization/opencc/$name.txt',
      );
      for (final line in text.split('\n')) {
        if (line.isEmpty || line.startsWith('#')) continue;
        final tab = line.indexOf('\t');
        if (tab == -1) continue;
        final source = line.substring(0, tab);
        final candidates = line.substring(tab + 1).trimRight();
        final space = candidates.indexOf(' ');
        words.putIfAbsent(
          source,
          () => space == -1 ? candidates : candidates.substring(0, space),
        );
        if (source.length > maxLength) maxLength = source.length;
      }
    }
    return _Dictionary(words, maxLength);
  }

  String convert(String text) {
    final output = StringBuffer();
    var start = 0;
    while (start < text.length) {
      var end = (start + _maxLength).clamp(start + 1, text.length);
      String? replacement;
      while (end > start) {
        replacement = _words[text.substring(start, end)];
        if (replacement != null) break;
        end--;
      }
      if (replacement == null) {
        output.writeCharCode(text.codeUnitAt(start));
        start++;
      } else {
        output.write(replacement);
        start = end;
      }
    }
    return output.toString();
  }
}
