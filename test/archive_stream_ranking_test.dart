import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/services/archive_playback_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';

/// A stream that counts how often its label is read.
class _Counted extends ArchiveStreamOption {
  _Counted({required super.source, required super.stream});
  int reads = 0;
  @override
  ArchiveStream get stream {
    reads++;
    return super.stream;
  }
}

/// [ArchivePlaybackPreferences.ranked] as it was with every value read inside
/// the comparator: what the kept values must give too.
List<ArchiveStreamOption> _reference(
    ArchivePlaybackPreferences p, List<ArchiveStreamOption> options,
    {bool strict = true}) {
  int height(ArchiveStreamOption o) => ArchivePlaybackPreferences.height(o);
  final result = strict
      ? options
          .where((o) =>
              p.accepts(o) &&
              (p.maxHeight == 0 || height(o) > 0) &&
              (p.language.isEmpty || p.languageTier(o) >= 2))
          .toList()
      : options.toList();
  result.sort((a, b) {
    final fit = p.languageTier(b).compareTo(p.languageTier(a));
    if (fit != 0) return fit;
    final source = (b.source.key == p.sourceKey ? 1 : 0)
        .compareTo(a.source.key == p.sourceKey ? 1 : 0);
    if (source != 0) return source;
    final quality = height(b).compareTo(height(a));
    if (quality != 0) return quality;
    return options.indexOf(a).compareTo(options.indexOf(b));
  });
  return result;
}

void main() {
  const sources = [
    ArchiveSource(manifestUrl: 'https://a.example/manifest.json', name: 'A'),
    ArchiveSource(manifestUrl: 'https://b.example/manifest.json', name: 'B'),
    ArchiveSource(manifestUrl: 'https://c.example/manifest.json', name: 'C'),
  ];
  const sizes = ['2160p', '4K', '1080p', '720p', '480p', ''];
  const ranges = ['', 'HDR', 'HDR10+', 'DV', 'HLG', 'SDR'];
  const languages = [
    '',
    'English',
    'MULTi',
    '🇷🇺 / 🇺🇦',
    'TRUEFRENCH',
    '🇬🇧 / 🇮🇹'
  ];

  List<_Counted> streams(int n, Random random) {
    T pick<T>(List<T> of) => of[random.nextInt(of.length)];
    return [
      for (var i = 0; i < n; i++)
        _Counted(
            source: pick(sources),
            stream: ArchiveStream(
                url: 'https://media.example/$i',
                name: 'Add-on ${pick(sizes)}',
                title: 'Movie.2012 ${pick(ranges)} ${pick(languages)}')),
    ];
  }

  test('the order is the one the comparator gave, for every choice', () {
    final random = Random(7);
    final choices = [
      const ArchivePlaybackPreferences(),
      const ArchivePlaybackPreferences(audioLanguage: 'en'),
      const ArchivePlaybackPreferences(appLanguage: 'fr'),
      const ArchivePlaybackPreferences(language: 'en', maxHeight: 1080),
      const ArchivePlaybackPreferences(language: 'fr'),
      const ArchivePlaybackPreferences(avoidHdr: true),
      const ArchivePlaybackPreferences(maxHeight: 720, avoidHdr: true),
      ArchivePlaybackPreferences(sourceKey: sources[1].key),
      ArchivePlaybackPreferences(
          sourceKey: sources[2].key, audioLanguage: 'it', maxHeight: 2160),
    ];
    for (final n in [0, 1, 2, 30, 120]) {
      final options = streams(n, random);
      for (final p in choices) {
        for (final strict in [true, false]) {
          expect(p.ranked(options, strict: strict),
              _reference(p, options, strict: strict),
              reason: '$n streams, strict $strict, choice '
                  '${choices.indexOf(p)}');
        }
      }
    }
  });

  test('a longer list reads each stream no more often', () {
    int most(int n) {
      final options = streams(n, Random(3));
      const ArchivePlaybackPreferences(audioLanguage: 'en').ranked(options);
      return options.map((o) => o.reads).reduce(max);
    }

    expect(most(200), most(2));
  });
}
