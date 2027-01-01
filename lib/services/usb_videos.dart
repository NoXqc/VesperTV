// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import '../models/channel.dart';
import 'network_files.dart';

/// A USB drive or SD card plugged into the box.
class UsbDrive {
  const UsbDrive(this.id, this.name);

  final String id;

  /// Android's name for it ("SanDisk USB drive", "SD card").
  final String name;
}

/// What a video's file name says ("The.Batman.2022.2160p.BluRay.mkv",
/// "Show.S01E02.Half.Loop.1080p.mkv"); [folder] is the one it sits in.
class VideoName {
  const VideoName(this.title,
      {this.show = '', this.season, this.episode, this.year, this.quality});

  final String title;

  /// The show of an episode, '' for a film.
  final String show;
  final int? season;
  final int? episode;
  final int? year;

  /// "4K", "1080p", "720p".
  final String? quality;

  bool get isEpisode => episode != null;

  // Only words that are never part of a title ("web", "multi", "proper"
  // can be: "Charlotte's Web").
  static final _tag = RegExp(
      r'\b(2160p|1080p|1080i|720p|576p|480p|4k|uhd|blu-?ray|bd-?rip|br-?rip|'
      r'web-?dl|web-?rip|hdtv|dvd-?rip|hd-?rip|remux|[xh] ?26[45]|hevc|xvid|'
      r'divx|hdr10\+?|hdr|dolby|atmos|truehd|dts|e?ac3|ddp?\d|aac\d?|10bit)\b',
      caseSensitive: false);
  static final _episode = RegExp(
      r'\b(?:S(\d{1,2}) ?E(\d{1,3})|(\d{1,2})x(\d{2,3}))\b',
      caseSensitive: false);
  static final _season = RegExp(
      r'^(season|saison|staffel|stagione|temporada|sezon|series|s) ?\d+$',
      caseSensitive: false);
  static final _bracketYear = RegExp(r'[(\[]((?:19|20)\d{2})[)\]]');
  static final _year = RegExp(r' ((?:19|20)\d{2})(?= |$)');

  static VideoName of(String fileName, {List<String> folders = const []}) {
    final dot = fileName.lastIndexOf('.');
    final raw = (dot > 0 ? fileName.substring(0, dot) : fileName)
        .replaceAll(RegExp(r'[._]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final quality = switch (
        RegExp(r'\b(2160p|4k|uhd|1080[pi]|720p)\b', caseSensitive: false)
            .firstMatch(raw)
            ?.group(1)
            ?.toLowerCase()) {
      '2160p' || '4k' || 'uhd' => '4K',
      final String q => q,
      null => null,
    };
    final tag = _tag.firstMatch(raw);
    final head = tag == null || tag.start == 0
        ? raw
        : raw.substring(0, tag.start).trimRight();

    if (_episode.firstMatch(head) case final e?) {
      final season = int.parse(e.group(1) ?? e.group(3)!);
      final number = int.parse(e.group(2) ?? e.group(4)!);
      var show = _clean(head.substring(0, e.start));
      if (show.isEmpty) {
        // "Severance/Season 1/S01E02.mkv": the show is the folder's name.
        show = folders.reversed
                .where((f) => !_season.hasMatch(_spaced(f)))
                .map((f) => of('$f.x').title)
                .firstOrNull ??
            '';
      }
      final rest = _clean(head.substring(e.end));
      final code = 'S$season E$number';
      return VideoName(rest.isEmpty ? code : '$code · $rest',
          show: show, season: season, episode: number, quality: quality);
    }

    // A year in brackets, or the last one before the tags: "Blade Runner
    // 2049 2017 1080p". Without either it may be the title ("1984").
    int? year;
    var title = head;
    if (_bracketYear.allMatches(head).where((m) => m.start > 0).lastOrNull
        case final m?) {
      year = int.parse(m.group(1)!);
      title = head.substring(0, m.start);
    } else if (tag != null) {
      if (_year.allMatches(head).lastOrNull case final m?) {
        year = int.parse(m.group(1)!);
        title = head.substring(0, m.start);
      }
    }
    title = _clean(title);
    return VideoName(
        title.isEmpty ? NetworkFile.titleFromName(fileName) : title,
        year: year,
        quality: quality);
  }

  static String _spaced(String s) => s.replaceAll(RegExp(r'[._]+'), ' ').trim();

  static String _clean(String s) => s
      .replaceAll(RegExp(r'[(\[]\s*$'), '')
      .replaceAll(RegExp(r'^[\s\-–]+|[\s\-–]+$'), '')
      .trim();
}

/// One video on a drive.
class UsbVideo {
  UsbVideo({
    required this.path,
    required this.root,
    required this.drive,
    this.size = 0,
    DateTime? modified,
    this.duration = Duration.zero,
  }) : modified = modified ?? DateTime.fromMillisecondsSinceEpoch(0);

  final String path;

  /// The drive's own folder; [folders] are the ones under it.
  final String root;
  final String drive;
  final int size;
  final DateTime modified;

  /// Zero = Android didn't say.
  final Duration duration;

  late final List<String> _parts = [
    for (final p in (path.startsWith(root) ? path.substring(root.length) : path)
        .split('/'))
      if (p.isNotEmpty) p
  ];

  String get fileName => _parts.isEmpty ? path : _parts.last;
  late final List<String> folders =
      _parts.isEmpty ? const [] : _parts.sublist(0, _parts.length - 1);
  late final VideoName name = VideoName.of(fileName, folders: folders);

  String get title => name.title;

  /// Same title as a player channel, like a recording: no playlist, no
  /// history, its place kept under an id that follows the file.
  late final Channel channel = Channel(
    id: '${Channel.recordingPrefix}usb_${NetworkFile.stableHash(path)}',
    rawId: '${Channel.recordingPrefix}usb_${NetworkFile.stableHash(path)}',
    playlistId: '',
    name: name.show.isEmpty ? title : '${name.show} · $title',
    group: name.show,
    url: path,
  );

  static UsbVideo? fromJson(Map m) {
    final path = m['path'];
    final drive = m['drive'];
    if (path is! String || drive is! String) return null;
    int number(String key) => (m[key] as num?)?.toInt() ?? 0;
    final at = path.indexOf('/$drive/');
    return UsbVideo(
      path: path,
      root: at < 0 ? '' : path.substring(0, at + drive.length + 1),
      drive: drive,
      size: number('size'),
      modified: DateTime.fromMillisecondsSinceEpoch(number('modified')),
      duration: Duration(milliseconds: number('durationMs')),
    );
  }
}

/// The names on a drive in the order a person reads them: 2 before 10, a
/// show's episodes by season and number.
int compareUsbVideos(UsbVideo a, UsbVideo b) {
  final an = a.name, bn = b.name;
  if (an.isEpisode && bn.isEpisode) {
    final show = compareNames(an.show, bn.show);
    if (show != 0) return show;
    final season = an.season!.compareTo(bn.season!);
    if (season != 0) return season;
    final episode = an.episode!.compareTo(bn.episode!);
    if (episode != 0) return episode;
  }
  final byName = compareNames(
      an.isEpisode ? an.show : an.title, bn.isEpisode ? bn.show : bn.title);
  return byName != 0 ? byName : a.path.compareTo(b.path);
}

final _digits = RegExp(r'\d+|\D+');

int compareNames(String a, String b) {
  final x = _digits.allMatches(a.toLowerCase()).map((m) => m[0]!).toList();
  final y = _digits.allMatches(b.toLowerCase()).map((m) => m[0]!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final n = int.tryParse(x[i]), m = int.tryParse(y[i]);
    final c = n != null && m != null ? n.compareTo(m) : x[i].compareTo(y[i]);
    if (c != 0) return c;
  }
  return x.length.compareTo(y.length);
}

/// A folder's page: its folders and its videos.
class UsbFolder {
  const UsbFolder(this.path, this.folders, this.videos);

  /// Folder names from the drive's top; empty = the top.
  final List<String> path;

  /// Name -> how many videos are in it, the ones below included.
  final List<(String name, int videos)> folders;
  final List<UsbVideo> videos;

  bool get isEmpty => folders.isEmpty && videos.isEmpty;

  /// What [path] holds. A folder with one video in it is that video ("The
  /// Batman (2022)/The.Batman.2022.mkv"): nothing to open first.
  static UsbFolder of(Iterable<UsbVideo> all, List<String> path) {
    final inside = <String, List<UsbVideo>>{};
    final videos = <UsbVideo>[];
    for (final v in all) {
      if (v.folders.length < path.length) continue;
      var here = true;
      for (var i = 0; i < path.length && here; i++) {
        here = v.folders[i] == path[i];
      }
      if (!here) continue;
      if (v.folders.length == path.length) {
        videos.add(v);
      } else {
        (inside[v.folders[path.length]] ??= []).add(v);
      }
    }
    final folders = <(String, int)>[];
    for (final MapEntry(:key, :value) in inside.entries) {
      if (value.length == 1) {
        videos.add(value.single);
      } else {
        folders.add((key, value.length));
      }
    }
    folders.sort((a, b) => compareNames(a.$1, b.$1));
    videos.sort(compareUsbVideos);
    return UsbFolder(path, folders, videos);
  }

  /// Where a drive's page opens: down through folders that only hold one
  /// other folder ("Videos/Movies/…").
  static List<String> startOf(Iterable<UsbVideo> all) {
    var path = const <String>[];
    while (true) {
      final f = of(all, path);
      if (f.videos.isNotEmpty || f.folders.length != 1) return path;
      path = [...path, f.folders.single.$1];
    }
  }
}

/// The videos on the USB drives and SD cards of this box (Android only;
/// native side: UsbVideos.kt). Asked for in the Recordings tab, never at the
/// start of the app.
class UsbVideos extends ChangeNotifier {
  UsbVideos({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('vespertv/usb_videos') {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed' && _watchers > 0) unawaited(refresh());
    });
  }

  static UsbVideos _instance = UsbVideos();
  static UsbVideos get instance => _instance;

  @visibleForTesting
  static set debugInstance(UsbVideos value) => _instance = value;

  /// iPhone and Apple TV apps can't read a drive; computers have their own
  /// players.
  static bool get supported => debugSupported ?? Platform.isAndroid;

  @visibleForTesting
  static bool? debugSupported;

  final MethodChannel _channel;

  List<UsbDrive> drives = const [];

  /// Android lets VesperTV read videos.
  bool granted = false;

  /// Refused for good: only Android's own page for VesperTV can allow it.
  bool blocked = false;

  List<UsbVideo> videos = const [];
  bool loading = false;

  /// Android is still reading the drive: more may come.
  bool scanning = false;

  List<UsbVideo> on(UsbDrive drive) => [
        for (final v in videos)
          if (v.drive == drive.id) v
      ];

  int _watchers = 0;
  Timer? _again;

  /// Back from Android's settings, where the permission may have changed.
  AppLifecycleListener? _life;

  /// A page that shows drives is open: they are read now, and again when
  /// one is plugged in or pulled out.
  void watch() {
    if (!supported) return;
    if (_watchers++ == 0) {
      unawaited(_call('watch', true));
      _life = AppLifecycleListener(onResume: () => unawaited(refresh()));
    }
    unawaited(refresh());
  }

  void unwatch() {
    if (!supported || _watchers == 0) return;
    if (--_watchers > 0) return;
    _again?.cancel();
    _life?.dispose();
    _life = null;
    unawaited(_call('watch', false));
  }

  int _reading = 0;

  Future<void> refresh() async {
    if (!supported) return;
    _again?.cancel();
    final mine = ++_reading;
    final state = await _call<Map>('state');
    if (mine != _reading) return;
    granted = state?['granted'] == true;
    blocked = state?['blocked'] == true;
    drives = [
      for (final d in (state?['drives'] as List?) ?? const [])
        if (d is Map) UsbDrive('${d['id']}', '${d['name']}')
    ];
    if (!granted || drives.isEmpty) {
      videos = const [];
      loading = scanning = false;
      notifyListeners();
      return;
    }
    loading = true;
    notifyListeners();
    final r = await _call<Map>('list');
    if (mine != _reading) return;
    videos = parse(r?['files'] as String? ?? '[]');
    scanning = r?['scanning'] == true;
    loading = false;
    notifyListeners();
    // The scanner says when it's done; on a box that doesn't, look again.
    if (scanning && _watchers > 0) {
      _again = Timer(const Duration(seconds: 5), () => unawaited(refresh()));
    }
  }

  /// Asks Android once; refused for good before = its settings page.
  Future<void> allow() async {
    if (blocked) {
      await _call<bool>('settings');
      return;
    }
    await _call<bool>('ask');
    await refresh();
  }

  static List<UsbVideo> parse(String json) {
    try {
      return [
        for (final m in jsonDecode(json) as List)
          if (m is Map) UsbVideo.fromJson(m),
      ].whereType<UsbVideo>().toList();
    } catch (_) {
      return const [];
    }
  }

  Future<T?> _call<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } catch (e) {
      if (e is! MissingPluginException) {
        debugPrint('UsbVideos: $method failed: ${e.runtimeType}');
      }
      return null;
    }
  }
}
