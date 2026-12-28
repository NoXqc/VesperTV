import 'package:flutter/material.dart';

import 'baked_backdrop.dart';

// Settings > Appearance > Live TV > More for the guide > Fade the guide into the picture (owner,
// 2026-12-24: "have the guides contour fade-in into the player instead of a
// shadow rectangle"): what the Live guide's list and details stand on, over
// the video. Each shade is one small baked picture ([BakedBackdrop]): a live
// gradient is slow on weak boxes, and the video moves under it all the time.

/// Behind the channel list: the page's own colour at the player's left edge,
/// the dark of the plain panel under the names, gone at the right.
class GuideListFade extends StatelessWidget {
  const GuideListFade({super.key, required this.color});

  /// The page's colour, so the player has no edge there either.
  final Color color;

  /// How far the shade reaches; the list itself is 380 wide.
  static const double width = 540;

  static const double _full = 0.64, _edge = 0.94;

  /// Where the shade is down to [_full], and where it starts to go: past
  /// the end of most titles.
  static const double _settled = 220, _fades = 300;

  /// The shade's darkness [x] from the player's left edge.
  static double alphaAt(double x) {
    if (x < _settled) return _edge + (_full - _edge) * _smooth(x / _settled);
    return _full * (1 - _smooth((x - _fades) / (width - _fades)));
  }

  static const int _steps = 18;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: BakedBackdrop(layers: [
          BoxDecoration(
            gradient: LinearGradient(
              colors: [
                for (var i = 0; i <= _steps; i++)
                  color.withValues(alpha: alphaAt(width * i / _steps)),
              ],
              stops: [for (var i = 0; i <= _steps; i++) i / _steps],
            ),
          ),
        ]),
      );
}

/// A row's box in that list (owner, 2026-12-25, a photo of the fade on their
/// phone: "it looks well but the focus doesn't"): what the row is filled
/// with, its outline or the line under it, whole at the left and gone at the
/// right edge, so no box ends on the picture.
class RowFade extends Decoration {
  const RowFade(
      {this.fill,
      this.outline,
      this.outlineWidth = 2,
      this.line,
      this.tail = 250,
      this.radius = 8});

  final Color? fill;
  final Color? outline;
  final double outlineWidth;

  /// Under the row, across it.
  final Color? line;

  /// How long it takes to go.
  final double tail;
  final double radius;

  /// The [tail] of a light tile with dark words: these keep that much free
  /// ([clear]), or their last letters stood on the picture.
  static const double shortTail = 64, clear = 60;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _RowFadePainter(this);

  @override
  bool operator ==(Object other) =>
      other is RowFade &&
      other.fill == fill &&
      other.outline == outline &&
      other.outlineWidth == outlineWidth &&
      other.line == line &&
      other.tail == tail &&
      other.radius == radius;

  @override
  int get hashCode =>
      Object.hash(RowFade, fill, outline, outlineWidth, line, tail, radius);
}

/// Around a row of the list, always there: whether its box [on] goes to the
/// right ([RowFade]). A light drawn around what the remote is on from
/// elsewhere (Filament's flare) goes with it.
class FadingRow extends StatelessWidget {
  const FadingRow({super.key, required this.on, required this.child});

  final bool on;
  final Widget child;

  static bool of(BuildContext context) =>
      context.findAncestorWidgetOfExactType<FadingRow>()?.on ?? false;

  @override
  Widget build(BuildContext context) => child;
}

class _RowFadePainter extends BoxPainter {
  _RowFadePainter(this.look);

  final RowFade look;

  static const int _steps = 8;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final rect = offset & configuration.size!;
    if (rect.isEmpty) return;
    final start = (1 - look.tail / rect.width).clamp(0.0, 1.0);
    Paint goes(Color color) => Paint()
      ..shader = LinearGradient(
        colors: [
          for (var i = 0; i <= _steps; i++)
            color.withValues(alpha: color.a * (1 - _smooth(i / _steps))),
        ],
        stops: [
          for (var i = 0; i <= _steps; i++) start + (1 - start) * i / _steps,
        ],
      ).createShader(rect);
    final box = RRect.fromRectAndRadius(rect, Radius.circular(look.radius));
    if (look.fill case final fill?) canvas.drawRRect(box, goes(fill));
    if (look.outline case final outline?) {
      canvas.drawRRect(
          box.deflate(look.outlineWidth / 2),
          goes(outline)
            ..style = PaintingStyle.stroke
            ..strokeWidth = look.outlineWidth);
    }
    if (look.line case final line?) {
      canvas.drawRect(
          Rect.fromLTRB(rect.left, rect.bottom - 1, rect.right, rect.bottom),
          goes(line));
    }
  }
}

/// Behind the details at the bottom right: whole at the player's corner,
/// it goes softly to the left and the top. Under the list, so it can start
/// before the details' first letters without darkening the names.
class GuideDetailsFade extends StatelessWidget {
  const GuideDetailsFade({super.key, required this.color});

  final Color color;

  /// How far it reaches past the details on the left and above them.
  static const double left = 90, above = 100;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: BakedBackdrop(layers: [
          CornerFade(
              left: left + 10, top: above + 20, color: color, alpha: 0.72),
        ]),
      );
}

/// [color] at [alpha], coming in over [left] from the left edge and over [top]
/// from the top edge; whole at the right and the bottom.
class CornerFade extends Decoration {
  const CornerFade(
      {required this.left,
      required this.top,
      required this.color,
      required this.alpha});

  final double left;
  final double top;
  final Color color;
  final double alpha;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _CornerFadePainter(this);

  @override
  bool operator ==(Object other) =>
      other is CornerFade &&
      other.left == left &&
      other.top == top &&
      other.color == color &&
      other.alpha == alpha;

  @override
  int get hashCode => Object.hash(CornerFade, left, top, color, alpha);
}

class _CornerFadePainter extends BoxPainter {
  _CornerFadePainter(this.fade);

  final CornerFade fade;

  static const int _steps = 10;

  static Shader _comesIn(
      Rect rect, double over, bool across, Color color, double alpha) {
    final share = (over / (across ? rect.width : rect.height)).clamp(0.01, 1.0);
    return LinearGradient(
      begin: across ? Alignment.centerLeft : Alignment.topCenter,
      end: across ? Alignment.centerRight : Alignment.bottomCenter,
      colors: [
        for (var i = 0; i <= _steps; i++)
          color.withValues(alpha: alpha * _smooth(i / _steps)),
      ],
      stops: [for (var i = 0; i <= _steps; i++) share * i / _steps],
    ).createShader(rect);
  }

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final rect = offset & configuration.size!;
    // The two fades multiplied: a layer, but only while it is baked.
    canvas.saveLayer(rect, Paint());
    canvas.drawRect(
        rect,
        Paint()
          ..shader = _comesIn(rect, fade.left, true, fade.color, fade.alpha));
    canvas.drawRect(
        rect,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = _comesIn(rect, fade.top, false, Colors.black, 1));
    canvas.restore();
  }
}

/// 0 to 1 with no visible start or end.
double _smooth(double t) {
  final x = t.clamp(0.0, 1.0);
  return x * x * (3 - 2 * x);
}
