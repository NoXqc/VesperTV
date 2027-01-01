import 'dart:convert';

import '../l10n/l10n.dart';
import 'archive_playback_preferences.dart';
import 'archive_playback_sources.dart';
import 'archive_service.dart';
import 'archive_stream_size.dart';
import 'storage_service.dart';
import 'subtitle_tracks.dart' show languageName;

/// The order of the Media Hub's "Choose a stream" list.
enum ArchiveStreamSort {
  /// As the add-ons sent them.
  source,
  largest,
  smallest,

  /// 4K, 1080p, 720p, the rest; within one, the add-on's order.
  quality;

  String get label => switch (this) {
        ArchiveStreamSort.source => tr('Default'),
        ArchiveStreamSort.largest => tr('Largest first'),
        ArchiveStreamSort.smallest => tr('Smallest first'),
        ArchiveStreamSort.quality => tr('Best quality first'),
      };
}

/// How the viewer last set the "Choose a stream" list: its language and
/// order (a member's request, 2026-12-31: 900 streams and no way to see
/// just the German ones). Nothing here touches what Auto-play picks.
class ArchiveStreamListView {
  const ArchiveStreamListView(
      {this.language, this.sort = ArchiveStreamSort.source});

  /// [several] in place of a code: files that say "Multi" and name none.
  static const several = 'multi';

  /// A language code, '' = every language, null = never set: the Media Hub
  /// playback language, when that is set.
  final String? language;
  final ArchiveStreamSort sort;

  factory ArchiveStreamListView.read(StorageService storage) {
    try {
      final j =
          jsonDecode(storage.getArchiveOptionsJson('stream_list') ?? '{}');
      final language = (j as Map)['language'];
      return ArchiveStreamListView(
          language: language is String ? language : null,
          sort: ArchiveStreamSort.values
                  .where((s) => s.name == j['sort'])
                  .firstOrNull ??
              ArchiveStreamSort.source);
    } catch (_) {
      return const ArchiveStreamListView();
    }
  }

  Future<void> save(StorageService storage) => storage.setArchiveOptionsJson(
      'stream_list',
      jsonEncode({
        if (language != null) 'language': language,
        'sort': sort.name,
      }));

  /// The language to open with ('' = every one).
  String wanted(StorageService storage) =>
      language ?? ArchivePlaybackPreferences.read(storage).language;
}

/// What the list's language filter counts [option] as: the languages its
/// label names, English for an untagged release, [ArchiveStreamListView
/// .several] for one that only says "Multi".
Set<String> archiveStreamListedAs(ArchiveStreamOption option) {
  final found = archiveStreamLanguages(option);
  return found.codes.isNotEmpty
      ? found.codes
      : {found.multi ? ArchiveStreamListView.several : 'en'};
}

/// The languages of [options] with how many streams each has: the most
/// first, "Multi" last.
List<(String, int)> archiveStreamLanguageCounts(
    Iterable<ArchiveStreamOption> options) {
  final counts = <String, int>{};
  for (final o in options) {
    for (final code in archiveStreamListedAs(o)) {
      counts[code] = (counts[code] ?? 0) + 1;
    }
  }
  final several = counts.remove(ArchiveStreamListView.several);
  return [
    ...(counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
        .map((e) => (e.key, e.value)),
    if (several != null) (ArchiveStreamListView.several, several),
  ];
}

String archiveStreamLanguageName(String code) =>
    code == ArchiveStreamListView.several
        ? tr('Several languages')
        : languageName(code);

/// [options] in the order of [sort]; a season pack's size is the season's
/// and one without a size says nothing, so those go last by size.
List<ArchiveStreamOption> archiveStreamsSorted(
    List<ArchiveStreamOption> options, ArchiveStreamSort sort) {
  if (sort == ArchiveStreamSort.source || options.length < 2) return options;
  int key(ArchiveStreamOption o) {
    if (sort == ArchiveStreamSort.quality) {
      return switch (archiveStreamResolution(o)) {
        '4K' => 0,
        '1080p' => 1,
        '720p' => 2,
        _ => 3,
      };
    }
    final bytes = archiveStreamBytes(o);
    if (bytes <= 0) return _noSize;
    if (archiveStreamIsSeasonPack(o)) return _noSize - 1;
    return sort == ArchiveStreamSort.largest ? -bytes : bytes;
  }

  final sorted = [
    for (final (i, o) in options.indexed) (key(o), i, o),
  ]..sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2 - b.$2);
  return [for (final (_, _, o) in sorted) o];
}

/// More than any file has.
const _noSize = 1 << 52;
