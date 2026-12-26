// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../services/music/music_downloads.dart';
import '../../services/music/music_models.dart';
import '../../services/recording_service.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/top_notice_overlay.dart';
import '../../widgets/tv_dialog_option.dart';
import 'music_widgets.dart';

/// Lists longer than this are asked about first.
const _askAbove = 100;

/// Why nothing downloads right now.
String musicKeepWaitText(MusicKeepWait why) => switch (why) {
      MusicKeepWait.wifi =>
        tr('Waiting for Wi-Fi. You can allow mobile data in V-Musik settings > Storage.'),
      MusicKeepWait.offline =>
        tr('No internet. The downloads go on once there is a connection.'),
      MusicKeepWait.full =>
        tr('The space for downloads is used up. Make it bigger in V-Musik settings > Storage, or remove some songs.'),
      MusicKeepWait.space =>
        tr('This phone is almost full. The downloads go on once there is room.'),
      MusicKeepWait.refused =>
        tr('The music service is taking a break. The downloads go on in a few minutes.'),
    };

/// Downloads [songs] ([list]: the album or playlist they are), after a
/// question for a long list or one that doesn't fit.
Future<void> keepMusic(BuildContext context, List<MusicTrack> songs,
    {MusicKeptList? list}) async {
  final downloads = MusicDownloads.instance;
  if (downloads == null || songs.isEmpty) return;
  final missing = [
    for (final s in songs)
      if (downloads.stateOf(s.videoId) == MusicKeepState.none) s
  ];
  final size = downloads.estimate(missing);
  final limit = downloads.limitMb * 1000 * 1000;
  final tooMuch = limit > 0 && downloads.usedBytes + size > limit;
  if (missing.length > _askAbove || (tooMuch && missing.length > 1)) {
    final yes = await showGlassMenu<bool>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 420,
        title: Text(tr('Download {n} songs?', {'n': missing.length})),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
                [
                  tr('About {size}', {'size': musicSizeText(size)}),
                  tr('They come one at a time, so a long list takes a while.'),
                  if (tooMuch)
                    tr('Not all of them fit in the {size} for downloads (V-Musik settings > Storage).',
                        {'size': musicSizeText(limit)}),
                ].join('\n'),
                style: const TextStyle(color: Colors.white70)),
          ),
          TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(tr('Download'))),
          TvDialogOption(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(tr('Cancel'))),
        ],
      ),
    );
    if (yes != true) return;
  }
  // The notification with their progress and Stop: asked for once, with the
  // first download. It works without, unseen.
  if (downloads.count == 0) {
    unawaited(RecordingService.instance.askNotifications());
  }
  final asked = await downloads.keep(songs, list: list);
  if (asked == 0) return;
  final why = await downloads.whyNotNow();
  TopNotice.show(
      why != null
          ? musicKeepWaitText(why)
          : trPlural(asked, 'Downloading {n} song', 'Downloading {n} songs'),
      duration: Duration(seconds: why == null ? 3 : 6));
}

/// "Remove downloads?" for the album, playlist or songs called [name].
Future<bool> askRemoveKept(BuildContext context, String title,
    {String? details}) async {
  final yes = await showGlassMenu<bool>(
    context: context,
    builder: (context) => GlassMenuDialog(
      maxWidth: 420,
      title: Text(title),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(
              details ??
                  tr('They still play over the internet, and your library stays as it is.'),
              style: const TextStyle(color: Colors.white70)),
        ),
        TvDialogOption(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Remove'))),
        TvDialogOption(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Cancel'))),
      ],
    ),
  );
  return yes == true;
}

/// 86 MB, 1.2 GB: thousands, as the limits are counted.
String musicSizeText(int bytes) {
  if (bytes < 1000 * 1000) return '${(bytes / 1000).ceil()} KB';
  if (bytes < 1000 * 1000 * 1000) return '${(bytes / 1e6).round()} MB';
  final gb = bytes / 1e9;
  return '${gb == gb.roundToDouble() || gb >= 10 ? gb.round() : gb.toStringAsFixed(1)} GB';
}

/// [url]'s picture kept with a downloaded song, or null: shown without the
/// internet.
Widget? musicKeptCover(String? url,
    {double? size, int? cacheWidth, BoxFit fit = BoxFit.cover}) {
  final file = MusicDownloads.instance?.coverOf(url);
  if (file == null) return null;
  return Image.file(file,
      width: size,
      height: size,
      fit: fit,
      cacheWidth: cacheWidth,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => SizedBox(width: size, height: size));
}

/// A small mark on a song that is on this phone, or on its way. Built again
/// only when that changes (as `_WhetherPlaying` in music_widgets.dart).
class MusicKeptMark extends StatefulWidget {
  const MusicKeptMark(this.videoId, {super.key});

  final String videoId;

  @override
  State<MusicKeptMark> createState() => _MusicKeptMarkState();
}

class _MusicKeptMarkState extends State<MusicKeptMark> {
  final _downloads = MusicDownloads.instance;
  late MusicKeepState _shown = _state;

  MusicKeepState get _state =>
      _downloads?.stateOf(widget.videoId) ?? MusicKeepState.none;

  @override
  void initState() {
    super.initState();
    _downloads?.addListener(_changed);
  }

  void _changed() {
    if (mounted && _state != _shown) setState(() {});
  }

  @override
  void dispose() {
    _downloads?.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (icon, colour, label) = switch (_shown = _state) {
      MusicKeepState.none => (null, null, null),
      MusicKeepState.kept => (
          Icons.download_done,
          Theme.of(context).colorScheme.primary,
          tr('Downloaded')
        ),
      MusicKeepState.loading => (
          Icons.downloading,
          Colors.white,
          tr('Downloading')
        ),
      MusicKeepState.waiting => (
          Icons.download,
          Colors.white30,
          tr('Waiting to download')
        ),
    };
    if (icon == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Icon(icon, size: 18, color: colour, semanticLabel: label),
    );
  }
}

/// The Downloaded page's line: how far the downloads are, or why they wait,
/// with Stop / Resume and Cancel. Nothing while there is nothing to come.
class MusicDownloadStatus extends StatelessWidget {
  const MusicDownloadStatus({super.key});

  @override
  Widget build(BuildContext context) {
    final downloads = MusicDownloads.instance;
    if (downloads == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: downloads,
      builder: (context, _) {
        if (downloads.waiting == 0) return const SizedBox.shrink();
        final why = downloads.wait;
        final text = downloads.paused
            ? trPlural(downloads.waiting, 'Stopped: {n} song to go',
                'Stopped: {n} songs to go')
            : why != null
                ? musicKeepWaitText(why)
                : tr('Downloading: {n} of {total}', {
                    'n': downloads.batchDone + 1,
                    'total': downloads.batchTotal
                  });
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 12, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(
                  child: Text(text,
                      style: const TextStyle(
                          color: MusicStyle.muted, fontSize: 14.5)),
                ),
                TextButton(
                  onPressed:
                      downloads.paused ? downloads.resume : downloads.pause,
                  child: Text(downloads.paused ? tr('Resume') : tr('Stop')),
                ),
                if (downloads.paused)
                  TextButton(
                    onPressed: downloads.cancelWaiting,
                    child: Text(tr('Cancel')),
                  ),
              ]),
              if (!downloads.paused && why == null)
                LinearProgressIndicator(
                    value: downloads.batchDone / downloads.batchTotal),
            ],
          ),
        );
      },
    );
  }
}

/// The albums and playlists kept on this phone, as cards: each opens its
/// page (without internet: what is here of it).
class MusicKeptListsShelf extends StatelessWidget {
  const MusicKeptListsShelf(
      {super.key, required this.handle, required this.onOpen});

  final MusicRowHandle handle;
  final void Function(MusicKeptList list) onOpen;

  @override
  Widget build(BuildContext context) {
    final downloads = MusicDownloads.instance;
    final lists = downloads?.lists ?? const <MusicKeptList>[];
    if (downloads == null || lists.isEmpty) return const SizedBox.shrink();
    return MusicCardShelf(
      handle: handle,
      title: tr('Albums and playlists'),
      count: lists.length,
      cardSize: 130,
      card: (context, i, node, size, onFocus) {
        final list = lists[i];
        final songs = downloads.tracksOf(list);
        return MusicCard(
          focusNode: node,
          onFocus: onFocus,
          size: size,
          icon: list.id == MusicKeptList.likedId
              ? Icons.favorite
              : Icons.queue_music,
          image: list.page?.thumbnail ?? songs.firstOrNull?.thumbnail,
          title: list.id == MusicKeptList.likedId
              ? tr('Liked songs')
              : list.title,
          subtitle: songs.length == list.songs.length
              ? trPlural(songs.length, '{n} song', '{n} songs')
              : tr('{n} of {total} songs',
                  {'n': songs.length, 'total': list.songs.length}),
          onTap: () => onOpen(list),
          onHold: () => unawaited(_remove(context, list)),
        );
      },
    );
  }

  Future<void> _remove(BuildContext context, MusicKeptList list) async {
    if (await askRemoveKept(
        context, tr('Remove {name} from this phone?', {'name': list.title}))) {
      await MusicDownloads.instance?.removeList(list.id);
    }
  }
}
