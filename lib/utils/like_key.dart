// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'group_regions.dart';
import 'title_search.dart';

/// A channel, group or category name reduced to what tells one from
/// another, for pairing two playlists that write the same things slightly
/// differently (Organize like another playlist, `planLike`): `CA: TSN1
/// ᶠᴴᴰ`, `TSN 1 HD | CA` and `TSN 1` in a group `Canada Sports` are one
/// channel in three spellings.
class LikeKey {
  LikeKey._(this.region, this.tagged, this.hint, this.base, this.loose,
      this.compact, this.noise, this.quality, this.rank);

  /// The country its tag (`US:`, `|CA|`) or its group names, if any.
  final String? region;

  /// [region] is in the name itself, not only its group's.
  final bool tagged;

  /// A country named inside it (`Discovery Canada`): only a hint.
  final String? hint;

  /// Its words without tag and quality, sorted.
  final String base;

  /// [base] without the words that come and go (`Channel`, `TV`), numbers
  /// in digits; '' when too little is left to tell anything.
  final String loose;

  /// [loose] in the name's order, written as one word (`SportsNet`).
  final String compact;

  /// The words [loose] left out.
  final Set<String> noise;

  /// The quality words (`fhd hevc`), and their picture size: 6 = 8K, 5 =
  /// 4K, 4 = 1080p, 3 = 720p, 2 = nothing said, 1 = SD.
  final String quality;
  final int rank;

  static const _qualityWords = {
    'hd', 'hevc', 'uhd', 'fhd', 'qhd', 'sd', 'hdr', 'hdr10', 'h265', 'h264', //
    'x265', 'x264', 'raw', '4k', '8k', '2160p', '1440p', '1080p', '1080i',
    '720p', '576p', '480p', '50fps', '60fps', '30fps', '25fps',
  };

  static const _ranks = {
    '8k': 6, '4k': 5, 'uhd': 5, '2160p': 5, 'fhd': 4, '1080p': 4, //
    '1080i': 4, 'hd': 3, '720p': 3, 'sd': 1, '576p': 1, '480p': 1,
  };

  static const _noiseWords = {
    'channel', 'channels', 'tv', 'network', 'the', 'and', 'east', //
    'official', 'movies', 'movie', 'films', 'film', 'vod', 'series', 'shows',
    'show',
  };

  /// Words that come and go too, but only beside two others that tell the
  /// channel: `MLB New York Yankees`, `CTV Ottawa Ontario`, `MC Radio 60s
  /// Soul`.
  static const _fillers = {
    ...LikeStyle.leagues, 'radio', 'tele', 'ontario', 'alberta', //
    'manitoba', 'saskatchewan', 'newfoundland', 'quebec',
    'british columbia', 'nova scotia', 'new brunswick', 'ppv',
  };
  static const _provinces = {
    'bc', 'ab', 'sk', 'mb', 'on', 'qc', 'nb', 'ns', 'pe', 'nl', //
  };

  static const _numberWords = {
    'one': '1', 'two': '2', 'three': '3', 'four': '4', 'five': '5', //
    'six': '6', 'sports': 'sport',
  };

  /// Tags of one country (Quebec is in Canada).
  static const _regionAs = {
    'QC': 'CA', 'QUEBEC': 'CA', 'CAFR': 'CA', 'FRCA': 'CA', 'CAEN': 'CA', //
    // What lists write for Serbia, Montenegro and Argentina.
    'SR': 'RS', 'CG': 'ME', 'ARG': 'AR',
    'EX': 'EXYU', 'EXYU': 'EXYU', 'LA': 'LATAM', 'LATAM': 'LATAM',
  };

  /// Tags of several countries: `EXYU:` can be any of them.
  static const _umbrellas = {
    'EXYU': {'HR', 'RS', 'BA', 'SI', 'MK', 'ME', 'XK'},
    'LATAM': _latin,
  };
  static const _latin = {
    'MX', 'AR', 'CL', 'CO', 'PE', 'VE', 'EC', 'UY', 'PY', 'BO', 'CU', //
    'DO', 'PR', 'CR', 'PA', 'GT', 'HN', 'SV', 'NI',
  };

  /// Countries whose lists carry each other's channels, told apart by the
  /// language more than by the tag.
  static const _kin = [
    {'ES', 'LATAM', ..._latin},
    {'EXYU', 'HR', 'RS', 'BA', 'SI', 'MK', 'ME', 'XK'},
    {'PT', 'BR'},
    {'DE', 'AT', 'CH'},
    {'FR', 'BE', 'CH', 'LU'},
    {'NL', 'BE'},
    {'UK', 'IE'},
  ];

  /// Language tags that don't say which country.
  static const _noRegion = {'EN', 'ENG'};

  /// Countries by name (folded), under [GroupRegions]' keys. Languages and
  /// words that mean something else too (`Latino`, `Georgia`) are left out.
  static final Map<String, String> _countries = {
    for (final e in const {
      'CA': 'canada quebec',
      'US': 'usa united_states united_states_of_america',
      'UK': 'uk united_kingdom great_britain england scotland wales',
      'IE': 'ireland',
      'FR': 'france',
      'DE': 'germany deutschland',
      'AT': 'austria osterreich',
      'CH': 'switzerland suisse schweiz',
      'IT': 'italy italia',
      'ES': 'spain espana',
      'PT': 'portugal',
      'NL': 'netherlands nederland holland',
      'BE': 'belgium belgique',
      'LU': 'luxembourg',
      'SE': 'sweden sverige',
      'NO': 'norway norge',
      'DK': 'denmark danmark',
      'FI': 'finland suomi',
      'IS': 'iceland',
      'PL': 'poland polska',
      'CZ': 'czechia czech_republic',
      'SK': 'slovakia',
      'HU': 'hungary',
      'RO': 'romania',
      'BG': 'bulgaria',
      'GR': 'greece hellas',
      'CY': 'cyprus',
      'TR': 'turkey turkiye',
      'HR': 'croatia hrvatska',
      'RS': 'serbia srbija',
      'BA': 'bosnia bosnia_and_herzegovina',
      'SI': 'slovenia slovenija',
      'MK': 'macedonia north_macedonia',
      'ME': 'montenegro',
      'AL': 'albania',
      'XK': 'kosovo',
      'UA': 'ukraine',
      'RU': 'russia',
      'IL': 'israel',
      'EG': 'egypt',
      'MA': 'morocco maroc',
      'DZ': 'algeria algerie',
      'TN': 'tunisia tunisie',
      'NG': 'nigeria',
      'ZA': 'south_africa',
      'KE': 'kenya',
      'GH': 'ghana',
      'PK': 'pakistan',
      'BD': 'bangladesh',
      'IN': 'india',
      'IR': 'iran',
      'IQ': 'iraq',
      'LB': 'lebanon',
      'QA': 'qatar',
      'KW': 'kuwait',
      'AE': 'uae united_arab_emirates',
      'KSA': 'saudi_arabia',
      'JP': 'japan',
      'KR': 'korea south_korea',
      'CN': 'china',
      'TW': 'taiwan',
      'HK': 'hong_kong',
      'VN': 'vietnam',
      'TH': 'thailand',
      'ID': 'indonesia',
      'MY': 'malaysia',
      'PH': 'philippines',
      'SG': 'singapore',
      'AU': 'australia',
      'NZ': 'new_zealand',
      'MX': 'mexico',
      'BR': 'brazil brasil',
      'AR': 'argentina',
      'CL': 'chile',
      'CO': 'colombia',
      'PE': 'peru',
      'VE': 'venezuela',
      'EC': 'ecuador',
      'UY': 'uruguay',
      'PY': 'paraguay',
      'BO': 'bolivia',
      'CU': 'cuba',
      'DO': 'dominican_republic',
      'PR': 'puerto_rico',
      'HT': 'haiti',
      'JM': 'jamaica',
      'MC': 'monaco',
      'UG': 'uganda',
      'TZ': 'tanzania',
      'ET': 'ethiopia',
      'SO': 'somalia',
      'CM': 'cameroon',
      'SN': 'senegal',
      'JO': 'jordan',
      'SY': 'syria',
      'YE': 'yemen',
      'LY': 'libya',
      'SD': 'sudan',
      'AZ': 'azerbaijan',
      'KZ': 'kazakhstan',
      'EE': 'estonia',
      'LV': 'latvia',
      'LT': 'lithuania',
      'MT': 'malta',
      'LK': 'sri_lanka',
      'NP': 'nepal',
    }.entries)
      for (final name in e.value.split(' ')) name.replaceAll('_', ' '): e.key,
  };

  /// Codes a name ends with, without brackets (`TLC UK HD`).
  static const _endCodes = {
    'us': 'US', 'usa': 'US', 'uk': 'UK', 'ca': 'CA', 'au': 'AU', //
    'nz': 'NZ', 'ie': 'IE',
  };

  static const _raised = {
    'ᴴ': 'H', 'ᴰ': 'D', 'ᶠ': 'F', 'ᵁ': 'U', 'ᴿ': 'R', 'ᴬ': 'A', 'ᵂ': 'W', //
    '⁴': '4', '⁸': '8', 'ᴷ': 'K', 'ˢ': 'S', 'ᴱ': 'E', 'ᵛ': 'V', 'ⱽ': 'V',
    'ᶜ': 'C',
  };

  /// The rest of the small raised letters: decoration (`ᴳᴼᴸᴰ`, `ⱽᴵᴾ`,
  /// `³⁸⁴⁰ᴾ`, `⁽ᴮᴷ⁾`) unless they spell a quality word.
  static const _small = {
    ..._raised, //
    'ᴮ': 'B', 'ᴳ': 'G', 'ᴵ': 'I', 'ᴶ': 'J', 'ᴸ': 'L', 'ᴹ': 'M', 'ᴺ': 'N',
    'ᴼ': 'O', 'ᴾ': 'P', 'ᵀ': 'T', 'ᵃ': 'A', 'ᵇ': 'B', 'ᵈ': 'D', 'ᵉ': 'E',
    'ᵍ': 'G', 'ʰ': 'H', 'ⁱ': 'I', 'ᶦ': 'I', 'ʲ': 'J', 'ᵏ': 'K', 'ˡ': 'L',
    'ᵐ': 'M', 'ⁿ': 'N', 'ᵒ': 'O', 'ᵖ': 'P', 'ʳ': 'R', 'ᵗ': 'T', 'ᵘ': 'U',
    'ʷ': 'W', 'ˣ': 'X', 'ʸ': 'Y', 'ᶻ': 'Z', '⁰': '0', '¹': '1', '²': '2',
    '³': '3', '⁵': '5', '⁶': '6', '⁷': '7', '⁹': '9', '⁺': '+',
    'ʜ': 'H', 'ᴅ': 'D', 'ꜰ': 'F', 'ᴜ': 'U', '⁽': ' ', '⁾': ' ',
  };
  static final _smallRun = RegExp('[${_small.keys.join()}]{2,}', unicode: true);

  static final _signs =
      RegExp('[${_small.keys.join()}▶►▷▼▲◉●☼☀⚽⎋☾✟★✪\uFE0F]+', unicode: true);
  static final _leftOver = RegExp(r'(?<=\s)[/&\-](?=\s|$)|\bHD/4K\b');

  /// A group's title without its decoration (`US| NBC ᴴᴰ/ᴿᴬᵂ ⁶⁰ᶠᵖˢ` =
  /// `US| NBC`): what somebody reading hundreds of them needs.
  static String bare(String title) {
    final out = title
        .replaceAll(_signs, ' ')
        .replaceAll(_leftOver, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return out.isEmpty ? title : out;
  }

  static String _plain(Match m) {
    final word = m[0]!.split('').map((c) => _small[c] ?? c).join().trim();
    final w = word.toLowerCase();
    return _qualityWords.contains(w) || _fps.hasMatch(word) ? ' $word ' : ' ';
  }

  /// `(D)`, `(S)`: which source a copy comes from. `(E)` and `(W)` are East
  /// and West.
  static final _copyTag =
      RegExp(r'[\[(]\s*(?:[A-DF-VX-Z]|PC|BK|WEB|BACKUP)\s*[\])]');
  static final _kindTag = RegExp(
      r'\(\s*(?:MUSIC|SPORTS?|KIDS|NEWS|EVENTS?(?: ONLY)?)\s*\)\s*$',
      caseSensitive: false);

  /// `SP⚽RTS`.
  static final _ball = RegExp(r'(?<=\p{L})[⚽🏀](?=\p{L})', unicode: true);

  /// `CBC OTTAWA (CBOT-DT)`: the city says it already.
  static final _canadianSign =
      RegExp(r'\(\s*C[BFHIJK][A-Z]{2}(?:-?[A-Z]{2}\d?)?\s*\)');
  static final _h26 = RegExp(r'\bh[\s.]?26([45])\b', caseSensitive: false);
  static final _fps = RegExp(r'\b(\d\d)\s?fps\b', caseSensitive: false);
  static final _leadJunk =
      RegExp(r'^[\s|:\-–—\])}»▎┃│⎪•~*#_.]+', unicode: true);
  static final _tailTag = RegExp(
      r'\s*(?:[\[(]\s*([A-Za-z]{2,7})\s*[\])]|\|\s*([A-Za-z]{2,7}))\s*$');
  static final _lettersDigits = RegExp(r'^(\p{L}+)(\d+)$', unicode: true);
  static final _digits = RegExp(r'^\d+$');
  static final _letter = RegExp(r'\p{L}', unicode: true);
  static final _qualityInName = RegExp(
      r'(?<![\p{L}\p{N}_+])(?:UHD|FHD|QHD|HD|SD|4K|8K|HEVC|RAW|H\.?26[45]|'
      r'HDR10\+|HDR10|HDR|2160p|1440p|1080[pi]|720p|576p|480p|\d\d\s?FPS)'
      r'(?![\p{L}\p{N}_+])'
      '|[${_raised.keys.join()}]{2,}',
      caseSensitive: false,
      unicode: true);
  static final _emptyBrackets = RegExp(r'\(\s*\)|\[\s*\]');
  static final _gaps = RegExp(r'\s{2,}');
  static final _tailJunk = RegExp(r'[\s|\-–:]+$');

  static String? _regionKey(String? key) {
    if (key == null) return null;
    final k = _regionAs[key] ?? key;
    return _noRegion.contains(k) ? null : k;
  }

  /// The country [title] names: its tag, else a country's name in it. None
  /// when it names two (`ENG | CANADA | USA`).
  static String? regionOf(String title) {
    final found = GroupRegions.keyOf(title);
    if (found != null && (found.country || _regionAs.containsKey(found.key))) {
      if (_regionKey(found.key) case final key?) return key;
    }
    final words = TitleSearch.fold(title).split(' ');
    String? out;
    for (var i = 0; i < words.length; i++) {
      for (var n = math.min(4, words.length - i); n > 0; n--) {
        final named = _countries[words.sublist(i, i + n).join(' ')];
        if (named == null) continue;
        if (out != null && out != named) return null;
        out = named;
        i += n - 1;
        break;
      }
    }
    return out;
  }

  static final _wordEnd = RegExp(r'[\p{L}\p{N}]$', unicode: true);

  /// Every way to read [name], the plainest first: as it is written, and
  /// without the package its provider puts in front ([LikeStyle.prefixes]:
  /// `MEO: Afro Music`).
  static List<LikeKey> all(String name,
      {String? groupRegion, LikeStyle style = LikeStyle.plain}) {
    final full = of(name, groupRegion: groupRegion);
    final rest = style.without(name);
    if (rest == null) return [full];
    final bare = of(rest, groupRegion: groupRegion);
    return bare.loose.isEmpty ||
            (bare.base == full.base && bare.region == full.region)
        ? [full]
        : [full, bare];
  }

  /// [groupRegion]: the country of its group, for a name without a tag.
  static LikeKey of(String name, {String? groupRegion}) {
    String? region;
    var tagged = false;
    var text = name.trim();
    final marked = text
        .replaceAll(_canadianSign, ' ')
        .replaceAllMapped(_copyTag, (m) => m.start == 0 ? m[0]! : ' ')
        .trim();
    if (marked.isNotEmpty) text = marked;
    for (var i = 0; i < 2; i++) {
      final found = GroupRegions.keyOf(text);
      if (found == null ||
          (!found.country && !_regionAs.containsKey(found.key)) ||
          !text.startsWith(found.variant)) {
        break;
      }
      final rest =
          text.substring(found.variant.length).replaceFirst(_leadJunk, '');
      if (rest.isEmpty) break;
      // `CAN TV36`, `USA Network`: a code with no sign after it is a tag
      // only where nothing says otherwise and a name is left.
      if (_wordEnd.hasMatch(found.variant) &&
          (tagged ||
              // `ST LOUIS BLUES`, `LA TELE`.
              found.key == 'LA' ||
              !isNamed(_regionKey(found.key) ?? 'US') ||
              (groupRegion != null && groupRegion != _regionKey(found.key)) ||
              !TitleSearch.fold(rest).split(' ').any((w) =>
                  w.length > 1 &&
                  !_noiseWords.contains(w) &&
                  !_qualityWords.contains(w) &&
                  _letter.hasMatch(w)))) {
        break;
      }
      if (!tagged) region = _regionKey(found.key);
      tagged = true;
      text = rest;
    }
    final tail = _tailTag.firstMatch(text);
    if (tail != null && tail.start > 0) {
      final word = (tail[1] ?? tail[2])!.toUpperCase();
      if (GroupRegions.countryTagWords.contains(word) ||
          _regionAs.containsKey(word)) {
        region ??= _regionKey(GroupRegions.keyOf('$word: X')?.key ?? word);
        text = text.substring(0, tail.start);
      }
    }
    final own = region != null;
    text = text
        .replaceFirst(_kindTag, '')
        .replaceAll(_ball, 'o')
        .replaceAllMapped(_smallRun, _plain)
        .replaceAllMapped(_h26, (m) => 'h26${m[1]}')
        .replaceAllMapped(_fps, (m) => '${m[1]}fps')
        .replaceAll('+', ' plus ');

    final words = <String>[];
    final quality = <String>{};
    var rank = -1;
    for (final w in TitleSearch.fold(text).split(' ')) {
      if (w.isEmpty) continue;
      if (_qualityWords.contains(w)) {
        quality.add(w);
        rank = math.max(rank, _ranks[w] ?? -1);
        continue;
      }
      final m = _lettersDigits.firstMatch(w);
      if (m != null) {
        words
          ..add(m[1]!)
          ..add(_number(m[2]!));
      } else if (w.length > 4 && w.endsWith('tv')) {
        // `CITYTV`, `HPITV`.
        words
          ..add(w.substring(0, w.length - 2))
          ..add('tv');
      } else {
        words.add(_digits.hasMatch(w) ? _number(w) : w);
      }
    }
    region ??= groupRegion;

    final noise = <String>{};
    final end = words.length > 1 ? _endCodes[words.last] : null;
    if (end != null && (region ?? end) == end) {
      region = end;
      words.removeLast();
      noise.add('@$end');
    }
    String? hint;
    final extra = _fillersIn(words, region);
    final kept = <String>[];
    for (final w in words) {
      final named = w == 'quebec' ? null : _countries[w];
      if (named != null) hint ??= named;
      if (_noiseWords.contains(w) || extra.contains(w)) {
        noise.add(w);
      } else if (named != null && (region == null || named == region)) {
        noise.add('@$named');
      } else {
        kept.add(_numberWords[w] ?? w);
      }
    }
    final letters =
        kept.fold<int>(0, (n, w) => n + _letter.allMatches(w).length);
    final enough = letters >= 2;
    return LikeKey._(
      region,
      own || end != null && region == end,
      hint,
      ([...words]..sort()).join(' '),
      enough ? ([...kept]..sort()).join(' ') : '',
      enough ? kept.join() : '',
      noise,
      (quality.toList()..sort()).join(' '),
      rank < 0 ? 2 : rank,
    );
  }

  /// The [_fillers] among [words], when two words that tell the channel are
  /// left without them.
  static Set<String> _fillersIn(List<String> words, String? region) {
    final out = <String>{};
    for (var i = 0; i < words.length; i++) {
      if (_fillers.contains(words[i])) out.add(words[i]);
      if (i + 1 < words.length &&
          _fillers.contains('${words[i]} ${words[i + 1]}')) {
        out.addAll([words[i], words[i + 1]]);
      }
    }
    if (region == 'CA' && _provinces.contains(words.lastOrNull)) {
      out.add(words.last);
    }
    if (out.isEmpty) return out;
    final telling = words.where((w) =>
        w.length > 1 &&
        w != 'news' &&
        !out.contains(w) &&
        !_noiseWords.contains(w) &&
        _countries[w] == null &&
        _letter.hasMatch(w));
    return telling.toSet().length < 2 ? const {} : out;
  }

  /// `05` = `5`.
  static String _number(String digits) =>
      int.tryParse(digits)?.toString() ?? digits;

  static bool sameCountry(LikeKey a, LikeKey b) =>
      a.region == null || b.region == null || fits(a.region!, b.region!);

  /// [code] is a country this can name, not only two letters that could be
  /// one (`MG`, which a list can use for Montenegro).
  static bool isNamed(String code) => _named.contains(code);
  static final _named = {..._countries.values, ..._umbrellas.keys};

  /// One country, or a tag for several and one of them.
  static bool fits(String a, String b) =>
      a == b ||
      (_umbrellas[a]?.contains(b) ?? false) ||
      (_umbrellas[b]?.contains(a) ?? false);

  /// [a] and [b] show each other's channels ([_kin]).
  static bool kin(String a, String b) =>
      fits(a, b) || _kin.any((k) => k.contains(a) && k.contains(b));

  /// `Discovery` / `Discovery Channel`, never `NFL Network` / `NFL TV`.
  static bool noiseFits(LikeKey a, LikeKey b) =>
      a.noise.containsAll(b.noise) || b.noise.containsAll(a.noise);

  bool sharesWord(LikeKey other) {
    final mine = base.split(' ').toSet();
    return other.base.split(' ').any((w) => w.length > 1 && mine.contains(w));
  }

  /// [name] with its quality words replaced by [quality] (a [LikeKey
  /// .quality]): `TSN 1 4K` + `hd` -> `TSN 1 HD`, + '' -> `TSN 1`.
  static String nameWithQuality(String name, String quality) {
    final bare = name
        .replaceAll(_qualityInName, ' ')
        .replaceAll(_emptyBrackets, ' ')
        .replaceAll(_gaps, ' ')
        .replaceAll(_tailJunk, '')
        .trim();
    if (bare.isEmpty) return name;
    return quality.isEmpty ? bare : '$bare ${quality.toUpperCase()}';
  }
}

/// How one playlist writes its names.
class LikeStyle {
  const LikeStyle([this.prefixes = const {}]);
  static const plain = LikeStyle();

  /// Words its provider puts in front of many names, that say which package
  /// a channel comes from and not what it is (`VIP:`, `MEO:`, `AT&T:`,
  /// `PRIME:`).
  final Set<String> prefixes;

  /// Part of the name wherever they stand: `NBA: Atlanta Hawks`.
  static const leagues = {
    'nhl', 'nba', 'mlb', 'nfl', 'mls', 'wnba', 'ncaa', 'qmjhl', 'ohl', //
    'ahl', 'whl', 'ufc',
  };

  static final _front = RegExp(r'^\s*([A-Za-z0-9&+\-/. ]{2,14}?)\s*:\s*(?=\S)');
  static final _aLetter = RegExp('[A-Za-z]');

  static String? _word(String name) {
    final word = _front.firstMatch(name)?[1]?.toUpperCase();
    return word == null ||
            !word.contains(_aLetter) ||
            leagues.contains(word.toLowerCase())
        ? null
        : word;
  }

  /// [name] without its package, null when it has none.
  String? without(String name) {
    if (prefixes.isEmpty) return null;
    final m = _front.firstMatch(name);
    return m != null && prefixes.contains(m[1]!.toUpperCase())
        ? name.substring(m.end)
        : null;
  }

  /// Reads it off [names] and the country each one's group names.
  static LikeStyle of(Iterable<({String name, String? region})> names) {
    final all = <String, int>{}, abroad = <String, int>{};
    final countries = {for (final n in names) n.region};
    for (final n in names) {
      final word = _word(n.name);
      if (word == null) continue;
      all[word] = (all[word] ?? 0) + 1;
      if (n.region != null) abroad[word] = (abroad[word] ?? 0) + 1;
    }
    return LikeStyle({
      for (final e in all.entries)
        if (e.value >= 5)
          // `SS:` in front of Spanish channels, in groups that all name
          // other countries: a package, not South Sudan.
          if (LikeKey.regionOf('${e.key}: X') case final code
              when code == null ||
                  (!countries.any((r) => r != null && LikeKey.fits(r, code)) &&
                      (abroad[e.key] ?? 0) * 100 >= e.value * 80))
            e.key
    });
  }
}
