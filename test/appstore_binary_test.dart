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

/// The texts allowed in the Streams maps: the ones that name a torrent /
/// debrid / usenet / add-on service (App Store builds never read those
/// maps). Any other text there is English on iPhone / Apple TV: 46 of
/// them were (Dispatcharr DVR, the guide-update pill, Play on TV),
/// appended at a file's end, which is inside the Streams map.
const _streamsAllowed = {
  'Catalogs from Cinemeta',
  'Posters and episode details may still use Cinemeta when this is off.',
  'The Media Hub tab shows films and series from sources you add here. Any source that follows the catalog/stream add-on format works; a source that only offers streams by IMDb id gets its posters and episodes from Cinemeta. Only direct video links are played; torrent links are ignored.',
  'Debrid accounts',
  'To watch with your Real-Debrid or TorBox account, add a Media Hub source that uses it, such as Torrentio or AIOStreams set up with your debrid key. Its movies and shows then appear in the Media Hub.',
  'Optional. Some debrid sources answer Play with a short "being downloaded" video while your account fetches the title. With your key here, VesperTV asks your account directly and puts a "Ready" tag on the poster as soon as the title is there. Without a key it still works: VesperTV asks the source again every minute.',
  'Real-Debrid: real-debrid.com/apitoken. TorBox: torbox.app/settings (API key). Kept in VesperTV and only used to read your downloads list.',
  'Real-Debrid API token',
  'TorBox API key',
  'Check your source or debrid account (plan limits, active downloads), or pick another stream.',
  'Import from Stremio',
  'Couldn\'t reach Stremio. Check your internet connection.',
  'Couldn\'t read your Stremio add-ons. Try again.',
  'Copy the add-ons from your Stremio account. Nothing is changed on your Stremio account.',
  'Then sign in to Stremio there. This page continues on its own.',
  'Your Stremio account has no add-ons VesperTV can copy.',
  'Your Stremio add-ons. Untick any you don\'t want.',
  'Show Cinemeta catalog',
  'Show the default Popular, New and Featured rows and Cinemeta search results. Turn off to browse only your own catalogs. Posters and episode details may still use Cinemeta.',
  'A link, Stremio, a media server or Trakt / Simkl',
  'By luckynumb3rs (stremio-perfect-setup). Its tiles show once your AIOMetadata has the same catalogs.',
  'Torrents only',
  'Only torrent links were found, and {app} can\'t play torrents. Turn on a debrid service (Real-Debrid, TorBox…) in the add-on\'s settings so it sends direct links.',
  'Usenet only',
  'Only usenet streams were found, and {app} plays usenet on Android only for now. Here, set the add-on to a usenet service that sends links (TorBox, Easynews, NzbDAV…).',
  'Opening the usenet file…',
  'New digital releases of movies and shows in the Media Hub, with any add-on that plays IMDb titles. Works with or without Cinemeta\'s catalog.',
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

    test('$code: the Streams map holds only the service texts', () {
      expect([
        for (final k in streams.keys)
          if (!_streamsAllowed.contains(k)) k
      ], isEmpty,
          reason: 'Only texts naming a torrent / debrid / add-on service go '
              'in k${code[0].toUpperCase()}${code[1]}Streams (App Store builds '
              'never read it); add new texts to the main map, before the '
              'Streams map, not at the end of the file.');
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
