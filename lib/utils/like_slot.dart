// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'like_key.dart';

/// The numbered place an event channel is, whatever is on it today and
/// however its provider writes it: `US (ESPN+ 012) | Leafs vs. Habs (…)`,
/// `Leafs vs Habs @ Dec 27 7:00 PM :ESPN+  12`, `- NO EVENT STREAMING - |
/// 8K EXCLUSIVE | US: ESPN+ PPV 12` and `ESPN+ 12: …` are all slot 12 of
/// ESPN+ (Organize like another playlist pairs them by it).
class LikeSlot {
  const LikeSlot(this.service, this.number, this.form, this.region);

  /// `espn+`, `dazn`; '' when only the group says it.
  final String service;
  final int number;

  /// Which way of writing it: two lists that use the same one usually carry
  /// the same event on the same number.
  final int form;

  /// The country it names itself.
  final String? region;

  static const _land = r'(?:\(?([A-Z]{2,3})\)?[\s:|\-]+)?';
  static final _bracket =
      RegExp('^$_land' r'\(([^()\d]*?)\s*(\d{1,4})\)\s*(?:[|:]|$)');
  static final _twoBrackets =
      RegExp('^$_land' r'\([^()]*\)\s*\(([^()]+)\)\s*(\d{1,4})\s*(?:[|:]|$)');
  static final _atEnd = RegExp(
      r'^(?:.*[@].*)?:\s*([A-Za-z][A-Za-z0-9+/ ]{1,24}?)\s+(\d{1,4})\s*$');
  static final _exclusive = RegExp(
      r'\|\s*(?:([A-Z]{2,3}):\s*)?([^|:]+?)\s+PPV\s+(\d{1,4})\s*$',
      caseSensitive: false);
  static final _numbered = RegExp(
      '^$_land' r'([A-Za-z][A-Za-z0-9+/ ]{1,24}?)\s+(\d{1,4})\s*:',
      caseSensitive: false);

  /// `UEFA | 01 - Ajax vs Getafe 8:00 PM`.
  static final _match = RegExp(
      '^$_land'
      r'([A-Za-z][A-Za-z0-9+/ ]{1,24}?)\s*[|\-]\s*(\d{1,3})\b'
      r'.*\bvs?\.?\s',
      caseSensitive: false);

  static LikeSlot? of(String name) {
    final n = name.trim();
    // `24/7: Friends` is a channel.
    if (n.startsWith('24/7') || !n.contains(_digit)) return null;
    for (final (form, exp) in [
      (1, _bracket),
      (2, _twoBrackets),
      (4, _exclusive),
      (5, _numbered),
      (6, _match),
    ]) {
      final m = exp.firstMatch(n);
      if (m == null) continue;
      return LikeSlot(serviceOf(m[2]!), int.parse(m[3]!), form, _region(m[1]));
    }
    final m = _atEnd.firstMatch(n);
    return m == null
        ? null
        : LikeSlot(serviceOf(m[1]!), int.parse(m[2]!), 3, null);
  }

  static final _digit = RegExp(r'\d');

  static String? _region(String? code) =>
      code == null ? null : LikeKey.regionOf('$code: X');

  /// Words around a service's name that don't say which one it is.
  static const _around = {
    'ppv', 'event', 'events', 'sport', 'sports', 'us', 'usa', 'uk', 'ca', //
    'canada', 'mexico', 'live', 'vip', 'hd', 'tv', 'nbc', 'hbo', 'apple',
    'eventos', 'pass', 'the',
  };

  /// The short names lists give them.
  static const _known = {
    'flsp': 'flo', 'flosports': 'flo', 'sn+': 'sportsnet+', //
    'd+': 'discovery+', 'dplus': 'discovery+', 'k+': 'kayo', 'kayo+': 'kayo',
    'tc+': 'tennis', 'ttv': 'tennis', 'trillertv': 'triller',
    'thriller': 'triller', 'fite': 'triller', 'paramount+': 'paramount',
    'peacock+': 'peacock', 'victory': 'victory+', 'vix+': 'vix',
    'f1tv': 'f1', 'formula': 'f1', 'dazn+': 'dazn', 'viaplay+': 'viaplay',
  };

  /// `HBO MAX SPORTS` = `max`, `(FLSP` = `flo`: of a group's title too.
  static String serviceOf(String text) {
    final all = text.toLowerCase().replaceAll(_notWord, ' ').trim().split(_gap);
    final words = [
      for (final w in all)
        if (!_around.contains(w)) _known[w] ?? w
    ];
    return (words.isEmpty ? all : words).join(' ');
  }

  static final _notWord = RegExp(r'[^\p{L}\p{N}+/]+', unicode: true);
  static final _gap = RegExp(r'\s+');
}
