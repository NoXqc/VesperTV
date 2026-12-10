import 'channel.dart';

/// A `group-title` from the M3U playlist together with the channels that
/// belong to it. Computed on demand from the flat channel list — never
/// persisted directly, so it carries no JSON serialization.
class M3uGroup {
  M3uGroup({
    required this.title,
    required this.playlistId,
    required this.channels,
    this.isHidden = false,
    this.type = 'tv',
    this.label,
  });

  final String title;

  /// Which playlist this group belongs to — see `Channel.playlistId`'s
  /// doc comment. Group identity (hidden/favorited-group prefs, Group
  /// Management's own lookups) is now `(playlistId, title)`, not just
  /// `title` alone, since two different providers can easily have a
  /// same-named category (e.g. both have "Sports").
  final String playlistId;
  final List<Channel> channels;
  final bool isHidden;

  /// The tab it is on: 'tv', 'vod' (Movies) or 'series' (TV Shows). Hides
  /// and renames of Movies / TV Shows categories are per tab: a Movies
  /// "Bollywood" and a TV Shows "Bollywood" are two groups.
  final String type;

  /// A Movies / TV Shows category renamed by the viewer (hold OK > Rename…,
  /// the playlist editor): the name shown. Everything else (hidden, order,
  /// star, colour, PIN lock, its titles) stays keyed by [title], the
  /// provider's name. Null = the provider's name. Live groups are renamed
  /// in [title] itself (`PlaylistEdits.groupNames`).
  final String? label;

  /// What the groups column and the rows show.
  String get shownTitle => label ?? title;
}
