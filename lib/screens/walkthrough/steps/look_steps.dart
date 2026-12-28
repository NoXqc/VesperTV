// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../l10n/l10n.dart';
import '../../../models/cyberpunk_palette.dart';
import '../../../services/app_preferences.dart';
import '../../../utils/constants.dart';
import '../../../utils/desktop_platform.dart';
import '../../../utils/looks.dart';
import '../../../widgets/ink_layer.dart';
import '../walkthrough_card.dart';
import '../walkthrough_step.dart';
import 'look_pictures.dart';

/// A TV box or a computer (the TV layout: tabs column or pill, interface
/// size). A phone held upright has its own bottom tab bar.
bool _tvLayout(BuildContext context) {
  final prefs = context.read<AppPreferences?>();
  if (prefs == null) return false;
  if (prefs.isTelevision || isDesktopTarget) return true;
  final size = MediaQuery.sizeOf(context);
  return size.width > size.height;
}

/// Main tabs as pictures: Left column / Top pill / Top pill that slides
/// away (Settings > Appearance > Menu & tabs > Main tabs, the same setter).
class LookTabsStep extends WalkthroughStep {
  const LookTabsStep();

  @override
  String get id => 'look_tabs';

  @override
  String get section => 'look';

  @override
  bool available(BuildContext context, WalkthroughAnswers answers) =>
      _tvLayout(context);

  @override
  Widget build(BuildContext context, WalkthroughHost host) {
    final prefs = context.watch<AppPreferences>();
    final options = [
      ('column', tr('Left column'), TabsLayout.column),
      ('pill', tr('Top pill'), TabsLayout.pill),
      ('pill_auto', tr('Top pill, slides away'), TabsLayout.pillSlides),
    ];
    return WalkthroughCard(
      title: tr('Where do you want the tabs?'),
      body: tr(
          'Live TV, Movies, TV Shows and the other tabs: in a column on the left, or in a pill along the top. The pill can also slide away while you browse (Up brings it back).'),
      actions: _lookActions(host),
      child: _PictureRow(children: [
        for (final (value, label, layout) in options)
          PictureChoice(
            key: ValueKey('walkthrough-tabs-$value'),
            label: label,
            selected: prefs.mainTabs == value,
            onTap: () => prefs.setMainTabs(value),
            picture: TabsPicture(layout: layout),
          ),
      ]),
    );
  }
}

/// Interface size with a guide row drawn at each size (Settings >
/// Appearance > Size, language & clock > Interface size).
class LookSizeStep extends WalkthroughStep {
  const LookSizeStep();

  @override
  String get id => 'look_size';

  @override
  String get section => 'look';

  @override
  bool available(BuildContext context, WalkthroughAnswers answers) =>
      _tvLayout(context);

  @override
  Widget build(BuildContext context, WalkthroughHost host) {
    final prefs = context.watch<AppPreferences>();
    final options = [
      ('compact', tr('Compact'), 0.72),
      ('normal', tr('Normal'), 1.0),
      ('large', tr('Large'), 1.3),
    ];
    return WalkthroughCard(
      title: tr('How big should things be?'),
      body: tr(
          'Compact fits more on screen. Large has bigger text and rows, easier to read from the couch.'),
      actions: _lookActions(host),
      child: _PictureRow(children: [
        for (final (value, label, scale) in options)
          PictureChoice(
            key: ValueKey('walkthrough-size-$value'),
            label: label,
            selected: prefs.uiSize == value,
            onTap: () => prefs.setUiSize(value),
            picture: _GuideRowPicture(scale: scale),
          ),
      ]),
    );
  }
}

/// The app's big looks as pictures, one choice instead of Settings' row each
/// (Settings > Appearance > Theme): Standard, the Vesper theme, Frost,
/// Filament, Dunes, and under them the colours of the one picked. Applied at
/// once: the walkthrough's own ground shows it (`WalkthroughSky`).
class LookThemeStep extends WalkthroughStep {
  const LookThemeStep();

  @override
  String get id => 'look_theme';

  @override
  String get section => 'look';

  @override
  bool available(BuildContext context, WalkthroughAnswers answers) =>
      context.read<AppPreferences?>() != null;

  @override
  Widget build(BuildContext context, WalkthroughHost host) =>
      _LookThemePage(host: host);
}

class _LookThemePage extends StatefulWidget {
  const _LookThemePage({required this.host});
  final WalkthroughHost host;

  @override
  State<_LookThemePage> createState() => _LookThemePageState();
}

class _LookThemePageState extends State<_LookThemePage> {
  /// The colour each look had last on this page: coming back to a look gives
  /// the same one, and its picture shows what a press gives.
  final Map<AppLook, String> _versions = {};

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<AppPreferences>();
    final inUse = prefs.look;
    if (prefs.lookVersion.isNotEmpty) _versions[inUse] = prefs.lookVersion;
    final wide = _tvLayout(context);
    final looks = [
      // A phone held upright: the looks made for it, and the one in use
      // (picked on a TV, it came here through sync).
      for (final l in AppLook.values)
        if (wide || l.upright || l == inUse) l,
    ];
    return WalkthroughCard(
      title: tr('Pick your look'),
      body: tr(
          'Each one dresses the whole app, and the screen changes as you pick. You can switch any time: Settings > Appearance > Theme.'),
      actions: _lookActions(widget.host),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PictureLine(children: [
            for (final l in looks)
              PictureChoice(
                key: ValueKey('walkthrough-look-${l.id}'),
                label: l.label,
                steady: true,
                selected: l == inUse,
                onTap: () => prefs.setLook(l, _versions[l] ?? ''),
                picture: LookPicture(
                    look: l,
                    version: _versions[l] ?? '',
                    palette: prefs.palette),
              ),
          ]),
          const SizedBox(height: 10),
          Text(inUse.lineFor(upright: !wide),
              key: const ValueKey('walkthrough-look-line'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 13)),
          const SizedBox(height: 8),
          // Its height is kept for a look without colours: the page doesn't
          // jump under the remote.
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: _VersionChip.height),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final v in inUse.versions)
                  _VersionChip(
                    key: ValueKey('walkthrough-look-version-${v.id}'),
                    version: v,
                    selected: v.id == prefs.lookVersion,
                    onTap: () => prefs.setLook(inUse, v.id),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One of a look's colours: a dot and its name.
class _VersionChip extends StatefulWidget {
  const _VersionChip({
    super.key,
    required this.version,
    required this.selected,
    required this.onTap,
  });

  static const height = 34.0;

  final LookVersion version;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_VersionChip> createState() => _VersionChipState();
}

class _VersionChipState extends State<_VersionChip> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      selected: widget.selected,
      child: InkLayer(
        child: InkWell(
          borderRadius: BorderRadius.circular(_VersionChip.height / 2),
          onTap: widget.onTap,
          onFocusChange: (f) => setState(() => _focused = f),
          child: Container(
            constraints: const BoxConstraints(minHeight: _VersionChip.height),
            padding: const EdgeInsets.fromLTRB(9, 4, 13, 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(_VersionChip.height / 2),
              color: _focused ? Colors.white12 : Colors.transparent,
              // One width whatever the state: the chips beside it stay put.
              border: Border.all(
                  color: _focused
                      ? Colors.white
                      : (widget.selected ? scheme.primary : Colors.white24),
                  width: 2),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.version.dot,
                  border: Border.all(color: Colors.white54),
                ),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(widget.version.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: widget.selected ? scheme.primary : Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The guide: normal or compact rows, and where the picture plays (Settings >
/// Appearance > Live TV > Compact guide and Full-screen video behind the
/// guide, the same setters). Drawn in the look just picked.
class LookGuideStep extends WalkthroughStep {
  const LookGuideStep();

  @override
  String get id => 'look_guide';

  @override
  String get section => 'look';

  /// Not in Basic, which chose the guide already, nor in the Live guide (one
  /// channel at a time), which has neither.
  static bool shown(AppPreferences prefs) =>
      !prefs.minimalist && prefs.guideViewMode == 'timeline';

  @override
  bool available(BuildContext context, WalkthroughAnswers answers) =>
      _tvLayout(context) && shown(context.read<AppPreferences>());

  @override
  Widget build(BuildContext context, WalkthroughHost host) {
    final prefs = context.watch<AppPreferences>();
    final compact = prefs.guideCompact, full = prefs.guideFullVideo;
    Widget choice(String key, String label, bool selected, VoidCallback onTap,
            {bool? rows, bool? behind}) =>
        PictureChoice(
          key: ValueKey('walkthrough-guide-$key'),
          label: label,
          steady: true,
          selected: selected,
          onTap: onTap,
          // Two choices of two: each picture shows the other one as it is.
          picture: LookPicture(
              look: prefs.look,
              version: prefs.lookVersion,
              palette: prefs.palette,
              compact: rows ?? compact,
              fullVideo: behind ?? full),
        );
    return WalkthroughCard(
      title: tr('How should the guide look?'),
      body: tr(
          'Compact rows fit more channels. What you watch can play in a small picture above the guide, or fill the screen behind it.'),
      actions: _lookActions(host),
      child: _PictureLine(split: 2, children: [
        choice('normal', tr('Normal rows'), !compact,
            () => prefs.setGuideCompact(false),
            rows: false),
        choice('compact', tr('Compact rows'), compact,
            () => prefs.setGuideCompact(true),
            rows: true),
        choice('corner', tr('Small picture'), !full,
            () => prefs.setGuideFullVideo(false),
            behind: false),
        choice('behind', tr('Picture behind the guide'), full,
            () => prefs.setGuideFullVideo(true),
            behind: true),
      ]),
    );
  }
}

/// The theme colour: Settings' palettes as swatches, applied at once (the
/// walkthrough itself takes the colour).
class LookColourStep extends WalkthroughStep {
  const LookColourStep();

  @override
  String get id => 'look_colour';

  @override
  String get section => 'look';

  @override
  bool available(BuildContext context, WalkthroughAnswers answers) =>
      context.read<AppPreferences?>() != null;

  @override
  Widget build(BuildContext context, WalkthroughHost host) {
    final prefs = context.watch<AppPreferences>();
    return WalkthroughCard(
      title: tr('Pick a colour'),
      body: tr(
          'The colour of the focus outline, the selected tab and badges. Each profile has its own.'),
      actions: _lookActions(host),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final p in AppConstants.cyberpunkPalettes)
            _Swatch(
              key: ValueKey('walkthrough-colour-${p.id}'),
              palette: p,
              selected: prefs.palette.id == p.id,
              onTap: () => prefs.setPalette(p),
            ),
        ],
      ),
    );
  }
}

List<WalkthroughAction> _lookActions(WalkthroughHost host) => [
      WalkthroughAction(tr('Next'), host.next, primary: true),
      WalkthroughAction(tr('Skip this part'), host.skipSection),
      WalkthroughAction(tr('Back'), host.back),
    ];

/// Three pictures side by side; stacked on a narrow screen.
class _PictureRow extends StatelessWidget {
  const _PictureRow({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) {
          final width = c.maxWidth < 420 ? c.maxWidth : 190.0;
          return Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final child in children) SizedBox(width: width, child: child)
            ],
          );
        },
      );
}

/// Four or five smaller pictures in one line of one height, whatever wraps in
/// their names; in twos on a narrow screen. [split]: a wider gap after that
/// many (two choices beside each other).
class _PictureLine extends StatelessWidget {
  const _PictureLine({required this.children, this.split});
  final List<Widget> children;
  final int? split;

  static const _gap = 10.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) {
          if (c.maxWidth < 420) {
            final width = ((c.maxWidth - _gap) / 2).floorToDouble();
            return Wrap(
              alignment: WrapAlignment.center,
              spacing: _gap,
              runSpacing: _gap,
              children: [
                for (final child in children)
                  SizedBox(width: width, child: child)
              ],
            );
          }
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final (i, child) in children.indexed) ...[
                  if (i > 0) SizedBox(width: i == split ? _gap * 3 : _gap),
                  Flexible(
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 190),
                        child: child),
                  ),
                ],
              ],
            ),
          );
        },
      );
}

/// One picture to pick: gold outline on the one in use, a glow where the
/// remote is.
class PictureChoice extends StatefulWidget {
  const PictureChoice({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.picture,
    this.steady = false,
    this.focusNode,
    this.autofocus,
    this.onFocusChange,
  });

  /// Settings' gallery moves the remote itself.
  final FocusNode? focusNode;

  /// null = the one picked takes the remote as the page opens (setup).
  final bool? autofocus;
  final ValueChanged<bool>? onFocusChange;

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget picture;

  /// For a row of small ones: the check sits on the picture's corner and the
  /// outline takes its room from the padding, so a pick never wraps the label
  /// or moves the page.
  final bool steady;

  @override
  State<PictureChoice> createState() => _PictureChoiceState();
}

class _PictureChoiceState extends State<PictureChoice> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final steady = widget.steady;
    // Steady: white where the remote is, also on the one picked.
    final border = widget.selected && !(steady && _focused)
        ? scheme.primary
        : (_focused ? Colors.white : Colors.white24);
    final outline = widget.selected || _focused ? 2.0 : 1.0;
    return InkLayer(
      child: InkWell(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus ?? widget.selected,
        borderRadius: BorderRadius.circular(14),
        onTap: widget.onTap,
        onFocusChange: (f) {
          setState(() => _focused = f);
          widget.onFocusChange?.call(f);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: EdgeInsets.all(steady ? 9 - outline : 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: _focused ? Colors.white10 : Colors.transparent,
            border: Border.all(color: border, width: outline),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 16 / 9,
                child: !steady
                    ? widget.picture
                    : Stack(fit: StackFit.expand, children: [
                        widget.picture,
                        if (widget.selected)
                          Positioned(
                            right: 4,
                            bottom: 4,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: scheme.primary),
                              child: const Padding(
                                padding: EdgeInsets.all(2),
                                child: Icon(Icons.check,
                                    size: 13, color: Colors.black),
                              ),
                            ),
                          ),
                      ]),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (widget.selected && !steady) ...[
                    Icon(Icons.check, size: 16, color: scheme.primary),
                    const SizedBox(width: 4),
                  ],
                  Flexible(
                    child: Text(widget.label,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color:
                                widget.selected ? scheme.primary : Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum TabsLayout { column, pill, pillSlides }

/// A small TV screen drawn with boxes in the theme's colours: the tabs, the
/// groups and the guide. Built, not a screenshot (never out of date).
class TabsPicture extends StatelessWidget {
  const TabsPicture({super.key, required this.layout, this.tabs = 5});
  final TabsLayout layout;

  /// How many tabs are drawn (Settings: as many as show, 8 at most).
  final int tabs;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    Widget bar(double w, {Color? color, double h = 3}) => Container(
          width: w,
          height: h,
          margin: const EdgeInsets.symmetric(vertical: 2),
          decoration: BoxDecoration(
              color: color ?? Colors.white30,
              borderRadius: BorderRadius.circular(2)),
        );
    final groups = Container(
      width: 28,
      padding: const EdgeInsets.all(4),
      decoration: const BoxDecoration(
          border: Border(right: BorderSide(color: Colors.white12))),
      child: Column(children: [
        bar(18, color: accent),
        for (var i = 0; i < 5; i++) bar(18),
      ]),
    );
    final guide = Expanded(
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(children: [
          for (var i = 0; i < 6; i++)
            Row(children: [
              bar(10, color: Colors.white54),
              const SizedBox(width: 3),
              Expanded(
                  child: bar(double.infinity, color: Colors.white12, h: 5)),
            ]),
        ]),
      ),
    );
    final pill = Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.white10,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: layout == TabsLayout.pillSlides
                ? accent.withValues(alpha: 0.45)
                : accent),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        bar(10, color: accent),
        for (var i = 1; i < tabs; i++) ...[const SizedBox(width: 4), bar(8)],
      ]),
    );
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0B0B0B),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24),
      ),
      clipBehavior: Clip.antiAlias,
      child: switch (layout) {
        TabsLayout.column => Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                width: 22,
                color: Colors.white.withValues(alpha: 0.06),
                padding: const EdgeInsets.all(4),
                child: Column(children: [
                  bar(14, color: accent),
                  for (var i = 1; i < tabs; i++) bar(14),
                ]),
              ),
              groups,
              guide,
            ],
          ),
        _ => Column(
            children: [
              Opacity(
                opacity: layout == TabsLayout.pillSlides ? 0.55 : 1,
                child: pill,
              ),
              if (layout == TabsLayout.pillSlides)
                Icon(Icons.keyboard_arrow_up, size: 10, color: accent),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [groups, guide],
                ),
              ),
            ],
          ),
      },
    );
  }
}

/// One guide row (logo, channel, programme) at an interface size.
class _GuideRowPicture extends StatelessWidget {
  const _GuideRowPicture({required this.scale});
  final double scale;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final rowHeight = 22 * scale;
    final font = 7.5 * scale;
    Widget row(bool focused) => Container(
          height: rowHeight,
          margin: const EdgeInsets.symmetric(vertical: 1.5),
          decoration: BoxDecoration(
            color: focused ? Colors.white10 : Colors.transparent,
            border: Border.all(
                color: focused ? accent : Colors.white12,
                width: focused ? 1.2 : 0.6),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Row(children: [
            Container(
              width: rowHeight * 1.4,
              margin: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2)),
            ),
            Expanded(
              child: Text('21:00  ${tr('News')}',
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  softWrap: false,
                  style: TextStyle(color: Colors.white, fontSize: font)),
            ),
          ]),
        );
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: const Color(0xFF0B0B0B),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white24),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        child:
            Column(children: [row(true), row(false), row(false), row(false)]),
      ),
    );
  }
}

class _Swatch extends StatefulWidget {
  const _Swatch(
      {super.key,
      required this.palette,
      required this.selected,
      required this.onTap});
  final CyberpunkPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_Swatch> createState() => _SwatchState();
}

class _SwatchState extends State<_Swatch> with SingleTickerProviderStateMixin {
  bool _focused = false;

  /// A colour just picked blooms: the circle swells and a ring spreads from
  /// it, once (not for the colour already chosen when the page opens).
  late final AnimationController _bloom = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 520));

  @override
  void didUpdateWidget(_Swatch old) {
    super.didUpdateWidget(old);
    if (widget.selected &&
        !old.selected &&
        !MediaQuery.disableAnimationsOf(context)) {
      _bloom.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _bloom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final colors = p.swatch;
    final ring = p.isMinimal ? Colors.white : p.primary;
    return Tooltip(
      message: tr(p.label),
      child: InkLayer(
        child: InkWell(
          autofocus: widget.selected,
          customBorder: const CircleBorder(),
          onTap: widget.onTap,
          onFocusChange: (f) => setState(() => _focused = f),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _bloom,
                builder: (context, child) {
                  final v = _bloom.value;
                  final pulse = math.sin(math.pi * v);
                  return CustomPaint(
                    foregroundPainter: v <= 0 || v >= 1
                        ? null
                        : _RingPainter(
                            progress: Curves.easeOutCubic.transform(v),
                            color: ring),
                    child:
                        Transform.scale(scale: 1 + 0.2 * pulse, child: child),
                  );
                },
                child: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                        colors: colors,
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight),
                    border: Border.all(
                        color: _focused
                            ? Colors.white
                            : (widget.selected ? ring : Colors.white24),
                        width: _focused || widget.selected ? 3 : 1),
                  ),
                  child: widget.selected
                      ? const Icon(Icons.check, color: Colors.black87, size: 22)
                      : null,
                ),
              ),
              const SizedBox(height: 4),
              SizedBox(
                width: 76,
                child: Text(tr(p.label),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 11,
                        color:
                            widget.selected ? Colors.white : Colors.white60)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The ring spreading from a colour just picked.
class _RingPainter extends CustomPainter {
  const _RingPainter({required this.progress, required this.color});
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(
      size.center(Offset.zero),
      size.shortestSide / 2 + 26 * progress,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5 * (1 - progress) + 0.5
        ..color = color.withValues(alpha: 0.75 * (1 - progress)),
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.color != color;
}
