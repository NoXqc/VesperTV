// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../l10n/l10n.dart';
import '../../services/device_memory_service.dart' show DeviceTypeService;
import '../../services/family_photos/family_album.dart';
import '../../services/family_photos/family_photo.dart';
import '../../services/held_key_swallow.dart';
import '../../services/screen_saver_art.dart';
import '../../services/screen_saver_state.dart';
import '../../utils/desktop_platform.dart' show isAppleTv;
import '../../utils/time_format.dart';
import '../../widgets/baked_backdrop.dart';
import '../../widgets/hold_to_activate.dart' show isActivateKey;
import '../../widgets/live_resume_hint.dart';
import 'family_awake.dart';
import 'family_picture.dart';
import 'family_ui.dart';

/// The screen saver (ScreenSaver.html): family photos, pictures of films and
/// shows ([titles]), or both taking turns. One every [each], a soft crossfade,
/// a slow drift, the clock, the date and who sent it, or the title's logo.
///
/// - Any key or touch ends it and does nothing else ([ScreenSaver]); OK on a
///   title also opens its page ([onOpen]).
/// - The screen is kept on only while photos show. After [limit] they fade to
///   black and the TV is let go: its own standby takes over, and a key still
///   ends the show.
/// - At most two pictures in memory, decoded at the screen's size
///   ([FamilyPicture]). 30 small steps a second, drawn as plain pictures:
///   nothing else moves on the TV meanwhile.
/// - The text moves a little with every photo and the clock is never in one
///   place for long (OLED screens).
class FamilyShow extends StatefulWidget {
  const FamilyShow({
    super.key,
    required this.album,
    this.photos,
    this.titles = const [],
    this.art,
    this.onOpen,
    this.limit,
    this.awake,
    this.now,
    this.random,
  });

  final FamilyAlbum album;

  /// Only these (the album's filter), or the whole album when null.
  final List<String>? photos;

  /// Films and shows, with [art] to get their pictures; OK on one is
  /// [onOpen]'s once the show is closed.
  final List<SaverTitle> titles;
  final ScreenSaverArt? art;
  final void Function(NavigatorState navigator, SaverTitle title)? onOpen;

  /// How long before it goes dark. Null (started from the album): until
  /// somebody ends it.
  final Duration? limit;

  final FamilyAwake? awake;
  final DateTime Function()? now;
  final math.Random? random;

  static const each = Duration(seconds: 12);
  static const fade = Duration(milliseconds: 1400);
  static const frame = Duration(milliseconds: 33);

  /// The narrowest picture of a title worth a whole TV.
  static const leastWidth = 780;

  /// Starts it over whatever is on screen; nothing when it runs already or
  /// there is nothing to show.
  static Future<void> start(
    NavigatorState navigator, {
    FamilyAlbum? album,
    List<String>? photos,
    List<SaverTitle> titles = const [],
    ScreenSaverArt? art,
    void Function(NavigatorState navigator, SaverTitle title)? onOpen,
    Duration? limit,
  }) async {
    final from = album ?? FamilyAlbum.instance;
    await from.load();
    final count = photos?.length ?? from.photos.length;
    if (ScreenSaver.up || !navigator.mounted) return;
    if ((from.isEmpty || count == 0) && titles.isEmpty) return;
    debugPrint('FamilyPhotos: screen saver starts '
        '($count photos'
        '${titles.isEmpty ? '' : ', ${titles.length} titles'}'
        '${limit == null ? '' : ', ${limit.inMinutes} min'})');
    // At once, not when its first frame is built: a second start in the same
    // moment finds it.
    ScreenSaver.began();
    await navigator.push(PageRouteBuilder<void>(
      settings: const RouteSettings(name: 'family-show'),
      transitionDuration: const Duration(milliseconds: 500),
      reverseTransitionDuration: const Duration(milliseconds: 200),
      transitionsBuilder: (_, animation, __, child) =>
          FadeTransition(opacity: animation, child: child),
      pageBuilder: (_, __, ___) => FamilyShow(
          album: from,
          photos: photos,
          titles: titles,
          art: art,
          onOpen: onOpen,
          limit: limit),
    ));
    // Taken away before it was ever built: the keys belong to the app again.
    if (ScreenSaver.up) ScreenSaver.ended();
  }

  /// Where the text stands for the [nth] photo: a slow walk over 30 x 22 px
  /// whose steps are never the same twice in a row.
  static Offset nudge(int nth) =>
      Offset((nth * 13 % 31).toDouble(), -(nth * 9 % 23).toDouble());

  static bool get hasRemote => DeviceTypeService.television || isAppleTv;

  @override
  State<FamilyShow> createState() => _FamilyShowState();
}

/// A picture on screen and the way it drifts.
class _Slide {
  _Slide(this.picture, math.Random random, {this.photo, this.title, this.logo})
      : closer = random.nextBool(),
        from = Offset(random.nextDouble() * 2 - 1, random.nextDouble() * 2 - 1);
  final FamilyPicture picture;

  /// One of the two: whose photo, or which film; [logo] = its name drawn.
  final FamilyPhoto? photo;
  final SaverTitle? title;
  final ui.Image? logo;

  Object get key => photo?.id ?? title!;

  void dispose() {
    picture.dispose();
    logo?.dispose();
  }

  /// Slowly nearer, or slowly away; from one side to the other.
  final bool closer;
  final Offset from;
  Duration shown = Duration.zero;

  /// The drift's place, 0 to 1 over a photo's whole time (its fade out too).
  double get _t => (shown.inMilliseconds /
          (FamilyShow.each + FamilyShow.fade * 2).inMilliseconds)
      .clamp(0.0, 1.0);

  void paint(Canvas canvas, Size size, double alpha, bool still) {
    // A photo over its soft copy only breathes; one that fills the screen
    // travels over what the screen cuts off.
    final reach = picture.ground == null ? 0.07 : 0.025;
    final t = still ? 0.5 : _t;
    picture.paint(
      canvas,
      size,
      alpha: alpha,
      zoom: 1 + reach * (closer ? t : 1 - t),
      shift: Offset.lerp(from, -from, t)! * 0.8,
    );
  }
}

class _FamilyShowState extends State<FamilyShow> with WidgetsBindingObserver {
  final _node = FocusNode(debugLabel: 'family-show');
  final _frames = ValueNotifier<int>(0);
  final _text = ValueNotifier<int>(0);
  late final _awake = widget.awake ?? FamilyAwake.instance;
  late final _random = widget.random ?? math.Random();
  late final VoidCallback _hidden = LiveResumeHint.hideWhileMounted();
  late final StreamSubscription<FamilyPhoto> _arrivals;

  /// What comes next: photos by their id, titles.
  final _queue = <Object>[];
  late final _titles = List.of(widget.titles);
  final _born = Stopwatch();

  _Slide? _now, _before;
  Timer? _drawing, _watch, _empty;
  Duration _fading = Duration.zero, _run = Duration.zero;

  /// How long the one on screen stays; longer when no other could be read.
  Duration _stay = FamilyShow.each;
  int _count = 0;
  String _minute = '';
  bool _reading = false, _dark = false, _over = false, _still = false;
  Offset? _mouse;
  ModalRoute<Object?>? _route;

  DateTime _clock() => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    ScreenSaver.began();
    _hidden; // the "hold > to resume" pill is drawn over every page
    _born.start();
    _minute = TimeFormat.hm.format(_clock());
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    WidgetsBinding.instance.addObserver(this);
    _awake.hold(this);
    // One that comes in now is the next one.
    _arrivals = widget.album.arrived.listen((p) {
      if (widget.photos == null) _queue.insert(0, p.id);
    });
    _drawing = Timer.periodic(FamilyShow.frame, _tick);
    _watch = Timer.periodic(const Duration(seconds: 1), (_) => _look());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    _still = MediaQuery.disableAnimationsOf(context);
    if (_now == null && !_reading) unawaited(_next());
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    WidgetsBinding.instance.removeObserver(this);
    if (!_over) ScreenSaver.ended();
    _quiet();
    _now?.dispose();
    _before?.dispose();
    unawaited(_arrivals.cancel());
    _hidden();
    _node.dispose();
    _frames.dispose();
    _text.dispose();
    super.dispose();
  }

  /// Nothing ticks and the TV is let go.
  void _quiet() {
    _drawing?.cancel();
    _watch?.cancel();
    _empty?.cancel();
    _awake.release(this);
  }

  // ------------------------------------------------------------------- ending

  KeyEventResult _onKey(KeyEvent event) {
    // A question asked over the show ("Let Anna send photos?") has the keys.
    if (_over || !(_route?.isCurrent ?? true)) return KeyEventResult.ignored;
    // Android closes the page itself on Back; taking the key here as well
    // would close the one under it on the boxes that send both.
    if (event.logicalKey == LogicalKeyboardKey.goBack) {
      return KeyEventResult.ignored;
    }
    // A release: the press that started the show.
    if (event is KeyDownEvent) _end(event);
    return KeyEventResult.handled;
  }

  void _end([KeyEvent? by]) {
    if (_over || !mounted) return;
    _over = true;
    ScreenSaver.ended(by);
    debugPrint('FamilyPhotos: screen saver ends after $_count photos, '
        '${_born.elapsed.inMinutes} min'
        '${by == null ? '' : ' (a key)'}');
    _quiet();
    // Its repeats and its release: the page under the show never sees them.
    if (by != null) HeldKeySwallow.restOfPress(by.logicalKey);
    final title = _dark ? null : _now?.title;
    final open = widget.onOpen;
    final route = _route;
    if (route == null || !route.isActive) return;
    final navigator = Navigator.of(context);
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
      return;
    }
    if (by != null && title != null && isActivateKey(by.logicalKey)) {
      open?.call(navigator, title);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _end();
    }
  }

  // ----------------------------------------------------------------- pictures

  /// The next picture that can be read: new photos first, then everything in
  /// a different order each time around.
  Future<void> _next() async {
    if (_reading || _over || _dark) return;
    _reading = true;
    final box = View.of(context).physicalSize;
    try {
      // Titles come from the network: a few that fail are enough for now.
      var failed = 0;
      for (var tries = 0;
          tries < 2 * (widget.album.photos.length + _titles.length) + 2 &&
              failed < 4;
          tries++) {
        if (_queue.isEmpty) _fill();
        if (_queue.isEmpty) break;
        final next = _queue.removeAt(0);
        final slide = switch (next) {
          final SaverTitle t => await _titleSlide(t, box),
          final String id => await _photoSlide(id, box),
          _ => null,
        };
        if (!mounted || _over || _dark) {
          slide?.dispose();
          return;
        }
        if (slide == null) {
          if (next is SaverTitle) {
            failed++;
            _titles.remove(next);
          }
          continue;
        }
        _before?.dispose();
        _before = _now;
        _now = slide;
        _fading = Duration.zero;
        _stay = FamilyShow.each;
        _count++;
        _text.value++;
        return;
      }
      // The one on screen stays its time once more.
      _stay = (_now?.shown ?? Duration.zero) + FamilyShow.each;
    } finally {
      _reading = false;
    }
    // Every photo left the album, or none can be read.
    if (_now == null && mounted) _end();
  }

  Future<_Slide?> _photoSlide(String id, Size box) async {
    final p = widget.album.byId(id);
    if (p == null) return null;
    final picture = await FamilyPicture.load(widget.album.file(p),
        // A wide photo fills the screen; a tall one is shown whole.
        box: box,
        crop: 0.3);
    return picture == null ? null : _Slide(picture, _random, photo: p);
  }

  Future<_Slide?> _titleSlide(SaverTitle t, Size box) async {
    final art = widget.art;
    if (art == null) return null;
    final file = await art.picture(t, width: box.width.round());
    if (file == null || _over || _dark) return null;
    final picture = await FamilyPicture.load(file,
        box: box, crop: 0.3, least: FamilyShow.leastWidth);
    if (picture == null) return null;
    final written = await art.logo(t);
    // As large as it is drawn, for the screen's real pixels.
    final by = mounted ? MediaQuery.devicePixelRatioOf(context) : 1.0;
    final logo = written == null
        ? null
        : await FamilyPicture.logo(
            written, _logoSize.width * by, _logoSize.height * by);
    return _Slide(picture, _random, title: t, logo: logo);
  }

  static const _logoSize = Size(250, 84);

  void _fill() {
    final photos = _photosNow();
    if (_titles.isEmpty) return _queue.addAll(photos);
    final titles = List.of(_titles)..shuffle(_random);
    if (titles.length > 1 && titles.first == _now?.title) {
      titles.add(titles.removeAt(0));
    }
    if (photos.isEmpty) return _queue.addAll(titles);
    // Taking turns; a few photos among many titles come twice, not all the
    // time.
    final every = math.max(1, titles.length ~/ (2 * photos.length));
    var p = 0;
    for (var i = 0; i < titles.length; i++) {
      if (i % every == 0) _queue.add(photos[p++ % photos.length]);
      _queue.add(titles[i]);
    }
  }

  List<String> _photosNow() {
    final only = widget.photos?.toSet();
    final all = [
      for (final p in widget.album.photos)
        if (only == null || only.contains(p.id)) p,
    ];
    final first = _count == 0;
    final fresh = [
      if (first)
        for (final p in all)
          if (p.fresh) p.id,
    ];
    final rest = [
      for (final p in all)
        if (!first || !p.fresh) p.id,
    ]..shuffle(_random);
    // Around again: not the one that is on screen.
    if (rest.length > 1 && rest.first == _now?.key) {
      rest.add(rest.removeAt(0));
    }
    return [...fresh, ...rest];
  }

  // --------------------------------------------------------------------- time

  void _tick(Timer _) {
    if (_over) return;
    final now = _now;
    if (now == null) return;
    now.shown += FamilyShow.frame;
    _before?.shown += FamilyShow.frame;
    final fading = _fading < FamilyShow.fade;
    if (fading) {
      _fading += FamilyShow.frame;
      if (_fading >= FamilyShow.fade) {
        _before?.dispose();
        _before = null;
      }
    }
    if (now.shown >= _stay && !_reading && !fading) {
      unawaited(_next());
    }
    // A still show (the system asks for no motion) draws only its fades.
    if (!_still || fading) _frames.value++;
  }

  void _look() {
    if (_over) return;
    // Something opened over it: a call to the player, a question.
    if (!(_route?.isCurrent ?? true)) return _end();
    if (_dark) return;
    _run += const Duration(seconds: 1);
    final limit = widget.limit;
    if (limit != null && _run >= limit) return _goDark();
    final minute = TimeFormat.hm.format(_clock());
    if (minute != _minute) {
      _minute = minute;
      _text.value++;
    }
  }

  /// Its time is up: black, and the TV may sleep.
  void _goDark() {
    debugPrint('FamilyPhotos: screen saver goes dark after $_count photos');
    setState(() => _dark = true);
    _drawing?.cancel();
    _awake.release(this);
    // Once the fade to black is over nothing is left in memory.
    _empty = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      _now?.dispose();
      _before?.dispose();
      setState(() => _now = _before = null);
    });
  }

  // ------------------------------------------------------------------ drawing

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => _end(),
        onPointerSignal: (_) => _end(),
        // A computer: moving the mouse ends it, a table bumped doesn't.
        onPointerHover: (e) {
          final from = _mouse ??= e.position;
          if ((e.position - from).distance > 12) _end();
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.none,
          child: Focus(
            focusNode: _node,
            autofocus: true,
            // What the remote is on says so itself.
            includeSemantics: false,
            child: AnimatedOpacity(
              opacity: _dark ? 0 : 1,
              duration: const Duration(milliseconds: 2500),
              child: Stack(fit: StackFit.expand, children: [
                RepaintBoundary(
                  child: CustomPaint(painter: _ShowPainter(this)),
                ),
                const Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 200,
                  child: BakedBackdrop(layers: [
                    BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x0008080A), Color(0xC708080A)],
                      ),
                    ),
                  ]),
                ),
                RepaintBoundary(
                  child: ValueListenableBuilder<int>(
                    valueListenable: _text,
                    builder: (context, _, __) => _words(context),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _words(BuildContext context) {
    final now = _clock();
    final p = _now?.photo;
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final upright = size.height > size.width;
    final side = upright ? 22.0 : 40.0;
    final by = FamilyShow.nudge(_count);
    final clock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          TimeFormat.hm.format(now),
          style: const TextStyle(
            fontSize: 62,
            height: 1,
            fontWeight: FontWeight.w300,
            color: familyText,
          ),
        ),
        const SizedBox(height: 2),
        Text(DateFormat.MMMMEEEEd().format(now),
            style: const TextStyle(fontSize: 16, color: familySoft)),
      ],
    );
    final title = _now?.title;
    final from = p == null
        ? title == null
            ? const SizedBox()
            : _name(title, _now?.logo, upright)
        : Text(
            '${tr('From {name}', {'name': p.senderName})} · ${_when(p, now)}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: upright ? TextAlign.start : TextAlign.end,
            style: const TextStyle(fontSize: 16, color: familySoft),
          );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.4,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
            side + pad.left, 0, side + pad.right, 28 + pad.bottom),
        child: Transform.translate(
          offset: by,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: upright
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [clock, const SizedBox(height: 8), from],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      clock,
                      const SizedBox(width: 40),
                      // The walk never takes it past the screen's edge.
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(right: 30),
                          child: from,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  /// A title's logo (or its name), what it is, and that OK opens it.
  Widget _name(SaverTitle title, ui.Image? logo, bool upright) => Column(
        crossAxisAlignment:
            upright ? CrossAxisAlignment.start : CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (logo != null)
            ConstrainedBox(
              constraints: BoxConstraints.loose(_logoSize),
              child: RawImage(
                image: logo,
                fit: BoxFit.scaleDown,
                filterQuality: FilterQuality.medium,
              ),
            )
          else
            Text(
              title.meta.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: upright ? TextAlign.start : TextAlign.end,
              style: const TextStyle(
                  fontSize: 24,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                  color: familyText),
            ),
          const SizedBox(height: 8),
          Text(
            [
              if (title.facts.isNotEmpty) title.facts,
              // A click or a touch only closes it.
              if (widget.onOpen != null && FamilyShow.hasRemote)
                tr('OK opens it'),
            ].join('  ·  '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: upright ? TextAlign.start : TextAlign.end,
            style: const TextStyle(fontSize: 16, color: familySoft),
          ),
        ],
      );

  /// "today", "Sunday", then the month: "August 2026".
  static String _when(FamilyPhoto p, DateTime now) {
    final t = familyWhen(p);
    final days = now.difference(t).inDays;
    return days < 6 ? familyDay(t, now: now) : DateFormat.yMMMM().format(t);
  }
}

class _ShowPainter extends CustomPainter {
  _ShowPainter(this.show) : super(repaint: show._frames);
  final _FamilyShowState show;

  @override
  void paint(Canvas canvas, Size size) {
    final alpha = (show._fading.inMilliseconds / FamilyShow.fade.inMilliseconds)
        .clamp(0.0, 1.0);
    show._before?.paint(canvas, size, 1, show._still);
    show._now
        ?.paint(canvas, size, Curves.easeInOut.transform(alpha), show._still);
  }

  @override
  bool shouldRepaint(_ShowPainter old) => true;
}
