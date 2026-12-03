// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/de.dart';
import 'package:nox_iptv/l10n/el.dart';
import 'package:nox_iptv/l10n/es.dart';
import 'package:nox_iptv/l10n/fr.dart';
import 'package:nox_iptv/l10n/it.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/l10n/pl.dart';
import 'package:nox_iptv/l10n/pt.dart';
import 'package:nox_iptv/l10n/uk.dart';
import 'package:nox_iptv/utils/app_store.dart';

/// App Review rejected Apple TV 921 / 929 (Guideline 2.5.19, 2026-11-24) for
/// torrent / debrid code in the binary. App Store builds leave that code and
/// its texts out (`kAppStoreBinary`): a text that names those services lives
/// in a language's Streams map, which only the other builds read. The CI
/// check on the built app (tools/appstore/check_binary.py) is the real proof;
/// this keeps the maps in order.
final _services = RegExp(
    r'torrent|debrid|torbox|premiumize|usenet|nzb|easynews|stremio|'
    r'strem\.io|aiostreams|cinemeta|infohash|magnet:|youtubei',
    caseSensitive: false);

const _languages = {
  'fr': (kFr, kFrStreams),
  'es': (kEs, kEsStreams),
  'it': (kIt, kItStreams),
  'el': (kEl, kElStreams),
  'de': (kDe, kDeStreams),
  'pl': (kPl, kPlStreams),
  'uk': (kUk, kUkStreams),
  'pt': (kPt, kPtStreams),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('tests run as a build that keeps the add-on code', () {
    expect(kAppStoreBinary, isFalse);
  });

  for (final MapEntry(key: code, value: (main, streams))
      in _languages.entries) {
    test('$code: no text in the main map names a streaming service', () {
      expect([
        for (final e in main.entries)
          if (_services.hasMatch(e.key) || _services.hasMatch(e.value)) e.key
      ], isEmpty,
          reason: 'Put it in k${code[0].toUpperCase()}${code[1]}Streams '
              '(left out of App Store builds).');
    });

    test('$code: the Streams map has the same keys as French, none twice', () {
      expect(streams.keys.toSet(), kFrStreams.keys.toSet());
      expect(streams.keys.where(main.containsKey), isEmpty);
    });
  }

  test('other builds still translate the Streams texts', () async {
    await L10n.apply('fr');
    expect(tr('Torrents only'), kFrStreams['Torrents only']);
    expect(tr('Debrid accounts'), isNot('Debrid accounts'));
    await L10n.apply('de');
    expect(tr('Usenet only'), 'Nur Usenet');
    await L10n.apply('en');
  });
}
