// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/playback_service.dart';
import '../services/storage_service.dart';
import '../services/usb_videos.dart';
import '../utils/tv_theme.dart';
import '../widgets/download_sheet.dart' show playDownloadChannel;
import '../widgets/settings_scaffold.dart';
import '../widgets/tv_menu_tile.dart';

/// Plays [video] from the drive, from where it was left. An episode goes on
/// with the show's next ones on the same drive.
Future<void> playUsbVideo(BuildContext context, UsbVideo video) async {
  final playback = context.read<PlaybackService>();
  final show = video.name.isEpisode ? video.name.show : '';
  final episodes = show.isEmpty
      ? const <UsbVideo>[]
      : ([
          for (final v in UsbVideos.instance.videos)
            if (v.drive == video.drive &&
                v.name.isEpisode &&
                v.name.show.toLowerCase() == show.toLowerCase())
              v
        ]..sort(compareUsbVideos));
  playback.setUpNextQueue(
      episodes.length < 2 ? null : [for (final e in episodes) e.channel],
      seasons: episodes.length < 2
          ? null
          : {for (final e in episodes) e.channel.id: e.name.season!});
  await playDownloadChannel(context, video.channel);
}

/// "58 min left" once started, "" otherwise; watched to the end = null.
String? usbVideoLeft(StorageService storage, UsbVideo v) {
  final id = v.channel.id;
  if (storage.isFullyWatched(id)) return null;
  final at = storage.getLastPosition(id);
  final length = math.max(storage.getLastDuration(id), v.duration.inMilliseconds);
  if (at < 60000 || length <= at) return '';
  return tr('{minutes} min left',
      {'minutes': '${math.max(1, ((length - at) / 60000).round())}'});
}

/// "2022 · 4K · 14.2 GB".
String usbVideoFacts(UsbVideo v, {String left = ''}) {
  final minutes = v.duration.inMinutes;
  return [
    if (left.isNotEmpty) left,
    if (v.name.year case final y?) '$y',
    if (left.isEmpty && minutes > 0)
      minutes < 60
          ? '$minutes min'
          : '${minutes ~/ 60} h ${'${minutes % 60}'.padLeft(2, '0')}',
    if (v.name.quality case final q?) q,
    usbSize(v.size),
  ].join(' · ');
}

String usbSize(int bytes) => bytes >= 1 << 30
    ? '${(bytes / (1 << 30)).toStringAsFixed(1)} GB'
    : '${math.max(1, (bytes / (1 << 20)).round())} MB';

/// Everything on a drive, folder by folder. Back goes up a folder, then
/// leaves. A drive can hold thousands of films: the rows are made as they
/// come on screen.
class UsbVideosScreen extends StatefulWidget {
  const UsbVideosScreen({super.key, required this.drive});

  final UsbDrive drive;

  @override
  State<UsbVideosScreen> createState() => _UsbVideosScreenState();
}

class _UsbVideosScreenState extends State<UsbVideosScreen> {
  static const _rowHeight = 62.0;

  final _usb = UsbVideos.instance;

  /// The row the remote lands on when a folder opens.
  final _entry = FocusNode(debugLabel: 'usb-entry');
  int _entryIndex = 0;
  late ScrollController _scroll = ScrollController();

  late List<String> _start;
  late UsbFolder _folder;
  bool get _here => _usb.drives.any((d) => d.id == widget.drive.id);

  @override
  void initState() {
    super.initState();
    final all = _usb.on(widget.drive);
    _start = UsbFolder.startOf(all);
    _folder = UsbFolder.of(all, _start);
    _usb
      ..addListener(_changed)
      ..watch();
    _land();
  }

  @override
  void dispose() {
    _usb
      ..removeListener(_changed)
      ..unwatch();
    _entry.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// The drive was read again: the same folder, or up to one that still is.
  void _changed() {
    if (!mounted || (_usb.loading && _usb.videos.isEmpty)) return;
    final all = _usb.on(widget.drive);
    final empty = _folder.isEmpty;
    setState(() {
      if (empty) _start = UsbFolder.startOf(all);
      var path = empty ? _start : _folder.path;
      while (path.isNotEmpty && UsbFolder.of(all, path).isEmpty) {
        path = path.sublist(0, path.length - 1);
      }
      _folder = UsbFolder.of(all, path);
      _entryIndex = math.min(_entryIndex, math.max(0, _count - 1));
    });
    if (empty) _land();
  }

  int get _count => _folder.folders.length + _folder.videos.length;

  void _land() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _count > 0) _entry.requestFocus();
      });

  void _open(List<String> path, {String? from}) {
    final next = UsbFolder.of(_usb.on(widget.drive), path);
    final at = from == null ? 0 : next.folders.indexWhere((f) => f.$1 == from);
    final old = _scroll;
    setState(() {
      _folder = next;
      _entryIndex = math.max(0, at);
      _scroll = ScrollController(
          initialScrollOffset: math.max(0, _entryIndex - 2) * _rowHeight);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    _land();
  }

  bool get _atStart => _folder.path.length <= _start.length;

  void _up() {
    final path = _folder.path;
    _open(path.sublist(0, path.length - 1), from: path.last);
  }

  @override
  Widget build(BuildContext context) {
    final storage = context.read<StorageService>();
    final folders = _folder.folders;
    final accent = Theme.of(context).colorScheme.primary;
    return withTvThemeIfNeeded(
      context,
      (context) => PopScope(
        canPop: _atStart,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _up();
        },
        child: SettingsScaffold(
          wide: true,
          onBack: () => Navigator.of(context).maybePop(),
          title: [widget.drive.name, ..._folder.path.skip(_start.length)]
              .join(' › '),
          body: _count == 0
              ? Padding(
                  padding: const EdgeInsets.all(28),
                  child: Text(
                      !_here
                          ? tr("The drive isn't plugged in any more.")
                          : _usb.loading || _usb.scanning
                              ? tr('Reading the drive…')
                              : tr('No videos found on it.'),
                      style:
                          const TextStyle(color: Colors.white60, fontSize: 16)),
                )
              : ListView.builder(
                  key: ValueKey('usb-${_folder.path.join('/')}'),
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemExtent: _rowHeight,
                  itemCount: _count,
                  itemBuilder: (context, i) {
                    final node = i == _entryIndex ? _entry : null;
                    if (i < folders.length) {
                      final (name, videos) = folders[i];
                      return TvMenuTile(
                        key: ValueKey('usb-folder-$name'),
                        focusNode: node,
                        icon: Icons.folder_outlined,
                        title: name,
                        titleMaxLines: 1,
                        subtitle: trPlural(videos, '{n} video', '{n} videos'),
                        onTap: () => _open([..._folder.path, name]),
                      );
                    }
                    final v = _folder.videos[i - folders.length];
                    final left = usbVideoLeft(storage, v);
                    final show = v.name.show;
                    return TvMenuTile(
                      key: ValueKey('usb-video-${v.path}'),
                      focusNode: node,
                      icon: v.name.isEpisode
                          ? Icons.tv_outlined
                          : Icons.movie_outlined,
                      title: show.isEmpty ? v.title : '$show · ${v.title}',
                      titleMaxLines: 1,
                      subtitle: usbVideoFacts(v, left: left ?? ''),
                      trailing: left == null
                          ? Icon(Icons.check_circle, color: accent, size: 20)
                          : const SizedBox.shrink(),
                      onTap: () async {
                        await playUsbVideo(context, v);
                        // Its place moved on.
                        if (mounted) setState(() {});
                      },
                    );
                  },
                ),
        ),
      ),
    );
  }
}
