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

/// V-Musik never names where its music comes from on Apple (owner: "We never
/// mention YouTube"), and there is no Spotify import there.
final _musicServices = RegExp(r'youtube|spotify', caseSensitive: false);

/// The trailers' player on iPhone is YouTube's embedded one, and says so.
const _trailerTexts = {
  'YouTube playback needs Android System WebView or Microsoft Edge WebView2.',
  'YouTube could not play this video ({code}).',
  'Open in YouTube',
};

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
/// debrid / usenet / add-on service, YouTube or Spotify (App Store builds
/// never read those maps). Any other text there is English on iPhone / Apple TV: 46 of
/// them were (Dispatcharr DVR, the guide-update pill, Play on TV),
/// appended at a file's end, which is inside the Streams map.
const _streamsAllowed = {
  // Transfer > Customize: names debrid keys (Apple has its own text).
  "Trakt & Simkl, debrid and TMDB keys, Vesper AI's key, the Dispatcharr and Tuliprox sign-ins, the network folder's login and your supporter code.",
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
  // V-Musik's account and import, and Android-only YouTube texts.
  'On Fire TV sticks, a trailer that needs YouTube\'s own player plays full screen.',
  'On: {app} can learn buttons like TV, YouTube or Prime. They keep their usual job outside {app}.',
  'Off: to use buttons like TV, YouTube or Prime, turn on "{name}" in Android\'s Accessibility settings.',
  'To use buttons like TV, YouTube or Prime, add the free "{name}" add-on, a small separate app. Press OK to download and install it.',
  'YouTube won\'t play trailers on this connection: it asks to confirm you\'re not a bot. Using a VPN? Try another server, or turn it off.',
  'Import from Spotify',
  'A public Spotify playlist or album: its songs are found on YouTube Music and saved as your playlist.',
  'Spotify link',
  'Spotify playlist or album link',
  'That isn\'t a Spotify playlist or album link.',
  'Couldn\'t read that Spotify link. Is the playlist public?',
  'Turns loud songs down to YouTube Music\'s level.',
  'From YouTube Music.',
  'YouTube Music didn\'t answer. Check the connection and try again.',
  'YouTube Music didn\'t answer. Try again.',
  'The music service is refusing this network: it asks to confirm you\'re not a bot. Try another network, like your phone\'s hotspot or a VPN. Already on a VPN? Try another server.',
  'Removes the V-Musik tab (music from YouTube Music).',
  'Spotify shows a playlist\'s first 100 songs: the rest weren\'t imported.',
  'Signed out of YouTube Music on this device.',
  'YouTube Music account',
  'Signed in to YouTube Music',
  'Add songs played here to my YouTube history',
  'YouTube Music\'s own Quick picks then learn from what you play in V-Musik.',
  'YouTube Music signed this device out. Sign in again to see your own music.',
  'Optional: sign in to see your own Quick picks and mixes, liked songs, playlists, albums and artists from YouTube Music.',
  'Checking with YouTube Music…',
  'Sign in to YouTube Music for {tv}',
  'Link YouTube Music on {tv}',
  'Your YouTube Music playlists',
  'Your YouTube Music albums',
  'Artists you follow on YouTube Music',
  'YouTube Music account, bars, sound',
  'Your whole library, one playlist, or through YouTube Music',
  'Importing from Spotify: {n} of {total}',
  'Your whole Spotify library',
  'Liked Songs, every playlist, saved albums and artists, from Spotify\'s own data download.',
  'Through your YouTube Music account',
  'A transfer service copies Spotify to YouTube Music; sign in here and it shows in Library.',
  'That isn\'t Spotify\'s data download. Pick the ZIP from Spotify\'s email.',
  'V-Musik finds every song on YouTube Music and fills your Library: Liked Songs, playlists, saved albums and artists. Nothing is sent to VesperTV, and no Spotify sign-in is needed.',
  '1. Ask Spotify for your data',
  'On spotify.com: Account > Privacy > Download your data. Tick Account data and ask for it. Spotify emails you a link when it\'s ready; it can take a few days.',
  'Spotify\'s privacy page',
  'Scan this with your phone, on the same Wi-Fi, and pick the ZIP from Spotify\'s email.',
  'The ZIP from Spotify\'s email (my_spotify_data.zip), or the JSON files inside it.',
  'Start my Quick picks from what I played on Spotify',
  'Also add them to my YouTube Music account',
  'Liked Songs and playlists, so the YouTube Music app has them too.',
  'Each song is looked up on YouTube Music, so a big library takes a while ({n} songs). You can leave this page: it carries on while VesperTV is open.',
  'Finding your songs on YouTube Music: {n} of {total}',
  'Adding to your YouTube Music account: {n} of {total}',
  '{found} of {total} songs found on YouTube Music.',
  'Your Quick picks start from what you played on Spotify.',
  'On your YouTube Music account: {liked} liked songs, {playlists} playlists.',
  'YouTube Music stopped answering part way. Import the same file again later: only what\'s missing is added.',
  'Not found on YouTube Music ({n})',
  '1. Copy Spotify to YouTube Music',
  'A transfer service such as TuneMyMusic or Soundiiz copies your Spotify playlists and liked songs to your YouTube Music account. Do it on your phone or computer. Their free plans copy a limited number of songs.',
  '2. Sign in to YouTube Music here',
  'Your YouTube Music playlists, albums and artists show in Library, with Liked Music among the playlists.',
  'Send your Spotify data to {tv}',
  'Pick the ZIP from Spotify\'s email (my_spotify_data.zip), or the JSON files inside it.',
  'Signed out by YouTube Music: sign in again',
  'V-Musik downloads no songs: they play from YouTube Music.',
  // Setup walkthrough (The Senate): Media Hub's add-on lines, V-Musik's.
  'Add-ons, by their link (it ends with manifest.json). Several links at once work too.',
  'Import from Stremio: sign in once, then pick your add-ons.',
  'V-Musik is the music tab. Sign in for your own quick picks, playlists and library, or bring your Spotify playlists. Both are optional and stay in V-Musik settings.',
  // Android's V-Musik walkthrough page (owner, 2026-12-12).
  'V-Musik is the music tab. Connect your YouTube Music account to bring in your quick picks, playlists, likes and library, or import your Spotify playlists. Both are optional and stay in V-Musik settings.',
  'Connect YouTube Music',
};

/// Another platform's name in what an iPhone or an Apple TV shows is a
/// rejection (App Review 2.3.10). These name one and were looked at: none
/// shows on Apple (an Android row, or it has its own words there). A new one
/// that can show there gets neutral words behind `appStoreBuild`
/// (`ManageDeviceScreen`); one that can't is added here.
final _platforms = RegExp(r'Android|Fire TV|Google TV|Google Play|Projectivy|'
    r'\bAPK\b|Downloader|NVIDIA|Homatics|Formuler');
const _notOnApple = {
  'A Fire TV can stop answering while it sleeps, so phones and Apple TVs may lose the V-Musik server until it wakes up.',
  'A live channel keeps playing behind {tab}, Settings and Search. Some Fire TV sticks keep showing its picture on top of those pages. Turn this on if that happens: the sound keeps going, only the picture is hidden until you go back. Updating the device\'s software (Fire TV: Settings > My Fire TV > About > Check for Updates) may fix it too.',
  'Android doesn\'t tell a sleeping app that the box woke up. The free "{name}" add-on can: it opens {app} when the box wakes up or starts. Install it, then turn it on in Android\'s Accessibility settings.',
  'Android needs one-time permission for VesperTV to install an update it downloaded. The next screen is Android\'s own settings — turn the toggle on, then come back here and press Install again.',
  'Android asks once if VesperTV may open photos and videos. Nothing on the drive is changed.',
  'Android opens VesperTV\'s page: under Permissions, allow photos and videos (or files), then come back.',
  'Android will ask you to confirm the install — that\'s normal, not every app can skip it.',
  'Android\'s picture in picture',
  'Continue watching and your Watch list in the launcher\'s Watch Next row, plus a row of your favourite channels. For Android TV launchers such as Projectivy.',
  'Fixes for the picture on some Fire TV sticks',
  'For Android TV boxes and Fire TV only.',
  'For green flashes on the picture while the guide or a menu is over it (NVIDIA Shield). Unlike Compatibility video it keeps HDR. Applies from the next channel. If the guide or menus disappear behind the video, turn it off.',
  'How the player\'s PiP plays over other apps. Automatic: VesperTV\'s own window when the box allows Display over other apps, else Android\'s picture in picture. Google TV\'s home screen hides VesperTV\'s window: pick Android\'s picture in picture there.',
  'If Android says it is a restricted setting',
  'If nothing happens, your TV keeps that button for its own assistant (Fire TV always does). Use Talk to Vesper, the mic in Search, or your phone.',
  'It needs this version of VesperTV there, on an Android TV box or Fire TV.',
  'Letters, numbers and symbols. Fire TV gives apps no voice typing: for the remote\'s microphone, keep the TV keyboard',
  'On some Android TV boxes the remote\'s assistant button can open Vesper even outside VesperTV. From a computer with ADB connected to the box, run:',
  'Opening this link on an Android device with VesperTV plays this channel. Use it in a remote or automation app.',
  'PiP keeps the picture in a corner over your other apps, which Android only allows once VesperTV has "Display over other apps": turn it on for VesperTV on the next page, then press PiP again.',
  'For a box that shows people blue or purple in Multiview or trailers, or flashes blue when you change channels (seen on a Fire TV Stick 4K Max). Applies from the next video. Leave it off if the colours look right.',
  'Plays the picture the way native TV apps do, for HDR that looks washed out or green flashes under the guide (Fire TV Cube, NVIDIA Shield). Restart the app after changing it. If the picture is missing, in the wrong place or menus look wrong, turn it off and send us a log.',
  'Recording scheduled. Android may delay the start without exact alarm access.',
  'Scan this with an Android phone that has VesperTV, on the same Wi-Fi as this TV. Sign in to Google there: the sign-in comes straight here.',
  'The TV\'s own search finds your channels, movies and shows and opens them in VesperTV. Hidden channels and groups, groups locked with the PIN and adult groups never show there. Android TV home screens only: Google TV and Fire TV search only their partners\' apps.',
  'The app that opens streams with Open in external player (hold OK on a channel, movie or episode): one on this device that opens video links (install VLC, MX Player... to see it here), or Ask each time for Android\'s list. Once one is chosen, the player\'s options row has an External player button.',
  'The update to {version} didn\'t install: this device still has the version above. Try again; if it fails again, free some storage or install it with the Downloader app.',
  'This box hides Android\'s Display over other apps page. The free "{name}" add-on opens {app} instead: Settings > Backup & devices > Remote buttons.',
  'To open by itself after a restart, Android needs {app} allowed to display over other apps: turn it on for {app} on the next screen. The free remote buttons add-on can open it instead.',
  'To undo it, pick your assistant again in the TV\'s settings (Apps > Default apps > Assistant), or run: adb shell settings delete secure assistant. Google TV and Fire TV may ignore it.',
  'Turn on "{name}" in Android\'s Accessibility settings. If Android says it is a restricted setting, allow restricted settings in its App info first. Remote buttons has both.',
  'Turn this on if the picture shows twice, in the wrong size or as coloured stripes (older Fire TV sticks). Applies from the next channel. On by default on Android 7 and older.',
  'VLC: to keep your place, VLC needs storage access (Android Settings > Apps > VLC > Permissions). No sound? Turn on Digital audio output (passthrough) in VLC\'s Settings > Audio.',
  'VesperTV couldn\'t see where VLC stopped. To keep your place, allow VLC\'s storage access (Android Settings > Apps > VLC > Permissions).',
  'VesperTV may not use the microphone. Allow it in Android Settings > Apps > VesperTV, or type instead.',
  'Wake the rear screen to change the song without unlocking the phone. Android must allow "Display over other apps" for VesperTV.',
  'YouTube playback needs Android System WebView or Microsoft Edge WebView2.',
  '{device} needs this version of VesperTV, on an Android TV box or Fire TV.',
};

void main() {
  test('a text naming another platform was looked at for Apple', () {
    expect({
      for (final k in kFr.keys)
        if (_platforms.hasMatch(k)) k
    }, _notOnApple);
  });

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

    test('$code: only the trailer player names YouTube in the main map', () {
      expect([
        for (final e in main.entries)
          if (!_trailerTexts.contains(e.key) &&
              (_musicServices.hasMatch(e.key) ||
                  _musicServices.hasMatch(e.value)))
            e.key
      ], isEmpty,
          reason: 'Put it in k${code[0].toUpperCase()}${code[1]}Streams and '
              'show it behind kAppStoreBinary.');
    });

    test('$code: the Streams map holds only the service texts', () {
      expect([
        for (final k in streams.keys)
          if (!_streamsAllowed.contains(k)) k
      ], isEmpty,
          reason: 'Only texts naming a torrent / debrid / add-on service, '
              'YouTube or Spotify go in k${code[0].toUpperCase()}${code[1]}Streams (App Store builds '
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
