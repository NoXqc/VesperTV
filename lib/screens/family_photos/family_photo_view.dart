// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../services/family_photos/family_album.dart';
import '../../services/family_photos/family_photo.dart';
import '../../utils/refined_finish.dart';
import '../../utils/desktop_platform.dart';
import '../../utils/focus_look.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/baked_backdrop.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/hold_to_activate.dart';
import '../../widgets/tv_dialog_option.dart';
import 'family_picture.dart';
import 'family_ui.dart';

/// One photo over the whole screen (Photo.html): its words, who sent it and
/// when, Send a heart, Album, Delete.
///
/// The remote: Left / Right = the photo before / after, OK = a heart. Down
/// goes to Album (then Right to Delete), Up or Left back to the photo: while
/// the heart is lit, the arrows turn the pages.
///
/// Closes with the id of the photo it stood on.
class FamilyPhotoView extends StatefulWidget {
  const FamilyPhotoView({
    super.key,
    required this.album,
    required this.ids,
    required this.at,
    this.news = false,
    this.kids = false,
    this.onAlbum,
  });

  final FamilyAlbum album;

  /// The photos to turn through, in order, and the one to begin with.
  final List<String> ids;
  final String at;

  /// They are the new ones: "1 of 3 new".
  final bool news;

  /// A Kids profile: no Delete.
  final bool kids;

  /// The Album button. Null: closes this page (it was opened from there).
  final VoidCallback? onAlbum;

  static Route<String> route({
    required FamilyAlbum album,
    required List<String> ids,
    required String at,
    bool news = false,
    bool kids = false,
    VoidCallback? onAlbum,
  }) =>
      MaterialPageRoute<String>(
        settings: const RouteSettings(name: 'family-photo'),
        builder: (_) => FamilyPhotoView(
          album: album,
          ids: ids,
          at: at,
          news: news,
          kids: kids,
          onAlbum: onAlbum,
        ),
      );

  /// The new photos, newest first (the pop-up's "Look now"), or null when
  /// there is none. [at]: the one the pop-up showed.
  static Route<String>? newOnes(
    FamilyAlbum album, {
    String? at,
    bool kids = false,
    VoidCallback? onAlbum,
  }) {
    final ids = [
      for (final p in album.photos)
        if (p.fresh || p.id == at) p.id,
    ];
    if (ids.isEmpty) return null;
    return route(
      album: album,
      ids: ids,
      at: at != null && ids.contains(at) ? at : ids.first,
      news: true,
      kids: kids,
      onAlbum: onAlbum,
    );
  }

  @override
  State<FamilyPhotoView> createState() => _FamilyPhotoViewState();
}

enum _Button { heart, album, delete }

class _FamilyPhotoViewState extends State<FamilyPhotoView>
    with SingleTickerProviderStateMixin {
  final _node = FocusNode(debugLabel: 'family-photo');
  late final List<String> _ids = [...widget.ids];
  late int _index = math.max(0, _ids.indexOf(widget.at));
  _Button _on = _Button.heart;

  FamilyPicture? _picture, _before;
  String? _shown, _asked;
  Size _box = Size.zero;
  bool _failed = false, _asking = false;

  late final _turn = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 220), value: 1);

  FamilyPhoto? get _photo =>
      _index < _ids.length ? widget.album.byId(_ids[_index]) : null;

  @override
  void initState() {
    super.initState();
    widget.album.addListener(_changed);
    _turn.addStatusListener((s) {
      if (s == AnimationStatus.completed) _letGo();
    });
    FocusManager.instance.addHighlightModeListener(_highlight);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final view = View.of(context);
    final box = view.physicalSize;
    if (box == _box) return;
    _box = box;
    _asked = null;
    _look();
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_highlight);
    widget.album.removeListener(_changed);
    _turn.dispose();
    _picture?.dispose();
    _before?.dispose();
    _node.dispose();
    super.dispose();
  }

  void _highlight(FocusHighlightMode _) {
    if (mounted) setState(() {});
  }

  void _letGo() {
    _before?.dispose();
    _before = null;
  }

  /// A photo deleted, or made room for, while it is looked at.
  void _changed() {
    if (!mounted) return;
    final at = _index < _ids.length ? _ids[_index] : null;
    final left = [
      for (final id in _ids)
        if (widget.album.byId(id) != null) id,
    ];
    if (left.length != _ids.length) {
      final same = at == null ? -1 : left.indexOf(at);
      _ids
        ..clear()
        ..addAll(left);
      _index =
          same >= 0 ? same : math.max(0, math.min(_index, _ids.length - 1));
      if (_ids.isEmpty) {
        Navigator.of(context).maybePop();
        return;
      }
      _look();
    }
    setState(() {});
  }

  /// Reads the photo under the cursor; the one on screen stays until it is
  /// there.
  void _look() {
    final p = _photo;
    if (p == null) return;
    if (p.fresh) unawaited(widget.album.seen(p.id));
    if (_asked == p.id) return;
    _asked = p.id;
    unawaited(() async {
      // 4:3 fills a TV only with a quarter of it cut off: whole then, over
      // its own soft copy, like a tall one.
      final read =
          await FamilyPicture.load(widget.album.file(p), box: _box, crop: 0.17);
      if (!mounted || _asked != p.id) {
        read?.dispose();
        return;
      }
      _letGo();
      setState(() {
        _failed = read == null;
        _before = _picture;
        _picture = read;
        _shown = p.id;
      });
      if (_before == null || !_motion) {
        _turn.value = 1;
        _letGo();
      } else {
        unawaited(_turn.forward(from: 0));
      }
    }());
  }

  bool get _motion =>
      !FocusLook.of(context) && !MediaQuery.disableAnimationsOf(context);

  bool _step(int by) {
    final to = _index + by;
    if (to < 0 || to >= _ids.length) return false;
    setState(() => _index = to);
    _look();
    return true;
  }

  // -------------------------------------------------------------- the remote

  List<_Button> get _buttons => [
        _Button.heart,
        _Button.album,
        if (!widget.kids) _Button.delete,
      ];

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (isActivateKey(key)) {
      if (event is KeyDownEvent) _press(_on);
      return KeyEventResult.handled;
    }
    final left = key == LogicalKeyboardKey.arrowLeft;
    if (left || key == LogicalKeyboardKey.arrowRight) {
      if (_on == _Button.heart) {
        // Held down it turns page after page, each one once it is read.
        if (event is KeyDownEvent || _shown == _photo?.id) {
          _step(left ? -1 : 1);
        }
      } else if (event is KeyDownEvent) {
        final at = _buttons.indexOf(_on) + (left ? -1 : 1);
        if (at < _buttons.length) setState(() => _on = _buttons[at]);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_on == _Button.heart) setState(() => _on = _Button.album);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (_on != _Button.heart) setState(() => _on = _Button.heart);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _press(_Button b) {
    final p = _photo;
    if (p == null) return;
    switch (b) {
      case _Button.heart:
        unawaited(widget.album.setHeart(p.id, !p.heart));
      case _Button.album:
        final album = widget.onAlbum;
        album != null ? album() : _close();
      case _Button.delete:
        unawaited(_delete(p));
    }
  }

  void _close() =>
      Navigator.of(context).pop(_index < _ids.length ? _ids[_index] : null);

  Future<void> _delete(FamilyPhoto p) async {
    if (_asking) return;
    setState(() => _asking = true);
    // The question's glass is the page as it is drawn now.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final yes = await showGlassMenu<bool>(
      context: context,
      builder: (context) => GlassMenuDialog(
        maxWidth: 420,
        title: Text(tr('Delete this photo?')),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
            child: Text(
              tr('It leaves this TV. {name} still has it.',
                  {'name': p.senderName}),
              style: const TextStyle(fontSize: 15, height: 1.35),
            ),
          ),
          TvDialogOption(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Cancel')),
          ),
          TvDialogOption(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Delete')),
          ),
        ],
      ),
    );
    if (!mounted) return;
    setState(() => _asking = false);
    _node.requestFocus();
    if (yes != true) return;
    setState(() => _on = _Button.heart);
    await widget.album.delete(p.id);
  }

  // ------------------------------------------------------------------ drawing

  @override
  Widget build(BuildContext context) => PopScope<String>(
        canPop: false,
        onPopInvokedWithResult: (done, _) {
          if (!done && mounted) _close();
        },
        child: withTvThemeIfNeeded(context, _page),
      );

  Widget _page(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final narrow = size.width < 680;
    final side = narrow ? 18.0 : 40.0;
    final p = _photo;
    final touch = needsBackArrow || narrow;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.5,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _node,
          autofocus: true,
          // What the remote is on says so itself.
          includeSemantics: false,
          onKeyEvent: _onKey,
          onFocusChange: (_) => setState(() {}),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragEnd: (d) {
              final v = d.primaryVelocity ?? 0;
              if (v.abs() > 200) _step(v < 0 ? 1 : -1);
            },
            child: Stack(fit: StackFit.expand, children: [
              RepaintBoundary(
                child: Semantics(
                  image: true,
                  label: p == null
                      ? null
                      : p.words.isEmpty
                          ? tr('From {name}', {'name': p.senderName})
                          : p.words,
                  child: CustomPaint(
                    painter: _PhotoPainter(_picture, _before, _turn),
                  ),
                ),
              ),
              if (_failed)
                const Center(
                  child: Icon(Icons.image_not_supported_outlined,
                      size: 56, color: familyMuted),
                ),
              if (_index > 0) _edge(-1, side),
              if (_index < _ids.length - 1) _edge(1, side),
              if (touch)
                Positioned(
                  left: pad.left + 8,
                  top: pad.top + 8,
                  child: ExcludeFocus(
                    child: IconButton(
                      tooltip: tr('Back'),
                      style: IconButton.styleFrom(
                          backgroundColor: const Color(0x8008080A)),
                      onPressed: _close,
                      icon: const Icon(Icons.arrow_back, color: familyText),
                    ),
                  ),
                ),
              // The question is read over the photo, however bright it is.
              if (_asking) const ColoredBox(color: Color(0xA6000000)),
              if (p != null)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Stack(children: [
                    // As dark, and as high, as the words over it need.
                    const Positioned.fill(
                      child: IgnorePointer(
                        child: BakedBackdrop(layers: [
                          BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x0008080A), Color(0xEB08080A)],
                            ),
                          ),
                        ]),
                      ),
                    ),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                          minHeight:
                              math.min(size.height * 0.5, narrow ? 260 : 190)),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(side + pad.left, 70,
                            side + pad.right, (narrow ? 20 : 30) + pad.bottom),
                        child: Align(
                          alignment: Alignment.bottomLeft,
                          heightFactor: 1,
                          child: _foot(context, p, narrow),
                        ),
                      ),
                    ),
                  ]),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  /// There is another photo that way: a small arrow at the edge, and a
  /// mouse's button.
  Widget _edge(int by, double side) => Positioned(
        left: by < 0 ? 4 : null,
        right: by > 0 ? 4 : null,
        top: 0,
        bottom: 0,
        child: Center(
          child: ExcludeFocus(
            child: ExcludeSemantics(
              child: IconButton(
                onPressed: () => _step(by),
                icon: Icon(
                  by < 0 ? Icons.chevron_left : Icons.chevron_right,
                  size: 30,
                  color: const Color(0xB3F5F1E8),
                  shadows: GlassBlur.shadows(
                      const [Shadow(color: Colors.black, blurRadius: 4)]),
                ),
              ),
            ),
          ),
        ),
      );

  /// The words are never cut: long ones, or large text, get the whole width.
  Widget _foot(BuildContext context, FamilyPhoto p, bool narrow) {
    final long = p.words.runes.length > 60;
    final words = Text(
      p.words,
      style: TextStyle(
        fontSize: long ? 20 : 26,
        height: 1.25,
        fontWeight: FontWeight.w700,
        color: familyText,
      ),
    );
    final n = {'i': _index + 1, 'n': _ids.length};
    final from = Text(
      [
        tr('From {name}', {'name': p.senderName}),
        familyDayTime(familyWhen(p)),
        if (_ids.length > 1)
          widget.news ? tr('{i} of {n} new', n) : tr('{i} of {n}', n),
      ].join(' · '),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 16, height: 1.3, color: familySoft),
    );
    const gap = SizedBox(height: 4);
    Widget column(List<Widget> children) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: children,
        );
    if (narrow) {
      return column([
        if (p.words.isNotEmpty) ...[words, gap],
        from,
        const SizedBox(height: 14),
        // A long "Send a heart" at large text: a little smaller, never cut.
        FittedBox(fit: BoxFit.scaleDown, child: _bar(p, narrow)),
      ]);
    }
    final over = p.words.isNotEmpty &&
        (long || MediaQuery.textScalerOf(context).scale(10) > 12);
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: over || p.words.isEmpty ? from : column([words, gap, from]),
        ),
        const SizedBox(width: 24),
        _bar(p, narrow),
      ],
    );
    return over ? column([words, const SizedBox(height: 6), row]) : row;
  }

  Widget _bar(FamilyPhoto p, bool narrow) {
    final lit = familyLit(_node);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (final b in _buttons)
        Padding(
          padding: EdgeInsets.only(left: b == _Button.heart ? 0 : 10),
          child: FamilyPill(
            height: 44,
            iconOnly: narrow && b != _Button.heart,
            label: switch (b) {
              _Button.heart => p.heart ? tr('Heart sent') : tr('Send a heart'),
              _Button.album => tr('Album'),
              _Button.delete => tr('Delete'),
            },
            icon: switch (b) {
              _Button.heart => p.heart ? Icons.favorite : Icons.favorite_border,
              _Button.album => Icons.image_outlined,
              _Button.delete => Icons.delete_outline,
            },
            lit: lit && _on == b,
            onTap: () => _press(b),
          ),
        ),
    ]);
  }
}

class _PhotoPainter extends CustomPainter {
  _PhotoPainter(this.picture, this.before, this.turn) : super(repaint: turn);
  final FamilyPicture? picture, before;
  final Animation<double> turn;

  @override
  void paint(Canvas canvas, Size size) {
    if (turn.value < 1) before?.paint(canvas, size);
    picture?.paint(canvas, size, alpha: turn.value);
  }

  @override
  bool shouldRepaint(_PhotoPainter old) =>
      old.picture != picture || old.before != before;
}
