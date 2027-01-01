import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/services/archive_playback_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/archive_stream_size.dart';
import 'package:nox_iptv/services/stream_languages.dart';

ArchiveStreamOption _option(String name, String title, {String key = 'a'}) =>
    ArchiveStreamOption(
        source: ArchiveSource(
            manifestUrl: 'https://$key.example/manifest.json', name: key),
        stream: ArchiveStream(
            url: 'https://media.example/${name.hashCode}-${title.hashCode}',
            name: name,
            title: title));

void main() {
  test('reads the languages a label names', () {
    expect(streamLanguagesOf('The.Avengers.2012.2160p.MULTi.TrueHD').multi,
        isTrue);
    expect(streamLanguagesOf('Torrentio 4k 🇷🇺 / 🇺🇦').codes, {'ru', 'uk'});
    expect(streamLanguagesOf('🗣 English | Russian').codes, {'en', 'ru'});
    expect(streamLanguagesOf('Movie.2012.TRUEFRENCH.1080p').codes, {'fr'});
    expect(streamLanguagesOf('Movie.2012.iTA.ENG.1080p').codes, {'it', 'en'});
    // Subtitles aren't audio.
    expect(streamLanguagesOf('Movie.2012.VOSTFR.1080p').codes, isEmpty);
    expect(streamLanguagesOf('Movie 1080p Multi Subs').multi, isFalse);
    expect(streamLanguagesOf('Movie 1080p Eng Subs').codes, isEmpty);
    // Ordinary words and titles aren't languages.
    expect(streamLanguagesOf('La Vie en Rose 2007 1080p').codes, isEmpty);
    expect(streamLanguagesOf('It 2017 1080p de luxe').codes, isEmpty);
  });

  test('an add-on\'s subtitle list is not the audio (LOG-76F38R)', () {
    // Auto-play for a viewer who asked for German took this one.
    const english = 'BluRay AVC\n57.4 GB\n//Lang🌎 English//Subs📝 English | '
        'French | Portuguese (Brazil) | Estonian | German | Italian\n'
        '📁 Movie.1994.2160p.BluRay.x264.SDR.mkv';
    expect(streamLanguagesOf(english).codes, {'en'});
    expect(streamLanguageFit(english, 'de'), 0);
    for (final label in [
      '🌎 English | French📝 English | German',
      '🗣️ 🇬🇧 / 🇫🇷📝 🇬🇧 / 🇩🇪\n📦 20 GB',
      'Languages: English, French | Subtitles: English, German\nSize: 2 GB',
      '🇬🇧 / 🇫🇷 Subs / 🇬🇧 / 🇩🇪',
      '✓ ᴇɴ · ғʀ(ᴇɴ · ᴅᴇ)',
      '🌐 EN | FR\n💬 DE',
    ]) {
      expect(streamLanguagesOf(label).codes, {'en', 'fr'}, reason: label);
    }
    // Only subtitles named: nothing said about the audio.
    expect(
        streamLanguagesOf('📝 English | German\nMovie.2012.1080p.mkv').codes,
        isEmpty);
    // What isn't a list stays.
    expect(streamLanguagesOf('Eng Subs | German | 1080p').codes, {'de'});
    expect(streamLanguagesOf('📝 Movie German 1080p').codes, {'de'});
    expect(streamLanguagesOf('Movie.Eng.Subs.German.DL.1080p').codes, {'de'});
    expect(streamLanguagesOf('Subs: English | Audio: German').codes, {'de'});
  });

  test('the add-on\'s own language list goes before the file name', () {
    // The German disc, without German sound.
    expect(
        streamLanguagesOf('//Lang🌎 English | Russian\n'
                '📁 Movie.1994.GER.BluRay.x264.mkv')
            .codes,
        {'en', 'ru'});
    // It names none: the file's name says it.
    final dual = streamLanguagesOf(
        '//Lang🌎 Dual Audio\n📁 Movie German BDRip Dual Audio');
    expect(dual.codes, {'de'});
    expect(dual.multi, isTrue);
  });

  test('languages as codes, only where they can be nothing else', () {
    expect(streamLanguagesOf('🌎 EN | DE').codes, {'en', 'de'});
    expect(streamLanguagesOf('Audio: DE').codes, {'de'});
    expect(streamLanguagesOf('1080p WEB-DL · EN · PT-BR').codes, isEmpty,
        reason: 'DL is no language');
    expect(streamLanguagesOf('2160p\nEN / DE / IT\n20 GB').codes,
        {'en', 'de', 'it'});
    expect(streamLanguagesOf('✓ ᴅᴇ').codes, {'de'});
    expect(streamLanguagesOf('DV | HDR10 · DD | AAC').codes, isEmpty);
    expect(streamLanguagesOf('It 2017 DE LUXE | IT').codes, isEmpty);
    // Languages the app has no translation for aren't "untagged", so English.
    expect(streamLanguageFit('🌎 Bulgarian', 'en'), 0);
  });

  test('fit: only the language > among others > unknown > only others', () {
    expect(streamLanguageFit('Movie 2160p Remux', 'en'), 3,
        reason: 'untagged releases are English');
    expect(streamLanguageFit('Movie 2160p English', 'en'), 3);
    expect(streamLanguageFit('Movie 🇬🇧 / 🇺🇦', 'en'), 2);
    expect(streamLanguageFit('Movie MULTi', 'en'), 2);
    expect(streamLanguageFit('Movie MULTi 🇷🇺', 'en'), 1);
    expect(streamLanguageFit('Movie 🇷🇺 / 🇺🇦', 'en'), 0);
    expect(streamLanguageFit('Movie 1080p', 'fr'), 1);
    expect(streamLanguageFit('Movie TRUEFRENCH', 'fr'), 3);
    expect(streamLanguageFit('Movie 🇬🇧', 'fr'), 0);
  });

  group('ranking', () {
    final dub = _option(
        'Torrentio\n4k DV', 'Avengers 2160p Remux 🇷🇺 / 🇺🇦 💾 80 GB');
    final english =
        _option('Torrentio\n4k DV', 'Avengers 2160p Remux 💾 70 GB');
    final hd = _option('Torrentio\n1080p', 'Avengers 1080p BluRay 💾 12 GB');

    test('the viewer\'s audio language puts a dub last', () {
      const prefs = ArchivePlaybackPreferences(audioLanguage: 'en');
      expect(prefs.ranked([dub, hd, english]), [english, hd, dub]);
      expect(
          prefs.bestLanguage(prefs.ranked([dub, hd, english])), [english, hd]);
    });

    test('a file with English among other languages counts as English', () {
      // The Batman (owner, 2026-11-09): the largest file with English
      // audio, not the largest English-only one.
      final multi = _option('Torrentio\n4k DV',
          'Avengers 2160p Remux 🗣 English | Russian | Ukrainian 💾 77.3 GB');
      const prefs = ArchivePlaybackPreferences(audioLanguage: 'en');
      final best = prefs.bestLanguage(prefs.ranked([english, dub, multi]));
      expect(best, [english, multi]);
      expect(largestArchiveStream(best), multi);
      const filtered = ArchivePlaybackPreferences(language: 'en');
      expect(filtered.ranked([dub, multi, english]), [multi, english]);
    });

    test('a file that names the language goes before a bigger "Multi"', () {
      final multi = _option('4K', 'Avengers 2160p MULTi 💾 90 GB');
      final german = _option('4K', '🌎 English | German\n2160p 💾 30 GB');
      final hdGerman = _option('HD', '🌎 German\n1080p 💾 12 GB');
      final subs = _option('4K', '🌎 English📝 German\n2160p 💾 95 GB');
      const prefs = ArchivePlaybackPreferences(language: 'de');
      final ranked = prefs.ranked([subs, multi, hdGerman, german]);
      expect(ranked, [german, hdGerman, multi]);
      expect(largestArchiveStream(prefs.bestLanguage(ranked)), german);
      // Only a "Multi": still better than nothing.
      expect(prefs.ranked([subs, multi]), [multi]);
      // English is in nearly every one, and untagged files are English.
      const english = ArchivePlaybackPreferences(language: 'en');
      expect(largestArchiveStream(english.bestLanguage(
          english.ranked([multi, dub, _option('4K', 'Avengers 80 GB')]))),
          multi);
    });

    test('with no language set, the app language only demotes dubs', () {
      const prefs = ArchivePlaybackPreferences(appLanguage: 'en');
      expect(prefs.ranked([dub, hd, english]), [english, hd, dub]);
      const french = ArchivePlaybackPreferences(appLanguage: 'fr');
      // Untagged isn't French, but isn't "only another language" either.
      expect(french.ranked([hd, english]), [english, hd]);
    });

    test('Media Hub language leaves out streams that do not fit', () {
      const prefs = ArchivePlaybackPreferences(language: 'en');
      expect(prefs.ranked([dub, hd, english]), [english, hd]);
      expect(prefs.ranked([dub]), isEmpty);
      expect(prefs.ranked([dub], strict: false), [dub]);
    });

    test('no language at all keeps the old order', () {
      const prefs = ArchivePlaybackPreferences();
      expect(prefs.ranked([dub, hd, english]), [dub, english, hd]);
    });
  });
}
