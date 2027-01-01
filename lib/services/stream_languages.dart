// The audio languages a Media Hub stream's label names ("Movie.2012.2160p.
// MULTi.TrueHD", "🇷🇺 / 🇺🇦", "English | Russian"), and how well a stream
// fits the viewer's language. Owner, 2026-11-09: the AI and Auto-play picked
// a Russian dub of an English film; a stream naming only other languages now
// goes after the rest (ArchivePlaybackPreferences.ranked).

/// What a label says about its audio: the languages it names (ISO 639-1)
/// and whether it says several ("MULTi", "Dual audio").
class StreamLanguages {
  const StreamLanguages(this.codes, {this.multi = false});
  final Set<String> codes;
  final bool multi;
}

/// Words that name a language in release names and add-on labels. Only
/// 3-letter codes release names really use: two-letter ones ("it", "de",
/// "es") are ordinary words, and some 3-letter ones are too ("dan", "rum",
/// "vie" in "La Vie en Rose").
const _languageWords = <String, List<String>>{
  'en': ['english', 'eng'],
  'fr': [
    'french', 'français', 'francais', 'truefrench', 'fre', 'fra', 'vff', //
    'vfq', 'vfi', 'vf2', 'vf',
  ],
  'es': ['spanish', 'español', 'espanol', 'castellano', 'latino', 'spa'],
  'de': ['german', 'deutsch', 'ger', 'deu'],
  'it': ['italian', 'italiano', 'ita'],
  'pt': ['portuguese', 'português', 'portugues', 'dublado', 'por'],
  'ru': ['russian', 'русский', 'rus'],
  'uk': ['ukrainian', 'українська', 'ukr'],
  'pl': ['polish', 'polski', 'pol'],
  'nl': ['dutch', 'nederlands', 'dut', 'nld'],
  'ja': ['japanese', 'jpn'],
  'ko': ['korean', 'kor'],
  'zh': ['chinese', 'mandarin', 'cantonese'],
  'hi': ['hindi', 'hin'],
  'tr': ['turkish', 'türkçe', 'turkce', 'tur'],
  'ar': ['arabic', 'ara'],
  'el': ['greek', 'ελληνικά', 'gre', 'ell'],
  'sv': ['swedish', 'svenska', 'swe'],
  'da': ['danish', 'dansk'],
  'no': ['norwegian', 'norsk'],
  'fi': ['finnish', 'suomi'],
  'cs': ['czech', 'čeština', 'cze', 'ces'],
  'hu': ['hungarian', 'magyar', 'hun'],
  'ro': ['romanian', 'română', 'romana'],
  'ta': ['tamil', 'tam'],
  'te': ['telugu', 'tel'],
  'fa': ['persian', 'farsi'],
  'he': ['hebrew', 'heb'],
  'th': ['thai'],
  'vi': ['vietnamese'],
  // Names only: a file whose label names just one of these was taken for an
  // untagged, so English, one.
  'bg': ['bulgarian'],
  'sk': ['slovak'],
  'sl': ['slovenian'],
  'hr': ['croatian'],
  'sr': ['serbian'],
  'lt': ['lithuanian'],
  'lv': ['latvian'],
  'et': ['estonian'],
  'id': ['indonesian'],
  'ms': ['malay'],
  'ml': ['malayalam'],
  'kn': ['kannada'],
  'bn': ['bengali'],
  'ca': ['catalan'],
};

/// Flags add-ons put on a stream (Torrentio: "🇷🇺 / 🇺🇦"), by country.
const _flagLanguages = <String, String>{
  'GB': 'en', 'US': 'en', 'FR': 'fr', 'ES': 'es', 'MX': 'es', 'DE': 'de', //
  'IT': 'it', 'PT': 'pt', 'BR': 'pt', 'RU': 'ru', 'UA': 'uk', 'PL': 'pl',
  'NL': 'nl', 'JP': 'ja', 'KR': 'ko', 'CN': 'zh', 'TW': 'zh', 'HK': 'zh',
  'IN': 'hi', 'TR': 'tr', 'SA': 'ar', 'GR': 'el', 'SE': 'sv', 'DK': 'da',
  'NO': 'no', 'FI': 'fi', 'CZ': 'cs', 'HU': 'hu', 'RO': 'ro', 'IL': 'he',
  'TH': 'th', 'VN': 'vi', 'IR': 'fa',
};

/// Every language word, to its code, and one search for all of them: a
/// title can come with a thousand labels.
final _wordCodes = {
  for (final e in _languageWords.entries)
    for (final word in e.value) word: e.key,
};
final _anyLanguageWord = RegExp(
    '(?<![\\p{L}\\p{N}])(?:'
    '${(_wordCodes.keys.toList()..sort((a, b) => b.length - a.length)).join('|')}'
    ')(?![\\p{L}\\p{N}])',
    caseSensitive: false,
    unicode: true);

/// Subtitle tags name a language that isn't the audio: VOSTFR, SUBFRENCH,
/// "Eng Subs", ESub, "Multi Subs".
final _subtitleTags = RegExp(
    r'(?<![\p{L}\p{N}])(vost\w*|subfrench|subita|e-?subs?|'
    r'[\p{L}]{2,12}[ ._-]?subs?|[\p{L}]{2,12}[ ._-]?subtitles?)'
    r'(?![\p{L}\p{N}])',
    caseSensitive: false,
    unicode: true);

/// One language of a list: a flag, or up to three words with a region
/// ("Portuguese (Brazil)"), ending where a list goes on or stops. A file
/// name ("Movie German 1080p", "Movie.2012") isn't one.
const _listItem = r'(?:[\u{1F1E6}-\u{1F1FF}]{2}|'
    r"[\p{L}\p{M}'’-]+(?: [\p{L}\p{M}'’-]+){0,2}(?: ?\([^()\n]{1,30}\))?)"
    r'(?=[ \t]*(?:[^\p{L}\p{N}\s.()\[\]_-]|\n|$))';
const _listSeparator = r'[ \t]*[|/•·,;+&]?[ \t]*';

/// The languages an add-on lists as a file's subtitles: "Subs📝 English |
/// German", "📝 🇬🇧 / 🇩🇪", "Subtitles: English, German", "Subs / 🇬🇧".
/// German was read there as the audio: Auto-play started an English film
/// for a viewer who asked for German (LOG-76F38R).
final _subtitleList = RegExp(
    r'(?:(?<![\p{L}\p{N}])(?:subs?|subtitles?|untertitel|sous-titres|'
    r'subt[ií]tulos|sottotitoli|legendas)[ \t]*(?:[:：]|(?=[📝💬🗨📜])|'
    // Not "Eng Subs | German": the tag of what comes before.
    r'(?<![\p{L}\p{N}][ ._-]\p{L}{3,11}[ \t]*)[/|])|[📝💬🗨📜])'
    '[📝💬🗨📜\\u{FE0F}:： \\t]*'
    '$_listItem(?:$_listSeparator$_listItem)*',
    caseSensitive: false,
    unicode: true);

final _multi = RegExp(r'(?<![\p{L}\p{N}])(multi|dual)(?![\p{L}\p{N}])',
    caseSensitive: false, unicode: true);

const _code = r'[A-Z]{2,5}(?:-[A-Z]{2})?';
const _codes = '$_code(?:[ \\t]*[|/•·,][ \\t]*$_code)';
const _codeEnd = r'(?![\p{L}\p{N}.-])';

/// The add-on's own list of a file's audio languages, to the end of its
/// line: "🌎 English | German", "Lang🌎 EN | DE", "Audio: German".
final _audioList = RegExp(
    r'(?:[🌎🌍🌏🌐🗣✓⛿]|(?<![\p{L}\p{N}])(?:lang|languages?|audio|sprachen?|'
    r'langues?|idiomas?)[ \t]*[:：])[\u{FE0F}🌎🌍🌏🌐:：]*([^\n📁📂📄]*)',
    caseSensitive: false,
    unicode: true);

/// Languages as codes, only where nothing but a language list can be meant:
/// first in [_audioList] ("🌎 EN | DE", "Audio: DE"), or two and more in
/// capitals with a line between ("EN | DE"). Loose two-letter words stay
/// words ("it", "de", "es").
final _markedCodes = RegExp('^[ \\t]*($_codes*)$_codeEnd', unicode: true);
final _listedCodes =
    RegExp('(?<![\\p{L}\\p{N}.-])($_codes+)$_codeEnd', unicode: true);

/// "EN · DE(EN · FR)": an add-on layout's subtitles, right behind the audio.
final _codeSubtitles = RegExp('(?<=[A-Z])\\($_codes*\\)');

/// Codes of [_languageWords]' languages, and how add-ons and people write
/// some of them.
final _codeLanguages = {
  for (final code in _languageWords.keys) code.toUpperCase(): code,
  'JP': 'ja', 'KR': 'ko', 'CN': 'zh', 'CZ': 'cs', 'GR': 'el', 'UA': 'uk', //
  'DK': 'da', 'BR': 'pt', 'LAT': 'es', 'SPA': 'es', 'GER': 'de',
  'DEU': 'de', 'ENG': 'en', 'FRE': 'fr', 'FRA': 'fr', 'ITA': 'it',
};

/// Small capitals ("ᴇɴ · ᴅᴇ"), as some add-on layouts write, to plain ones.
const _capitals = {
  'ᴀ': 'A', 'ʙ': 'B', 'ᴄ': 'C', 'ᴅ': 'D', 'ᴇ': 'E', 'ғ': 'F', 'ꜰ': 'F', //
  'ɢ': 'G', 'ʜ': 'H', 'ɪ': 'I', 'ᴊ': 'J', 'ᴋ': 'K', 'ʟ': 'L', 'ᴍ': 'M',
  'ɴ': 'N', 'ᴏ': 'O', 'ᴘ': 'P', 'ǫ': 'Q', 'ʀ': 'R', 'ꜱ': 'S', 's': 'S',
  'ᴛ': 'T', 'ᴜ': 'U', 'ᴠ': 'V', 'ᴡ': 'W', 'x': 'X', 'ʏ': 'Y', 'ᴢ': 'Z',
};
final _smallCapitals = RegExp(
    '[sx]*[ᴀʙᴄᴅᴇғꜰɢʜɪᴊᴋʟᴍɴᴏᴘǫʀꜱᴛᴜᴠᴡʏᴢ][ᴀʙᴄᴅᴇғꜰɢʜɪᴊᴋʟᴍɴᴏᴘǫʀꜱᴛᴜᴠᴡʏᴢsx]*');

final _anySubtitle = RegExp(
    'sub|sous|sotto|unterti|legend|vost|[📝💬🗨📜]',
    caseSensitive: false,
    unicode: true);

/// What [label] says about its audio. Keep its lines: a list ends with one.
StreamLanguages streamLanguagesOf(String label) {
  var text = label.replaceAllMapped(_smallCapitals,
      (m) => m[0]!.split('').map((c) => _capitals[c]!).join());
  text = text.replaceAll(_codeSubtitles, ' ');
  if (_anySubtitle.hasMatch(text)) {
    text = text.replaceAll(_subtitleList, ' ');
    if (_anySubtitle.hasMatch(text)) text = text.replaceAll(_subtitleTags, ' ');
  }
  // The add-on's own list, when it names one, before the file's name: a
  // "GER.BluRay" is the German disc's picture, not its sound.
  final listed = <String>{};
  for (final m in _audioList.allMatches(text)) {
    final list = m[1]!;
    listed
      ..addAll(_languagesIn(list))
      ..addAll(_codesIn(_markedCodes, list, sure: true));
  }
  return StreamLanguages(
      listed.isNotEmpty
          ? listed
          : {..._languagesIn(text), ..._codesIn(_listedCodes, text)},
      multi: _multi.hasMatch(text));
}

/// The languages [text] names in words or flags.
Set<String> _languagesIn(String text) {
  final codes = <String>{
    for (final m in _anyLanguageWord.allMatches(text))
      if (_wordCodes[m[0]!.toLowerCase()] case final code?) code,
  };
  final runes = text.runes.toList();
  for (var i = 0; i + 1 < runes.length; i++) {
    final a = runes[i], b = runes[i + 1];
    if (_isIndicator(a) && _isIndicator(b)) {
      final country =
          String.fromCharCodes([a - 0x1F1E6 + 0x41, b - 0x1F1E6 + 0x41]);
      final code = _flagLanguages[country];
      if (code != null) codes.add(code);
      i++;
    }
  }
  return codes;
}

/// The languages [list] finds as codes in [text]; not [sure]: only when
/// every one of a list is a language ("DD | EN" isn't one).
Set<String> _codesIn(RegExp list, String text, {bool sure = false}) => {
      for (final m in list.allMatches(text))
        if ([
          for (final item in m[1]!.split(RegExp(r'[|/•·,]')))
            _codeLanguages[item.trim().split('-').first],
        ]
            case final found when sure || !found.contains(null))
          ...found.nonNulls,
    };

bool _isIndicator(int rune) => rune >= 0x1F1E6 && rune <= 0x1F1FF;

/// How well a stream labelled [label] fits [lang]: 3 = only [lang] (for
/// English, also a label naming no language: untagged releases are
/// English), 2 = [lang] among others or multi-audio, 1 = nothing known, 0 =
/// only other languages (a dub). A multi-audio file's default track can
/// still be another language; Settings > Playback > Audio picks the track.
int streamLanguageFit(String label, String lang) =>
    streamLanguageFitOf(streamLanguagesOf(label), lang);

/// [streamLanguageFit] of a label already read.
int streamLanguageFitOf(StreamLanguages found, String lang) {
  final base = lang.toLowerCase().split(RegExp('[-_]')).first;
  if (found.codes.contains(base)) {
    return found.codes.length == 1 && !found.multi ? 3 : 2;
  }
  if (found.codes.isEmpty) {
    return found.multi
        ? 2
        : base == 'en'
            ? 3
            : 1;
  }
  // Flags list the dubs; the English original usually isn't flagged.
  return base == 'en' && found.multi ? 1 : 0;
}

/// [language]'s words, for telling whether a track's name already says its
/// language ("English (Original)" vs "English").
bool namesLanguage(String text, String? language) {
  final base = language?.toLowerCase().split(RegExp('[-_]')).first ?? '';
  final code = _threeLetter[base] ?? base;
  return _anyLanguageWord
      .allMatches(text)
      .any((m) => _wordCodes[m[0]!.toLowerCase()] == code);
}

const _threeLetter = {
  'eng': 'en', 'fre': 'fr', 'fra': 'fr', 'spa': 'es', 'ger': 'de', //
  'deu': 'de', 'ita': 'it', 'por': 'pt', 'rus': 'ru', 'ukr': 'uk',
  'pol': 'pl', 'dut': 'nl', 'nld': 'nl', 'jpn': 'ja', 'kor': 'ko',
  'chi': 'zh', 'zho': 'zh', 'hin': 'hi', 'tur': 'tr', 'ara': 'ar',
  'gre': 'el', 'ell': 'el', 'swe': 'sv', 'dan': 'da', 'nor': 'no',
  'fin': 'fi', 'cze': 'cs', 'ces': 'cs', 'hun': 'hu', 'rum': 'ro',
  'ron': 'ro', 'tam': 'ta', 'tel': 'te', 'per': 'fa', 'fas': 'fa',
  'heb': 'he', 'tha': 'th', 'vie': 'vi',
};
