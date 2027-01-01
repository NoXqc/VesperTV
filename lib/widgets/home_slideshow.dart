// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../screens/family_photos/family_picture.dart';
import '../services/family_photos/family_album.dart';
import '../services/family_photos/family_photo_settings.dart';
import '../services/home_wallpaper.dart';
import '../services/screen_saver_art.dart';
import '../services/user_activity.dart';
import '../utils/home_page_look.dart';
import '../utils/image_urls.dart';
import 'baked_backdrop.dart';

/// One picture of the slideshow: its file, and a title's name.
class HomeSlide {
  const HomeSlide(this.key, this.file, {this.name});
  final String key;
  final Future<File?> Function() file;
  final String? name;
}

/// Settings > Appearance > Home > Background: pictures behind Home that don't
/// follow the remote (movie and show art, the viewer's wallpapers, family
/// photos). At most two pictures in memory, decoded at the screen's size, one
/// drawn over the other with its own alpha while they change: no layer, no
/// live gradient. Nothing moves in between, so an idle Home draws no frame.
class HomeSlideshow extends StatefulWidget {
  const HomeSlideshow({
    super.key,
    required this.kind,
    required this.viewer,
    required this.scrim,
    required this.empty,
    this.cut = false,
    this.held,
    this.homeTitles,
    this.name,
  });

  final HomeBackground kind;
  final String viewer;

  /// The darkening over a picture (baked).
  final List<Decoration> scrim;

  /// Nothing to show: what Home has without a slideshow.
  final Widget empty;

  /// Change at once: a video plays on the page (see Home's own backdrop).
  final bool cut;

  /// True = no change now (What's New shows its own pictures over it).
  final bool Function()? held;

  /// Titles on Home's own rows, for a viewer without Media Hub pictures.
  final List<({String url, String name})> Function()? homeTitles;

  /// The name of the title on screen, null for a photo or a wallpaper.
  final ValueNotifier<String?>? name;

  static const every = Duration(seconds: 25);

  /// The remote moves: the change waits, two things at once is what a weak
  /// box can't do.
  static const rest = Duration(seconds: 2);
  static const fade = Duration(milliseconds: 700);
  static const patience = Duration(seconds: 2);

  /// Smaller than this is a blur on a TV.
  static const leastWidth = 780;

  /// Tests: the pictures of a kind.
  @visibleForTesting
  static Future<List<HomeSlide>> Function(HomeBackground kind)? debugSlides;

  @override
  State<HomeSlideshow> createState() => _HomeSlideshowState();
}

class _HomeSlideshowState extends State<HomeSlideshow>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _fade =
      AnimationController(vsync: this, duration: HomeSlideshow.fade);
  final _random = math.Random();
  List<HomeSlide> _slides = const [];
  int _at = -1;
  FamilyPicture? _now, _before;
  String? _nowKey;

  /// Looked, and there is nothing: [HomeSlideshow.empty] shows.
  bool _none = false;
  bool _shown = true;
  Size _box = Size.zero;
  Timer? _timer, _patience;

  /// Bumped by a new look: an older one's picture is dropped.
  int _look = 0;

  FamilyAlbum get _album => FamilyAlbum.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // A name left by an earlier slideshow.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _now == null) widget.name?.value = null;
    });
    _fade.addStatusListener((s) {
      if (s != AnimationStatus.completed) return;
      _before?.dispose();
      _before = null;
    });
    if (widget.kind == HomeBackground.wallpapers) {
      HomeWallpaper.instance.changes.addListener(_gather);
    } else if (widget.kind == HomeBackground.photos) {
      _album.addListener(_albumChanged);
      FamilyPhotos.instance.addListener(_gather);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = TickerMode.valuesOf(context).enabled;
    final media = MediaQuery.of(context);
    final box = media.size * media.devicePixelRatio;
    if (box != _box && !box.isEmpty) {
      final first = _box.isEmpty;
      _box = box;
      first ? _gather() : unawaited(_show(_at, again: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HomeWallpaper.instance.changes.removeListener(_gather);
    _album.removeListener(_albumChanged);
    FamilyPhotos.instance.removeListener(_gather);
    _timer?.cancel();
    _patience?.cancel();
    _look++;
    _fade.dispose();
    _now?.dispose();
    _before?.dispose();
    super.dispose();
  }

  /// A photo looked at or hearted changes nothing here; one more, one less
  /// does.
  int _photos = -1;
  void _albumChanged() {
    if (_album.photos.length != _photos) _gather();
  }

  Future<void> _gather() async {
    final look = ++_look;
    _timer?.cancel();
    // The first pictures can take a while (the Media Hub's lists, a slow
    // network): Home as without a slideshow meanwhile.
    if (_now == null && !_none) {
      _patience ??= Timer(HomeSlideshow.patience, () {
        if (mounted && _now == null) setState(() => _none = true);
      });
    }
    List<HomeSlide> found;
    try {
      found = await (HomeSlideshow.debugSlides ?? _find)(widget.kind);
    } catch (e) {
      // Only its type: an address can have a key in it.
      debugPrint('HomeSlideshow: ${widget.kind.name}: ${e.runtimeType}');
      found = const [];
    }
    if (!mounted || look != _look) return;
    debugPrint('HomeSlideshow: ${widget.kind.name}: ${found.length} pictures');
    _slides = found;
    // The one on screen is still among them: it stays.
    _at = found.indexWhere((s) => s.key == _nowKey);
    if (_at >= 0 && widget.kind != HomeBackground.titles) {
      _wait();
      return;
    }
    await _show(0);
  }

  Future<List<HomeSlide>> _find(HomeBackground kind) async {
    switch (kind) {
      case HomeBackground.focus:
      case HomeBackground.theme:
        return const [];
      case HomeBackground.wallpapers:
        return [
          for (final f in await HomeWallpaper.instance.files(widget.viewer))
            HomeSlide('${f.path}#${(await f.lastModified()).millisecondsSinceEpoch}',
                () async => f),
        ];
      case HomeBackground.photos:
        if (!FamilyPhotos.instance.takes) return const [];
        await _album.load();
        _photos = _album.photos.length;
        return [
          for (final p in [..._album.photos]..shuffle(_random))
            HomeSlide(p.id, () async => _album.file(p)),
        ];
      case HomeBackground.titles:
        final art = ScreenSaverArt.instance;
        if (art != null && art.mayHave) {
          final titles = await art.gather();
          if (titles.isNotEmpty) {
            return [
              for (final t in titles)
                HomeSlide(t.picture, () => art.picture(t), name: t.meta.name),
            ];
          }
        }
        final width = _box.width.round();
        return [
          for (final t in [...?widget.homeTitles?.call()]..shuffle(_random))
            HomeSlide(
                t.url,
                () => ScreenSaverArt.fileOf(
                    hdImageUrl(t.url, ImageKind.backdrop, width)),
                name: t.name),
        ];
    }
  }

  /// Slide [index], else the first after it that can be read.
  Future<void> _show(int index, {bool again = false}) async {
    final look = _look;
    final slides = _slides;
    for (var n = 0; n < slides.length; n++) {
      final at = (math.max(0, index) + n) % slides.length;
      final slide = slides[at];
      // Alone, or all the others failed: it stays.
      if (!again && slide.key == _nowKey && _now != null) {
        _at = at;
        return _wait();
      }
      final file = await slide.file();
      final picture = file == null
          ? null
          : await FamilyPicture.load(file,
              box: _box,
              // Upright (a phone): a wide picture whole would be a band.
              crop: _box.height > _box.width ? 1 : 0.3,
              least: widget.kind == HomeBackground.titles
                  ? HomeSlideshow.leastWidth
                  : 0);
      if (!mounted || look != _look) {
        picture?.dispose();
        return;
      }
      if (picture == null) continue;
      _at = at;
      _nowKey = slide.key;
      widget.name?.value = slide.name;
      setState(() {
        _none = false;
        _before?.dispose();
        _before = _now;
        _now = picture;
      });
      if (_before == null || widget.cut || again || !_shown) {
        _fade.value = 1;
        _before?.dispose();
        _before = null;
      } else {
        unawaited(_fade.forward(from: 0));
      }
      return _wait();
    }
    // None: Home as without a slideshow, and another look later (the rows,
    // the Media Hub or the network may bring some).
    widget.name?.value = null;
    setState(() {
      _none = true;
      _nowKey = null;
      _now?.dispose();
      _now = null;
    });
    if (widget.kind == HomeBackground.titles) {
      _timer = Timer(const Duration(seconds: 20), () {
        if (mounted) unawaited(_gather());
      });
    }
  }

  void _wait([Duration time = HomeSlideshow.every]) {
    _timer?.cancel();
    if (_slides.length < 2) return;
    _timer = Timer(time, () {
      if (!mounted) return;
      final state = WidgetsBinding.instance.lifecycleState;
      // Under another page, in the background, the remote in use.
      if (!_shown ||
          (state != null && state != AppLifecycleState.resumed) ||
          (widget.held?.call() ?? false) ||
          !UserActivity.restedFor(HomeSlideshow.rest)) {
        _wait(HomeSlideshow.rest);
        return;
      }
      // Once round: another look, in another order.
      if (_at + 1 >= _slides.length &&
          widget.kind != HomeBackground.wallpapers) {
        unawaited(_gather());
      } else {
        unawaited(_show(_at + 1));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final now = _now;
    if (now == null) {
      // Looking: the page's own ground, not another picture for a second.
      return _none ? widget.empty : const SizedBox.expand();
    }
    return Stack(fit: StackFit.expand, children: [
      RepaintBoundary(
        child: CustomPaint(
          key: const ValueKey('home-slide'),
          painter: _SlidePainter(now, _before, _fade),
        ),
      ),
      BakedBackdrop(layers: widget.scrim),
    ]);
  }
}

class _SlidePainter extends CustomPainter {
  _SlidePainter(this.now, this.before, this.fade) : super(repaint: fade);
  final FamilyPicture now;
  final FamilyPicture? before;
  final Animation<double> fade;

  /// People and faces are in the upper half, and the rows cover the lower.
  static const _shift = Offset(0, 0.5);

  @override
  void paint(Canvas canvas, Size size) {
    if (fade.value < 1) before?.paint(canvas, size, shift: _shift);
    now.paint(canvas, size,
        alpha: before == null ? 1 : Curves.easeInOut.transform(fade.value),
        shift: _shift);
  }

  @override
  bool shouldRepaint(_SlidePainter old) =>
      old.now != now || old.before != before;
}
