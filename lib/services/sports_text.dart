// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'greek_sports_names.dart' show hasGreek, greekToLatin;

/// Lower-case, accent-free, punctuation as spaces, single-spaced and padded
/// with a space each side — so `' red wings '` matches a whole phrase and
/// never the inside of another word.
String sportsNormalize(String s) {
  // Greek guides and channel names compare in Latin (greek_sports_names).
  if (hasGreek(s)) s = greekToLatin(s);
  final buffer = StringBuffer(' ');
  var lastSpace = true;
  // Code-unit checks, not a RegExp per character: this runs over every
  // channel name (tens of thousands) when the tab opens.
  for (final rune in s.toLowerCase().runes) {
    final isAscii = (rune >= 0x61 && rune <= 0x7a) ||
        (rune >= 0x30 && rune <= 0x39) ||
        rune == 0x2b;
    // An apostrophe joins its word: "Nott'm Forest" = "nottm forest", as
    // ESPN writes it ("nott m" matched neither spelling, LOG-HEATF2).
    if (rune == 0x27 || rune == 0x2019 || rune == 0x02bc) continue;
    String? ch = isAscii ? String.fromCharCode(rune) : null;
    if (ch == null && rune > 0x7f) ch = _foldAccents[String.fromCharCode(rune)];
    if (ch != null) {
      buffer.write(ch);
      lastSpace = false;
    } else if (!lastSpace) {
      buffer.write(' ');
      lastSpace = true;
    }
  }
  if (!lastSpace) buffer.write(' ');
  return buffer.toString();
}

/// A guide-scan term written the way [sportsNormalize] writes a phrase
/// (lower case letters, digits and single spaces): it is looked for as whole
/// words in the folded title. Other terms (team codes "ARS v BOU", Greek
/// stems) are looked for as they are, in the lower-case title.
bool isFoldedSportsTerm(String term) =>
    term.isNotEmpty && sportsNormalize(term).trim() == term;

const Map<String, String> _foldAccents = {
  'à': 'a',
  'á': 'a',
  'â': 'a',
  'ã': 'a',
  'ä': 'a',
  'å': 'a',
  'ç': 'c',
  'è': 'e',
  'é': 'e',
  'ê': 'e',
  'ë': 'e',
  'ì': 'i',
  'í': 'i',
  'î': 'i',
  'ï': 'i',
  'ñ': 'n',
  'ò': 'o',
  'ó': 'o',
  'ô': 'o',
  'õ': 'o',
  'ö': 'o',
  'ø': 'o',
  'ù': 'u',
  'ú': 'u',
  'û': 'u',
  'ü': 'u',
  'ý': 'y',
  'ß': 'ss',
  // Balkan, Turkish and Central European guides (Sport Klub, Arena:
  // "Beşiktaş", "Žalgiris", "Crvena zvezda") — unfolded they split words.
  'č': 'c',
  'ć': 'c',
  'š': 's',
  'ž': 'z',
  'đ': 'd',
  'ş': 's',
  'ğ': 'g',
  'ı': 'i',
  'ł': 'l',
  'ą': 'a',
  'ę': 'e',
  'ń': 'n',
  'ś': 's',
  'ź': 'z',
  'ż': 'z',
  'ő': 'o',
  'ű': 'u',
  'ř': 'r',
  'ě': 'e',
  'ů': 'u',
  'ț': 't',
  'ș': 's',
  'ă': 'a',
};
