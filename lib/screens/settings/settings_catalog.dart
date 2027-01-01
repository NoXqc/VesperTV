import 'appearance_pictures.dart';
import 'guide_font_screen.dart';
import 'poster_look_screen.dart';
import 'theme_light_screen.dart';
import '../../utils/home_page_look.dart';
import '../../utils/hub_look.dart';
import '../../utils/looks.dart';
import '../../utils/on_demand_look.dart';
import '../../widgets/app_zoom.dart';
import '../../utils/page_opening.dart';
import '../../utils/phone_layout.dart';
import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/music/music_player.dart';
import '../music/music_settings_screen.dart';
import '../../l10n/l10n.dart';
import 'wireguard_screen.dart';
import '../../services/tv_pip.dart';
import '../../services/playlist_wireguard.dart';
import '../../models/playlist_profile.dart';
import '../../models/title_info.dart';
import '../../services/aether/player_engine.dart';
import '../../services/sports_helper.dart';
import '../../services/sports_service.dart';
import '../../services/app_preferences.dart';
import '../../services/archive_playback_preferences.dart';
import '../../services/archive_service.dart';
import '../../services/audio_delay.dart';
import '../../services/backup_service.dart';
import '../../services/content_updates.dart';
import '../../services/desktop_mini_player.dart';
import '../../services/desktop_recorder.dart' show DesktopRecorder;
import '../../services/desktop_stream_setup.dart';
import '../../services/desktop_timeshift.dart' show copyLimitGb;
import '../../services/device_defaults.dart';
import '../../services/external_player.dart';
import '../../services/for_you.dart';
import '../../services/for_you_viewer.dart';
import '../../services/launcher_channels.dart';
import '../../services/launcher_search.dart';
import '../../services/playback_service.dart';
import '../../services/cloud_sync_service.dart';
import '../../services/app_restart.dart';
import '../../services/device_memory_service.dart';
import '../../services/viewer_profile_service.dart';
import '../../services/manage/manage_host.dart';
import '../../services/play_on_tv/play_on_tv.dart';
import '../../services/playlist_manager.dart';
import '../../services/family_photos/family_photo_settings.dart';
import '../../widgets/top_notice_overlay.dart';
import '../../services/home_rows.dart';
import '../../services/screen_saver_settings.dart';
import '../family_photos/family_photo_settings_screen.dart';
import '../family_photos/screen_saver_items.dart';
import '../../services/recording_service.dart';
import '../../services/tuliprox.dart';
import '../../services/dispatcharr.dart';
import '../../services/apple_tv_remote.dart';
import '../../services/auto_start.dart';
import '../../widgets/archive_playback_settings.dart';
import '../../widgets/settings_scaffold.dart';
import '../../services/remote_buttons.dart';
import '../../services/storage_service.dart';
import '../../services/supporters_lounge.dart';
import '../../services/subtitle_tracks.dart';
import '../../services/title_link.dart';
import '../../services/vod_buffering.dart';
import '../../services/faster_downloads.dart';
import '../../widgets/mode_button.dart';
import '../../services/live_timeshift.dart';
import '../../utils/seek_step.dart';
import '../../utils/skip_step.dart';
import '../../utils/seek_keys.dart';
import '../../utils/subtitle_style.dart';
import '../../utils/app_store.dart';
import '../../utils/constants.dart';
import '../../utils/data_overlay_options.dart';
import '../../utils/desktop_platform.dart';
import '../../utils/group_colors.dart';
import '../../widgets/audio_delay_adjuster.dart';
import '../../widgets/goal_overlay_probe_settings.dart';
import '../../widgets/goals_alert_overlay.dart';
import '../../widgets/live_buffer_picker.dart';
import '../../widgets/download_sheet.dart';
import '../../widgets/live_resume_hint.dart';
import '../../widgets/phone_pill_bar.dart';
import '../../utils/time_format.dart';
import '../../utils/theme_light.dart';
import '../../services/vesper_ai/vesper_ai.dart';
import '../../services/vesper_ai/voice_key.dart';
import '../../services/youtube_streams.dart';
import '../vesper_ai/phone_mic_sheet.dart';
import 'addons_screen.dart';
import 'archive_posters_screen.dart';
import 'stream_badges_screen.dart';
import 'my_live_styles_screen.dart';
import 'archive_sources_screen.dart';
import 'backup_screen.dart';
import 'check_updates_screen.dart';
import 'release_notes_screen.dart';
import 'community_screen.dart';
import 'dispatcharr_screen.dart';
import 'tuliprox_screen.dart';
import 'debrid_settings_screen.dart';
import 'epg_settings_screen.dart';
import 'home_wallpaper_screen.dart';
import 'network_folder_screen.dart';
import 'playlist_editor_screen.dart';
import 'playlist_manager_screen.dart';
import 'profiles_screen.dart';
import 'add_playlist_screen.dart';
import 'remote_buttons_screen.dart';
import 'remote_tips_screen.dart';
import 'send_log_screen.dart';
import 'remote_assist_screen.dart';
import '../../services/remote_assist/assist_host.dart';
import '../remote_assist/assist_helper_screen.dart';
import 'reset_app_screen.dart';
import 'speed_test_screen.dart';
import 'storage_screen.dart';
import 'sports_country_settings_screen.dart';
import 'support_screen.dart';
import 'supporters_lounge_screen.dart';
import 'sync_screen.dart';
import 'sync/map/sync_map_screen.dart';
import 'sync/sync_how_it_works.dart';
import 'tmdb_settings_screen.dart';
import 'trackers_screen.dart';
import 'transfer_screen.dart';
import 'vesper_ai_pages.dart';
import '../walkthrough/steps/look_pictures.dart';
import '../walkthrough/steps/look_steps.dart' show TabsLayout, TabsPicture;
import '../walkthrough/walkthrough_screen.dart';
import '../vesper_remote/vesper_remote_screen.dart';
import '../vesper_remote/web_remote_qr_screen.dart';
import '../../services/news/news_service.dart';
import '../../services/web_manage/web_manage_host.dart';
import '../news/news_settings_category.dart';
import '../../services/app_purchase.dart';
import '../../services/update_reminder.dart';
import '../purchase/paywall_screen.dart';
import '../../services/stream_dashboard/stream_dashboard.dart';
import '../../widgets/stream_dashboard_qr.dart';

/// One row of a Settings category. [title] stays short, [subtitle] is one
/// line at most, and [help] (the full explanation) shows under the list
/// while the row has focus (owner, 2026-11-10: Settings that a newcomer
/// can read at a glance).
sealed class SettingsItem {
  const SettingsItem(
      {required this.id,
      required this.icon,
      required this.title,
      this.subtitle,
      this.help,
      this.keywords,
      this.indent = false});

  /// Extra words Settings search matches (a row that opens a page named
  /// differently from itself).
  final String? keywords;

  /// Belongs to the row above it.
  final bool indent;

  /// Stable, for tests and (later) search.
  final String id;
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? help;
}

/// Opens its own page: a real tool (playlists, profiles, guide matching).
class SettingsLink extends SettingsItem {
  const SettingsLink(
      {required super.id,
      required super.icon,
      required super.title,
      super.subtitle,
      super.help,
      super.keywords,
      super.indent,
      required this.page,
      this.value,
      this.floating = false});

  final WidgetBuilder page;
  final String? value;

  /// A short page (a form, a QR code): a glass panel over Settings on a TV
  /// box or computer instead of a page of its own ([openSettingsPage]).
  final bool floating;
}

/// An on/off setting: OK flips it in place.
class SettingsToggle extends SettingsItem {
  const SettingsToggle(
      {required super.id,
      required super.icon,
      required super.title,
      super.subtitle,
      super.help,
      super.keywords,
      super.indent,
      required this.value,
      required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;
}

class SettingsOption {
  const SettingsOption(this.value, this.label, {this.subtitle, this.dimmed});

  final String value;
  final String label;
  final String? subtitle;
  final bool? dimmed;
}

/// One of a few values: OK rolls the choices down beside the row. With
/// [onStep], Left/Right also move through them while the row has focus.
class SettingsChoice extends SettingsItem {
  const SettingsChoice(
      {required super.id,
      required super.icon,
      required super.title,
      super.subtitle,
      super.help,
      super.keywords,
      super.indent,
      required this.options,
      required this.selected,
      required this.onPick,
      this.onStep,
      this.valueText,
      this.picture,
      this.dots});

  /// In its place ([SettingsPlace]) the choices show as pictures...
  final Widget Function(String value)? picture;

  /// ...or as dots in these colours, picked right in the row. Anywhere else
  /// (search) they roll down as usual.
  final Map<String, List<Color>>? dots;

  final List<SettingsOption> options;
  final String selected;
  final ValueChanged<String> onPick;
  final ValueChanged<int>? onStep;

  /// Shown instead of the picked option's label (a value between options).
  final String? valueText;

  String get valueLabel =>
      valueText ??
      options.where((o) => o.value == selected).firstOrNull?.label ??
      '';
}

/// Does something (clear history, a test popup, a dialog of its own).
class SettingsAction extends SettingsItem {
  const SettingsAction(
      {required super.id,
      required super.icon,
      required super.title,
      super.subtitle,
      super.help,
      super.keywords,
      super.indent,
      required this.run,
      this.value});

  final Future<void> Function(BuildContext context) run;
  final String? value;
}

/// Opens another of the category's places ([SettingsPlace.nested]): a few
/// switches that belong together. Not in search, which has the switches.
class SettingsGoto extends SettingsItem {
  const SettingsGoto(
      {required super.id,
      required super.icon,
      required super.title,
      super.help,
      required this.place,
      this.value});

  final String place;
  final String? value;
}

/// A widget of its own inside the list (the Goals alert overlay probe, the
/// version footer).
class SettingsCustom extends SettingsItem {
  const SettingsCustom({required super.id, required this.builder})
      : super(icon: Icons.circle, title: '');

  final WidgetBuilder builder;
}

class SettingsSection {
  const SettingsSection(this.items, {this.title, this.highlight = false});

  final String? title;
  final List<SettingsItem> items;

  /// Drawn as a gold-edged card (Start here).
  final bool highlight;
}

/// One part of a big category, opened from a picture of it: a few rows, the
/// rest folded under [more] (Appearance; owner, 2026-12-28).
class SettingsPlace {
  const SettingsPlace(
      {required this.id,
      required this.icon,
      required this.title,
      required this.description,
      required this.main,
      this.summary = '',
      this.picture,
      this.pictureInside = true,
      this.more = const [],
      this.nested = false});

  final String id;
  final IconData icon;
  final String title;
  final String description;

  /// What is chosen now, under the picture.
  final String summary;

  /// Drawn as the settings are; [pictureInside] = at the top of the place
  /// too, following its switches.
  final Widget Function()? picture;
  final bool pictureInside;
  final List<SettingsItem> main;
  final List<SettingsSection> more;

  /// Opened by a row ([SettingsGoto]), without a picture of its own.
  final bool nested;

  /// [places] as plain sections: Settings search, and "Settings >
  /// Appearance > Live TV" as its results name it.
  static List<SettingsSection> sectionsOf(List<SettingsPlace> places) => [
        for (final p in places) ...[
          SettingsSection([
            for (final i in p.main)
              if (i is! SettingsGoto) i
          ], title: p.title),
          for (final m in p.more)
            SettingsSection(m.items, title: '${p.title} › ${m.title}'),
        ],
      ];
}

/// A category that is one page of its own ([SettingsCategory.page]): [entry]
/// = Settings' right pane (the node its Right from the categories focuses,
/// [help] its help line); both null = the page opened on its own (a phone).
typedef SettingsPageBuilder = Widget Function(BuildContext context,
    {FocusNode? entry, ValueNotifier<String?>? help});

class SettingsCategory {
  const SettingsCategory(
      {required this.id,
      required this.icon,
      required this.title,
      required this.description,
      required this.sections,
      this.places = const [],
      this.advanced = false,
      this.top = false,
      this.badge,
      this.page});

  /// Shown as pictures to open instead of [sections], which then only feed
  /// Settings search.
  final List<SettingsPlace> places;

  final String id;
  final IconData icon;
  final String title;
  final String description;
  final List<SettingsSection> sections;

  /// Shown last, after a divider: fixes and tools most people never need.
  final bool advanced;

  /// Above everything else, Search settings too, with a gold icon.
  final bool top;

  /// Beside its name in the list ("2 new").
  final String? badge;

  /// The category is this page (Sync, box 1348: one layout, owner): shown in
  /// Settings' right pane instead of [sections], opened at once on a phone.
  /// [sections] still feed Settings search (each row opens its tab).
  final SettingsPageBuilder? page;

  Iterable<SettingsItem> get items => sections.expand((s) => s.items);
}

/// Every Settings category and row, read fresh on each build (values come
/// straight from [AppPreferences] / [StorageService]). Same keys and
/// defaults as before the 2026-11-10 rework: only where things live and how
/// they look changed. [refresh] rebuilds the screen after a row that saves
/// to storage only (no [AppPreferences] notification).
class SettingsCatalog {
  SettingsCatalog(this.context,
      {required this.refresh, this.nativeStatus, this.volumes = const []});

  final BuildContext context;
  final VoidCallback refresh;

  /// The native video surface's live state, for its help line (testers).
  final String? nativeStatus;

  /// Where recordings / downloads can go (loaded by the screen: async).
  final List<RecordingVolume> volumes;

  AppPreferences get _prefs => context.read<AppPreferences>();
  ForYouViewer _forYou(BuildContext context) => ForYouViewer(
      playlist: context.read<PlaylistManager>(),
      storage: _storage,
      playback: context.read<PlaybackService>(),
      archive: context.read<ArchiveService?>());

  StorageService get _storage => _prefs.storage;

  /// Language settings in the picker, in order (native names, never
  /// translated).
  static const languages = [
    ('auto', ''),
    ('en', 'English'),
    ('fr', 'Français'),
    ('es', 'Español'),
    ('it', 'Italiano'),
    ('el', 'Ελληνικά'),
    ('de', 'Deutsch'),
    ('pl', 'Polski'),
    ('uk', 'Українська'),
    ('pt', 'Português (Portugal)'),
  ];

  static String languageLabel(String setting) => setting == 'auto'
      ? tr('Automatic')
      : languages.firstWhere((l) => l.$1 == setting).$2;

  /// The viewer these rows were read for ([_saveViewer]).
  int _viewer = -1;

  /// The Media Hub's own rows, wherever Settings keeps them, for the Settings
  /// entry of its Settings & Sources page (owner, 2026-12-21).
  static const mediaHubRows = [
    'hub_look',
    'hub_whats_new_row',
    'hub_whats_new',
    'card_trailers',
    'auto_trailers',
    'hub_largest_file',
    'hub_auto_play',
    'hub_iptv_sources',
    'title_link_opens',
    'poster_look',
    'custom_posters',
    'tmdb',
    'title_info',
    'title_info_language',
    'trackers',
    // The word itself may not be in an App Store build (check_binary.py).
    if (!kAppStoreBinary) 'debrid',
  ];

  /// [categories]' rows among [mediaHubRows], in that order.
  static List<SettingsItem> mediaHub(List<SettingsCategory> categories) {
    final byId = {
      for (final c in categories)
        for (final section in c.sections)
          for (final item in section.items) item.id: item,
    };
    return [
      for (final id in mediaHubRows)
        if (byId[id] case final item?) item,
    ];
  }

  /// Music only (V-Musik settings > App): what VesperTV's Settings keep.
  /// Live TV, movies, guides, sources and the player have nothing to do.
  static const musicOnlyRows = {
    'language',
    'clock_24h',
    'show_clock',
    'music_settings',
    'profiles',
    'launch_with_profiles',
    'profile_relock',
    'auto_start',
    'ask_before_exit',
    'sync',
    'sync_restart',
    'sync_join',
    'sync_add',
    'sync_this_device',
    'sync_profiles',
    'sync_add_profile',
    'sync_how',
    'sync_devices',
    'sync_advanced',
    'transfer',
    'backup',
    'updates',
    'update_reminder',
    'release_notes',
    'play_on_tv',
    'play_on_tv_forget',
    'discord',
    'send_log',
    'support',
    'reset_app',
  };

  /// [categories] with only [musicOnlyRows] (custom rows, such as the
  /// version footer, stay); Vesper stays whole (its music tool).
  @visibleForTesting
  static List<SettingsCategory> musicOnly(List<SettingsCategory> categories) =>
      [
        for (final c in categories)
          if (c.id == 'vesper' || c.top)
            c
          else if (const {
            'appearance',
            'playback',
            'profiles',
            'sync',
            'devices',
            'help'
          }.contains(c.id))
            SettingsCategory(
              id: c.id,
              icon: c.icon,
              title: c.title,
              description: c.description,
              advanced: c.advanced,
              badge: c.badge,
              page: c.page,
              sections: [
                for (final section in c.sections)
                  if (section.items.any((i) =>
                      i is! SettingsCustom && musicOnlyRows.contains(i.id)))
                    SettingsSection(
                      [
                        for (final i in section.items)
                          if (i is SettingsCustom ||
                              musicOnlyRows.contains(i.id))
                            i
                      ],
                      title: section.title,
                      highlight: section.highlight,
                    ),
              ],
            ),
      ].where((c) => c.sections.isNotEmpty).toList();

  /// Faster downloads (Android), one switch per kind of source (owner,
  /// 2026-12-13: "off by default for IPTV a separate one for media hub is
  /// fine since they don't have the same kind of restrictions").
  @visibleForTesting
  List<SettingsToggle> fasterDownloads() {
    final one = _iptvConnections().oneOnly;
    return [
      SettingsToggle(
          id: 'read_ahead',
          icon: Icons.speed,
          title: tr('Faster downloads: Media Hub'),
          help: tr(
              "Movies and episodes from your Media Hub sources load over up to 3 connections at once when one connection is slower than they play, so a slow server doesn't freeze the picture."),
          value: _storage.getReadAhead(),
          onChanged: (v) => _save(() async {
                await _storage.setReadAhead(v);
                VodBuffering.readAhead = v;
              })),
      SettingsToggle(
          id: 'read_ahead_iptv',
          icon: Icons.speed,
          title: tr('Faster downloads: IPTV'),
          help: tr(
              'Big movies and episodes from your playlists load over up to 3 connections at once. Only turn it on if your provider allows more than one connection: with one, it cuts the movie.'),
          // Turned on, and an account allows 1 (now): its movies stay on
          // it ([VodStallLog.readAheadPlan]).
          subtitle: _storage.getReadAheadIptv() && one.isNotEmpty
              ? tr('Off for {names}: 1 connection', {'names': one.join(', ')})
              : null,
          value: _storage.getReadAheadIptv(),
          onChanged: (v) async {
            if (v && !await _allowIptvDownloads()) return;
            await _save(() async {
              await _storage.setReadAheadIptv(v);
              VodBuffering.readAheadIptv = v;
            });
          }),
    ];
  }

  /// Blu-ray films in Dolby Vision (Android's player: DolbyVisionProfile7).
  /// Apple 18+ plays them that way already (AetherEngine).
  @visibleForTesting
  SettingsToggle dolbyVision7() => SettingsToggle(
      id: 'dolby_vision_7',
      icon: Icons.hdr_on_outlined,
      title: tr('Blu-ray films in Dolby Vision'),
      help: tr(
          "Most 4K Blu-ray copies carry the disc's kind of Dolby Vision (profile 7), which TV boxes can't play: the film shows in HDR10. On: VesperTV turns it into the kind they can play (profile 8.1) while the film plays. It needs a box with a Dolby Vision decoder and a Dolby Vision TV. Only for MKV and MP4 movies and episodes; every other video stays as it is. If your box refuses a film, it plays in HDR10 as before. Applies from the next film."),
      value: _storage.getDolbyVision7(),
      onChanged: (v) => _save(() async {
            await _storage.setDolbyVision7(v);
            VodBuffering.dolbyVision7 = v;
          }));

  FasterDownloadsCheck _iptvConnections() => FasterDownloadsCheck(
      context.read<PlaylistManager?>()?.shownProfiles ?? const []);

  /// Turning Faster downloads: IPTV on: refused when every playlist allows
  /// 1 connection, else asked first (Cancel focused).
  Future<bool> _allowIptvDownloads() async {
    final check = _iptvConnections();
    final refused = check.answer == FasterDownloadsAnswer.refuse;
    final one = check.oneOnly;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        // ModeButton: clear D-pad focus (see CheckUpdatesScreen).
        Widget button(String label, bool answer, {bool autofocus = false}) =>
            Expanded(
              child: ModeButton(
                label: label,
                selected: false,
                autofocus: autofocus,
                onTap: () => Navigator.of(dialogContext).pop(answer),
              ),
            );
        return AlertDialog(
          title: Text(tr('Faster downloads: IPTV')),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(switch (check.answer) {
                  FasterDownloadsAnswer.refuse => tr(
                      'Your provider allows 1 connection. A second one would cut the movie, so this stays off.'),
                  FasterDownloadsAnswer.warn => tr(
                      "A heavy movie can take up to {n} of your provider's connections at once. If someone else uses the same account, a stream can be cut.",
                      {'n': '${check.most}'}),
                  FasterDownloadsAnswer.unknown => tr(
                      "VesperTV can't see how many connections your provider allows. Only turn it on if it allows more than one."),
                }),
                if (!refused && one.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(tr('Stays on 1 connection: {names}.',
                      {'names': one.join(', ')})),
                ],
                const SizedBox(height: 20),
                Row(children: [
                  if (refused)
                    button(tr('OK'), false, autofocus: true)
                  else ...[
                    button(tr('Turn on'), true),
                    const SizedBox(width: 12),
                    button(tr('Cancel'), false, autofocus: true),
                  ],
                ]),
              ],
            ),
          ),
        );
      },
    );
    return ok == true;
  }

  List<SettingsCategory> build() {
    final prefs = context.watch<AppPreferences>();
    _viewer = _storage.viewerGeneration;
    if (AppPreferences.musicOnly) return musicOnly(_all(prefs));
    return _all(prefs);
  }

  List<SettingsCategory> _all(AppPreferences prefs) {
    return [
      _sources(),
      _appearance(prefs),
      _playback(prefs),
      _sports(prefs),
      // News (Android + computers; never in an App Store build).
      if (!kAppStoreBinary && NewsService.instance != null)
        newsSettingsCategory(prefs, NewsService.instance!, refresh),
      _profiles(prefs),
      _sync(),
      if (RecordingService.downloadsSupported)
        _recordings()
      else if (RecordingService.networkBrowseOnly)
        _networkFolderOnly(),
      _vesper(),
      _devices(),
      _help(),
      _advanced(prefs),
      // Drawn first ([SettingsCategory.top]). Last in this list, so Settings
      // still opens on the first of the others.
      if (SupportersLounge.available) _supporters(),
    ];
  }

  // ------------------------------------------------------------- supporters

  /// Owner, 2026-12-30: a thank-you behind a personal code, "to the top on
  /// settings. As an incentive". Never in an App Store build (Apple: a code
  /// may not unlock anything).
  SettingsCategory _supporters() {
    final lounge = SupportersLounge.instance;
    final open = lounge.unlocked;
    final unread =
        lounge.unread > 0 ? tr('{n} new', {'n': '${lounge.unread}'}) : null;
    return SettingsCategory(
      id: 'supporters',
      icon: Icons.workspace_premium_outlined,
      title: tr("Supporters' lounge"),
      description: open
          ? tr('Write to NoX directly and read the answers here')
          : tr('A thank-you for the people who help keep VesperTV running.'),
      top: true,
      badge: unread,
      sections: [
        SettingsSection(highlight: true, [
          SettingsLink(
              id: 'supporters_lounge',
              icon: open ? Icons.forum_outlined : Icons.lock_open,
              title:
                  open ? tr('Open the lounge') : tr('Enter your supporter code'),
              help: tr(
                  'Every feature of VesperTV is free for everyone. This is only a thank-you: a direct line to the developer, a tag, a theme and a wall of names.'),
              value: unread ?? lounge.kind?.label,
              // The wall under these rows isn't a row to find.
              keywords: tr('Founders wall'),
              page: (_) => const SupportersLoungeScreen()),
          SettingsLink(
              id: 'how_to_support',
              floating: true,
              icon: Icons.favorite_outline,
              title: tr('Support VesperTV'),
              help: tr(
                  'VesperTV is free, with no ads. See how you can help keep it running.'),
              page: (_) => const SupportScreen(lounge: false)),
        ]),
        SettingsSection([
          SettingsCustom(
              id: 'founders_wall',
              builder: (_) => LoungeFront(
                  locked: !open,
                  touch: !_prefs.isTelevision && !isDesktopTarget)),
        ]),
      ],
    );
  }

  // ---------------------------------------------------------------- sources

  SettingsCategory _sources() => SettingsCategory(
        id: 'sources',
        icon: Icons.video_library_outlined,
        title: tr('Playlists & sources'),
        description: tr('Where your channels, movies and shows come from.'),
        sections: [
          // Until the first playlist: the three things a newcomer needs.
          if (_storage.getPlaylists().isEmpty)
            SettingsSection(title: tr('Start here'), highlight: true, [
              SettingsLink(
                  id: 'start_add_playlist',
                  icon: Icons.add_circle_outline,
                  title: tr('Add Playlist'),
                  subtitle: tr('An M3U link or an Xtream Codes login'),
                  page: (_) => const AddPlaylistScreen()),
              _languageChoice('start_language', _prefs),
              _paletteChoice('start_palette', _prefs),
            ]),
          SettingsSection([
            SettingsLink(
                id: 'playlists',
                icon: Icons.video_library_outlined,
                title: tr('Playlist Manager'),
                subtitle: tr('Every playlist: login, groups, enable/disable'),
                page: (_) => const PlaylistManagerScreen()),
            SettingsLink(
                id: 'epg',
                icon: Icons.calendar_month_outlined,
                title: tr('TV guide (EPG)'),
                subtitle:
                    tr('Auto-refresh, channel matching & pairing, clear cache'),
                page: (_) => const EpgSettingsScreen()),
            SettingsLink(
                id: 'hub_sources',
                icon: Icons.local_movies_outlined,
                title: tr('Media Hub sources'),
                subtitle: appStoreBuild
                    ? tr('Your media server and Trakt / Simkl lists')
                    : tr('Add-on sources for the Media Hub tab'),
                page: (_) => const ArchiveSourcesScreen()),
            SettingsLink(
                id: 'trackers',
                floating: true,
                icon: Icons.playlist_add_check,
                title: tr('Trakt & Simkl'),
                subtitle: tr('Track what you watch, lists in the Media Hub'),
                page: (_) => const TrackersScreen()),
            // Online subtitles: both players (Windows' own since its
            // Subtitles button, desktop_subtitles.dart).
            // App Store build: no subtitle add-ons.
            if (!appStoreBuild)
              SettingsLink(
                  id: 'addons',
                  floating: true,
                  icon: Icons.subtitles_outlined,
                  title: tr('Online subtitles'),
                  subtitle: tr('Online subtitles in more languages'),
                  page: (_) => const AddonsScreen()),
            SettingsLink(
                id: 'playlist_editor',
                floating: true,
                icon: Icons.edit_note,
                title: tr('Playlist editor (Test flight)'),
                subtitle: tr(
                    'Rename, hide copies, fallbacks and stream test, from your phone or PC'),
                page: (_) => const PlaylistEditorScreen()),
            // Last: few users run a Dispatcharr (owner, 2026-11-18).
            SettingsLink(
                id: 'dispatcharr',
                floating: true,
                icon: Icons.alt_route,
                title: 'Dispatcharr',
                subtitle:
                    tr("Every stream of a channel in the player's Sources"),
                page: (_) => const DispatcharrScreen()),
            SettingsLink(
                id: 'tuliprox',
                floating: true,
                icon: Icons.call_split,
                title: 'Tuliprox',
                subtitle: tr(
                    "Switch a channel's providers from the player's Sources"),
                page: (_) => const TuliproxScreen()),
            // WireGuard per playlist (owner, 2026-12-04): Android only, the
            // engine is an Android program.
            if (PlaylistWireGuard.supported)
              SettingsLink(
                  id: 'wireguard',
                  icon: Icons.vpn_lock_outlined,
                  title: tr('WireGuard'),
                  subtitle: tr(
                      'A playlist through a WireGuard tunnel (VPN), on this device only'),
                  page: (_) => const WireGuardScreen()),
          ]),
        ],
      );

  // ------------------------------------------------------------- appearance

  Widget _lookPicture(AppPreferences prefs, String id) {
    final look = AppLook.of(id) ?? AppLook.standard;
    final picture = LookPicture(
        look: look,
        version: prefs.themeShade(id),
        palette: prefs.themePalette(id),
        oled: id != 'dark');
    return _locked(id) ? LockedPicture(child: picture) : picture;
  }

  /// Cosmos without a supporter's code: everyone sees it, with a lock.
  static bool _locked(String theme) =>
      theme == AppLook.cosmos.id && !SupportersLounge.instance.unlocked;

  /// Appearance in six places (owner, 2026-12-28: "aaaaaalot in there which
  /// can be tedious to read through for a new user"; mockup:
  /// dev-notes/settings-revamp.md): pictures first, three to seven rows in
  /// each, the rest folded. Every row keeps its id, key and default.
  SettingsCategory _appearance(AppPreferences prefs) {
    final places = _appearancePlaces(prefs);
    return SettingsCategory(
      id: 'appearance',
      icon: Icons.palette_outlined,
      title: tr('Appearance'),
      description: tr('Colours, language, Home, tabs and how lists look.'),
      places: places,
      sections: SettingsPlace.sectionsOf(places),
    );
  }

  List<SettingsPlace> _appearancePlaces(AppPreferences prefs) {
    final timeline = prefs.guideViewMode == 'timeline';
    final archive = context.watch<ArchiveService?>();
    final accent = prefs.palette.swatch.first;
    final look = prefs.look;
    // A phone held upright only gets the ground of some looks. All of them
    // are here all the same (first setup leaves those out): Filament went
    // from the owner's phone the moment they tried another one.
    final wide = prefs.isTelevision ||
        isDesktopTarget ||
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final whatsNew = _whatsNewRows(prefs, archive);
    final tabs = _tabRows(prefs);
    String shown(List<SettingsItem> rows) {
      final all = rows.whereType<SettingsToggle>();
      return tr('{count} of {total}', {
        'count': '${all.where((t) => t.value).length}',
        'total': '${all.length}',
      });
    }

    final tabsOn =
        tabs.whereType<SettingsToggle>().where((t) => t.value).length;
    SettingsGoto newTitles() => SettingsGoto(
        id: 'whats_new',
        icon: Icons.new_releases_outlined,
        title: tr("What's New"),
        help: tr('Every place new movies and shows can appear.'),
        value: shown(whatsNew),
        place: 'whats_new');
    final looks = [
      'dark',
      'oled',
      for (final l in AppLook.values)
        if (l != AppLook.standard &&
            (l != AppLook.cosmos || SupportersLounge.available))
          l.id,
    ];
    String lookName(String id) => switch (id) {
          'dark' => tr('Standard dark'),
          'oled' => tr('OLED black'),
          _ => AppLook.of(id)!.label,
        };
    return [
      SettingsPlace(
        id: 'theme',
        icon: Icons.palette_outlined,
        title: tr('Theme'),
        description: tr('How VesperTV looks. Just for this profile.'),
        summary: '${lookName(prefs.themeId)} · ${tr(prefs.palette.label)}',
        picture: () => ThemePicture(
            look: look,
            version: prefs.lookVersion,
            oled: prefs.oledBlack,
            palette: prefs.palette,
            palettes: AppPreferences.palettes),
        // The gallery is the picture.
        pictureInside: false,
        main: [
          // Owner, 2026-12-28: OLED black, the Vesper theme, Frost, Filament
          // and Dunes turn each other off, and were five rows that didn't
          // say so.
          SettingsChoice(
              id: 'look',
              icon: Icons.nights_stay_outlined,
              title: tr('Theme'),
              help: tr(
                  'How VesperTV looks, just for this profile. Each theme remembers its own colors and focus.'),
              keywords: [
                for (final l in AppLook.values)
                  if (l != AppLook.cosmos || SupportersLounge.available)
                    for (final v in l.versions) v.label
              ].join(' '),
              options: [
                for (final id in looks)
                  SettingsOption(id, lookName(id),
                      subtitle: switch (id) {
                        'dark' => tr('Soft dark boxes behind the lists.'),
                        'oled' => tr(
                            'Pure black: no boxes, just the icon and the text.'),
                        _ when _locked(id) => tr(
                            "The supporters' own: gold dust, a nebula, northern lights or a black hole. Pick it to see how to get it."),
                        _ => AppLook.of(id)!.lineFor(upright: !wide),
                      }),
              ],
              selected: prefs.themeId,
              picture: (id) => _lookPicture(prefs, id),
              // The lock's answer: what the lounge is and where a code goes.
              onPick: (id) => _locked(id)
                  ? unawaited(openSettingsPage<void>(
                      context, (_) => const SupportersLoungeScreen()))
                  : prefs.setTheme(id)),
          if (look.versions.isNotEmpty)
            SettingsChoice(
                id: 'look_colour',
                icon: Icons.gradient,
                title: tr('Shade'),
                help: tr("The theme's own colour. Just for this profile."),
                options: [
                  for (final v in look.versions) SettingsOption(v.id, v.label)
                ],
                selected: prefs.lookVersion,
                dots: {
                  for (final v in look.versions) v.id: [v.dot]
                },
                onPick: (id) => prefs.setLook(look, id)),
          _paletteChoice('palette', prefs),
          // Owner, 2026-12-26: "the deep blue looks nice on TV A but looks
          // too light on TV B". Not for pure black: nothing to change.
          if (prefs.themeLightKey != null)
            SettingsLink(
                id: 'theme_light',
                icon: Icons.brightness_6_outlined,
                title: tr('Theme brightness'),
                subtitle:
                    tr('Make the theme darker or lighter on this device only'),
                keywords: 'dark light dim bright slider color',
                value: prefs.themeLight == ThemeLight.asMade
                    ? null
                    : tr('{percent}%', {'percent': '${prefs.themeLight}'}),
                page: (_) => const ThemeLightScreen()),
        ],
        more: [
          SettingsSection(title: tr('More options'), [
            // Owner, 2026-12-08: a "less flashy" look (FocusLook).
            SettingsChoice(
                id: 'focus_style',
                icon: Icons.center_focus_weak,
                title: tr('Focus style'),
                help: tr(
                    'How the selected item shows. Quiet: a slight lift with a thin outline and a light tint, no glow or gold ring, and no Refined finish. Just for this profile.'),
                options: [
                  SettingsOption('standard', tr('Standard')),
                  SettingsOption('quiet', tr('Quiet')),
                ],
                selected: prefs.quietFocus ? 'quiet' : 'standard',
                onPick: (v) => prefs.setQuietFocus(v == 'quiet')),
            SettingsToggle(
                id: 'refined_finish',
                icon: Icons.auto_awesome_outlined,
                title: tr('Refined finish'),
                help: tr(
                    'Glossy surfaces, reflections and blur. Uses more graphics resources.'),
                value: prefs.refinedFinish,
                onChanged: prefs.setRefinedFinish),
            // Owner, 2026-11-25: users want the lines between the columns in
            // a colour (not background colours).
            SettingsChoice(
                id: 'column_lines',
                icon: Icons.vertical_split_outlined,
                title: tr('Column lines'),
                help: tr(
                    'The colour of the lines between the columns and in the guide. Just for this profile.'),
                options: [
                  SettingsOption('', tr('Default')),
                  SettingsOption('accent', tr('Theme color')),
                  SettingsOption('white', tr('White')),
                  for (final c in GroupColor.presets)
                    SettingsOption(c.id, tr(c.name)),
                  SettingsOption('none', tr('Transparent')),
                ],
                selected: prefs.columnLines,
                onPick: prefs.setColumnLines),
            if (prefs.filament.isNotEmpty) ...[
              SettingsToggle(
                  id: 'filament_borderless',
                  icon: Icons.border_clear,
                  title: tr('Borderless'),
                  help: tr(
                      'Filament without its lines between rows, programmes and columns. The light still runs where they were. Just for this profile.'),
                  value: prefs.filamentBorderless,
                  onChanged: prefs.setFilamentBorderless),
              SettingsToggle(
                  id: 'filament_numbers',
                  icon: Icons.format_list_numbered,
                  title: tr('Group numbers'),
                  help: tr(
                      'The numbers beside the groups in Filament. Off: only the names. Just for this profile.'),
                  value: prefs.filamentNumbers,
                  onChanged: prefs.setFilamentNumbers),
            ],
          ]),
        ],
      ),
      SettingsPlace(
        id: 'home',
        icon: Icons.home_outlined,
        title: tr('Home'),
        description: tr('Its layout, its background and its rows.'),
        summary: tr('Layout, background and rows'),
        picture: () => HomePicture(
            accent: accent,
            profiles: !prefs.hideProfiles,
            whatsNew: prefs.homeWhatsNew,
            mini: prefs.homeMiniPlayer && !_isPhone(prefs),
            full: prefs.homeLayout == HomeLayout.full && !_isPhone(prefs),
            rows: 1 +
                (prefs.homeContinueApart ? 1 : 0) +
                [
                  if (HomeRows.recordingsHere) HomeRowKind.recordings,
                  if (FamilyPhotos.instance.takes) HomeRowKind.familyPhotos,
                ]
                    .where((r) => !HomeRows.load(_storage).hidden.contains(r))
                    .length),
        main: [
          // Owner, 2026-12-29: "more option to customize the home page"
          // (utils/home_page_look.dart).
          if (_highlightRows(prefs))
            SettingsChoice(
                id: 'home_layout',
                icon: Icons.view_quilt_outlined,
                title: tr('Home layout'),
                keywords: 'big full screen picture cinema netflix rows bottom',
                help: _highlightHelp(
                    prefs,
                    tr(
                        'All the rows: every row under the words of the card you are on. Full picture: the picture fills the screen, with one row along the bottom. On TVs, computers and tablets. Just for this profile.')),
                options: [
                  SettingsOption('rows', tr('All the rows')),
                  SettingsOption('full', tr('Full picture')),
                ],
                selected: prefs.homeLayout.name,
                onPick: (v) => prefs.setHomeLayout(HomeLayout.decode(v))),
          if (_highlightRows(prefs) && prefs.homeLayout == HomeLayout.full)
            SettingsChoice(
                id: 'home_down',
                icon: Icons.south,
                indent: true,
                title: tr('Down from the first row'),
                help: _highlightHelp(
                    prefs,
                    tr(
                        'Row by row: the next row takes its place. All the rows: the page with every row opens; Up on the first row brings the picture back. Just for this profile.')),
                options: [
                  SettingsOption('one', tr('Row by row')),
                  SettingsOption('all', tr('All the rows')),
                ],
                selected: prefs.homeDown.name,
                onPick: (v) => prefs.setHomeDown(HomeDown.decode(v))),
          SettingsChoice(
              id: 'home_background',
              icon: Icons.slideshow,
              title: tr('Home background'),
              keywords:
                  'slideshow wallpaper photos pictures art backdrop theme black hole',
              help: tr(
                  'What is behind Home. What you are on: the picture of the card the remote is on. The next ones change by themselves every 25 seconds: art of movies and shows, your wallpapers, or the photos your family sent. With none on this device, Home shows what you are on. Only the theme: your theme\'s own background, with no picture over it. Just for this profile.'),
              options: [
                SettingsOption('focus', tr('What you are on')),
                SettingsOption('titles', tr('Movies and shows')),
                SettingsOption('wallpapers', tr('My wallpapers')),
                if (FamilyPhotos.instance.takes ||
                    prefs.homeBackground == HomeBackground.photos)
                  SettingsOption('photos', tr('Family photos')),
                SettingsOption('theme', tr('Only the theme')),
              ],
              selected: prefs.homeBackground.name,
              onPick: (v) => prefs.setHomeBackground(HomeBackground.decode(v))),
          SettingsLink(
              id: 'wallpaper',
              floating: true,
              icon: Icons.wallpaper,
              title: tr('Home wallpaper'),
              subtitle: tr('A picture of your own behind Home.'),
              help: tr(
                  'A picture of your own behind Home and Settings, just for this profile.'),
              page: (_) => const HomeWallpaperScreen()),
          SettingsChoice(
              id: 'home_row_size',
              icon: Icons.photo_size_select_large,
              title: tr('Row size'),
              keywords: 'bigger smaller cards posters rows home',
              help: tr(
                  'How big the cards in Home\'s rows are. A row can have its own size: hold OK on one of its cards > Row size…. Just for this profile.'),
              options: [
                for (final e in homeRowSizeLabels.entries)
                  SettingsOption(e.key, tr(e.value)),
              ],
              selected: prefs.homeRowSizes.all,
              onPick: (v) => prefs
                  .setHomeRowSizes(prefs.homeRowSizes.withAll(v))),
          newTitles(),
          if (!_isPhone(prefs))
            SettingsToggle(
                id: 'home_mini_player',
                icon: Icons.picture_in_picture_outlined,
                title: tr('Mini player on Home'),
                help: tr(
                    'OK on a live card plays it at the top right of Home, OK again opens it full screen (with Preview on highlight on, the card you stop on plays by itself). Play/Pause or hold OK turns it off.'),
                value: prefs.homeMiniPlayer,
                onChanged: prefs.setHomeMiniPlayer),
        ],
        more: [
          SettingsSection(title: tr('More options'), [
              // Owner, 2026-12-08: one row by default (the look before
              // 2026-12-06); Critical (Discord) wanted them apart.
              SettingsChoice(
                  id: 'home_continue_rows',
                  icon: Icons.history,
                  title: tr('Continue Watching'),
                  help: tr(
                      "Your playlists' movies and shows and the Media Hub's together in one row, or in two rows you can move or hide on their own. Just for this profile."),
                  options: [
                    SettingsOption('one', tr('One row')),
                    SettingsOption('apart', tr('Playlists and Media Hub apart')),
                  ],
                  selected: prefs.homeContinueApart ? 'apart' : 'one',
                  onPick: (v) => prefs.setHomeContinueApart(v == 'apart')),
              SettingsToggle(
                  id: 'home_profiles',
                  icon: Icons.groups_outlined,
                  title: tr('Profiles row on Home'),
                  help: tr('The profile cards at the top of Home.'),
                  value: !prefs.hideProfiles,
                  onChanged: (v) => prefs.setHideProfiles(!v)),
              // Owner, 2026-12-12: "an option in the Home settings to show
              // recent recordings"; downloads too since 2026-12-29. The
              // row's own switch (Home's row editors have it too); off by
              // default, only where VesperTV records or downloads.
              if (HomeRows.recordingsHere)
                SettingsToggle(
                    id: 'home_recordings',
                    icon: Icons.fiber_smart_record_outlined,
                    title: tr('Recordings & downloads'),
                    help: RecordingService.homeFromNetwork
                        ? tr(
                            'The latest recordings and downloads in your network folder, in a row on Home. OK plays one. Just for this profile.')
                        : tr(
                            'Your latest recordings and finished downloads in a row on Home. OK plays one, hold OK to play or delete it. Just for this profile.'),
                    value: !HomeRows.load(_storage)
                        .hidden
                        .contains(HomeRowKind.recordings),
                    onChanged: (v) async {
                      final rows = HomeRows.load(_storage)
                        ..setHidden(HomeRowKind.recordings, !v);
                      await rows.save(_storage);
                      HomeRows.editedElsewhere.value++;
                      refresh();
                    }),
              if (FamilyPhotos.instance.takes)
                SettingsToggle(
                    id: 'home_family_photos',
                    icon: Icons.photo_library_outlined,
                    title: tr('Family photos'),
                    help: tr(
                        'The latest photos in a row on Home. Just for this profile.'),
                    value: !HomeRows.load(_storage)
                        .hidden
                        .contains(HomeRowKind.familyPhotos),
                    onChanged: (v) async {
                      final rows = HomeRows.load(_storage)
                        ..setHidden(HomeRowKind.familyPhotos, !v);
                      await rows.save(_storage);
                      HomeRows.editedElsewhere.value++;
                      refresh();
                    }),
          ]),
        ],
      ),
      SettingsPlace(
        id: 'live',
        icon: Icons.live_tv_outlined,
        title: tr('Live TV'),
        description: tr('The guide, its channels and your groups.'),
        summary: '${tr('Guide')} · ${timeline ? tr('Timeline') : tr('Live')}',
        picture: () => GuidePicture(
            accent: accent,
            times: prefs.use24h
                ? const ['21:00', '21:30', '22:00']
                : const ['9:00', '9:30', '10:00'],
            compact: prefs.guideShortRows,
            fullVideo: prefs.guideFullVideo,
            timeline: timeline,
            names: !prefs.guideLogosOnly,
            nameWidth: switch (prefs.guideNameWidth) {
              'wide' => 1.3,
              'wider' => 1.6,
              _ => 1,
            },
            numbers: prefs.guideChannelNumbers),
        main: [
          SettingsChoice(
              id: 'guide_style',
              icon: Icons.view_timeline_outlined,
              title: tr('Guide'),
              help: tr(
                  'Timeline shows every channel at once, on a scrollable schedule grid, instead of one channel\'s now/next at a time.'),
              options: [
                SettingsOption('live', tr('Live')),
                SettingsOption('timeline', tr('Timeline')),
              ],
              selected: prefs.guideViewMode,
              onPick: prefs.setGuideViewMode),
          if (timeline) ...[
            SettingsToggle(
                id: 'guide_full_video',
                icon: Icons.fullscreen,
                title: tr('Full-screen video behind the guide'),
                help: tr(prefs.guideExpanded
                    ? 'The live channel fills the screen behind a see-through guide'
                    : 'The live channel fills the screen behind a see-through guide at the bottom'),
                value: prefs.guideFullVideo,
                onChanged: prefs.setGuideFullVideo),
            if (prefs.guideFullVideo) ...[
              SettingsChoice(
                  id: 'guide_transparency',
                  indent: true,
                  icon: Icons.opacity,
                  title: tr('Guide transparency'),
                  help: tr('0% is solid; 100% is clear.'),
                  options: [
                    for (var p = 0; p <= 100; p += 10)
                      SettingsOption('$p', tr('{percent}%', {'percent': '$p'})),
                  ],
                  selected: '${prefs.guideTransparency}',
                  // Left/Right step by 5, between the menu's 10s.
                  valueText: tr(
                      '{percent}%', {'percent': '${prefs.guideTransparency}'}),
                  onPick: (v) => prefs.setGuideTransparency(int.parse(v)),
                  onStep: (dir) => prefs.setGuideTransparency(
                      (prefs.guideTransparency + 5 * dir).clamp(0, 100))),
              SettingsToggle(
                  id: 'guide_expanded',
                  indent: true,
                  icon: Icons.unfold_more,
                  title: tr('Expand'),
                  help: tr('Fill the screen with the Timeline guide'),
                  value: prefs.guideExpanded,
                  onChanged: prefs.setGuideExpanded),
              SettingsToggle(
                  id: 'guide_row_details',
                  indent: true,
                  icon: Icons.subject,
                  title: tr('Programme details in the guide'),
                  help: tr(
                      'Stay on a programme for 1 second to see its description under it.'),
                  value: prefs.guideRowDetails,
                  onChanged: prefs.setGuideRowDetails),
            ],
          ],
          // Discord, 2026-12-26: "change the guide font size ... like a
          // slider how the poster art is"; owner: "also add font style",
          // "font and colour should be in the same customize windows".
          SettingsLink(
              id: 'guide_font',
              icon: Icons.text_fields,
              title: tr('Guide text'),
              subtitle: tr('Size, font, bold and colour of the guide\'s text'),
              keywords: 'text size bigger smaller letters zoom typeface font '
                  'color colour guide text',
              value: GuideFontScreen.summary(prefs),
              page: (_) => const GuideFontScreen()),
          // Owner, 2026-12-29: "the compact guide should probably be the
          // standard, the standard is now the toggle - larger with bigger
          // font".
          if (timeline && !prefs.guideTouched)
            SettingsToggle(
                id: 'larger_guide',
                icon: Icons.format_line_spacing,
                title: tr('Larger guide'),
                help: tr(
                    'Bigger text and logos in the Timeline guide, easier to read from the couch. Fewer channels fit. Just for this profile.'),
                value: prefs.guideLarger,
                onChanged: prefs.setGuideLarger),
          // A phone or a tablet keeps the taller rows, for the finger.
          if (timeline && prefs.guideTouched)
            SettingsToggle(
                id: 'compact_guide',
                icon: Icons.density_medium,
                title: tr('Compact guide'),
                help: tr(
                    'Shorter Timeline rows so more channels fit in the same space.'),
                value: prefs.guideCompact,
                onChanged: prefs.setGuideCompact),
          SettingsToggle(
              id: 'guide_channel_numbers',
              icon: Icons.format_list_numbered,
              title: tr('Channel numbers'),
              help: tr('Show a number before each channel in the guide.'),
              value: prefs.guideChannelNumbers,
              onChanged: prefs.setGuideChannelNumbers),
          SettingsToggle(
              id: 'guide_logos_only',
              icon: Icons.image_outlined,
              title: tr('Logos only'),
              help: tr(
                  "The guide shows each channel's logo without its name, in a narrower column that leaves the programmes more room. A channel without a logo keeps its name."),
              value: prefs.guideLogosOnly,
              onChanged: prefs.setGuideLogosOnly),
        ],
        more: [
          SettingsSection(title: tr('More for the guide'), [
            // The Live guide's list stands over the player.
            if (!timeline)
              SettingsToggle(
                  id: 'guide_fade',
                  icon: Icons.gradient,
                  title: tr('Fade the guide into the picture'),
                  help: tr(
                      'The channel list and the details fade softly into the picture instead of sitting in dark boxes. Just for this profile.'),
                  value: prefs.guideFade,
                  onChanged: prefs.setGuideFade),
            SettingsToggle(
                id: 'provider_channel_numbers',
                icon: Icons.dialpad,
                title: tr("Your provider's channel numbers"),
                // The Siri Remote has no number keys: nothing to type there.
                help: isAppleTv
                    ? tr(
                        "The numbers your provider or server (like Tuliprox or Dispatcharr) gives its channels, or your own from the playlist editor, in the guide. A playlist without numbers counts its rows.")
                    : tr(
                        "The numbers your provider or server (like Tuliprox or Dispatcharr) gives its channels, or your own from the playlist editor, in the guide. Type one with the remote's number keys to change channel. A playlist without numbers counts its rows."),
                value: prefs.providerChannelNumbers,
                onChanged: (on) {
                  prefs.setProviderChannelNumbers(on);
                  if (on) {
                    unawaited(
                        context.read<PlaylistManager>().refreshLiveNumbers());
                  }
                }),
            // No names to wrap with Logos only.
            if (!prefs.guideLogosOnly)
              SettingsToggle(
                  id: 'guide_two_line_names',
                  icon: Icons.wrap_text,
                  title: tr('Long channel names on two lines'),
                  help: tr(
                      'Channel names that don\'t fit go on a second line in the guide.'),
                  value: prefs.guideTwoLineNames,
                  onChanged: prefs.setGuideTwoLineNames),
            // Discord suggestion (owner's photo, 2026-12-04): long names like
            // "EPL | Chelsea vs Liverpool | Dec 5 @ 12:30" cut on two lines.
            if (timeline && !prefs.guideLogosOnly)
              SettingsChoice(
                  id: 'guide_name_width',
                  icon: Icons.width_normal_outlined,
                  title: tr('Channel name width'),
                  help: tr(
                      "How wide the Timeline's channel column is. Wider fits long channel names; the programmes get less room."),
                  options: [
                    SettingsOption('normal', tr('Normal')),
                    SettingsOption('wide', tr('Wide')),
                    SettingsOption('wider', tr('Wider')),
                  ],
                  selected: prefs.guideNameWidth,
                  onPick: prefs.setGuideNameWidth),
            // Owner, 2026-12-11: its own colour, apart from Guide text.
            SettingsChoice(
                id: 'now_playing_tag_color',
                icon: Icons.label_outline,
                title: tr('Now playing tag'),
                help: tr(
                    'The colour of the Now playing tag on the programme of the channel playing, in the Timeline guide. Just for this profile.'),
                options: [
                  SettingsOption('', tr('Theme match')),
                  SettingsOption('white', tr('White')),
                  for (final c in GroupColor.presets)
                    SettingsOption(c.id, tr(c.name)),
                ],
                selected: prefs.nowPlayingTagColor,
                onPick: prefs.setNowPlayingTagColor),
            SettingsToggle(
                id: 'preview_badges',
                icon: Icons.hd_outlined,
                title: tr('Quality on the preview'),
                help: tr(
                    "HD, FHD or 4K and the frame rate in a corner of the guide's preview."),
                value: prefs.previewBadges,
                onChanged: prefs.setPreviewBadges),
            // .r.o.m.a.n. (Discord, 2026-12-07): only with the viewer's own
            // TMDB key (Settings > Media Hub > TMDB); hidden without one.
            if ((_storage.getTmdbApiKey() ?? '').trim().isNotEmpty)
              SettingsToggle(
                  id: 'programme_art',
                  icon: Icons.photo_library_outlined,
                  title: tr('Programme pictures from TMDB'),
                  help: tr(
                      "The preview box shows the programme's picture instead of the channel logo when nothing plays, and so do recordings on the Dispatcharr server. Found with your TMDB key, by the programme's exact title."),
                  value: prefs.programmeArt,
                  onChanged: prefs.setProgrammeArt),
            // Owner, 2026-11-27: styles users make themselves.
            SettingsLink(
                id: 'my_live_styles',
                icon: Icons.auto_awesome_outlined,
                title: tr('Your live styles'),
                help: tr(
                    'Moving group backgrounds you make yourself: bring them in by link or from your phone, then pick them in Colour… > Live styles….'),
                page: (_) => const MyLiveStylesScreen()),
          ]),
          SettingsSection(title: tr('Groups and lists'), [
            // Remote and keyboard only: a touch screen has no highlight to
            // follow (a tap already previews). A phone has them for the TVs
            // on its sync ([_highlightRows]).
            if (_highlightRows(prefs))
              SettingsToggle(
                  id: 'preview_on_highlight',
                  icon: Icons.visibility_outlined,
                  title: tr('Preview on highlight'),
                  // Andrew12345 (Discord, 2026-12-29) looked for it with
                  // "preview" and "mini screen".
                  keywords: 'mini small screen window player autoplay auto '
                      'play change switch channel moving scroll guide epg',
                  help: _highlightHelp(
                      prefs,
                      tr(
                          "The channel you stop on plays in the preview and in Home's mini player, without pressing OK. OK again opens it full screen.")),
                  value: prefs.guideFocusPreview,
                  onChanged: prefs.setGuideFocusPreview),
            // Remote and keyboard only, like Preview on highlight.
            if (_highlightRows(prefs))
              SettingsToggle(
                  id: 'groups_follow_focus',
                  icon: Icons.low_priority,
                  title: tr('Show channels while moving through groups'),
                  help: _highlightHelp(
                      prefs,
                      tr(
                          'The channels of the group you move onto show right away, without pressing OK.')),
                  value: prefs.groupsFollowFocus,
                  onChanged: prefs.setGroupsFollowFocus),
            SettingsToggle(
                id: 'keep_groups_open',
                icon: Icons.view_sidebar_outlined,
                title: tr('Keep groups open'),
                help: tr(
                    "The TV tab's groups stay open beside the channels after you pick one."),
                value: prefs.keepGroupsOpen,
                onChanged: prefs.setKeepGroupsOpen),
            SettingsToggle(
                id: 'group_counts',
                icon: Icons.pin_outlined,
                title: tr('Show group counts'),
                help: tr(
                    'How many channels, movies or shows each group holds, beside its name.'),
                value: prefs.showGroupCounts,
                onChanged: prefs.setShowGroupCounts),
            SettingsToggle(
                id: 'recent_channels',
                icon: Icons.fiber_new_outlined,
                title: tr('Recently added channels'),
                help: tr(
                    'Adds a TV tab group with the channels your playlists added in the last 14 days.'),
                value: prefs.recentChannelsGroup,
                onChanged: prefs.setRecentChannelsGroup),
            SettingsToggle(
                id: 'history_group',
                icon: Icons.history,
                title: tr('History group'),
                help: tr(
                    'The TV tab\'s History row (the channels you watched last). Each profile has its own.'),
                value: !prefs.hideHistoryGroup,
                onChanged: (v) => prefs.setHideHistoryGroup(!v)),
            if (!isDesktop)
              SettingsToggle(
                  id: 'catchup_group',
                  icon: Icons.history_toggle_off,
                  title: tr('Catch-up group'),
                  help: tr(
                      'The TV tab\'s Catch-up row (every channel you can replay).'),
                  value: !prefs.hideCatchupGroup,
                  onChanged: (v) => prefs.setHideCatchupGroup(!v)),
            SettingsToggle(
                id: 'mix_favourites',
                icon: Icons.star_outline,
                title: tr('Mix playlists in Favourites'),
                help: tr(
                    'TV, Movies and TV Shows favourites from every playlist in one A-Z list, instead of one list per playlist.'),
                value: prefs.mixFavoritePlaylists,
                onChanged: prefs.setMixFavoritePlaylists),
            SettingsToggle(
                id: 'mix_group_playlists',
                icon: Icons.merge_type,
                title: tr('Mix playlists in groups'),
                help: tr(
                    'The TV tab\'s groups from every playlist in one list you can order freely (Move Up / Down, Sort groups), instead of one block per playlist. Each profile has its own.'),
                value: prefs.mixGroupPlaylists,
                onChanged: prefs.setMixGroupPlaylists),
            SettingsToggle(
                id: 'playlists_menu_alone',
                icon: Icons.playlist_play,
                title: tr('Playlists menu with one playlist'),
                help: tr(
                    'The TV tab\'s Playlists menu, with a single playlist too. In it, Right on the playlist hides all its groups; its channels stay in Favourites and Search. Each profile has its own.'),
                value: prefs.playlistsMenuAlone,
                onChanged: prefs.setPlaylistsMenuAlone),
            // Owner, 2026-12-17: "a toggle to allow search to look through
            // hidden groups" (Sports Trak had its own).
            SettingsToggle(
                id: 'search_hidden_groups',
                icon: Icons.manage_search,
                title: tr('Search in hidden groups'),
                help: tr(
                    'Search also finds the channels, movies and shows of the groups you hid. Channels you hid one by one and groups locked with the PIN stay out. Never on a Kids profile. Saved for this viewer.'),
                value: _storage.getSearchHiddenGroups(),
                onChanged: (v) =>
                    _saveViewer(() => _storage.setSearchHiddenGroups(v))),
          ]),
        ],
      ),
      SettingsPlace(
        id: 'titles',
        icon: Icons.local_movies_outlined,
        title: tr('Movies & TV Shows'),
        description: tr('How the movie and show pages look.'),
        summary: switch (prefs.onDemandLook) {
          OnDemandLook.full => tr('Full picture'),
          OnDemandLook.slices => tr('Slices'),
          OnDemandLook.categories => tr('Categories'),
        },
        picture: () => TitlesPicture(
            accent: accent, look: prefs.onDemandLook, wide: prefs.wideCards),
        main: [
          SettingsChoice(
              id: 'on_demand_look',
              icon: Icons.movie_filter_outlined,
              title: tr('Movies & TV Shows look'),
              help: tr(
                  'Categories: the groups your provider made. Full picture and Slices: a page like the Media Hub, with rows such as Newest, Trending now, Popular, New releases, one per genre and All, holding only titles your playlists have. Your categories stay one press away. Phones: big pictures on top, then posters. Just for this profile.'),
              options: [
                SettingsOption('categories', tr('Categories')),
                SettingsOption('full', tr('Full picture')),
                SettingsOption('slices', tr('Slices')),
              ],
              selected: prefs.onDemandLook.name,
              onPick: (v) {
                final look = OnDemandLook.decode(v);
                prefs.setOnDemandLook(look);
                // The page's rows start now: the first read takes 10-15 s
                // (owner, 2026-12-27) and is over by the time it's opened.
                if (look != OnDemandLook.categories) {
                  unawaited(
                      context.read<PlaylistManager>().refreshOnDemandLists());
                }
              }),
          SettingsChoice(
              id: 'hub_look',
              icon: Icons.view_carousel_outlined,
              title: tr('Media Hub look'),
              help: tr(
                  'Slices: titles side by side as tall pictures; the one you stop on opens. Full picture: the title you are on fills the screen, with its row along the bottom. Classic: posters under a banner. On TVs, computers and tablets; phones keep their own layout. Just for this profile.'),
              options: [
                SettingsOption('slices', tr('Slices')),
                SettingsOption('full', tr('Full picture')),
                SettingsOption('classic', tr('Classic')),
              ],
              selected: prefs.hubLook.name,
              onPick: (v) => prefs.setHubLook(HubLook.decode(v))),
          // Owner, 2026-12-12: "quick toggle vertical or 16:9 as right now
          // and a make it your own setting where they can do more". Was the
          // Wide cards switch (Movies & TV Shows), per profile now.
          SettingsChoice(
              id: 'wide_cards',
              icon: Icons.crop_16_9,
              title: tr('Posters'),
              help: tr(
                  'How movies and shows show in rows and grids. Wide: bigger 16:9 cards with the backdrop; a title without one shows its poster until the provider sends it. Just for this profile.'),
              options: [
                SettingsOption('vertical', tr('Vertical')),
                SettingsOption('wide', tr('Wide (16:9)')),
              ],
              selected: prefs.wideCards ? 'wide' : 'vertical',
              onPick: (v) => prefs.setWideCards(v == 'wide'),
              onStep: (_) => prefs.setWideCards(!prefs.wideCards)),
          SettingsLink(
              id: 'poster_look',
              indent: true,
              icon: Icons.tune,
              title: tr('Make it your own…'),
              subtitle: tr('Card size, rounded corners, spacing and titles'),
              keywords: 'posters cards size corners spacing titles',
              value: prefs.posterLook.isStandard ? null : tr('Custom'),
              page: (_) => const PosterLookScreen()),
          newTitles(),
        ],
        more: [
          SettingsSection(title: tr('More options'), [
            SettingsToggle(
                id: 'expanded_browse',
                icon: Icons.grid_view,
                title: tr('Open groups as expanded catalog'),
                help: tr(
                    'Movies and TV Shows groups open the full poster grid instead of the rows.'),
                value: prefs.expandedBrowse,
                onChanged: prefs.setExpandedBrowse),
            SettingsToggle(
                id: 'browse_history',
                icon: Icons.history,
                title: tr('History in Movies and TV Shows'),
                help: tr(
                    'A History group in Movies and TV Shows: the titles you watched, newest first. Each profile has its own.'),
                value: !prefs.hideBrowseHistory,
                onChanged: (v) => prefs.setHideBrowseHistory(!v)),
            if (ForYou.available) ...[
              SettingsToggle(
                  id: 'for_you',
                  icon: Icons.auto_awesome_outlined,
                  title: tr('Recommended for you'),
                  help: tr(
                      'On Home, Movies, TV Shows and in the Media Hub: titles picked from what you watched, starred and put on your watch list. VesperTV asks Trakt which titles are similar, one title at a time, with no account and no name. Just for this profile.'),
                  keywords: 'recommendations suggestions because you watched ai',
                  value: prefs.forYou,
                  onChanged: (v) {
                    prefs.setForYou(v);
                    unawaited(_forYou(context).setOn(v));
                  }),
              if (prefs.forYou && _storage.getForYouNot().isNotEmpty)
                SettingsAction(
                    id: 'for_you_not',
                    indent: true,
                    icon: Icons.thumb_down_outlined,
                    title: tr('Not interested'),
                    help: tr(
                        'Titles you sent away with hold OK > Not interested. OK here lets all of them be recommended again.'),
                    value: '${_storage.getForYouNot().length}',
                    run: (context) async {
                      final lists = _forYou(context);
                      await prefs.clearForYouNot();
                      lists.changed();
                      TopNotice.show(tr('They can be recommended again.'));
                    }),
            ],
          ]),
        ],
      ),
      SettingsPlace(
        id: 'tabs',
        icon: Icons.view_week_outlined,
        title: tr('Menu & tabs'),
        description: tr('Which tabs show, and where they sit.'),
        summary: switch (prefs.mainTabs) {
          'pill' || 'pill_auto' => tr('Top pill'),
          _ => tr('Left column'),
        },
        picture: () => TabsPicture(
            layout: switch (prefs.mainTabs) {
              'pill' => TabsLayout.pill,
              'pill_auto' => TabsLayout.pillSlides,
              _ => TabsLayout.column,
            },
            tabs: tabsOn.clamp(1, 8)),
        main: [
          // Owner, 2026-11-29: "an optional Main tab style where our left
          // tab becomes a top pill style (similar to our bottom one on
          // phone)".
          SettingsChoice(
              id: 'main_tabs',
              icon: Icons.view_week_outlined,
              title: tr('Main tabs'),
              help: tr(
                  "Where the main tabs sit: the column on the left, or a pill along the top (Settings, Update Content, Vesper AI and Exit are in its More). The pill can stay up or slide away while you browse: Up brings it back. Just for this profile."),
              options: [
                SettingsOption('column', tr('Left column')),
                SettingsOption('pill', tr('Top pill')),
                SettingsOption('pill_auto', tr('Top pill, slides away')),
              ],
              selected: prefs.mainTabs,
              onPick: prefs.setMainTabs),
          SettingsGoto(
              id: 'shown_tabs',
              icon: Icons.checklist,
              title: tr('Which tabs show'),
              help: tr('Turn each tab on or off.'),
              value: shown(tabs),
              place: 'shown_tabs'),
          SettingsToggle(
              id: 'minimalist',
              icon: Icons.crop_square,
              title: tr('Minimalist'),
              help: tr(
                  'A plain IPTV player: the classic compact guide, groups that fold away, no Refined finish, and no Home, profiles, Sports Trak or Media Hub. Turn it off to put everything back as it was. Tabs can also be turned back on one by one.'),
              value: prefs.minimalist,
              onChanged: (v) => unawaited(prefs.setMinimalist(v))),
        ],
        more: [
          SettingsSection(title: tr('More options'), [
            // Interface speed audit, 2026-12-23 (SHELL-2): a lighter way in
            // for weak boxes, the owner's to compare. Android only.
            if (PageOpening.supported)
              SettingsChoice(
                  id: 'page_opening',
                  icon: Icons.animation,
                  title: tr('Page opening'),
                  help: tr(
                      'How pages open and close. Standard: they slide and fade in. Slide: the new page slides in over the one before it, and back out on Back. Instant: no animation. Just for this profile.'),
                  options: [
                    SettingsOption(PageOpening.standard.id, tr('Standard')),
                    SettingsOption(PageOpening.slide.id, tr('Slide')),
                    SettingsOption(PageOpening.instant.id, tr('Instant')),
                  ],
                  selected: prefs.pageOpening.id,
                  onPick: (v) => prefs.setPageOpening(PageOpening.byId(v))),
            // Owner, 2026-12-03 (a photo of a music app on an iPhone): "frosted
            // but see through ... an option in appearance". Phones only
            // (FrostedTabBar): a tablet's or a TV's layout has no tab pill.
            if (FrostedTabBar.device(television: prefs.isTelevision) &&
                MediaQuery.sizeOf(context).shortestSide < 600)
              SettingsToggle(
                  id: 'frosted_tab_bar',
                  icon: Icons.blur_on,
                  title: tr('Frosted tab bar'),
                  help: tr(
                      'The tab bars at the bottom of the screen (main tabs, Media Hub) turn to see-through frosted glass: the page scrolls on under them, blurred. Just for this profile.'),
                  value: prefs.frostedTabBar,
                  onChanged: prefs.setFrostedTabBar),
          ]),
        ],
      ),
      SettingsPlace(
        id: 'size',
        icon: Icons.format_size,
        title: tr('Size, language & clock'),
        description: tr('Reading size, language, times and the screen saver.'),
        summary: switch (prefs.uiSize) {
          'compact' => tr('Compact'),
          'large' => tr('Large'),
          _ => tr('Normal'),
        },
        picture: () => SizePicture(
            accent: accent,
            size: prefs.uiSize,
            clock: !prefs.showClock
                ? null
                : prefs.use24h
                    ? '21:30'
                    : '9:30 PM',
            language: languageLabel(prefs.language)),
        main: [
          SettingsChoice(
              id: 'ui_size',
              icon: Icons.format_size,
              title: tr('Interface size'),
              help: tr(
                  'Compact fits more on screen. Large has bigger text and rows, easier to read. Just for this profile.'),
              options: [
                SettingsOption('compact', tr('Compact')),
                SettingsOption('normal', tr('Normal')),
                SettingsOption('large', tr('Large')),
              ],
              selected: prefs.uiSize,
              onPick: prefs.setUiSize),
          if (AppZoom.supported)
            SettingsChoice(
                id: 'app_zoom',
                icon: Icons.zoom_in,
                title: tr('Zoom'),
                help: tr(
                    'Makes the whole app bigger, for a computer on a TV: text, posters, menus and the player. It stops at the size VesperTV has on a TV box. Only on this computer.'),
                keywords: 'scale scaling tv',
                options: [
                  for (final zoom in AppZoom.choices)
                    SettingsOption(
                        zoom,
                        zoom == AppZoom.tvBox
                            ? tr('Like a TV box')
                            : '$zoom %'),
                ],
                selected: prefs.appZoom,
                onPick: prefs.setAppZoom),
          _languageChoice('language', prefs),
          SettingsToggle(
              id: 'clock_24h',
              icon: Icons.schedule,
              title: tr('24-hour clock'),
              subtitle: prefs.use24h
                  ? tr('Times show as 21:30')
                  : tr('Times show as 9:30 PM'),
              value: prefs.use24h,
              onChanged: prefs.setUse24h),
          SettingsToggle(
              id: 'show_clock',
              icon: Icons.access_time,
              title: tr('Show clock'),
              subtitle: tr('Displays the current time in the top bar'),
              value: prefs.showClock,
              onChanged: prefs.setShowClock),
          SettingsToggle(
              id: 'player_clock',
              icon: Icons.more_time,
              title: tr('Clock in full screen'),
              subtitle: tr(
                  'A small clock in the top-right corner of the full-screen player'),
              value: prefs.playerClock,
              onChanged: prefs.setPlayerClock),
          if (ScreenSaverSettings.supported)
            ...screenSaverSection(refresh, amongOthers: true).items,
        ],
        more: [
          SettingsSection(title: tr('More options'), [
            SettingsChoice(
                id: 'layout',
                icon: Icons.devices_outlined,
                title: tr('Layout'),
                help: tr(
                    'Auto picks phone vs TV layout by screen size — force one if your box isn\'t detected correctly.'),
                options: [
                  SettingsOption('auto', tr('Auto')),
                  SettingsOption('tv', tr('TV'),
                      subtitle: DeviceTypeService.canChoose
                          ? tr('For a TV box that shows the phone version')
                          : null),
                  SettingsOption(PhoneLayout.mode, tr('Phone'),
                      subtitle: tr('On a tall screen, like a car\'s')),
                ],
                // None marked: the old TV can be picked again.
                selected: prefs.layoutIsOldTv ? '' : prefs.layoutMode,
                valueText: prefs.layoutIsOldTv ? tr('TV') : null,
                onPick: _setLayout),
          ]),
        ],
      ),
      // Opened from a row of the places above.
      SettingsPlace(
        id: 'whats_new',
        nested: true,
        icon: Icons.new_releases_outlined,
        title: tr("What's New"),
        description: tr('Every place new movies and shows can appear.'),
        main: whatsNew,
      ),
      SettingsPlace(
        id: 'shown_tabs',
        nested: true,
        icon: Icons.checklist,
        title: tr('Which tabs show'),
        description: tr('Turn each tab on or off.'),
        main: tabs,
      ),
    ];
  }

  /// The four switches named What's New, in one place (the owner looked for
  /// the phone slideshow's in two others, 2026-12-27).
  List<SettingsItem> _whatsNewRows(
          AppPreferences prefs, ArchiveService? archive) =>
      [
        // Media Hub's spotlight (HubSpotlight): needs a stream add-on, or on
        // Apple TV the viewer's own media server (owner, 2026-12-01). On
        // phones too since 2026-12-01 (the slideshow has a phone size).
        SettingsToggle(
            id: 'home_whats_new',
            icon: Icons.new_releases_outlined,
            title: tr('On Home'),
            subtitle: tr('A slideshow of new movies and shows'),
            help: appStoreBuild
                ? tr(
                    "The Media Hub's What's New slideshow at the top of Home: films just out on digital (rent, buy or streaming) and shows with a new season, most watched first. Play or More info on each; they play from your own media server.")
                : tr(
                    "The Media Hub's What's New slideshow at the top of Home: films just out on digital (rent, buy or streaming) and shows with a new season, most watched first. Play or More info on each; they play from your Media Hub stream add-ons."),
            value: prefs.homeWhatsNew,
            onChanged: prefs.setHomeWhatsNew),
        SettingsToggle(
            id: 'hub_whats_new',
            icon: Icons.new_releases_outlined,
            title: tr('Slideshow in the Media Hub'),
            help: tr(
                "The slideshow of new movies and shows at the top of the Media Hub's Movies and TV Shows. Off: they open on their rows. On phones, also the one at the top of the Movies and TV Shows tabs."),
            value: prefs.hubWhatsNew,
            onChanged: prefs.setHubWhatsNew),
        if (archive != null)
          SettingsToggle(
              id: 'hub_whats_new_row',
              icon: Icons.fiber_new_outlined,
              title: tr('Row in the Media Hub'),
              // App Store builds have no add-ons or Cinemeta: the titles
              // play from the viewer's own media server (_digitalOn).
              help: appStoreBuild
                  ? tr(
                      "New digital releases of movies and shows in the Media Hub. They play from your own media server.")
                  : tr(
                      "New digital releases of movies and shows in the Media Hub, with any add-on that plays IMDb titles. Works with or without Cinemeta's catalog."),
              value: archive.whatsNewOn,
              onChanged: archive.setWhatsNewOn),
        _tab(
            'tab_whats_new',
            Icons.new_releases_outlined,
            tr('In Movies and TV Shows'),
            tr("Removes What's New from Movies and TV Shows: they open on All."),
            !prefs.hideWhatsNew,
            (v) => prefs.setHideWhatsNew(!v)),
      ];

  List<SettingsItem> _tabRows(AppPreferences prefs) => [
        _tab(
            'tab_home',
            Icons.home_outlined,
            tr('Home'),
            tr('Removes the Home tab.'),
            !prefs.hideHome,
            (v) => prefs.setHideHome(!v)),
        _tab(
            'tab_live',
            Icons.live_tv_outlined,
            tr('Live TV'),
            tr('Removes the Live TV tab.'),
            !prefs.hideLiveTv,
            (v) => prefs.setHideLiveTv(!v)),
        _tab(
            'tab_movies',
            Icons.movie_outlined,
            tr('Movies'),
            tr('Removes the Movies tab and movie search results.'),
            !prefs.hideMovies,
            (v) => prefs.setHideMovies(!v)),
        _tab(
            'tab_shows',
            Icons.tv_outlined,
            tr('TV Shows'),
            tr('Removes the TV Shows tab and show search results.'),
            !prefs.hideShows,
            (v) => prefs.setHideShows(!v)),
        // Off by default (owner, 2026-12-05: "a toggle to put movies and
        // tv shows favorites to the main tab"). With Movies and TV Shows
        // both hidden it has nothing to show (AppPreferences.isTabHidden).
        if (!prefs.hideMoviesShows)
          _tab(
              'tab_favourites',
              Icons.star_outline,
              tr('Favourites'),
              tr('Adds a tab with your favourite movies and shows.'),
              prefs.showFavouritesTab,
              prefs.setShowFavouritesTab),
        if (!kAppStoreBinary && NewsService.instance != null)
          _tab(
              'tab_news',
              Icons.newspaper,
              tr('News'),
              tr('Adds a News tab: headlines from public news feeds for your country and region (Settings > News).'),
              prefs.showNewsTab,
              prefs.setShowNewsTab),
        if (!prefs.sportsOff)
          _tab(
              'tab_sports',
              Icons.sports_outlined,
              AppConstants.sportsTabName,
              tr('Removes Sports Trak from navigation and turns off Sports Mode.'),
              !prefs.hideSportsTrak,
              (v) => prefs.setHideSportsTrak(!v)),
        _tab(
            'tab_hub',
            Icons.local_movies_outlined,
            tr('Media Hub'),
            tr('Removes the Media Hub tab.'),
            !prefs.hideArchive,
            (v) => prefs.setHideArchive(!v)),
        if (MusicPlayer.supported || MusicPlayer.serverOnly)
          _tab(
              'tab_music',
              Icons.graphic_eq,
              'V-Musik',
              kAppStoreBinary
                  ? tr(
                      'Removes the V-Musik tab (music from your V-Musik server).')
                  : tr('Removes the V-Musik tab (music from YouTube Music).'),
              !prefs.hideMusic,
              (v) => prefs.setHideMusic(!v)),
        // Apple TV: the Tuliprox / Dispatcharr server's recordings, once
        // its DVR is on, and the network folder's videos once one is set
        // up.
        if (RecordingService.downloadsSupported ||
            (RecordingService.serverRecordingsOnly &&
                (Tuliprox.instance.serverDvr.value ||
                    DispatcharrDvr.instance.serverDvr.value ||
                    RecordingService.instance.networkFolderSet.value)))
          _tab(
              'tab_recordings',
              _recordingsTab
                  ? Icons.fiber_smart_record_outlined
                  : Icons.download_outlined,
              _recordingsTab ? tr('Recordings') : tr('Downloads'),
              _recordingsTab
                  ? tr('Removes the Recordings tab.')
                  : tr('Removes the Downloads tab.'),
              !prefs.hideRecordings,
              (v) => prefs.setHideRecordings(!v)),
        if (FamilyPhotos.instance.on)
          _tab(
              'tab_photos',
              Icons.photo_library_outlined,
              tr('Family photos'),
              tr('Removes Family photos from the menu of this profile. Photos still come in.'),
              !prefs.hideFamilyPhotos,
              (v) => prefs.setHideFamilyPhotos(!v)),
        _tab(
            'tab_multiview',
            Icons.grid_view,
            tr('Multiview'),
            tr('Removes the Multiview row and the player\'s Open in Multiview button.'),
            !prefs.hideMultiview,
            (v) => prefs.setHideMultiview(!v)),
      ];

  /// VesperTV's rows, games and titles on the TV's own home screen
  /// (Backup & devices).
  List<SettingsItem> _launcherRows(AppPreferences prefs) => [
        // Apple TV: the Top Shelf (LauncherChannels.topShelf).
        if ((Platform.isAndroid || isAppleTv) && prefs.isTelevision)
          SettingsToggle(
              id: 'launcher_rows',
              icon: Icons.home_outlined,
              title: tr('Show on the TV home screen'),
              help: isAppleTv
                  ? tr(
                      "Continue watching, new episodes, your Watch list and your favourite channels above the Apple TV's home screen when VesperTV is in its top row (Top Shelf).")
                  : tr(
                      "Continue watching and your Watch list in the launcher's Watch Next row, plus a row of your favourite channels. For Android TV launchers such as Projectivy."),
              value: prefs.launcherRows,
              onChanged: (v) {
                prefs.setLauncherRows(v);
                unawaited(LauncherChannels.instance.publish(force: true));
              }),
        if (Platform.isAndroid &&
            prefs.isTelevision &&
            prefs.launcherRows &&
            !prefs.sportsOff)
          SettingsToggle(
              id: 'launcher_live',
              icon: Icons.sports_score_outlined,
              title: tr('Live games on the TV home screen'),
              help: tr(
                  "A \"Live now in Sports\" row with the games on now in your Sports Trak leagues that one of your channels carries. A card plays the game's channel."),
              value: prefs.launcherLive,
              onChanged: (v) {
                prefs.setLauncherLive(v);
                unawaited(LauncherChannels.instance.publish(force: true));
              }),
        if (Platform.isAndroid &&
            prefs.isTelevision &&
            prefs.launcherRows &&
            !prefs.sportsOff)
          SettingsToggle(
              id: 'launcher_today',
              icon: Icons.event_outlined,
              title: tr("Today's games on the TV home screen"),
              help: tr(
                  "A \"Today's games\" row with every game of the day in your Sports Trak leagues, the ones to come included. A card plays the game's channel, or opens Sports Trak when none of your channels carries it."),
              value: prefs.launcherToday,
              onChanged: (v) {
                prefs.setLauncherToday(v);
                unawaited(LauncherChannels.instance.publish(force: true));
              }),
        // Android TV's global search (LauncherSearchProvider.kt).
        if (Platform.isAndroid && prefs.isTelevision)
          SettingsToggle(
              id: 'launcher_search',
              icon: Icons.manage_search,
              title: tr('Search from the TV home screen'),
              help: tr(
                  "The TV's own search finds your channels, movies and shows and opens them in VesperTV. Hidden channels and groups, groups locked with the PIN and adult groups never show there. Android TV home screens only: Google TV and Fire TV search only their partners' apps."),
              value: prefs.launcherSearch,
              onChanged: (v) {
                prefs.setLauncherSearch(v);
                unawaited(LauncherSearch.instance.refresh(force: true));
              }),
      ];

  SettingsChoice _paletteChoice(String id, AppPreferences prefs) =>
      SettingsChoice(
          id: id,
          icon: Icons.palette_outlined,
          title: tr('Theme color'),
          help: tr(
              'The colour of the focus outline, the selected tab and badges. Each profile has its own.'),
          options: [
            for (final p in AppPreferences.palettes)
              SettingsOption(p.id, tr(p.label)),
          ],
          selected: prefs.palette.id,
          dots: {
            for (final p in AppPreferences.palettes) p.id: p.swatch
          },
          onPick: (id) => prefs.setPalette(
              AppPreferences.palettes.firstWhere((p) => p.id == id)));

  SettingsChoice _languageChoice(String id, AppPreferences prefs) =>
      SettingsChoice(
          id: id,
          icon: Icons.translate,
          title: tr('Language'),
          help: tr('Follows the device language'),
          options: [
            for (final (code, _) in languages)
              SettingsOption(code, languageLabel(code),
                  subtitle: code == 'auto'
                      ? tr('Follows the device language')
                      : null),
          ],
          selected: prefs.language,
          onPick: _setLanguage);

  SettingsToggle _tab(String id, IconData icon, String title, String help,
          bool shown, ValueChanged<bool> onChanged) =>
      SettingsToggle(
          id: id,
          icon: icon,
          title: title,
          help: help,
          value: shown,
          onChanged: onChanged);

  /// A phone (no remote, no Home mini player).
  bool _isPhone(AppPreferences prefs) =>
      !prefs.isTelevision && !isDesktopTarget;

  /// The switches about a remote's highlight. They do nothing on a phone,
  /// but they sync: with Sync on it has them for its TVs (Andrew12345,
  /// Discord, 2026-12-29: his phone is the mother ship and the switch he
  /// looked for on it wasn't there, in Appearance or in search).
  bool _highlightRows(AppPreferences prefs) =>
      !_isPhone(prefs) ||
      context.watch<CloudSyncService?>()?.status == SyncStatus.on;

  /// [help], on a phone with what the switch is for there.
  String _highlightHelp(AppPreferences prefs, String help) => _isPhone(prefs)
      ? '$help ${tr('For your TVs and computers: Sync takes it there. It changes nothing on this touch screen.')}'
      : help;

  /// Back to home first: main.dart remounts home on a language change, but
  /// routes already pushed above it would keep their old-language strings.
  Future<void> _setLanguage(String value) async {
    if (value == L10n.setting) return;
    final prefs = _prefs;
    Navigator.of(context).popUntil((route) => route.isFirst);
    await prefs.setLanguage(value);
  }

  // --------------------------------------------------------------- playback

  SettingsCategory _playback(AppPreferences prefs) {
    final player = Platform.isAndroid || usesMediaKit;
    final audio = _storage.getPreferredAudioLanguage();
    final subtitles = _storage.getPreferredSubtitleLanguage();
    final subtitleLook = prefs.subtitleStyle;
    final styleHelp = tr(
        'Text subtitles and closed captions, on this device. Picture subtitles (DVB, PGS) keep their own look. Also in the player\'s Subtitles menu.');
    final archive = context.watch<ArchiveService?>();
    return SettingsCategory(
      id: 'playback',
      icon: Icons.play_circle_outline,
      title: tr('Playback'),
      description:
          tr('Video, audio, subtitles, trailers and player behaviour.'),
      sections: [
        SettingsSection(title: tr('Player'), [
          SettingsChoice(
              id: 'player_bar_transparency',
              icon: Icons.opacity,
              title: tr('Player bar transparency'),
              help: tr(
                  "The channel info bar at the bottom and the movie / episode bar. 0% is solid, 15% as before, 100% is clear."),
              options: [
                for (var p = 0; p <= 100; p += 10)
                  SettingsOption('$p', tr('{percent}%', {'percent': '$p'})),
              ],
              selected: '${prefs.playerBarTransparency}',
              // Left/Right step by 5, between the menu's 10s.
              valueText: tr(
                  '{percent}%', {'percent': '${prefs.playerBarTransparency}'}),
              onPick: (v) => prefs.setPlayerBarTransparency(int.parse(v)),
              onStep: (dir) => prefs.setPlayerBarTransparency(
                  (prefs.playerBarTransparency + 5 * dir).clamp(0, 100))),
          SettingsChoice(
              id: 'player_options_transparency',
              icon: Icons.opacity,
              title: tr('Options row transparency'),
              help: tr(
                  "The row of buttons you open with Down (Channels, Subtitles, Multiview...). 0% is solid, 15% as before, 100% is clear."),
              options: [
                for (var p = 0; p <= 100; p += 10)
                  SettingsOption('$p', tr('{percent}%', {'percent': '$p'})),
              ],
              selected: '${prefs.playerOptionsTransparency}',
              // Left/Right step by 5, between the menu's 10s.
              valueText: tr('{percent}%',
                  {'percent': '${prefs.playerOptionsTransparency}'}),
              onPick: (v) => prefs.setPlayerOptionsTransparency(int.parse(v)),
              onStep: (dir) => prefs.setPlayerOptionsTransparency(
                  (prefs.playerOptionsTransparency + 5 * dir).clamp(0, 100))),
          SettingsChoice(
              id: 'skip_seconds',
              icon: Icons.replay_10,
              title: tr('Skip buttons'),
              help: tr(
                  'How far one press of the back / ahead buttons and the remote\'s Rewind / Fast-forward jumps, on movies, episodes, catch-up and paused live TV. Holding them still jumps further and further.'),
              options: [
                for (final sec in SkipStep.choices)
                  SettingsOption(
                      '$sec', tr('{seconds} s', {'seconds': '$sec'})),
              ],
              selected: '${_storage.getSkipSeconds()}',
              onPick: (v) => _save(() async {
                    final sec = int.parse(v);
                    await _storage.setSkipSeconds(sec);
                    SkipStep.seconds = sec;
                  })),
          // A TV remote's own seek steps, apart from the buttons above
          // (also the player's options row > Seek).
          if (prefs.isTelevision) ...[
            SettingsChoice(
                id: 'seek_picture',
                icon: Icons.swap_horiz,
                title: tr('Seek with Left / Right'),
                help: tr(
                    'How far one press of Left or Right seeks in a movie or an episode, with nothing on screen. Hold it to go faster; on a Media Hub title, holding Right opens its Sources. Off: Right opens the Sources at once.'),
                options: [
                  for (final sec in SeekStep.pictureChoices)
                    SettingsOption('$sec', SeekStep.label(sec)),
                ],
                selected: '${SeekStep.picture}',
                onPick: (v) => _save(() async {
                      final sec = int.parse(v);
                      await _storage.setSeekPictureSeconds(sec);
                      SeekStep.pictureChoice = sec;
                    })),
            SettingsChoice(
                id: 'seek_bar',
                icon: Icons.linear_scale,
                title: tr('Seek bar'),
                help: tr(
                    "How far one press of Left or Right moves on the player's seek bar (OK, then Up). Hold it to go faster."),
                options: [
                  for (final sec in SeekStep.barChoices)
                    SettingsOption('$sec', SeekStep.label(sec)),
                ],
                selected: '${SeekStep.bar}',
                // Following Skip buttons, it can be a step that isn't in
                // its own list (5 s, 15 s).
                valueText: SeekStep.label(SeekStep.bar),
                onPick: (v) => _save(() async {
                      final sec = int.parse(v);
                      await _storage.setSeekBarSeconds(sec);
                      SeekStep.barChoice = sec;
                    })),
          ],
          // A keyboard: Left / Right are the Skip buttons above.
          if (isDesktopTarget) ...[
            SettingsChoice(
                id: 'seek_arrows',
                icon: Icons.unfold_more,
                title: tr('Up / Down keys'),
                help: tr(
                    'How far the Up and Down arrows jump in a movie, an episode or a recording. Left and Right follow Skip buttons above. On a live channel, Up and Down change the channel.'),
                options: [
                  for (final sec in SeekKeys.arrowChoices)
                    SettingsOption(
                        '$sec',
                        sec < 60
                            ? tr('{seconds} s', {'seconds': '$sec'})
                            : tr('{min} min', {'min': '${sec ~/ 60}'})),
                ],
                selected: '${_storage.getSeekKeys().arrows}',
                onPick: (v) =>
                    _save(() => _storage.setSeekArrowSeconds(int.parse(v)))),
            SettingsChoice(
                id: 'seek_pages',
                icon: Icons.keyboard_double_arrow_up,
                title: tr('Page Up / Page Down keys'),
                help: tr(
                    'How far Page Up and Page Down jump in a movie, an episode or a recording. On a live channel, they change the channel.'),
                options: [
                  for (final sec in SeekKeys.pageChoices)
                    SettingsOption(
                        '$sec', tr('{min} min', {'min': '${sec ~/ 60}'})),
                ],
                selected: '${_storage.getSeekKeys().pages}',
                onPick: (v) =>
                    _save(() => _storage.setSeekPageSeconds(int.parse(v)))),
          ],
          // TV boxes: VesperTV's PiP window or Android's own (TvSystemPip).
          if (TvPip.supported)
            SettingsChoice(
                id: 'pip_style',
                icon: Icons.picture_in_picture_alt_outlined,
                title: tr('PiP window style'),
                help:
                    '${tr("How the player's PiP plays over other apps. Automatic: VesperTV's own window when the box allows Display over other apps, else Android's picture in picture. Google TV's home screen hides VesperTV's window: pick Android's picture in picture there.")} '
                    '${tr('On this box: {style}.', {
                      'style': switch (TvPip.instance.styleNow) {
                        TvPipStyle.system => tr("Android's picture in picture"),
                        TvPipStyle.window => tr("VesperTV's window"),
                        _ => tr('No PiP'),
                      }
                    })}',
                options: [
                  SettingsOption(TvPipStyle.automatic.name, tr('Automatic')),
                  SettingsOption(
                      TvPipStyle.window.name, tr("VesperTV's window"),
                      dimmed: !TvPip.instance.windowAvailable,
                      subtitle: TvPip.instance.windowAvailable
                          ? null
                          : tr("This box doesn't offer it")),
                  SettingsOption(TvPipStyle.system.name,
                      tr("Android's picture in picture"),
                      dimmed: !TvPip.instance.systemAvailable,
                      subtitle: TvPip.instance.systemAvailable
                          ? null
                          : tr("This box doesn't offer it")),
                ],
                selected: TvPip.instance.style.name,
                onPick: (v) => _save(() => TvPip.instance.setStyle(
                    TvPipStyle.values.asNameMap()[v] ?? TvPipStyle.automatic))),
          // Android only: other systems keep their own player.
          if (ExternalPlayer.onAndroid()) ..._externalPlayer(),
        ]),
        // Windows: the same settings through mpv (DesktopAudio).
        if (player)
          SettingsSection(title: tr('Audio & subtitles'), [
            SettingsChoice(
                id: 'audio_language',
                icon: Icons.record_voice_over_outlined,
                title: tr('Preferred audio language'),
                help: tr(
                    'Movies and episodes use these languages when available. Your manual track choices take priority when resuming.'),
                options: [
                  SettingsOption('', tr('Source default')),
                  for (final code in trackLanguages)
                    SettingsOption(code, languageName(code)),
                ],
                selected: audio,
                onPick: (v) =>
                    _saveViewer(() => _storage.setPreferredAudioLanguage(v))),
            SettingsChoice(
                id: 'subtitle_language',
                icon: Icons.subtitles_outlined,
                title: tr('Preferred subtitle language'),
                help: tr(
                    'Movies and episodes use these languages when available. Your manual track choices take priority when resuming.'),
                options: [
                  SettingsOption('off', tr('Off')),
                  for (final code in trackLanguages)
                    SettingsOption(code, languageName(code)),
                ],
                selected: subtitles,
                onPick: (v) => _saveViewer(
                    () => _storage.setPreferredSubtitleLanguage(v))),
            // A user via the owner, 2026-11-29: "customize subtitles? Such
            // as font or removing the black box". Device-only (a TV and a
            // phone differ), like the size.
            SettingsChoice(
                id: 'subtitle_size',
                icon: Icons.format_size,
                title: tr('Subtitle size'),
                help: styleHelp,
                options: [
                  for (final (value, name) in AppPreferences.subtitleSizes)
                    SettingsOption('$value', tr(name)),
                ],
                selected:
                    '${AppPreferences.subtitleSizes.firstWhere((s) => s.$2 == AppPreferences.subtitleSizeName(prefs.subtitleScale)).$1}',
                onPick: (v) => prefs.setSubtitleScale(double.parse(v))),
            SettingsChoice(
                id: 'subtitle_position',
                icon: Icons.vertical_align_bottom,
                title: tr('Subtitle position'),
                help: styleHelp,
                options: [
                  for (final (id, name) in SubtitlePosition.choices)
                    SettingsOption(id, tr(name)),
                ],
                selected: prefs.subtitlePosition,
                onPick: prefs.setSubtitlePosition),
            SettingsChoice(
                id: 'subtitle_background',
                icon: Icons.branding_watermark_outlined,
                title: tr('Subtitle background'),
                help: styleHelp,
                options: [
                  for (final (id, name) in SubtitleStyle.backgrounds)
                    SettingsOption(id, tr(name)),
                ],
                selected: subtitleLook.background,
                onPick: prefs.setSubtitleBackground),
            SettingsChoice(
                id: 'subtitle_colour',
                icon: Icons.format_color_text,
                title: tr('Subtitle colour'),
                help: styleHelp,
                options: [
                  for (final (id, name) in SubtitleStyle.colours)
                    SettingsOption(id, tr(name)),
                ],
                selected: subtitleLook.colour,
                onPick: prefs.setSubtitleColour),
            SettingsChoice(
                id: 'subtitle_font',
                icon: Icons.font_download_outlined,
                title: tr('Subtitle font'),
                help: styleHelp,
                options: [
                  for (final (id, name) in SubtitleStyle.fonts)
                    SettingsOption(id, tr(name)),
                ],
                selected: subtitleLook.font,
                onPick: prefs.setSubtitleFont),
            SettingsAction(
                id: 'audio_delay',
                icon: Icons.av_timer,
                title: tr('Audio delay'),
                value: AudioDelay.label(prefs.audioDelayMs),
                help: tr(
                    'For sound that is ahead of or behind the picture. Also in the player: Audio sync.'),
                run: showAudioDelayAdjuster),
            // Apple TV: mpv's tvOS audio output can't pass a bitstream
            // through (dev-notes/apple-tv-parity-plan.md point 4); 5.1 goes
            // out as multichannel PCM.
            if (!isAppleTv)
              SettingsToggle(
                  id: 'audio_passthrough',
                  icon: Icons.surround_sound_outlined,
                  title: tr('Surround passthrough (Dolby Atmos)'),
                  help: tr(
                      'Sends Dolby Digital, Dolby Atmos and DTS sound to your soundbar or receiver untouched (HDMI passthrough), so it can play Atmos. Off: this device turns that sound into plain stereo/5.1 first, so Atmos is lost. While on, the volume of that sound is set on your TV or receiver only, and if you hear nothing on a channel, turn this off. Multiview always uses plain sound (passthrough there kept muted screens playing). Applies from the next channel.'),
                  value: prefs.audioPassthrough,
                  onChanged: prefs.setAudioPassthrough),
          ]),
        // iPhone / iPad / Apple TV on iOS / tvOS 18+ with AetherEngine in the
        // build (PlayerEngine, dev-notes/aether-engine.md).
        if ((isAppleTv || isIosTarget) && PlayerEngine.aetherAvailable)
          SettingsSection(title: tr('Video player'), [
            SettingsChoice(
                id: 'player_engine',
                icon: Icons.movie_filter_outlined,
                title: tr('Video player'),
                help: tr(
                    "Automatic: full screen goes on with mpv, on the preview's own stream, and uses AetherEngine (through Apple's own video player) for Dolby Vision and HDR, so the TV switches to its HDR mode, and for Dolby Atmos or TrueHD sound that its tags or name announce, so Atmos with height reaches your receiver. A channel or film that played that way once opens with AetherEngine straight away. A stream AetherEngine can't open plays with mpv. AetherEngine: every full screen, never switches to mpv (also Atmos that nothing announced). mpv: the player VesperTV always had. The preview, the mini player and Multiview always use mpv. Applies from the next channel or movie."),
                options: [
                  SettingsOption('auto', tr('Automatic')),
                  const SettingsOption('aether', 'AetherEngine'),
                  const SettingsOption('mpv', 'mpv'),
                ],
                selected: prefs.playerEngine.id,
                onPick: (id) =>
                    prefs.setPlayerEngine(PlayerEngineChoice.parse(id))),
          ]),
        // Android (DisplayMatch) and Apple TV (AppleTvDisplayMatch, frame
        // rate only); a computer follows its monitor.
        if (Platform.isAndroid || isAppleTv)
          SettingsSection(
              title:
                  isAppleTv ? tr('Frame rate') : tr('Frame rate & resolution'),
              [
                SettingsToggle(
                    id: 'match_frame_rate',
                    icon: Icons.slow_motion_video,
                    title: tr('Match frame rate'),
                    help: isAppleTv
                        ? tr(
                            'Switches the TV to the video\'s frame rate when it starts (50 Hz for UK and European channels, 24 Hz for films), for smooth motion. Also turn on Match Frame Rate in the Apple TV\'s Settings > Video and Audio > Match Content (tvOS 17 or newer). The screen goes black for a second or two while the TV switches; channels with the same rate don\'t switch again.')
                        : tr(
                            'Switches the TV to the video\'s frame rate a few seconds after it starts (50 Hz for UK and European channels, 24 Hz for films), for smooth motion. The screen goes black for a second or two while the TV switches; channels with the same rate don\'t switch again. Leaving the app gives the TV its own setting back.'),
                    value: prefs.matchFrameRate,
                    onChanged: prefs.setMatchFrameRate),
                if (prefs.matchFrameRate)
                  SettingsToggle(
                      id: 'match_50_60',
                      icon: Icons.swap_vert,
                      title: tr('Only switch between 50 and 60 Hz'),
                      help: tr(
                          'Films at 24 frames per second keep the current rate, so fewer switches.'),
                      value: prefs.match5060Only,
                      onChanged: prefs.setMatch5060Only),
                // tvOS has no resolution matching: the Apple TV scales.
                if (!isAppleTv)
                  SettingsToggle(
                      id: 'match_resolution',
                      icon: Icons.hd_outlined,
                      title: tr('Match resolution'),
                      help: tr(
                          'Switches the TV to the video\'s resolution (1080p, 4K…) so the TV does the upscaling. Off: this device scales every video to its current resolution.'),
                      value: prefs.matchResolution,
                      onChanged: prefs.setMatchResolution),
                // Apple TV already matches in full screen only.
                if (!isAppleTv &&
                    (prefs.matchFrameRate || prefs.matchResolution))
                  SettingsToggle(
                      id: 'match_full_screen_only',
                      icon: Icons.fullscreen,
                      title: tr('Only in full screen'),
                      help: tr(
                          'The small preview (guide, Home, Sports Trak) never switches the TV. In full screen it switches after about 2 seconds, so channels you skip past quickly don\'t.'),
                      value: prefs.matchFullScreenOnly,
                      onChanged: prefs.setMatchFullScreenOnly),
              ]),
        if (player)
          SettingsSection(title: tr('TV Shows'), [
            SettingsChoice(
                id: 'up_next',
                icon: Icons.queue_play_next,
                title: tr('Play the next episode'),
                help: tr(
                    'On TV show episodes, the Up Next card counts down and the next episode starts by itself. Never: no countdown; the episode plays to its end.'),
                options: [
                  SettingsOption('early', tr('30 seconds before the end')),
                  SettingsOption('end', tr('When the episode ends')),
                  SettingsOption('off', tr('Never')),
                ],
                selected: _storage.getUpNextMode(),
                onPick: (v) => _save(() => _storage.setUpNextMode(v))),
            SettingsToggle(
                id: 'skip_intro',
                icon: Icons.skip_next_outlined,
                title: tr('Skip intro and credits button'),
                help: tr(
                    'On TV show episodes, a button skips the intro, the recap and the credits (or plays the next episode). Press OK while it shows. Times come from IntroDB (introdb.app), a free community database: it is asked with the show\'s IMDb id, season and episode number, nothing else.'),
                value: _storage.getSkipSegments(),
                onChanged: (v) => _save(() => _storage.setSkipSegments(v))),
          ]),
        if (player)
          SettingsSection(title: tr('Live TV'), [
            SettingsChoice(
                id: 'live_buffer',
                icon: Icons.network_check,
                title: tr('Live buffer'),
                help: tr(
                    '{size}. Live channels store this much before playing, so short dropouts from the server don\'t show. Bigger hides longer dropouts, but channels start later and play that much behind live. Applies from the next channel.',
                    {'size': tr(liveBufferName(_storage.getLiveBufferMs()))}),
                options: [
                  for (final (ms, label) in liveBufferChoices())
                    SettingsOption('$ms', tr(label)),
                ],
                selected: '${_storage.getLiveBufferMs()}',
                onPick: (v) => _save(() async {
                      final ms = int.parse(v);
                      await _storage.setLiveBufferMs(ms);
                      await VodBuffering.setLiveBufferDefault(ms);
                    })),
            // The Android player (vendored ExoPlayer's Timeshift) and the
            // media_kit one (mpv's cache on disk, DesktopTimeshift).
            if (Platform.isAndroid || usesMediaKit)
              SettingsChoice(
                  id: 'live_rewind',
                  icon: Icons.history,
                  title: tr('Pause & rewind live TV'),
                  help: Platform.isAndroid
                      ? tr(
                          'Live channels keep their last minutes on this device while you watch, on the same connection: Pause stops the picture, not the stream, and Play carries on where you paused. The back / ahead buttons and Rewind go back and forward in it (a replay), LIVE jumps to now. Uses storage while you watch (about 2 GB for 30 minutes of an HD channel, deleted when you change channel); with little free space it keeps about 30 seconds in memory. Channels in the HLS format (.m3u8) don\'t have it. Applies from the next channel.')
                      : tr(
                          'Live channels keep their last minutes on this device while you watch in full screen, on the same connection: Pause stops the picture, not the stream, and Play carries on where you paused. The back / ahead buttons go back and forward in it, LIVE jumps to now; with a remote, Up from the buttons reaches the timeline (Left / Right, then OK). Uses storage while you watch: the copy grows while the channel plays (about 3 GB an hour for an HD channel) up to {gb} GB on this device, then the channel opens again at live for a moment. It is deleted when you change channel or stop. Applies from the next channel.',
                          {'gb': '${copyLimitGb()}'}),
                  options: [
                    for (final m in LiveTimeshift.choices)
                      SettingsOption('$m',
                          m == 0 ? tr('Off') : tr('{m} min', {'m': '$m'})),
                  ],
                  selected: '${_storage.getLiveRewindMinutes()}',
                  onPick: (v) => _save(() async {
                        final m = int.parse(v);
                        await _storage.setLiveRewindMinutes(m);
                        LiveTimeshift.minutes = m;
                      })),
            // Reddit, 2026-12-11: the channel went on playing on Home and
            // Sports Trak. On by default (owner, 2026-10-20).
            if (!prefs.homeHidden || !prefs.sportsTabHidden)
              SettingsToggle(
                  id: 'keep_live_on_pages',
                  icon: Icons.play_circle_outline,
                  title: tr('Keep playing on Home and Sports Trak'),
                  help: tr(
                      'A live channel playing in the guide goes on playing when you open Home (in its mini player) or {tab}. Off: it stops when you leave the guide and plays again when you come back to it. Just for this profile.',
                      {'tab': AppConstants.sportsTabName}),
                  value: prefs.keepLiveOnPages,
                  onChanged: prefs.setKeepLiveOnPages),
            SettingsToggle(
                id: 'panel_keep_open',
                icon: Icons.view_sidebar_outlined,
                title: tr('Keep the side panel open'),
                help: tr(
                    'Left in the full-screen player opens the side panel (Last channels, My Teams, Live now). On: it stays open after you pick a channel. Back closes it.'),
                value: prefs.panelKeepOpen,
                onChanged: prefs.setPanelKeepOpen),
            SettingsToggle(
                id: 'panel_zap_on_move',
                icon: Icons.swap_vert,
                title: tr('Switch channels while moving in the side panel'),
                keywords: 'preview autoplay auto play change channel scroll '
                    'highlight zap',
                help: tr(
                    'The channel changes when the highlight stops on it, without pressing OK. The side panel stays open.'),
                value: prefs.panelZapOnMove,
                onChanged: prefs.setPanelZapOnMove),
            SettingsToggle(
                id: 'catchup_keep_playing',
                icon: Icons.history_toggle_off,
                title: tr('Keep playing after the programme'),
                help: tr(
                    "Off: catch-up pauses when the programme you picked ends, so the next one doesn't start on its own; press Play to carry on. On: it keeps going like the channel did."),
                value: _storage.getCatchupKeepPlaying(),
                onChanged: (v) =>
                    _save(() => _storage.setCatchupKeepPlaying(v))),
            // Critical (#suggestions "Track connections", 2026-12-02);
            // owner: "behind a toggle in playback - call it: connection
            // check". Off: nothing is asked (ConnectionCheck.pick).
            SettingsToggle(
                id: 'connection_check',
                icon: Icons.lan_outlined,
                title: tr('Connection check'),
                help: tr(
                    'Before a live channel opens, VesperTV asks your provider how many of the account\'s connections are in use. When the account is full (another TV, a Multiview screen), the same channel plays from another of your playlists instead of cutting the other stream. Xtream playlists only, for channels another playlist also has. It can add a moment to those channel starts.'),
                value: _storage.getConnectionCheck(),
                onChanged: (v) => _save(() => _storage.setConnectionCheck(v))),
            // HVACMike (onn 4K Pro): leaving with Home kept the provider's
            // connection for minutes. Owner, 2026-12-12: behind a switch,
            // off (warm returns stay as quick as before).
            // Apple TV: at once (tvOS suspends the app: AppleTvComeback).
            // Not iPhone / iPad: a live channel plays on in the background
            // there (its sound), so the connection is in use.
            if (Platform.isAndroid || isAppleTv)
              SettingsToggle(
                  id: 'free_connection_away',
                  icon: Icons.link_off,
                  title: tr('Free the connection when you leave'),
                  help: isAppleTv
                      ? tr(
                          'With a live channel playing, VesperTV lets go of its connection to your provider as soon as you leave the app (the TV button, another app, the screen saver), so another TV or app can use your account. Coming back plays the channel again at live.')
                      : tr(
                          'With a live channel playing, VesperTV lets go of its connection to your provider 2 minutes after you leave the app with the Home button, so another TV or app can use your account. Coming back plays the channel again at live, a moment slower than usual.'),
                  value: _storage.getFreeConnectionAway(),
                  onChanged: (v) =>
                      _save(() => _storage.setFreeConnectionAway(v))),
          ]),
        SettingsSection(title: 'V-Musik', [
          // V-Musik's own settings (owner, 2026-12-05: "I also don't see the
          // settings for Musik"): the YouTube Music account, the sound.
          if ((MusicPlayer.supported || MusicPlayer.serverOnly) &&
              !prefs.hideMusic)
            SettingsLink(
                id: 'music_settings',
                icon: Icons.tune,
                title: tr('V-Musik settings'),
                subtitle: kAppStoreBinary
                    ? tr('Sound, look and storage')
                    : tr('YouTube Music account, bars, sound'),
                page: (_) => const MusicSettingsScreen()),
        ]),
        SettingsSection(title: tr('Movies & TV Shows'), [
          if (archive != null)
            SettingsToggle(
                id: 'hub_largest_file',
                icon: Icons.sd_storage_outlined,
                title: tr('Automatically play the largest file'),
                help: tr(
                    'Use the largest known file size when starting a title. Resume keeps your selected stream.'),
                value: archive.autoPlayLargest,
                onChanged: archive.setAutoPlayLargest),
          // The source list's own button opens this too, but with Auto-play
          // on that list closes by itself before anyone can reach it
          // (Etherune, Discord, 2026-12-29).
          if (archive != null)
            SettingsAction(
                id: 'hub_auto_play',
                icon: Icons.playlist_play,
                title: tr('Auto-play preferred stream'),
                keywords: 'autoplay reset choose a stream source list',
                subtitle: [
                  tr('Preferred source'),
                  tr('Preferred audio language'),
                  tr('Maximum quality'),
                  tr('Prefer SDR'),
                ].join(' · '),
                help: tr(
                    'If no stream matches, choose one manually. Format and language information comes from your sources.'),
                value: ArchivePlaybackPreferences.read(_storage).autoPlay
                    ? tr('On')
                    : tr('Off'),
                run: showArchivePlaybackSettings),
          if (archive != null)
            SettingsToggle(
                id: 'hub_iptv_sources',
                icon: Icons.live_tv_outlined,
                title: tr('IPTV copies in Sources'),
                help: tr(
                    'When you start a Media Hub movie or episode, its Sources list also offers the same title from your IPTV playlists (matched by name and year, or TMDB id). Off by default.'),
                value: archive.iptvSources,
                onChanged: archive.setIptvSources),
          // Vesper Home (KC900/vesper-home#9; owner, 2026-12-18): a
          // vespertv://title link from another app, when both Media Hub and
          // the playlists have the title (TitleLinkOpens). Title links reach
          // Android only (Apple TV's AppDelegate takes launcher links alone).
          if (archive != null && Platform.isAndroid)
            SettingsChoice(
                id: 'title_link_opens',
                icon: Icons.open_in_browser,
                title: tr('Titles opened from other apps'),
                help: tr(
                    'When another app (a launcher such as Vesper Home) opens a movie or show that both Media Hub and your playlists have: ask each time, or open its Media Hub page or its playlist page right away. A title only one of them has opens there.'),
                options: [
                  SettingsOption(TitleLinkOpens.ask.name, tr('Ask each time')),
                  SettingsOption(TitleLinkOpens.hub.name, tr('Media Hub')),
                  SettingsOption(
                      TitleLinkOpens.playlists.name, tr('My playlists')),
                ],
                selected: TitleLinkOpens.of(_storage.getTitleLinkOpens()).name,
                onPick: (v) =>
                    _saveViewer(() => _storage.setTitleLinkOpens(v))),
          // The Android player only (vendored ExoPlayer's ReadAhead).
          if (Platform.isAndroid) ...[...fasterDownloads(), dolbyVision7()],
          SettingsLink(
              id: 'stream_badges',
              floating: true,
              icon: Icons.local_offer_outlined,
              title: tr('Stream badges'),
              subtitle:
                  tr('Picture badges on Media Hub sources (4K, HDR, Atmos…)'),
              page: (_) => const StreamBadgesScreen()),
          SettingsToggle(
              id: 'auto_trailers',
              icon: Icons.movie_outlined,
              title: tr('Automatic trailers'),
              help: [
                tr('Play available trailers automatically with sound on IPTV and Media Hub movie and show pages.'),
                if (!kAppStoreBinary && Platform.isAndroid)
                  tr("On Fire TV sticks, a trailer that needs YouTube's own player plays full screen."),
              ].join(' '),
              value: prefs.autoTrailers,
              onChanged: prefs.setAutoTrailers),
          if (YouTubeStreams.supported)
            SettingsToggle(
                id: 'card_trailers',
                icon: Icons.slideshow_outlined,
                title: tr('Trailers on Media Hub cards'),
                help: tr(
                    "Resting on a title in Media Hub's rows and collections plays its trailer with sound: in its card, or over the whole screen with the Full picture look (Expand collection: with Posters on Wide)."),
                value: prefs.cardTrailers,
                onChanged: prefs.setCardTrailers),
        ]),
      ],
    );
  }

  /// Player app + Open in the external player automatically
  /// (ExternalPlayer, device-only). Open in external player in the hold
  /// menus and the player's tile work whatever the automatic choice is.
  List<SettingsItem> _externalPlayer() {
    final mode = ExternalPlayerMode.fromName(_storage.getExternalPlayerMode());
    final chosen = _storage.externalPlayerAppChosen();
    final saved = _storage.getExternalPlayerApp();
    final listed = ExternalPlayer.instance.apps;
    final apps = listed ?? const <ExternalPlayerApp>[];
    final savedLabel = _storage.getExternalPlayerAppLabel() ?? saved ?? '';
    return [
      SettingsChoice(
          id: 'external_player_app',
          icon: Icons.apps,
          title: tr('Player app'),
          help: [
            tr('The app that opens streams with Open in external player (hold OK on a channel, movie or episode): one on this device that opens video links (install VLC, MX Player... to see it here), or Ask each time for Android\'s list. Once one is chosen, the player\'s options row has an External player button.'),
            // VLC hands back nothing: VesperTV reads its place from VLC's
            // playback service, which needs VLC's storage access.
            if (chosen && saved == ExternalPlayer.vlcPackage)
              tr('VLC: to keep your place, VLC needs storage access (Android Settings > Apps > VLC > Permissions). No sound? Turn on Digital audio output (passthrough) in VLC\'s Settings > Audio.'),
          ].join(' '),
          // Never set: nothing ticked, "Not set" beside the row; it works
          // as Ask each time.
          valueText: chosen ? null : tr('Not set'),
          options: [
            SettingsOption('', tr('Ask each time')),
            for (final app in apps) SettingsOption(app.package, app.label),
            // Picked before: not installed any more (dimmed), or the list
            // is still loading.
            if (saved != null && !apps.any((a) => a.package == saved))
              SettingsOption(saved, savedLabel, dimmed: listed != null),
          ],
          selected: chosen ? saved ?? '' : _notChosen,
          onPick: (v) => _save(() => _storage.setExternalPlayerApp(v,
              label: apps.where((a) => a.package == v).firstOrNull?.label ??
                  (v == saved ? savedLabel : null)))),
      SettingsChoice(
          id: 'external_player',
          icon: Icons.open_in_new,
          title: tr('Open in the external player automatically'),
          help: tr(
              'Off: only the streams you choose open in the Player app (Open in external player when you hold OK, or the player\'s External player button). Live TV, Movies & episodes or Everything: those open there by themselves instead of VesperTV\'s player. The guide preview, the Home mini player, Multiview, trailers, recordings and protected (DRM) channels still play here. VesperTV\'s own features (Live pause, catch-up controls, Multiview, recording, Sources, the Data pool overlay) don\'t work inside the other app. Movies and episodes carry on where you left them when the app tells VesperTV.'),
          options: [
            SettingsOption(ExternalPlayerMode.off.name, tr('Off')),
            SettingsOption(ExternalPlayerMode.live.name, tr('Live TV')),
            SettingsOption(
                ExternalPlayerMode.vod.name, tr('Movies & episodes')),
            SettingsOption(ExternalPlayerMode.all.name, tr('Everything')),
          ],
          selected: mode.name,
          onPick: (v) => _save(() => _storage.setExternalPlayerMode(v))),
    ];
  }

  /// Player app's value while never set (no option has it).
  static const _notChosen = '-';

  // ----------------------------------------------------------------- sports

  SettingsCategory _sports(AppPreferences prefs) {
    final playlists = _storage.getPlaylists()
      ..sort((a, b) => a.sortOrderFor('tv').compareTo(b.sortOrderFor('tv')));
    final countries = _storage.getSportsPreferredCountries();
    final preferred = _storage.getSportsPreferredPlaylist();
    // On for this profile (a playlist another profile keeps is off here).
    final off = _storage.getPlaylistsOff();
    // Another profile's own playlist isn't offered (step 5).
    final viewer = _storage.getActiveViewerId();
    bool on(PlaylistProfile p) =>
        p.enabled &&
        !off.contains(p.id) &&
        (p.owner == null || p.owner == viewer);
    final preferredGone =
        preferred != null && !playlists.any((p) => p.id == preferred && on(p));
    final favLeague = favoriteSportsLeague(_storage);
    return SettingsCategory(
      id: 'sports',
      icon: Icons.sports,
      title: AppConstants.sportsTabName,
      description: tr('Channel preferences and settings for {tab}.',
          {'tab': AppConstants.sportsTabName}),
      sections: [
        SettingsSection([
          SettingsToggle(
              id: 'sports_on',
              icon: Icons.sports_outlined,
              title: AppConstants.sportsTabName,
              help: tr(
                  "Off turns off every sports feature on this device: the tab, Sports Mode, the games on Home and on the TV home screen, goal alerts, game reminders and the player's game tabs. Your leagues, teams and picks are kept. To hide only the tab, use Settings > Interface > Tabs."),
              value: !prefs.sportsOff,
              onChanged: (v) => prefs.setSportsOff(!v)),
        ]),
        if (!prefs.sportsOff) ...[
          SettingsSection([
            SettingsToggle(
                id: 'sports_mode',
                icon: Icons.sports,
                title: tr('Sports Mode'),
                help: tr(
                    'Make Sports Trak your home, with your top five leagues at the side.'),
                value: prefs.sportsMode,
                onChanged: _setSportsMode),
          ]),
          SettingsSection(title: tr('Games'), [
            SettingsChoice(
                id: 'sports_layout',
                icon: Icons.view_list,
                title: tr('Games layout'),
                help: tr(
                    'Guide lists the day\'s games under the matchup, one per row, with the league, the score or start time and the channel. Moving through the leagues on the left shows their games. OK watches, OK again is full screen, hold OK opens the game menu. Cards stays the default. Saved for this viewer.'),
                options: [
                  SettingsOption('cards', tr('Cards'),
                      subtitle: tr('Game cards in rows')),
                  SettingsOption('guide', tr('Guide'),
                      subtitle: tr('A TV guide-style list, one game per row')),
                ],
                selected: _storage.getSportsLayout(),
                onPick: (v) => _saveViewer(() => _storage.setSportsLayout(v))),
            SettingsChoice(
                id: 'sports_card_size',
                icon: Icons.photo_size_select_large,
                title: tr('Game card size'),
                help: tr(
                    'Changes the game cards in {tab} rows, See all and Live now. Large is the original size. Saved for this viewer.',
                    {
                      'tab': AppConstants.sportsTabName
                    }),
                options: [
                  SettingsOption('large', tr('Large'),
                      subtitle: tr(
                          'The original size, for watching from across the room')),
                  SettingsOption('medium', tr('Medium'),
                      subtitle: tr('Smaller cards, more games on screen')),
                  SettingsOption('small', tr('Small'),
                      subtitle: tr(
                          'The most games on screen, for sitting close to the TV')),
                ],
                selected: _storage.getSportsCardSize(),
                onPick: (v) =>
                    _saveViewer(() => _storage.setSportsCardSize(v))),
            SettingsToggle(
                id: 'sports_hide_empty',
                icon: Icons.filter_list,
                title: tr('Hide leagues with no games'),
                help: tr(
                    'Follows the selected day in Sports Trak. Leagues stay visible while schedules are loading or unavailable. Your saved leagues and their order are kept in Edit leagues. Saved for this viewer.'),
                value: _storage.getSportsHideEmptyLeagues(),
                onChanged: (v) =>
                    _saveViewer(() => _storage.setSportsHideEmptyLeagues(v))),
            SettingsToggle(
                id: 'sports_open_favourite',
                icon: Icons.star_outline,
                title: tr('Open on my favourite league'),
                help: tr(
                    'Off: Sports Trak opens on All leagues. Your favourite league keeps its star.'),
                value: _storage.getSportsOpenFavourite(),
                onChanged: (v) =>
                    _saveViewer(() => _storage.setSportsOpenFavourite(v))),
            // App Store rules: no gambling content.
            if (!appStoreBuild)
              SettingsToggle(
                  id: 'sports_odds',
                  icon: Icons.trending_up,
                  title: tr('Show betting odds'),
                  help: tr(
                      'Odds come with the scores (one sportsbook, mostly North American leagues) and show before and during a game. Display only: {app} never takes bets or links to a sportsbook. Saved for this viewer.',
                      {
                        'app': AppConstants.appName
                      }),
                  value: _storage.getSportsShowOdds(),
                  onChanged: (v) =>
                      _saveViewer(() => _storage.setSportsShowOdds(v))),
          ]),
          SettingsSection(title: tr('Channels'), [
            SettingsLink(
                id: 'sports_countries',
                floating: true,
                icon: Icons.flag_outlined,
                title: tr('Preferred channel countries'),
                subtitle: tr(
                    'Prefer local channels while keeping other matches available'),
                help: tr(
                    'Prefer these countries among channels that match the game. With the United States chosen, the network the schedule lists (ABC, ESPN) goes before channels that only have the game in their name. Other countries remain available. Your game and team channel choices still come first.'),
                value: countries.isEmpty ? null : countries.join(', '),
                page: (_) => const SportsCountrySettingsScreen()),
            SettingsChoice(
                id: 'sports_playlist',
                icon: Icons.playlist_play,
                title: tr('Preferred playlist'),
                help: preferredGone
                    ? tr(
                        'Your preferred playlist is unavailable or disabled. Other matching playlists will be used.')
                    : tr(
                        'Among comparable game matches, prefer this playlist, then your preferred countries, then video quality. Your game and team channel choices still come first. Other playlists remain available.'),
                options: [
                  SettingsOption('', tr('No playlist preference')),
                  // A disabled playlist can't be picked; the saved one still
                  // shows (dimmed) so the viewer sees why it is not used.
                  for (final p in playlists)
                    if (on(p) || p.id == preferred)
                      SettingsOption(p.id, p.name,
                          subtitle: on(p) ? null : tr('Disabled'),
                          dimmed: !on(p)),
                ],
                valueText: preferredGone
                    ? playlists
                        .where((p) => p.id == preferred)
                        .map((p) => '${p.name} · ${tr('Disabled')}')
                        .firstOrNull
                    : null,
                selected: preferred ?? '',
                onPick: (v) => _saveViewer(() =>
                    _storage.setSportsPreferredPlaylist(v.isEmpty ? null : v))),
            SettingsToggle(
                id: 'sports_quality',
                icon: Icons.high_quality_outlined,
                title: tr('Prefer highest quality'),
                help: tr('Prefer higher-quality channels among game matches'),
                value: _storage.getSportsPreferQuality(),
                onChanged: (v) =>
                    _saveViewer(() => _storage.setSportsPreferQuality(v))),
            SettingsToggle(
                id: 'sports_hidden_groups',
                icon: Icons.visibility_off_outlined,
                title: tr('Find games in hidden groups'),
                help: tr(
                    'Game channels can also come from the live groups you hid, so a group hidden to keep the TV tidy still carries its games. Channels you hid one by one stay out. Never on a Kids profile. Saved for this viewer.'),
                value: _storage.getSportsSearchHiddenGroups(),
                onChanged: (v) =>
                    _saveViewer(() => _storage.setSportsSearchHiddenGroups(v))),
            if (!appStoreBuild)
              SettingsToggle(
                  id: 'sports_addon_games',
                  icon: Icons.travel_explore,
                  title: tr('Games from TV add-ons'),
                  help: tr(
                      "A game's menu and the player's This game tab also list its streams in your TV add-ons (Media Hub sources), after your playlists' channels. The add-ons are only asked when you open one of them. These streams can't be recorded. Saved for this viewer."),
                  value: _storage.getSportsAddonGames(),
                  onChanged: (v) =>
                      _saveViewer(() => _storage.setSportsAddonGames(v))),
            SettingsToggle(
                id: 'sports_redzone',
                icon: Icons.sports_football,
                title: tr('NFL RedZone button'),
                help: tr(
                    'The RedZone button beside Standings, shown when a playlist has an NFL RedZone channel. Saved for this viewer.'),
                value: !_storage.getSportsHideRedZone(),
                onChanged: (v) =>
                    _saveViewer(() => _storage.setSportsHideRedZone(!v))),
          ]),
          if (vPulseSupported)
            SettingsSection(title: tr('V-Pulse'), [
              SettingsToggle(
                  id: 'v_pulse_always_show',
                  icon: Icons.bolt,
                  title: tr('Always show the games'),
                  help: tr(
                      'V-Pulse flips through the live games in full screen. Its game cards hide after 5 seconds, because channels show their own score there. On = they stay. Saved for this viewer.'),
                  value: _storage.getVPulseAlwaysShow(),
                  onChanged: (v) =>
                      _saveViewer(() => _storage.setVPulseAlwaysShow(v))),
              SettingsChoice(
                  id: 'v_pulse_switch_mode',
                  icon: Icons.swap_horiz,
                  title: tr('Switch channel'),
                  help: tr(
                      'Choose whether moving along the game cards switches the channel after a brief pause, or waits until you press OK. Saved for this viewer.'),
                  options: [
                    SettingsOption('swap', tr('When resting on a card'),
                        subtitle:
                            tr('Switches automatically after a brief pause')),
                    SettingsOption('click', tr('When pressing OK'),
                        subtitle:
                            tr('Browse cards freely, then press OK to switch')),
                  ],
                  selected:
                      _storage.getVPulseSwitchOnClick() ? 'click' : 'swap',
                  onPick: (v) => _saveViewer(
                      () => _storage.setVPulseSwitchOnClick(v == 'click'))),
              SettingsChoice(
                  id: 'v_pulse_leagues',
                  icon: Icons.filter_list,
                  title: tr('Leagues'),
                  help: tr(
                      'Which live games V-Pulse opens with. You can also switch between your favourite league, all leagues or a single league anytime by holding Down in V-Pulse. Saved for this viewer.'),
                  options: [
                    SettingsOption('all', tr('All leagues'),
                        subtitle:
                            tr('Every live game in your Sports Trak leagues')),
                    SettingsOption('favorite', tr('Favourite league'),
                        subtitle: favLeague?.name ??
                            tr('Star a league in Edit leagues first'),
                        dimmed: favLeague == null),
                  ],
                  selected: _storage.getVPulseFavoriteLeagueOnly()
                      ? 'favorite'
                      : 'all',
                  onPick: (v) => _saveViewer(() =>
                      _storage.setVPulseFavoriteLeagueOnly(v == 'favorite'))),
            ]),
          // ESPN refuses most VPN servers (Reddit vpnify, Discord NordVPN,
          // 2026-12-03): the Sports helper add-on fetches the scores outside
          // the VPN for Sports Trak alone (SportsHelper).
          if (SportsHelper.supported)
            SettingsSection(title: tr('Scores with a VPN'), [
              SettingsAction(
                  id: 'sports_helper',
                  icon: Icons.vpn_lock_outlined,
                  title: SportsHelper.installed
                      ? tr('VPN helper installed')
                      : tr('Add the VPN helper'),
                  help: tr(
                      "ESPN, where Sports Trak gets its scores, and the service behind V-Musik and trailers refuse most VPN servers. The free VesperTV VPN helper is a small separate app: leave it out of your VPN (split tunneling) and scores, refused songs and trailers skip the VPN, while VesperTV and your channels stay in it. It only does that, only for VesperTV."),
                  value: SportsHelper.installed
                      ? tr('Leave it out of your VPN')
                      : null,
                  run: (context) async {
                    if (await SportsHelper.refresh() &&
                        SportsHelper.installedForPieces) {
                      _tell(tr(
                          'The VPN helper is installed. In your VPN app, leave VesperTV VPN helper out of the VPN (split tunneling).'));
                      return;
                    }
                    final message =
                        addonInstallMessage(await SportsHelper.install());
                    if (message != null && context.mounted) _tell(message);
                  }),
            ]),
          SettingsSection(title: tr('Goals alert'), [
            if (defaultTargetPlatform == TargetPlatform.android &&
                prefs.isTelevision)
              SettingsCustom(
                  id: 'goal_overlay_probe',
                  builder: (_) => const GoalOverlayProbeSettings()),
            SettingsToggle(
                id: 'goals_alert',
                icon: Icons.sports_score,
                title: tr('Goals alert'),
                help: tr(
                    'Show a top-left popup when a team in My Teams scores. Alerts follow the score feed and pause when scores are hidden.'),
                value: prefs.goalsAlert,
                onChanged: prefs.setGoalsAlert),
            SettingsToggle(
                id: 'goal_alert_photos',
                icon: Icons.portrait,
                title: tr('Player photos'),
                help: tr(
                    'In the bottom middle of the screen: who scored and who assisted, with their pictures. Hockey and American football have photos, soccer mostly the player\'s shirt. They come with the scorer\'s name, up to half a minute after the goal.'),
                value: _storage.getGoalAlertPhotos(),
                onChanged: (v) =>
                    _saveViewer(() => _storage.setGoalAlertPhotos(v))),
            SettingsChoice(
                id: 'goal_alert_delay',
                icon: Icons.timer_outlined,
                title: tr('Goals alert delay'),
                help: tr(
                    'Wait before showing a goal, so the popup doesn\'t come before you see it. Streams in HLS often run 20 to 30 seconds behind. Saved for this viewer.'),
                options: [
                  SettingsOption('0', tr('No delay')),
                  for (final s in const [15, 30, 60])
                    SettingsOption('$s', tr('{n} seconds', {'n': '$s'})),
                ],
                selected: '${_storage.getGoalAlertDelay()}',
                onPick: (v) => _saveViewer(
                    () => _storage.setGoalAlertDelay(int.tryParse(v) ?? 0))),
            SettingsToggle(
                id: 'transparent_popups',
                icon: Icons.blur_on,
                title: tr('Transparent popups'),
                help: tr(
                    'Reminders and goal alerts lose their background and outline, keeping only the logo and text.'),
                value: prefs.transparentPopups,
                onChanged: prefs.setTransparentPopups),
            SettingsAction(
                id: 'test_popup',
                icon: Icons.visibility_outlined,
                title: tr('Show a test popup'),
                help: tr('A sample goal alert for 8 seconds.'),
                run: (_) async => GoalsAlertOverlay.previewRequests.value++),
            SettingsToggle(
                id: 'sports_auto_play',
                icon: Icons.play_circle_outline,
                title: tr('Watch game button'),
                help: tr(
                    'When a reminded game is about to start, a Watch game button shows in the player for 10 minutes. Press Up from the player bar to reach it, then OK to switch to the game on its best channel. Set a reminder with a hold on the game. {app} must be open. Saved for this viewer.',
                    {
                      'app': AppConstants.appName
                    }),
                value: _storage.getSportsAutoPlay(),
                onChanged: (v) =>
                    _saveViewer(() => _storage.setSportsAutoPlay(v))),
          ]),
          SettingsSection(title: tr('Phone notifications'), [
            SettingsToggle(
                id: 'phone_reminders',
                icon: Icons.notifications_outlined,
                title: tr('Game reminders'),
                help: tr(
                    'Notify this phone for game reminders and subscribed goals, even when the app is closed. Saved for this viewer.'),
                value: _storage.getPhoneGameReminders(),
                onChanged: (v) =>
                    _saveViewer(() => _storage.setPhoneGameReminders(v))),
            SettingsToggle(
                id: 'phone_goals',
                icon: Icons.notifications_active_outlined,
                title: tr('Goal alerts'),
                help: tr(
                    'Notify this phone for game reminders and subscribed goals, even when the app is closed. Saved for this viewer.'),
                value: _storage.getPhoneGoalAlerts(),
                onChanged: (v) =>
                    _saveViewer(() => _storage.setPhoneGoalAlerts(v))),
          ]),
        ],
      ],
    );
  }

  /// Sports Mode changes the home: stop what plays and go back to the root
  /// (was SportsModeToggle).
  Future<void> _setSportsMode(bool value) async {
    final prefs = _prefs;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await context.read<PlaybackService>().stop();
      if (usesMediaKit) DesktopMiniPlayer.instance.clear();
      await prefs.setSportsMode(value);
      if (navigator.mounted) navigator.popUntil((route) => route.isFirst);
    } catch (_) {
      messenger?.showSnackBar(SnackBar(
          content: Text(tr('Could not change Sports Mode. Try again.'))));
    }
  }

  // --------------------------------------------------------------- profiles

  SettingsCategory _profiles(AppPreferences prefs) {
    final full = _storage.getResumeLastChannelAtStartup();
    final guide = !full && _storage.getResumeLastChannelInGuide();
    return SettingsCategory(
      id: 'profiles',
      icon: Icons.people_outline,
      title: tr('Profiles & startup'),
      description: tr('Who is watching, and what happens when the app opens.'),
      sections: [
        SettingsSection([
          SettingsLink(
              id: 'profiles',
              floating: true,
              icon: Icons.people_outline,
              title: tr('Profiles'),
              subtitle:
                  tr('Separate favorites, history & hidden groups per viewer'),
              page: (_) => const ProfilesScreen()),
          SettingsToggle(
              id: 'launch_with_profiles',
              icon: Icons.how_to_reg_outlined,
              title: tr('Launch with profiles selector'),
              help: tr(
                  'Choose a profile after the splash, before the app opens. Applies from the next start.'),
              value: prefs.launchWithProfiles,
              onChanged: prefs.setLaunchWithProfiles),
          SettingsChoice(
              id: 'profile_relock',
              icon: Icons.lock_clock_outlined,
              title: tr('Lock profiles again'),
              // Groups opened with the PIN follow the same clock.
              help:
                  '${tr('For profiles with Lock with PIN on: how long VesperTV can be left before it shows "Who is watching?" again.')} ${tr('Groups opened with the PIN lock again at the same time.')}',
              options: [
                SettingsOption('0', tr('Every time VesperTV is left')),
                SettingsOption('1', tr('After 1 minute')),
                for (final m in const [5, 15, 30])
                  SettingsOption('$m', tr('After {n} minutes', {'n': '$m'})),
                SettingsOption('60', tr('After 1 hour')),
              ],
              selected: '${prefs.profileRelockMinutes}',
              onPick: (v) => prefs.setProfileRelockMinutes(int.parse(v))),
        ]),
        SettingsSection(title: tr('Startup'), [
          SettingsChoice(
              id: 'start_section',
              icon: Icons.login,
              title: tr('Open on'),
              help: tr(
                  '{section}. Where the app opens after starting. With "Resume last channel in full screen" on, the channel then plays in the background instead.',
                  {
                    'section': prefs.startSection == 'music'
                        ? 'V-Musik'
                        : tr(AppPreferences.startSections
                            .firstWhere((s) => s.$1 == prefs.startSection,
                                orElse: () =>
                                    AppPreferences.startSections.first)
                            .$2)
                  }),
              options: [
                for (final (id, label) in prefs.availableStartSections)
                  id == 'music'
                      // A name, not translated; this device only (never
                      // synced), like every Open on choice.
                      ? SettingsOption(id, label,
                          subtitle: tr(
                              'No channel plays at start: music and live TV never play together.'))
                      : SettingsOption(id, tr(label)),
              ],
              selected: prefs.startSection,
              onPick: prefs.setStartSection),
          // One choice instead of two switches that turned each other off.
          SettingsChoice(
              id: 'resume_last_channel',
              icon: Icons.restore,
              title: tr('Resume last channel'),
              help: isDesktop
                  ? tr('What plays after the splash.')
                  : tr(
                      'What plays after the splash. Off: nothing plays at startup (a "Hold > to resume" reminder instead).'),
              options: [
                SettingsOption('full', tr('Full screen'),
                    subtitle: tr(
                        'Opens the last live channel full screen after the splash.')),
                SettingsOption('guide', tr('With the guide open'),
                    subtitle: tr(
                        'Plays the last live channel in the small preview, with the channel list.')),
                SettingsOption('off', tr('Off')),
              ],
              selected: full
                  ? 'full'
                  : guide
                      ? 'guide'
                      : 'off',
              onPick: (v) => _save(() async {
                    await _storage.setResumeLastChannelAtStartup(v == 'full');
                    await _storage.setResumeLastChannelInGuide(v == 'guide');
                  })),
          // Discord, 2026-11-27: open on Live TV after a restart / sleep.
          if (AutoStart.supported && prefs.isTelevision)
            SettingsChoice(
                id: 'auto_start',
                icon: Icons.power_settings_new,
                title: tr('Open by itself'),
                help: tr(
                    'Opens {app} when the box starts, or also when it wakes from sleep. It opens as usual: Open on and Resume last channel decide where.',
                    {'app': AppConstants.appName}),
                options: [
                  SettingsOption(AutoStart.off, tr('Off')),
                  SettingsOption(AutoStart.boot, tr('When the box starts'),
                      subtitle: tr('After a restart or a power cut.')),
                  SettingsOption(
                      AutoStart.wake, tr('When the box starts or wakes up'),
                      subtitle: tr(
                          'Waking up needs the free remote buttons add-on.')),
                ],
                selected: prefs.autoStart,
                onPick: _pickAutoStart),
          SettingsToggle(
              id: 'fast_startup',
              icon: Icons.bolt,
              title: tr('Fast startup'),
              help: tr(
                  'Opens the app without waiting for Movies and TV Shows to load; they fill in a few seconds later. For fast devices — leave it off on an older box if the app closes by itself right after starting. Applies from the next start.'),
              value: prefs.fastStartup,
              onChanged: prefs.setFastStartup),
          // Android and Apple TV: a computer always asks, an iPhone never
          // exits. Apple TV: the first Menu shows a hint, a second one leaves
          // (owner, 2026-11-28; off by default: App Review expects one Menu).
          if (Platform.isAndroid || isAppleTv)
            SettingsToggle(
                id: 'ask_before_exit',
                icon: Icons.exit_to_app,
                title: tr('Ask before exiting'),
                help: isAppleTv
                    ? tr(
                        "Menu on the first screen shows a hint, and a second Menu goes to the Apple TV Home screen, so one Menu too many doesn't close the app.")
                    : tr(
                        "Back on the first screen asks before leaving, so one Back too many doesn't close the app."),
                value: prefs.askBeforeExit,
                onChanged: prefs.setAskBeforeExit),
          SettingsToggle(
              id: 'background_sync',
              icon: Icons.sync,
              title: tr('Update in the background'),
              help: tr(
                  'When a content update is due, open on Live TV right away and update Movies and TV Shows behind it. They fill in over the next few minutes, and the remote can feel slower until it finishes. Applies from the next start.'),
              value: prefs.backgroundSync,
              onChanged: prefs.setBackgroundSync),
          if (ContentUpdates.switchShown)
            SettingsToggle(
                id: 'content_updates',
                icon: Icons.update,
                // Computers, iPhone, Apple TV: no update with the app
                // closed, only while it stays on screen unused.
                title: ContentUpdates.supported
                    ? tr('Update while VesperTV is closed')
                    : tr('Update while VesperTV is not in use'),
                help: ContentUpdates.supported
                    ? tr(
                        'The guide and your playlists update on their usual schedule even when the app is closed, so they are ready when you open it. Some boxes pause this in standby. Also while VesperTV stays on screen with nobody using it: never while something plays, records or V-Musik plays, or for 30 minutes after the remote.')
                    : tr(
                        'While VesperTV stays on screen with nobody using it, the guide and your playlists update on their usual schedule, so they are ready when you come back. Never while something plays, records or V-Musik plays, or for 30 minutes after the remote.'),
                value: prefs.contentUpdates,
                onChanged: prefs.setContentUpdates),
        ]),
      ],
    );
  }

  /// Open by itself as Settings picks it (the setup walkthrough's remote
  /// page): saved, then what this box still needs for it.
  Future<void> pickAutoStart(String choice) => _pickAutoStart(choice);

  /// Open by itself: saves the choice, then says what this box still needs
  /// for it (the add-on, or Android's Display over other apps), if anything.
  Future<void> _pickAutoStart(String choice) async {
    await _prefs.setAutoStart(choice);
    if (choice == AutoStart.off) return;
    final box = await RemoteKeys.status();
    final device = await AutoStart.status();
    final need = AutoStart.need(
        choice: choice,
        addon: box == null
            ? null
            : (
                installed: box.installed,
                connected: box.connected,
                version: box.version,
              ),
        device: device);
    if (!context.mounted) return;
    const app = AppConstants.appName;
    if (need == null) {
      _tell(choice == AutoStart.wake
          ? tr('Done: {app} opens by itself when the box starts or wakes up.',
              {'app': app})
          : tr('Done: {app} opens by itself when the box starts.',
              {'app': app}));
      return;
    }
    await _explainAutoStart(need);
  }

  void _tell(String text) => ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _explainAutoStart(AutoStartNeed need) async {
    const app = AppConstants.appName;
    const name = '$app remote buttons';
    final (title, text, action) = switch (need) {
      AutoStartNeed.installAddon => (
          tr('Waking up needs the add-on'),
          tr('Android doesn\'t tell a sleeping app that the box woke up. The free "{name}" add-on can: it opens {app} when the box wakes up or starts. Install it, then turn it on in Android\'s Accessibility settings.',
              {'name': name, 'app': app}),
          tr('Install the add-on'),
        ),
      AutoStartNeed.updateAddon => (
          tr('Update the add-on'),
          tr('This needs the newest "{name}" add-on: it opens {app} when the box wakes up or starts.',
              {'name': name, 'app': app}),
          tr('Update the add-on'),
        ),
      AutoStartNeed.turnOnAddon => (
          tr('Turn on the add-on'),
          tr('Turn on "{name}" in Android\'s Accessibility settings. If Android says it is a restricted setting, allow restricted settings in its App info first. Remote buttons has both.',
              {'name': name}),
          tr('Open Remote buttons'),
        ),
      AutoStartNeed.allowOverlay => (
          tr('Allow Display over other apps'),
          tr('To open by itself after a restart, Android needs {app} allowed to display over other apps: turn it on for {app} on the next screen. The free remote buttons add-on can open it instead.',
              {'app': app}),
          tr('Open the setting'),
        ),
      AutoStartNeed.overlayHidden => (
          tr('One more step'),
          tr('This box hides Android\'s Display over other apps page. The free "{name}" add-on opens {app} instead: Settings > Backup & devices > Remote buttons.',
              {'name': name, 'app': app}),
          tr('Open Remote buttons'),
        ),
    };
    final go = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(action),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Later')),
          ),
        ],
      ),
    );
    if (go != true || !context.mounted) return;
    switch (need) {
      case AutoStartNeed.installAddon || AutoStartNeed.updateAddon:
        final message = addonInstallMessage(await RemoteKeys.installAddon());
        if (message != null && context.mounted) _tell(message);
      case AutoStartNeed.turnOnAddon || AutoStartNeed.overlayHidden:
        await openSettingsPage<void>(
            context, (_) => const RemoteButtonsScreen());
      case AutoStartNeed.allowOverlay:
        if (!await AutoStart.openOverlaySettings() && context.mounted) {
          _tell(tr(
              'This box hides Android\'s Display over other apps page. The free "{name}" add-on opens {app} instead: Settings > Backup & devices > Remote buttons.',
              {'name': name, 'app': app}));
        }
    }
  }

  // ------------------------------------------------------------- recordings

  /// Apple TV / iPhone: no recording or downloads, only the network folder
  /// to watch what another device (an Android box) saved there.
  SettingsCategory _networkFolderOnly() {
    final s = RecordingService.instance.settings;
    return SettingsCategory(
      id: 'recordings',
      icon: Icons.lan_outlined,
      title: tr('Network folder'),
      description: tr(
          'Watch what another device records or downloads to a shared folder'),
      sections: [
        SettingsSection([
          SettingsLink(
              id: 'network_folder',
              floating: true,
              icon: Icons.lan_outlined,
              title: s.network == null
                  ? tr('Set up a network folder')
                  : tr('Network folder settings'),
              subtitle: tr('A shared folder on a computer or NAS (SMB)'),
              value: s.network?.display,
              page: (_) => const NetworkFolderScreen()),
        ]),
      ],
    );
  }

  SettingsCategory _recordings() {
    final recording = RecordingService.supported;
    final s = RecordingService.instance.settings;
    return SettingsCategory(
      id: 'recordings',
      icon: recording
          ? Icons.fiber_smart_record_outlined
          : Icons.download_outlined,
      title: recording ? tr('Recordings & downloads') : tr('Downloads'),
      description: recording
          ? tr('Margins, space and where recordings are saved')
          : tr('Speed, space and where downloads are saved'),
      sections: [
        if (recording)
          SettingsSection(title: tr('Recordings'), [
            _minutes(
                'record_before',
                Icons.first_page,
                tr('Start early'),
                tr('Before a show\'s or game\'s scheduled start'),
                const [0, 2, 5, 10, 15],
                s.minutesBefore,
                (v) => s.copyWith(minutesBefore: v)),
            _minutes(
                'record_after',
                Icons.last_page,
                tr('Keep recording'),
                tr('After a show\'s or game\'s scheduled end, for overtime and late programmes. Ends sooner when another recording needs the connection.'),
                const [0, 5, 15, 30, 45, 60, 90],
                s.minutesAfter,
                (v) => s.copyWith(minutesAfter: v)),
          ]),
        SettingsSection(title: recording ? tr('Downloads') : null, [
          SettingsChoice(
              id: 'download_speed',
              icon: Icons.speed,
              title: tr('Speed limit'),
              help: tr('Always slower while you watch something.'),
              options: [
                for (final speed in RecordingSettings.downloadSpeeds)
                  SettingsOption(speed, downloadSpeedLabel(speed),
                      subtitle: switch (speed) {
                        'watch' => tr(
                            'About the video\'s own bitrate: to the provider it looks like someone watching. The safest choice.'),
                        'none' => tr(
                            'As fast as the source sends. Some providers don\'t allow this.'),
                        _ => tr('At most this speed.'),
                      }),
              ],
              selected: s.downloadSpeed,
              onPick: (v) => _saveRecording(s.copyWith(downloadSpeed: v))),
          SettingsChoice(
              id: 'download_start',
              icon: Icons.nightlight_round,
              title: tr('Suggested start'),
              help: tr(
                  'What Download offers first: overnight, while nobody watches'),
              options: [
                for (final at in const [0, 60, 120, 180, 240, 300, 1320, 1380])
                  SettingsOption(
                      '$at',
                      TimeFormat.hm
                          .format(DateTime(2000, 1, 1, at ~/ 60, at % 60))),
              ],
              selected: '${s.downloadAt}',
              onPick: (v) =>
                  _saveRecording(s.copyWith(downloadAt: int.parse(v)))),
        ]),
        SettingsSection(title: tr('Storage'), [
          SettingsChoice(
              id: 'recording_space',
              icon: Icons.storage,
              title: recording
                  ? tr('Space for recordings')
                  : tr('Space for downloads'),
              help: recording
                  ? tr(
                      '{used} used. Recording stops when this is full or the storage has less than 1 GB left.',
                      {
                          'used': _gb(RecordingService.instance.usedBytes)
                        })
                  : tr(
                      '{used} used. Downloads stop when this is full or the drive has less than 1 GB left.',
                      {'used': _gb(RecordingService.instance.usedBytes)}),
              options: [
                for (final gb in const [5, 10, 20, 50, 100, 200])
                  SettingsOption('$gb', '$gb GB'),
              ],
              selected: '${s.capGb}',
              onPick: (v) => _saveRecording(s.copyWith(capGb: int.parse(v)))),
          if (volumes.isNotEmpty)
            SettingsChoice(
                id: 'recording_folder',
                icon: Icons.folder_outlined,
                title: recording
                    ? tr('Save recordings and downloads to')
                    : tr('Save downloads to'),
                help: recording && volumes.where((v) => !v.network).length < 2
                    ? tr(
                        'Plug in a USB drive or SD card to record to it. Recordings on this device are deleted if VesperTV is uninstalled.')
                    : null,
                options: [
                  for (final v in volumes)
                    SettingsOption(
                        v.path,
                        v.network
                            ? tr('Network folder')
                            : v.chosen
                                ? _folderName(v.path)
                                : v.removable
                                    ? tr('USB drive / SD card')
                                    : recording
                                        ? tr('This device')
                                        : tr('This computer'),
                        subtitle: v.network
                            ? s.network?.display
                            : v.free < 0
                                ? null
                                : tr('{free} free of {total}', {
                                    'free': _gb(v.free),
                                    'total': _gb(v.total)
                                  })),
                  // A computer: any folder, another drive too (only the
                  // Videos folder was offered).
                  if (!recording && DesktopRecorder.supported)
                    SettingsOption(_chooseFolder, tr('Choose a folder…')),
                ],
                selected:
                    (volumes.where((v) => v.path == s.folder).firstOrNull ??
                            volumes.where((v) => !v.network).firstOrNull ??
                            volumes.first)
                        .path,
                onPick: (v) async {
                  if (v != _chooseFolder) {
                    return _saveRecording(s.copyWith(folder: v));
                  }
                  final path = await getDirectoryPath(
                      confirmButtonText: tr('Choose a folder'));
                  if (path == null || path.isEmpty) return;
                  await _saveRecording(s.copyWith(folder: path));
                }),
          SettingsLink(
              id: 'network_folder',
              floating: true,
              icon: Icons.lan_outlined,
              title: s.network == null
                  ? tr('Set up a network folder')
                  : tr('Network folder settings'),
              subtitle: tr('A shared folder on a computer or NAS (SMB)'),
              value: s.network?.display,
              page: (_) => const NetworkFolderScreen()),
        ]),
      ],
    );
  }

  SettingsChoice _minutes(
          String id,
          IconData icon,
          String title,
          String help,
          List<int> options,
          int current,
          RecordingSettings Function(int) apply) =>
      SettingsChoice(
          id: id,
          icon: icon,
          title: title,
          help: help,
          options: [
            for (final m in options)
              SettingsOption('$m', tr('{min} min', {'min': m})),
          ],
          selected: '$current',
          onPick: (v) => _saveRecording(apply(int.parse(v))));

  /// The Save downloads to choice that opens the desktop's folder picker.
  static const _chooseFolder = '\u0000choose';

  /// A chosen folder's label: its last two parts (`D:\Movies`,
  /// `…\Films\VesperTV`, `/mnt/Films`).
  static String _folderName(String path) {
    if (path.startsWith('/')) {
      // A folder picked from a Flatpak comes as /run/user/1000/doc/<id>/Films.
      final shown =
          path.replaceFirst(RegExp(r'^/run/user/\d+/doc/[^/]+/'), '');
      final parts = shown.split('/').where((p) => p.isNotEmpty).toList();
      return parts.length > 2
          ? '…/${parts.sublist(parts.length - 2).join('/')}'
          : shown;
    }
    final parts =
        path.split(RegExp(r'[\\/]')).where((p) => p.isNotEmpty).toList();
    if (parts.length <= 2) return parts.join('\\');
    return '…\\${parts.sublist(parts.length - 2).join('\\')}';
  }

  Future<void> _saveRecording(RecordingSettings s) =>
      _save(() => RecordingService.instance.updateSettings(s));

  static String _gb(int bytes) =>
      '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';

  // ------------------------------------------------------------------ vesper

  SettingsCategory _vesper() => SettingsCategory(
        id: 'vesper',
        icon: Icons.auto_awesome,
        title: 'Vesper AI',
        description: tr(
            'Talk to VesperTV with your remote\'s microphone, your phone or by typing. Bring your own AI for more, or link the AI app you already use.'),
        // Connecting an AI first, on its own rows (owner, 2026-12-27: "very
        // hard to find how and where to connect a MCP connector": it was
        // halfway down a page behind the last row). One titled section only:
        // two would fold (settingsSectionsFold).
        sections: [
          SettingsSection([
            SettingsLink(
                id: 'vesper_connect',
                icon: Icons.hub_outlined,
                title: tr('Connect an AI app (MCP)'),
                subtitle: tr('Control VesperTV from Claude, ChatGPT...'),
                help: tr(
                    'Use VesperTV from the AI app you already have (Claude, ChatGPT or any app with MCP connectors), on your phone or computer, by voice or text, with your own subscription. Plays and changes are confirmed on the TV.'),
                keywords: 'mcp connector server ai app claude chatgpt gemini '
                    'grok copilot link relay address',
                value: _storage.getAiLinkEnabled() ? tr('On') : tr('Off'),
                page: (_) => const ConnectAiAppScreen()),
            SettingsLink(
                id: 'vesper_key',
                icon: Icons.key_outlined,
                title: tr('Your AI key'),
                subtitle: tr('Claude, OpenAI or Gemini answers inside Vesper'),
                help: tr(
                    'Bring your own AI key: VesperTV sends what you say and what it finds in your playlists straight to that AI, never through us. You pay the AI service for what you use.'),
                keywords: 'api key provider model claude anthropic openai '
                    'gemini openrouter groq mistral ollama lm studio',
                value: aiProviderName(_storage.getAiProvider()) ?? tr('Off'),
                floating: true,
                page: (_) => const AiKeyScreen()),
          ]),
          SettingsSection(title: tr('Talk to Vesper'), [
            SettingsAction(
                id: 'vesper_talk',
                icon: Icons.auto_awesome,
                title: tr('Talk to Vesper now'),
                subtitle: tr('Opens the Vesper panel'),
                run: (_) async => VesperAi.instance.openPanel()),
            SettingsAction(
                id: 'vesper_phone',
                icon: Icons.smartphone,
                title: tr('Talk from my phone'),
                subtitle: tr('A QR code for your phone: type or speak there'),
                run: (c) async => showPhoneMicSheet(c)),
            SettingsLink(
                id: 'vesper_examples',
                icon: Icons.lightbulb_outline,
                title: tr('Things to ask'),
                keywords: 'examples commands help voice',
                floating: true,
                page: (_) => const VesperExamplesScreen()),
            SettingsToggle(
                id: 'vesper_shortcut',
                icon: Icons.mic_none,
                title: tr('Vesper shortcut'),
                help: tr(
                    'A ✨ Vesper 🎙️ row in the TV menu, under Search (a mic in the phone header).'),
                value: _prefs.vesperShortcut,
                onChanged: (v) => _save(() => _prefs.setVesperShortcut(v))),
            if (Platform.isAndroid)
              SettingsToggle(
                  id: 'vesper_voice_button',
                  icon: Icons.settings_voice_outlined,
                  title: tr('Remote voice button opens Vesper'),
                  help: tr(
                      "The microphone / search button of your remote, while VesperTV is open. Off: it opens the device's own assistant."),
                  value: _storage.getAiVoiceButton(),
                  onChanged: (v) => _save(() => _storage.setAiVoiceButton(v))),
            if (Platform.isAndroid)
              SettingsAction(
                  id: 'vesper_learn_button',
                  icon: Icons.settings_remote_outlined,
                  title: tr('Teach it your remote\'s button'),
                  help: tr('For a remote whose button is not found by itself'),
                  value: switch (_storage.getAiLearnedKey()) {
                    final int key => VoiceKey.describe(key),
                    null => null,
                  },
                  run: showLearnVoiceButton),
            SettingsToggle(
                id: 'vesper_speak',
                icon: Icons.volume_up_outlined,
                title: tr('Read replies aloud'),
                value: _storage.getAiSpeakReplies(),
                onChanged: (v) => _save(() => _storage.setAiSpeakReplies(v))),
            if (Platform.isAndroid)
              SettingsLink(
                  id: 'vesper_assistant',
                  icon: Icons.terminal,
                  title: tr('Make Vesper the TV\'s assistant (advanced)'),
                  floating: true,
                  page: (_) => const VesperAssistantScreen()),
          ]),
        ],
      );

  /// The Recordings tab (Android; Apple TV: the Tuliprox server's), else
  /// a computer's Downloads (Windows, Linux).
  static bool get _recordingsTab =>
      RecordingService.supported || RecordingService.serverRecordingsOnly;

  // -------------------------------------------------------------------- sync

  /// Sync, its own category (owner, 2026-12-17: "intuitive for someone that
  /// doesn't really know what they're doing"). Off: one question and I have a
  /// code; on: the status (OK = Sync now), Add a device, This device,
  /// Devices, Advanced. The first row is `sync` either way (search, links).
  SettingsCategory _sync() {
    final sync = context.watch<CloudSyncService?>();
    final viewers = context.watch<ViewerProfileService?>();
    final on = sync?.status == SyncStatus.on;
    final status = sync == null ? null : syncStatusText(sync);
    return SettingsCategory(
      id: 'sync',
      icon: Icons.sync,
      title: tr('Sync'),
      description: tr(
          'Keep your playlists, favourites, settings and where you stopped the same on every device. No account needed.'),
      // Box 1348 (owner: "Left being the settings tab and right the new
      // layout"): the Sync page itself is the pane. The rows below are for
      // Settings search only.
      page: (context, {entry, help}) => SyncScreen(entry: entry, help: help),
      sections: [
        SettingsSection([
          // Also with sync off: stopped before that restart.
          if (sync != null && sync.restartNeeded)
            SettingsAction(
                id: 'sync_restart',
                icon: Icons.restart_alt,
                title: tr('Restart now'),
                subtitle: syncWaitingText(sync),
                run: (_) => restartApp()),
          if (on) ...[
            SettingsAction(
                id: 'sync',
                icon: Icons.sync,
                title: status!.title,
                subtitle: status.detail,
                help: tr('Press OK to sync now.'),
                run: syncNowFromSettings),
            SettingsAction(
                id: 'sync_add',
                icon: Icons.add_to_queue,
                title: tr('Add a device'),
                subtitle:
                    tr('Show a code to type or scan on the other device.'),
                run: openSyncAddDevice),
            if (viewers != null)
              SettingsLink(
                  id: 'sync_map',
                  icon: Icons.hub_outlined,
                  title: tr('Sync map'),
                  subtitle: tr('Who watches what, on which device.'),
                  keywords: 'orbit constellation',
                  page: (_) => const SyncMapScreen()),
            if (syncThisDeviceOffered(sync!, viewers))
              SettingsLink(
                  id: 'sync_this_device',
                  icon: Icons.tune,
                  title: tr('This device'),
                  subtitle:
                      tr('What this device syncs and which profiles it shows.'),
                  page: (_) => const SyncScreen()),
            if (viewers != null)
              SettingsLink(
                  id: 'sync_profiles',
                  icon: Icons.people_alt_outlined,
                  title: tr('Profiles'),
                  subtitle: tr(
                      'Each person\'s favourites, history and look, and the devices they use.'),
                  page: (_) => const SyncScreen(tab: SyncTab.profiles)),
            // Owner, 2026-12-18: the Sync page's tabs (Playlist Manager's
            // look); each row opens its tab.
            SettingsLink(
                id: 'sync_devices',
                icon: Icons.devices_other,
                title: tr('Devices'),
                subtitle: tr(
                    'Every device on this sync. Remove one you no longer use.'),
                page: (_) => const SyncScreen(tab: SyncTab.devices)),
            if (WebManage.instance.offered)
              SettingsLink(
                  id: 'sync_web',
                  icon: Icons.language,
                  title: tr('Manage on the web'),
                  subtitle: tr(
                      'Change playlists, channels, profiles and devices from any browser. This device saves every change.'),
                  keywords: 'browser computer password code',
                  page: (_) => const SyncScreen(tab: SyncTab.web)),
            SettingsLink(
                id: 'sync_advanced',
                icon: Icons.settings_outlined,
                title: tr('Advanced'),
                subtitle: tr(
                    'Where the sync is stored, the recovery code, reset and stop.'),
                page: (_) => const SyncScreen(tab: SyncTab.advanced)),
          ] else ...[
            // Refused for the device limit: make room first.
            if (sync?.canListDevices ?? false)
              SettingsLink(
                  id: 'sync_devices',
                  icon: Icons.devices_other,
                  title: tr('Devices'),
                  subtitle: tr('Remove one to make room for this device.'),
                  page: (_) => syncDevicesPage()),
            SettingsLink(
                id: 'sync',
                icon: Icons.people_outline,
                title: tr('Who uses VesperTV on this device?'),
                subtitle:
                    status?.detail == null || sync?.status == SyncStatus.off
                        ? tr('Answer one question to start syncing.')
                        : status!.detail,
                help: status?.detail,
                page: (_) => const SyncScreen()),
            SettingsLink(
                id: 'sync_join',
                icon: Icons.input,
                title: tr('I have a code from another device'),
                subtitle:
                    tr('Another device already syncs: join it with its code.'),
                page: (_) => syncJoinPage()),
            SettingsAction(
                id: 'sync_how',
                icon: Icons.slideshow_outlined,
                title: tr('New to sync? See how it works'),
                subtitle: tr('Five short slides, for someone new to sync.'),
                run: openSyncHowItWorks),
            if (viewers != null) _addProfileRow(),
          ],
        ]),
      ],
    );
  }

  SettingsLink _addProfileRow() => SettingsLink(
      id: 'sync_add_profile',
      icon: Icons.person_add_alt,
      title: tr('Add a profile from another home'),
      subtitle: tr('Someone shared their profile with this TV: type its code.'),
      page: (_) => syncAddProfilePage());

  // ----------------------------------------------------------------- devices

  SettingsCategory _devices() => SettingsCategory(
        id: 'devices',
        icon: Icons.devices,
        title: tr('Backup & devices'),
        // Quiet (Check for Updates > When an update is out): the way to it.
        badge: WaitingUpdate.value == null ? null : tr('1 update'),
        description: _prefs.isTelevision
            ? tr(
                'Move your whole setup to another device, keep a backup of it, update VesperTV and set up your remote.')
            : tr(
                'Move your whole setup to another device, keep a backup of it, and update VesperTV.'),
        sections: [
          SettingsSection([
            SettingsLink(
                id: 'transfer',
                icon: Icons.devices,
                title: tr('Transfer to another device'),
                subtitle: tr('Copy all of your data to another device'),
                page: (_) => const TransferScreen()),
            if (BackupService.supported)
              SettingsLink(
                  id: 'backup',
                  icon: Icons.settings_backup_restore,
                  title: tr('Backup & restore'),
                  subtitle: tr('Save everything to a file on this device'),
                  page: (_) => const BackupScreen()),
            // Discord (EyePeeTeeVee, an old TCL Fire TV): "Are there any
            // settings to keep it less than 1GB". Every platform.
            SettingsLink(
                id: 'storage',
                icon: Icons.sd_storage_outlined,
                title: tr('Storage'),
                subtitle:
                    tr('What VesperTV keeps on this device, and room to free'),
                page: (_) => const StorageScreen()),
            // App Store rules: Apple installs the updates.
            if (!appStoreBuild)
              SettingsLink(
                  id: 'updates',
                  floating: true,
                  icon: Icons.system_update_outlined,
                  title: tr('Check for Updates'),
                  subtitle: switch (WaitingUpdate.value) {
                    final waiting? => tr('Version {version} is available',
                        {'version': waiting.version}),
                    null => tr('Download and install the latest release'),
                  },
                  page: (_) => const CheckUpdatesScreen()),
            // Reddit, 2026-12-31: family who get stuck on the update window.
            // A row here, not in Check for Updates (owner).
            if (!appStoreBuild)
              SettingsChoice(
                  id: 'update_reminder',
                  icon: Icons.notifications_none,
                  title: tr('When an update is out'),
                  help: tr(
                      'Just a gold dot: no window to answer when {appName} opens. A gold dot shows on Settings and the new version waits in Check for Updates. Updates bring fixes, so look there now and then. This device only.',
                      {'appName': AppConstants.appName}),
                  keywords: 'popup pop-up quiet reminder window version update',
                  options: [
                    SettingsOption(UpdateReminder.popup.name, tr('Pop-up')),
                    SettingsOption(
                        UpdateReminder.quiet.name, tr('Just a gold dot')),
                  ],
                  selected:
                      UpdateReminder.parse(_storage.getUpdateReminder()).name,
                  onPick: (v) => unawaited(
                      WaitingUpdate.setReminder(_storage, v).then((_) {
                    refresh();
                  }))),
            // Discord suggestion, 2026-12-04: "a change log page within
            // settings". Same rule: App Store builds don't read GitHub.
            if (!appStoreBuild)
              SettingsLink(
                  id: 'release_notes',
                  icon: Icons.article_outlined,
                  title: tr('Release notes'),
                  subtitle: tr('What changed in each version'),
                  page: (_) => const ReleaseNotesScreen()),
          ]),
          if (PlayOnTv.canReceive) _playOnTv(),
          SettingsSection(title: tr('TV home screen'), _launcherRows(_prefs)),
          SettingsSection(title: tr('Family photos'), [
            SettingsLink(
                id: 'family_photos',
                floating: true,
                icon: Icons.photo_library_outlined,
                title: tr('Family photos'),
                subtitle: FamilyPhotos.keepsAlbum
                    ? tr(
                        'Photos from family on this TV: an album, a screen saver, a pop-up')
                    : tr('Send photos from this phone to a TV'),
                page: (_) => const FamilyPhotoSettingsScreen()),
          ]),
          // A phone: Vesper Remote drives VesperTV on a TV on the Wi-Fi.
          if (VesperRemoteScreen.available)
            SettingsSection(title: 'Vesper Remote', [
              SettingsLink(
                  id: 'vesper_remote',
                  icon: Icons.settings_remote_outlined,
                  title: 'Vesper Remote',
                  subtitle: tr('Drive VesperTV on your TV from this phone'),
                  page: (_) => const VesperRemoteScreen()),
            ]),
          // A TV box: a QR code for the remote's page on a phone, no app
          // needed (Vesper Remote on the web).
          if (WebRemoteQrScreen.available)
            SettingsSection(title: 'Vesper Remote', [
              SettingsLink(
                  id: 'vesper_remote_web',
                  floating: true,
                  icon: Icons.settings_remote_outlined,
                  title: 'Vesper Remote',
                  subtitle: tr(
                      'Your phone as the remote: scan a code, no app needed'),
                  page: (_) => const WebRemoteQrScreen()),
            ]),
          if (_prefs.isTelevision || isDesktopTarget) _remote(),
        ],
      );

  /// Layout. TV on a device Android calls no TV (a box with a tablet's
  /// Android) makes it a TV box, and leaving TV undoes it: the app starts
  /// again for either, asked first ([AppPreferences.layoutNeedsRestart]).
  Future<void> _setLayout(String mode) async {
    final prefs = _prefs;
    if (!prefs.layoutNeedsRestart(mode)) {
      prefs.setLayoutMode(mode);
      return;
    }
    final tv = mode == 'tv';
    final go = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(tr('Layout')),
        content: Text(tv
            ? tr('VesperTV restarts as the TV version, made for a remote.')
            : tr('VesperTV restarts as the phone version.')),
        actions: [
          TextButton(
              autofocus: true,
              onPressed: () => Navigator.of(dialog).pop(false),
              child: Text(tr('Cancel'))),
          TextButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: Text(tr('Restart now'))),
        ],
      ),
    );
    if (go != true) return;
    await prefs.setTvBox(tv);
    prefs.setLayoutMode(mode);
    debugPrint('TvDevice: Layout > TV ${tv ? 'picked' : 'left'}, restarting');
    await (debugRestart ?? restartApp)();
  }

  /// Tests: in place of the real restart.
  @visibleForTesting
  static Future<void> Function()? debugRestart;

  /// Play on TV (2026-12-07): phones send what to play to this TV / computer
  /// while VesperTV is open here (services/play_on_tv/).
  SettingsSection _playOnTv() {
    final play = PlayOnTv.instance;
    final allowed = play.allowed;
    return SettingsSection(title: tr('Play on TV'), [
      SettingsToggle(
          id: 'play_on_tv',
          icon: Icons.cast,
          title: tr('Play on TV'),
          subtitle: tr('Phones can send what to play here'),
          help: Platform.isWindows
              ? '${tr('A phone with VesperTV on the same Wi-Fi asks once: OK on this screen allows it. Your devices linked with Sync work from anywhere. Only while VesperTV is open.')} '
                  '${tr('Windows may ask the first time: allow VesperTV on private networks.')}'
              : tr(
                  'A phone with VesperTV on the same Wi-Fi asks once: OK on this screen allows it. Your devices linked with Sync work from anywhere. Only while VesperTV is open.'),
          value: play.enabled,
          onChanged: (v) async {
            await play.setEnabled(v);
            refresh();
          }),
      if (allowed.isNotEmpty)
        SettingsAction(
            id: 'play_on_tv_forget',
            icon: Icons.phonelink_erase,
            title: tr('Forget allowed phones'),
            subtitle: tr('Each phone asks again next time'),
            value: '${allowed.length}',
            run: (c) async {
              await play.forgetAllowed();
              refresh();
            }),
      if (ManageHost.allowed(_storage) case final managers
          when managers.isNotEmpty)
        SettingsAction(
            id: 'manage_forget',
            icon: Icons.no_accounts_outlined,
            title: tr('Stop managing from another device'),
            subtitle: tr(
                '{names} may see and control this TV. Press OK to end that: it asks again next time.',
                {'names': managers.map((m) => m.name).join(', ')}),
            run: (c) async {
              await ManageHost.forget(_storage);
              refresh();
            }),
    ]);
  }

  /// A TV box's remote (owner, 2026-11-11: a remote is a device): its spare
  /// buttons and the full-screen player's arrows ([RemoteButtons]).
  SettingsSection _remote() {
    final buttons = RemoteButtons.instance;
    final count = buttons.bindings.length;
    return SettingsSection(title: tr('Remote'), [
      // Apple TV: how eagerly a swipe on the Siri Remote moves the selection
      // (AppleTvRemote; this device only).
      if (isAppleTv)
        SettingsChoice(
            id: 'apple_tv_touch',
            icon: Icons.touch_app_outlined,
            title: tr('Touch surface'),
            help: tr(
                'How lightly a swipe on the Siri Remote moves the selection. This device only.'),
            options: [
              SettingsOption(AppleTvRemote.low, tr('Less sensitive')),
              SettingsOption(AppleTvRemote.normal, tr('Normal'),
                  subtitle: tr('Default')),
              SettingsOption(AppleTvRemote.high, tr('Very sensitive')),
            ],
            selected: AppleTvRemote.levelOf(_storage.getAppleTvTouch()),
            onPick: (v) async {
              AppleTvRemote.apply(v);
              await _storage.setAppleTvTouch(v);
              refresh();
            }),
      // Apple TV: the Siri Remote has no spare buttons to learn (Menu, TV
      // and Siri belong to the system); its player arrows below work.
      if (!isAppleTv)
        SettingsLink(
            id: 'remote_buttons',
            floating: true,
            icon: Icons.settings_remote_outlined,
            title: tr(isDesktopTarget
                ? 'Keyboard and remote buttons'
                : 'Remote buttons'),
            subtitle: tr(isDesktopTarget
                ? 'Give keys and buttons a job'
                : 'Give spare buttons a job'),
            help: isDesktopTarget
                ? tr(
                    'Press a key on your keyboard or a button on your remote, then choose what a short press and a hold do: skip 1 or 10 minutes, open the sources or the guide, change the audio track, record... For this profile on this device.')
                : tr(
                    'Press a button on your remote, then choose what a short press and a hold do: open Favourites or the guide, change the audio track, record... For this profile on this device.'),
            value: count == 0 ? null : '$count',
            page: (_) => const RemoteButtonsScreen()),
      if (!usesMediaKitTarget)
        SettingsChoice(
            id: 'resume_preview_arrow',
            icon: Icons.fullscreen,
            title: tr('Resume preview channel to full screen'),
            help: tr(
                'Button press or hold that returns the preview or background live channel to full screen (Hold Right by default; Back works from the guide only).'),
            options: [
              for (final choice in ResumeArrow.values)
                SettingsOption(
                  choice.id,
                  tr(choice.label),
                  subtitle: choice == ResumeArrow.holdRight
                      ? tr('Default')
                      : (choice == ResumeArrow.back
                          ? tr('In the live guide only')
                          : null),
                ),
            ],
            selected: _storage.getResumeArrow(),
            onPick: (v) => unawaited(_pickResumeArrow(v))),
      // A computer's arrows have their own jobs (Settings > Playback).
      for (final arrow
          in isDesktopTarget ? const <PlayerArrow>[] : PlayerArrow.values) ...[
        SettingsChoice(
            id: 'player_arrow_${arrow.name}',
            icon: switch (arrow) {
              PlayerArrow.left => Icons.arrow_back,
              PlayerArrow.right => Icons.arrow_forward,
              PlayerArrow.up => Icons.arrow_upward,
              PlayerArrow.down => Icons.arrow_downward,
            },
            title: tr(switch (arrow) {
              PlayerArrow.left => 'Left in the player',
              PlayerArrow.right => 'Right in the player',
              PlayerArrow.up => 'Up in the player',
              PlayerArrow.down => 'Down in the player',
            }),
            help: tr(
                'In the full-screen player on a live channel, with nothing on screen.'),
            options: [
              for (final (id, _) in PlayerArrow.actions)
                if (PlayerArrow.offered(id))
                  SettingsOption(id, playerArrowLabel(id),
                      subtitle:
                          id == arrow.defaultAction ? tr('Default') : null),
            ],
            selected: buttons.arrowAction(arrow),
            onPick: (v) =>
                unawaited(_saveViewer(() => buttons.setArrow(arrow, v)))),
        // Owner, 2026-11-21: Left = guide, hold Left = side drawer.
        SettingsChoice(
            id: 'player_arrow_${arrow.holdKey}',
            icon: Icons.touch_app_outlined,
            title: tr(switch (arrow) {
              PlayerArrow.left => 'Hold Left in the player',
              PlayerArrow.right => 'Hold Right in the player',
              PlayerArrow.up => 'Hold Up in the player',
              PlayerArrow.down => 'Hold Down in the player',
            }),
            help: tr(
                'Held about half a second. With one set, the normal press waits until you let go.'),
            options: [
              SettingsOption(arrow.defaultHoldAction,
                  playerArrowLabel(arrow.defaultHoldAction),
                  subtitle: tr('Default')),
              for (final (id, _) in PlayerArrow.actions)
                if (id != arrow.defaultHoldAction && PlayerArrow.offered(id))
                  SettingsOption(id, playerArrowLabel(id)),
            ],
            selected: buttons.arrowHold(arrow),
            onPick: (v) =>
                unawaited(_saveViewer(() => buttons.setArrowHold(arrow, v)))),
      ],
      if (buttons.isCustomised ||
          (!usesMediaKitTarget &&
              _storage.getResumeArrow() != ResumeArrow.holdRight.id))
        SettingsAction(
            id: 'remote_reset',
            icon: Icons.restart_alt,
            title: tr('Reset remote buttons'),
            subtitle: tr('Forget every button and put the arrows back'),
            run: (c) async {
              final ok = await showDialog<bool>(
                context: c,
                builder: (dialogContext) => AlertDialog(
                  title: Text(tr('Reset remote buttons')),
                  content: Text(tr(
                      "Forget every button you set and put the player's arrows back as they were?")),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(dialogContext).pop(true),
                      child: Text(tr('Reset')),
                    ),
                    TextButton(
                      autofocus: true,
                      onPressed: () => Navigator.of(dialogContext).pop(false),
                      child: Text(tr('Cancel')),
                    ),
                  ],
                ),
              );
              if (ok == true) {
                await _saveViewer(() async {
                  await buttons.reset();
                  if (!usesMediaKitTarget) {
                    LiveResumeHint.resumeArrow.value = ResumeArrow.holdRight;
                    LiveResumeHint.holdRight.value = true;
                    await _storage.setResumeArrow(ResumeArrow.holdRight.id);
                  }
                });
              }
            }),
    ]);
  }

  /// Warns only when the chosen resume arrow conflicts with navigation or
  /// fast-scrolling outside the full-screen player. Full-screen player arrow
  /// assignments run inside playback and never conflict with resuming.
  String? _resumeArrowWarning(ResumeArrow choice) => switch (choice) {
        ResumeArrow.holdRight ||
        ResumeArrow.holdLeft ||
        ResumeArrow.back ||
        ResumeArrow.off =>
          null,
        ResumeArrow.holdUp || ResumeArrow.holdDown => tr(
            '{button} normally scrolls quickly through lists. While a preview or background channel is active, holding it will return to full screen instead. Use {button} anyway?',
            {'button': tr(choice.label)},
          ),
        ResumeArrow.right ||
        ResumeArrow.left ||
        ResumeArrow.up ||
        ResumeArrow.down =>
          tr(
            '{button} is normally used to navigate menus and the guide. While a preview or background channel is active, pressing it will return to full screen instead. Use {button} anyway?',
            {'button': tr(choice.label)},
          ),
      };

  Future<void> _pickResumeArrow(String value) async {
    final choice = ResumeArrow.fromId(value);
    final warning = _resumeArrowWarning(choice);
    if (warning != null) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(tr('Navigation button')),
          content: Text(warning),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(tr('Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(tr('Confirm')),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await _save(() async {
      LiveResumeHint.resumeArrow.value = choice;
      LiveResumeHint.holdRight.value = choice != ResumeArrow.off;
      await _storage.setResumeArrow(choice.id);
    });
  }

  // -------------------------------------------------------------------- help

  SettingsCategory _help() => SettingsCategory(
        id: 'help',
        icon: Icons.help_outline,
        title: tr('Help'),
        description: tr('Tips, support and how to reach us.'),
        sections: [
          SettingsSection([
            // App Store builds on iPhone / iPad / Apple TV: what this Apple
            // Account has, and the page to subscribe / restore / manage.
            if (kPaywallCode && AppPurchase.required)
              SettingsLink(
                  id: 'subscription',
                  icon: Icons.workspace_premium_outlined,
                  title: tr('VesperTV subscription'),
                  subtitle:
                      statusText(context, AppPurchase.instance.entitlement),
                  page: (_) => const PaywallScreen()),
            // App Store rules: a TV-box remote guide naming other platforms.
            if (!appStoreBuild)
              SettingsLink(
                  id: 'remote_tips',
                  floating: true,
                  icon: Icons.settings_remote_outlined,
                  title: tr('Remote tips'),
                  subtitle: tr('Every hold menu and shortcut, on your phone'),
                  page: (_) => const RemoteTipsScreen()),
            if (!appStoreBuild)
              SettingsLink(
                  id: 'discord',
                  floating: true,
                  icon: Icons.forum_outlined,
                  title: tr('Discord'),
                  subtitle: tr('Direct support through Discord'),
                  page: (_) => const CommunityScreen()),
            SettingsLink(
                id: 'send_log',
                floating: true,
                icon: Icons.bug_report_outlined,
                title: tr('Send log'),
                subtitle: tr('Send the app\'s log to the developer'),
                page: (_) => const SendLogScreen()),
            // Owner, 2026-12-09: a family member helps from their own box or
            // phone (dev-notes/remote-assist.md). Presses can only be
            // injected on Android for now. One row, 2026-12-10 (owner, 1260:
            // "one setting with a drop down"): Get help (this device shows
            // a code) or Help someone (the helper's side, every platform).
            // Where this device can't be helped, only Help someone exists
            // and the row opens it directly.
            if (AssistHost.supported)
              SettingsChoice(
                  id: 'remote_assist',
                  icon: Icons.support_agent,
                  title: tr('Remote assistance'),
                  subtitle:
                      tr('Get help, or help someone from your phone or TV'),
                  help: tr(
                      'Get help shows a code. The person helping types it in VesperTV (Settings > Help > Remote assistance > Help someone) or at pair.vespertv.app/help, then sees this screen and presses its buttons. You say yes first, and you can stop it any time. Help someone is the other way round: you see their VesperTV and press its buttons.'),
                  options: [
                    SettingsOption('get_help', tr('Get help'),
                        subtitle: tr(
                            'Shows a code for someone you trust to type in')),
                    SettingsOption('help_someone', tr('Help someone'),
                        subtitle: tr(
                            'See their VesperTV and press its buttons for them')),
                  ],
                  // A menu to open things from: nothing is "the current one".
                  selected: '',
                  onPick: (value) {
                    final getHelp = value == 'get_help';
                    openSettingsPage<void>(
                        context,
                        (_) => getHelp
                            ? const RemoteAssistScreen()
                            : const AssistHelperScreen(),
                        floating: getHelp);
                  })
            else
              SettingsLink(
                  id: 'remote_assist',
                  icon: Icons.support_agent,
                  title: tr('Remote assistance'),
                  subtitle:
                      tr('See their VesperTV and press its buttons for them'),
                  // Searching "Help someone" finds the row.
                  keywords: tr('Help someone'),
                  help: tr(
                      'They open Settings > Help > Remote assistance and read you the code. Then you see their VesperTV and press its buttons with your remote, phone or computer.'),
                  page: (_) => const AssistHelperScreen()),
            // Owner, 2026-11-30: how much internet the app is getting.
            SettingsLink(
                id: 'speed_test',
                floating: true,
                icon: Icons.speed,
                title: tr('Speed test'),
                subtitle: tr('How fast your internet and your provider are'),
                help: tr(
                    'Tests this device\'s internet, then your provider on one of your live channels. Whatever is playing stops during the test.'),
                page: (_) => const SpeedTestScreen()),
            // App Store rules: donations only through Apple's in-app
            // purchase, never a link out.
            if (!appStoreBuild)
              SettingsLink(
                  id: 'support',
                  floating: true,
                  icon: Icons.favorite_outline,
                  title: tr('Support VesperTV'),
                  subtitle: tr('How you can help'),
                  help: tr(
                      'VesperTV is free, with no ads. See how you can help keep it running.'),
                  page: (_) => const SupportScreen()),
            // Owner, 2026-12-11: the first-setup walkthrough, again from
            // its first page (dev-notes/walkthrough.md).
            SettingsAction(
                id: 'setup_walkthrough',
                icon: Icons.assistant_navigation,
                title: tr('Setup walkthrough'),
                subtitle:
                    tr('Playlist, groups, the look and more, step by step'),
                run: WalkthroughScreen.rerunFrom),
            // Owner, 2026-12-18: this device back to a fresh install
            // (services/app_reset.dart). Never on a kids profile; the page
            // asks the household PIN and refuses during Remote assistance.
            if (!(context.watch<ViewerProfileService?>()?.isActiveRestricted ??
                false))
              SettingsAction(
                  id: 'reset_app',
                  icon: Icons.restart_alt,
                  title: tr('Reset VesperTV'),
                  subtitle:
                      tr('Erase this device and start like a fresh install'),
                  help: tr(
                      'Your backups and your other devices on the sync stay.'),
                  run: openAppReset),
          ]),
        ],
      );

  // ---------------------------------------------------------------- advanced

  SettingsCategory _advanced(AppPreferences prefs) => SettingsCategory(
        id: 'advanced',
        icon: Icons.build_outlined,
        title: tr('Advanced'),
        description: tr(
            'Fixes for some devices and extra tools. Most people never need these.'),
        advanced: true,
        sections: [
          SettingsSection(title: tr('Device fixes'), [
            // r/VesperTV, 2026-12-10 (Hisense U8QG Google TV): the TV's keyboard
            // came up but never got the remote. Android TV boxes, Fire TV too
            // (chosen by hand there: no offer, see TvTextFieldGate). Apple TV
            // too since 2026-12-11 (owner: "I find the apple keyboard to be so
            // bad").
            // A computer too, off: a living-room PC with only a remote
            // (GitHub #94).
            if (isDesktop)
              SettingsChoice(
                  id: 'tv_keyboard',
                  icon: Icons.keyboard_outlined,
                  title: tr('On-screen keyboard'),
                  help: tr(
                      "For a computer on your TV with only a remote. VesperTV's keyboard comes up when you press OK on a text field or click it: the arrows move, OK types, Back closes. Typing on a real keyboard still works: the first letter closes it. This device only."),
                  options: [
                    SettingsOption('tv', tr('Your own keyboard'),
                        subtitle: tr('Default')),
                    SettingsOption('vesper', tr("VesperTV's keyboard"),
                        subtitle: tr(
                            'Letters, numbers and symbols; no voice typing')),
                  ],
                  selected: prefs.tvKeyboard ? 'vesper' : 'tv',
                  onPick: (v) {
                    prefs.setTvKeyboard(v == 'vesper');
                    refresh();
                  }),
            if ((Platform.isAndroid && prefs.isTelevision) || isAppleTv)
              SettingsChoice(
                  id: 'tv_keyboard',
                  icon: Icons.keyboard_outlined,
                  title: tr('On-screen keyboard'),
                  help: isAppleTv
                      ? tr(
                          "The keyboard that comes up when you click a text field. Apple's full-screen keyboard is the default. VesperTV's keyboard types with the remote over the page, without dictation (Siri) or typing from your iPhone's keyboard notification. This device only.")
                      : tr(
                          "The keyboard that comes up when you press OK on a text field. VesperTV's keyboard: for a TV whose own keyboard doesn't move with the remote. This device only."),
                  options: [
                    SettingsOption('tv', tr('TV keyboard'),
                        subtitle: tr('Default')),
                    SettingsOption('vesper', tr("VesperTV's keyboard"),
                        // Fire TV gives apps no speech recognizer (its
                        // remote's microphone is Alexa's): no microphone key.
                        subtitle: isAppleTv
                            ? tr(
                                'Letters, numbers and symbols; no voice typing')
                            : DeviceDefaults.fingerprint.manufacturer
                                        .toLowerCase() ==
                                    'amazon'
                                ? tr(
                                    "Letters, numbers and symbols. Fire TV gives apps no voice typing: for the remote's microphone, keep the TV keyboard")
                                : tr(
                                    'Letters, numbers, symbols, and a microphone key where the box can type by voice')),
                  ],
                  selected: prefs.tvKeyboard ? 'vesper' : 'tv',
                  onPick: (v) {
                    prefs.setTvKeyboard(v == 'vesper');
                    refresh();
                  }),
            if (!usesMediaKit)
              SettingsToggle(
                  id: 'hide_video_behind_pages',
                  icon: Icons.picture_in_picture_alt,
                  title: tr('Hide the picture behind other pages'),
                  subtitle:
                      prefs.isAutomaticOn(DeviceDefaults.hideVideoOnSports)
                          ? tr('Automatic: on for this device.')
                          : null,
                  help: tr(
                      'A live channel keeps playing behind {tab}, Settings and Search. Some Fire TV sticks keep showing its picture on top of those pages. Turn this on if that happens: the sound keeps going, only the picture is hidden until you go back. Updating the device\'s software (Fire TV: Settings > My Fire TV > About > Check for Updates) may fix it too.',
                      {'tab': AppConstants.sportsTabName}),
                  value: prefs.hideVideoOnSports,
                  onChanged: prefs.setHideVideoOnSports),
            if (Platform.isAndroid)
              SettingsToggle(
                  id: 'native_video_surface',
                  icon: Icons.layers_outlined,
                  title: tr('Native video surface (beta)'),
                  help: [
                    tr('Plays the picture the way native TV apps do, for HDR that looks washed out or green flashes under the guide (Fire TV Cube, NVIDIA Shield). Restart the app after changing it. If the picture is missing, in the wrong place or menus look wrong, turn it off and send us a log.'),
                    // Live state, so testers can see it's really on
                    // (English: diagnostic text).
                    if (nativeStatus != null) 'Status: $nativeStatus',
                  ].join(' '),
                  value: prefs.nativeVideoSurface,
                  onChanged: (v) {
                    prefs.setNativeVideoSurface(v);
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
                        content: Text(tr(
                            'Close the app completely and open it again to apply this change.'))));
                  }),
            // The half-drawn frames on the Homatics (black lower part, a
            // jagged edge) while a channel plays in the guide or on Home:
            // the menus' own layer was blended by the graphics chip
            // (dumpsys: CLIENT composition) on top of drawing them.
            if (Platform.isAndroid && prefs.nativeVideoSurface)
              SettingsToggle(
                  id: 'ui_texture',
                  icon: Icons.texture,
                  title: tr('Draw the menus inside the app window'),
                  help: tr(
                      'On by default. Off gives the menus their own layer, which some boxes draw more smoothly, but others then show half-drawn frames (a black lower part with a jagged edge) while a channel plays in the guide or on Home. Restart the app after changing it.'),
                  value: _storage.getUiTexture(),
                  onChanged: (v) => _save(() async {
                        await _storage.setUiTexture(v);
                        if (!context.mounted) return;
                        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
                            content: Text(tr(
                                'Close the app completely and open it again to apply this change.'))));
                      })),
            // A Fire TV Stick 4K Max: blue people in Multiview and trailers,
            // a blue flash on a channel change (2026-12-30).
            if (Platform.isAndroid)
              SettingsToggle(
                  id: 'swapped_colours',
                  icon: Icons.palette_outlined,
                  title: tr('Fix blue or purple faces'),
                  help: tr(
                      'For a box that shows people blue or purple in Multiview or trailers, or flashes blue when you change channels (seen on a Fire TV Stick 4K Max). Applies from the next video. Leave it off if the colours look right.'),
                  value: prefs.swappedColours,
                  onChanged: prefs.setSwappedColours),
            // The way back from the lighter TV home (2026-12-24,
            // dev-notes/tv-home-redraws.md): a part that stays on its old
            // value is seen by turning this on.
            SettingsToggle(
                id: 'redraw_home_always',
                icon: Icons.refresh,
                title: tr('Redraw the whole TV screen on every change'),
                help: tr(
                    'Off by default: the TV screen only redraws when something on it changed, so the remote answers faster. Turn it on if the guide, the preview or the tabs keep showing something old, and send us a log. Applies at once. This device only.'),
                value: prefs.redrawHomeAlways,
                onChanged: prefs.setRedrawHomeAlways),
            if (isDesktop)
              SettingsToggle(
                  id: 'software_video',
                  icon: Icons.memory,
                  title: tr('Software video'),
                  help: tr(
                      'Turn on if channels or movies stay black while the sound or the stream plays. Draws the video without the graphics card path. Uses more CPU on 4K. Applies from the next video.'),
                  value: _storage.getDesktopSoftwareVideo(),
                  onChanged: (v) => _save(() async {
                        await _storage.setDesktopSoftwareVideo(v);
                        desktopSoftwareVideo = v;
                      })),
          ]),
          SettingsSection(title: tr('Info and tips'), [
            // Windows: a player bar button / the I key opens it
            // (DesktopDataPoolCard, mpv's numbers).
            SettingsToggle(
                id: 'data_pool',
                icon: Icons.analytics_outlined,
                title: tr('Data pool display'),
                subtitle: usesMediaKit
                    ? tr('Stream details from a button in the player bar')
                    : tr('Stream details when you press OK while watching'),
                help: usesMediaKit
                    ? tr(
                        'Adds a Data pool button to the player bar (or press I) that opens a card with the stream\'s details: resolution, frame rate, codecs, bitrate, quality variants, audio tracks, buffer, HDR and decoder.')
                    : tr(
                        'Press OK while a channel, movie or episode plays to open a card with the stream\'s details: resolution, frame rate, codecs, bitrate, quality variants, audio tracks, buffer and HDR. Off: OK shows only the channel info.'),
                value: prefs.dataPool,
                onChanged: prefs.setDataPool),
            // Every Multiview shows the tip (DesktopMultiviewScreen too).
            SettingsToggle(
                id: 'multiview_tip',
                icon: Icons.grid_view,
                title: tr('Show the Multiview tip'),
                help: tr(
                    'The connections reminder shown when opening Multiview.'),
                value: !_storage.getMultiviewHideTips(),
                onChanged: (v) =>
                    _save(() => _storage.setMultiviewHideTips(!v))),
            if (!usesMediaKit)
              SettingsChoice(
                  id: 'multiview_frame_saver',
                  icon: Icons.speed,
                  title: tr('Multiview frame saver'),
                  help: tr(
                      'Silent Multiview screens skip every other frame (a 50 fps channel plays at 25), so the box can decode more screens at once. The screen with the sound always plays every frame. Auto: only when the box can\'t keep up.'),
                  options: [
                    SettingsOption('auto', tr('Auto')),
                    SettingsOption('always', tr('Always')),
                    SettingsOption('off', tr('Off')),
                  ],
                  selected: _storage.getMultiviewFrameSaver(),
                  onPick: (v) =>
                      _save(() => _storage.setMultiviewFrameSaver(v))),
            SettingsToggle(
                id: 'resume_pill',
                icon: Icons.touch_app_outlined,
                title: tr('Show the "Hold > to resume" reminder'),
                help: usesMediaKit
                    ? tr(
                        'The pill at the bottom while a channel plays in the background. Off: hidden.')
                    : tr(
                        'The pill at the bottom while a channel plays in the background. Off: hidden — holding Right still resumes.'),
                value: _storage.getShowResumePill(),
                onChanged: (v) => _save(() async {
                      LiveResumeHint.pillEnabled.value = v;
                      await _storage.setShowResumePill(v);
                    })),
            if (!usesMediaKit)
              SettingsToggle(
                  id: 'hold_right_resume',
                  icon: Icons.keyboard_arrow_right,
                  title: tr('Hold Right to resume'),
                  help: tr(
                      'Holding Right opens the channel playing in the background in full screen. Off: Right only moves; give a remote button "Resume the last channel" in Settings > Backup & devices > Remote.'),
                  value: ResumeArrow.fromId(_storage.getResumeArrow()) !=
                      ResumeArrow.off,
                  onChanged: (v) => _save(() async {
                        final next =
                            v ? ResumeArrow.holdRight : ResumeArrow.off;
                        LiveResumeHint.resumeArrow.value = next;
                        LiveResumeHint.holdRight.value = v;
                        await _storage.setResumeArrow(next.id);
                      })),
            // Only while the reminder is on (owner, 2026-12-11: "make it
            // smaller and add the option to move it. Middle bottom.
            // Bottom right").
            if (_storage.getShowResumePill())
              SettingsChoice(
                  id: 'resume_pill_place',
                  icon: Icons.open_with,
                  title: tr('Reminder position'),
                  help: tr('Where the resume reminder sits on the screen.'),
                  options: [
                    SettingsOption('middle', tr('Bottom middle')),
                    SettingsOption('right', tr('Bottom right')),
                    SettingsOption('left', tr('Bottom left')),
                  ],
                  selected: _storage.getResumePillPlace(),
                  onPick: (v) => _save(() async {
                        LiveResumeHint.pillPlace.value = v;
                        await _storage.setResumePillPlace(v);
                      })),
          ]),
          // Numbers kept on screen while a stream plays, like a game's
          // performance overlay (widgets/data_pool_overlay.dart).
          SettingsSection(title: tr('Data pool overlay'), [
            SettingsToggle(
                id: 'data_overlay',
                icon: Icons.speed,
                title: tr('Data pool overlay'),
                subtitle: tr('Download speed and stream numbers in a corner'),
                help: [
                  tr('Keeps the lines you tick below in a corner of the player while a channel, movie or episode plays: how fast your provider really sends the stream, how much the stream needs, the data used and the buffer. When the download speed stays under what the stream needs, it turns amber: the provider or the connection is too slow for that stream, and it will stop to buffer.'),
                  tr('While it is on, the player has a Hide overlay / Show overlay button.'),
                ].join(' '),
                value: prefs.dataOverlay,
                onChanged: prefs.setDataOverlay),
            // The same lines on every Multiview screen (AMD, Discord
            // suggestion, 2026-12-06); also Multiview's Stream info button.
            SettingsToggle(
                id: 'data_overlay_multiview',
                icon: Icons.grid_view,
                title: tr('Stream info in Multiview'),
                help: tr(
                    "Every Multiview screen shows the lines ticked below for its own stream. Multiview's top bar and each screen's OK menu have a Stream info button that turns it on and off."),
                value: prefs.dataOverlayMultiview,
                onChanged: prefs.setDataOverlayMultiview),
            // The stream dashboard on a phone (owner, 2026-12-19): Android.
            if (StreamDashboard.supported)
              SettingsAction(
                  id: 'stream_dashboard',
                  icon: Icons.query_stats,
                  title: tr('Stream dashboard on your phone'),
                  subtitle: tr('Live charts of the stream playing here'),
                  help: tr(
                      'A QR code for a phone on the same Wi-Fi: live charts of the stream playing on this TV (download speed against what it needs, buffer, freezes, reconnects, source switches), the last 5, 15 or 60 minutes. The player\'s Stream info shows the same code.'),
                  run: showStreamDashboardDialog),
            if (prefs.dataOverlay || prefs.dataOverlayMultiview) ...[
              SettingsChoice(
                  id: 'data_overlay_corner',
                  icon: Icons.picture_in_picture_alt_outlined,
                  title: tr('Overlay corner'),
                  options: [
                    SettingsOption(DataOverlayOptions.topLeft, tr('Top left')),
                    SettingsOption(
                        DataOverlayOptions.topRight, tr('Top right')),
                    SettingsOption(
                        DataOverlayOptions.bottomLeft, tr('Bottom left')),
                    SettingsOption(
                        DataOverlayOptions.bottomRight, tr('Bottom right')),
                  ],
                  selected: prefs.dataOverlayCorner,
                  onPick: prefs.setDataOverlayCorner),
              SettingsChoice(
                  id: 'data_overlay_transparency',
                  icon: Icons.opacity,
                  title: tr('Overlay transparency'),
                  help: tr(
                      'How much of the picture shows through the background of the overlay. 100 %: only the text, with a shadow.'),
                  options: [
                    for (final t in DataOverlayOptions.transparencies)
                      SettingsOption('$t', '$t %'),
                  ],
                  selected: '${prefs.dataOverlayTransparency}',
                  onPick: (v) => prefs.setDataOverlayTransparency(int.parse(v)),
                  onStep: (step) {
                    const all = DataOverlayOptions.transparencies;
                    final i = all.indexOf(prefs.dataOverlayTransparency);
                    prefs.setDataOverlayTransparency(
                        all[(i + step).clamp(0, all.length - 1)]);
                  }),
              SettingsChoice(
                  id: 'data_overlay_size',
                  icon: Icons.format_size,
                  title: tr('Overlay size'),
                  help: tr(
                      'How big the overlay\'s text is: 100 % is the usual size.'),
                  options: [
                    for (final s in DataOverlayOptions.sizes)
                      SettingsOption('$s', '$s %'),
                  ],
                  selected: '${prefs.dataOverlaySize}',
                  onPick: (v) => prefs.setDataOverlaySize(int.parse(v)),
                  onStep: (step) {
                    const all = DataOverlayOptions.sizes;
                    final i = all.indexOf(prefs.dataOverlaySize);
                    prefs.setDataOverlaySize(
                        all[(i + step).clamp(0, all.length - 1)]);
                  }),
              for (final (id, icon, title, subtitle) in [
                (
                  DataOverlayOptions.download,
                  Icons.download_outlined,
                  tr('Download speed'),
                  tr('How fast the provider sends it (last 5 s)'),
                ),
                (
                  DataOverlayOptions.need,
                  Icons.ssid_chart,
                  tr('Bitrate'),
                  tr('The bitrate the stream plays at'),
                ),
                (
                  DataOverlayOptions.data,
                  Icons.data_usage,
                  tr('Data used'),
                  tr('Downloaded since the stream started'),
                ),
                (
                  DataOverlayOptions.buffer,
                  Icons.hourglass_bottom,
                  tr('Buffered'),
                  tr('Seconds of video ready ahead'),
                ),
                // GitHub #32: both players count them.
                (
                  DataOverlayOptions.rebuffers,
                  Icons.hourglass_empty,
                  tr('Rebuffers'),
                  tr('Times the picture stopped to buffer on this channel, and for how long'),
                ),
                (
                  DataOverlayOptions.video,
                  Icons.high_quality_outlined,
                  tr('Video'),
                  tr('Resolution, frame rate and codec'),
                ),
                (
                  DataOverlayOptions.audio,
                  Icons.surround_sound_outlined,
                  tr('Audio'),
                  tr('Codec and channels'),
                ),
                (
                  DataOverlayOptions.dropped,
                  Icons.broken_image_outlined,
                  tr('Dropped frames'),
                  tr('Frames the device could not show in time'),
                ),
                // Android's player counts them; mpv doesn't say.
                if (!usesMediaKit)
                  (
                    DataOverlayOptions.reconnects,
                    Icons.sync_problem,
                    tr('Reconnects'),
                    tr('Dropped connections the player opened again'),
                  ),
              ])
                SettingsToggle(
                    id: 'data_overlay_$id',
                    icon: icon,
                    title: title,
                    subtitle: subtitle,
                    help: tr('A line of the Data pool overlay.'),
                    value: prefs.dataOverlayItems.contains(id),
                    onChanged: (v) => prefs.setDataOverlayItem(id, v)),
            ],
          ]),
          SettingsSection(title: tr('Keys and services'), [
            SettingsLink(
                id: 'tmdb',
                floating: true,
                icon: Icons.movie_filter_outlined,
                title: tr('TMDB (Release Dates)'),
                subtitle: tr(
                    'Optional key for release dates, descriptions and pictures'),
                page: (_) => const TmdbSettingsScreen()),
            // Only with a key: without one nothing is looked up.
            if ((_storage.getTmdbApiKey() ?? '').trim().isNotEmpty) ...[
              SettingsChoice(
                  id: 'title_info',
                  indent: true,
                  icon: Icons.description_outlined,
                  title: tr('Title info'),
                  help: tr(
                      "On the page of a movie or show from your playlists: description, pictures, genre, episode names and trailer. Fill in what's missing: your provider's stay, TMDB adds what it doesn't send. TMDB first: TMDB's in the language you pick, your provider's where TMDB has none."),
                  keywords: 'imdb metadata plot synopsis',
                  options: [
                    SettingsOption(TitleInfoMode.fill.name,
                        tr("Fill in what's missing")),
                    SettingsOption(TitleInfoMode.first.name, tr('TMDB first')),
                    SettingsOption(
                        TitleInfoMode.off.name, tr('Your provider only')),
                  ],
                  selected: _storage.getTitleInfo().name,
                  onPick: (v) => _saveViewer(
                      () => _storage.setTitleInfo(TitleInfoMode.parse(v)))),
              if (_storage.getTitleInfo() != TitleInfoMode.off)
                SettingsChoice(
                    id: 'title_info_language',
                    indent: true,
                    icon: Icons.translate,
                    title: tr('Title info language'),
                    help: tr(
                        "The language of TMDB's descriptions, episode names and trailers. When TMDB has none in it, you get your provider's or English."),
                    options: [
                      SettingsOption('', tr('Same as the app')),
                      for (final MapEntry(key: tag, value: name)
                          in kTitleInfoLanguages.entries)
                        SettingsOption(tag, name),
                    ],
                    selected: _storage.getTitleInfoLanguage(),
                    onPick: (v) => _saveViewer(
                        () => _storage.setTitleInfoLanguage(v))),
            ],
            // App Store rules: no debrid keys (add-ons keep their own).
            if (!appStoreBuild)
              SettingsLink(
                  id: 'debrid',
                  floating: true,
                  icon: Icons.cloud_done_outlined,
                  title: tr('Debrid accounts'),
                  subtitle: tr(
                      'Only for the "Ready" tag. Add content in Media Hub sources'),
                  page: (_) => const DebridSettingsScreen()),
            SettingsLink(
                id: 'custom_posters',
                floating: true,
                icon: Icons.image_outlined,
                title: tr('Custom posters'),
                subtitle: tr('Media Hub posters from a poster service'),
                page: (_) => const ArchivePostersScreen()),
          ]),
          SettingsSection(title: tr('History'), [
            SettingsAction(
                id: 'clear_channel_history',
                icon: Icons.manage_search,
                title: tr('Clear search & channel history'),
                subtitle: tr('Recent searches and the live channel History'),
                run: _clearSearchAndChannelHistory),
            SettingsAction(
                id: 'clear_watch_history',
                icon: Icons.movie_outlined,
                title: tr('Clear Movies & TV Shows history'),
                subtitle: tr('Continue Watching and saved progress'),
                run: _clearMoviesAndShowsHistory),
          ]),
        ],
      );

  // ----------------------------------------------------------------- helpers

  Future<void> _save(Future<void> Function() write) async {
    await write();
    refresh();
  }

  /// A per-viewer setting: dropped if the viewer changed under the open
  /// Settings (the old pages kept the same guard).
  Future<void> _saveViewer(Future<void> Function() write) async {
    if (_storage.viewerGeneration != _viewer) return;
    await write();
    refresh();
  }

  /// Cancel is focused by default so a stray Select can't wipe anything.
  static Future<bool> _confirm(
      BuildContext context, String title, String message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('Clear')),
          ),
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('Cancel')),
          ),
        ],
      ),
    );
    return ok == true;
  }

  static Future<void> _clearSearchAndChannelHistory(
      BuildContext context) async {
    if (!await _confirm(context, tr('Clear search & channel history?'),
        tr('Removes your recent searches and the History list of live channels.'))) {
      return;
    }
    if (!context.mounted) return;
    final playback = context.read<PlaybackService>();
    final storage = context.read<AppPreferences>().storage;
    await storage.clearRecentSearches();
    await storage.setMusicSearches(const []);
    await playback.clearRecentlyPlayed(live: true);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Search and channel history cleared.'))));
  }

  static Future<void> _clearMoviesAndShowsHistory(BuildContext context) async {
    if (!await _confirm(context, tr('Clear Movies & TV Shows history?'),
        tr('Removes Continue Watching and the saved progress of every movie and episode.'))) {
      return;
    }
    if (!context.mounted) return;
    await context.read<PlaybackService>().clearRecentlyPlayed(live: false);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Movies & TV Shows history cleared.'))));
  }
}
