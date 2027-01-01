// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../utils/desktop_platform.dart';
import '../../utils/touch_device.dart';
import '../../widgets/vesper_keyboard.dart';

/// Tests: stand-ins for [isAppleTv] / [isIosTarget] in the walkthrough.
@visibleForTesting
bool? debugWalkthroughAppleTv;
@visibleForTesting
bool? debugWalkthroughIos;

/// Apple TV (Siri Remote, App Review's Menu rule, no safe area from
/// TvCanvas) for the walkthrough's pages.
bool get walkthroughAppleTv => debugWalkthroughAppleTv ?? isAppleTv;

/// iPhone / iPad.
bool get walkthroughIos => debugWalkthroughIos ?? isIosTarget;

/// The canvas pixels kept clear at the top and bottom on Apple TV: TvCanvas
/// reports no padding there, the TV's own edge can cut them.
double get walkthroughSafeMargin => walkthroughAppleTv ? 30 : 0;

/// The coach line for this device: [touch] with a finger (the bar has its own
/// Back and Next buttons, so the line names no button of a remote), else
/// [remote].
String walkthroughCoachLine(BuildContext context,
        {required String remote, required String touch}) =>
    isTouchDevice(context) ? touch : remote;

/// A sentence for coach lines over a page that can show a "from your phone"
/// code (a server on the Wi-Fi): iPhone and Apple TV ask for Local Network
/// permission the first time. Empty elsewhere.
String walkthroughLanHint() => walkthroughAppleTv || walkthroughIos
    ? tr('If asked, allow VesperTV to find devices on your network.')
    : '';

/// [line] and the [walkthroughLanHint] after it, when there is one.
String withWalkthroughLanHint(String line) {
  final hint = walkthroughLanHint();
  return hint.isEmpty ? line : '$line $hint';
}

/// The walkthrough's coach line over a real screen
/// ([WalkthroughHost.openScreen]): a short line at the top, in the
/// Navigator's own overlay so it sits above that screen. It never takes
/// focus or a tap (the remote stays on the screen). It hides while another
/// page, a dialog or a menu covers that screen ([observer], in the app's
/// navigatorObservers, says when anything opens or closes); VesperTV's own
/// keyboard over its field doesn't hide it ([VesperKeyboard.guards]).
///
/// On a phone or tablet it is a bar under that screen instead
/// ([WalkthroughTouchFrame]), with Back and Next buttons (owner, 2026-12-30:
/// "The phone walkthrough there is no next or previous"): the line lay over
/// the page's title and its back arrow, and an iPhone has no other Back.
class WalkthroughCoach {
  WalkthroughCoach._(this._entry, this._route, this._visible, this._bar);

  /// The line in the Navigator's overlay; null when [_bar] shows it.
  final OverlayEntry? _entry;
  final Route<dynamic> _route;
  final ValueNotifier<bool> _visible;
  final _TouchBar? _bar;
  bool _closed = false;

  /// The bar button the viewer left the screen with; null = the screen
  /// closed another way (its own back arrow, Done, Save, the phone's Back).
  WalkthroughCoachExit? get exit => _exit;
  WalkthroughCoachExit? _exit;

  /// The pages, dialogs and menus over [_route], oldest first.
  final List<Route<dynamic>> _above = [];

  /// What [WalkthroughTouchFrame] draws under the app.
  static final ValueNotifier<_TouchBar?> _touchBar = ValueNotifier(null);

  /// Goes in the app's navigatorObservers (main.dart).
  static final NavigatorObserver observer = _CoachObserver();

  /// The line on screen now (tests).
  static String? get showing => _showing;
  static String? _showing;

  static WalkthroughCoach? _current;

  /// Puts [line] over [route], which the caller has just pushed on
  /// [navigator]; under it, with buttons, on a [touch] device. [nextButton]
  /// off = Back only (a form: Next would drop what was typed).
  static WalkthroughCoach show(
      NavigatorState navigator, Route<dynamic> route, String line,
      {bool touch = false, bool nextButton = true}) {
    final visible = ValueNotifier(true);
    _showing = line;
    if (touch && _WalkthroughTouchFrameState.mountedFrames > 0) {
      late final WalkthroughCoach coach;
      coach = WalkthroughCoach._(
          null,
          route,
          visible,
          _TouchBar(
              line: line,
              onBack: () => coach._leave(WalkthroughCoachExit.back),
              onNext: nextButton
                  ? () => coach._leave(WalkthroughCoachExit.next)
                  : null));
      _touchBar.value = coach._bar;
      return _current = coach;
    }
    final entry =
        OverlayEntry(builder: (_) => _CoachLine(line: line, visible: visible));
    navigator.overlay?.insert(entry);
    return _current = WalkthroughCoach._(entry, route, visible, null);
  }

  /// A bar button: closes the screen at once. Not maybePop: Group Management
  /// would ask "Leave?" (its choices are saved either way, like its Done),
  /// the League manager would only clear its search box.
  void _leave(WalkthroughCoachExit exit) {
    if (_closed || !_route.isCurrent) return;
    _exit = exit;
    _route.navigator?.pop();
  }

  /// Something opened or closed: shown while its screen is on top (or only
  /// VesperTV's keyboard is over it).
  void _check() {
    if (_closed) return;
    _visible.value = _route.isCurrent || VesperKeyboard.guards(null);
    final bar = _bar;
    if (bar == null) return;
    // Under a dialog or a menu the bar keeps its place, dimmed (the page
    // would jump each time one opens); a page over the screen hides it.
    bar.state.value = _above.isEmpty
        ? _TouchBarState.on
        : _above.every((r) => r is PopupRoute)
            ? _TouchBarState.dimmed
            : _TouchBarState.hidden;
  }

  /// The screen is gone: the line goes too.
  void close() {
    if (_closed) return;
    _closed = true;
    final entry = _entry;
    if (entry != null) {
      if (entry.mounted) entry.remove();
      entry.dispose();
    }
    final bar = _bar;
    if (bar != null && identical(_touchBar.value, bar)) _touchBar.value = null;
    _visible.dispose();
    if (identical(_current, this)) {
      _current = null;
      _showing = null;
    }
  }
}

/// See [WalkthroughCoach.exit].
enum WalkthroughCoachExit { back, next }

class _CoachObserver extends NavigatorObserver {
  void _changed({Route<dynamic>? opened, Route<dynamic>? closed}) {
    final coach = WalkthroughCoach._current;
    if (coach == null) return;
    if (closed != null) coach._above.remove(closed);
    if (opened != null && !identical(opened, coach._route)) {
      coach._above.add(opened);
    }
    // After the navigator settled the routes (isCurrent).
    scheduleMicrotask(coach._check);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _changed(opened: route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _changed(closed: route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _changed(closed: route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      _changed(opened: newRoute, closed: oldRoute);
}

enum _TouchBarState { on, dimmed, hidden }

/// A coach line with its buttons, for [WalkthroughTouchFrame].
class _TouchBar {
  _TouchBar({required this.line, required this.onBack, this.onNext});
  final String line;
  final VoidCallback onBack;
  final VoidCallback? onNext;
  final ValueNotifier<_TouchBarState> state = ValueNotifier(_TouchBarState.on);
}

/// Round the app's Navigator on phones and tablets (main.dart's builder):
/// while the walkthrough has a screen open, its coach line and Back / Next
/// sit in a bar under the app, and the app gets the room above it. So
/// nothing of the page is covered: not its title, not its back arrow, not
/// its last row. Away while the phone's keyboard is up.
class WalkthroughTouchFrame extends StatefulWidget {
  const WalkthroughTouchFrame({super.key, required this.child});
  final Widget child;

  @override
  State<WalkthroughTouchFrame> createState() => _WalkthroughTouchFrameState();
}

class _WalkthroughTouchFrameState extends State<WalkthroughTouchFrame> {
  static int mountedFrames = 0;
  _TouchBar? _bar;

  @override
  void initState() {
    super.initState();
    mountedFrames++;
    WalkthroughCoach._touchBar.addListener(_barChanged);
    _follow(WalkthroughCoach._touchBar.value);
  }

  @override
  void dispose() {
    mountedFrames--;
    WalkthroughCoach._touchBar.removeListener(_barChanged);
    _follow(null);
    super.dispose();
  }

  void _follow(_TouchBar? bar) {
    _bar?.state.removeListener(_redraw);
    _bar = bar;
    bar?.state.addListener(_redraw);
  }

  void _barChanged() {
    _follow(WalkthroughCoach._touchBar.value);
    _redraw();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final bar = _bar;
    final state = bar?.state.value ?? _TouchBarState.hidden;
    final media = MediaQuery.of(context);
    final shown = bar != null &&
        state != _TouchBarState.hidden &&
        media.viewInsets.bottom == 0;
    // The app is always the first child of the same widgets: it keeps its
    // state when the bar comes and goes.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: MediaQuery(
            // The bar has the home indicator's room.
            data: shown
                ? media
                    .removePadding(removeBottom: true)
                    .removeViewPadding(removeBottom: true)
                : media,
            child: widget.child,
          ),
        ),
        if (shown)
          _TouchCoachBar(bar: bar, dimmed: state == _TouchBarState.dimmed),
      ],
    );
  }
}

class _TouchCoachBar extends StatelessWidget {
  const _TouchCoachBar({required this.bar, required this.dimmed});
  final _TouchBar bar;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    // A tablet, or a phone on its side: one row.
    final wide = size.width >= 600;
    final line = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(Icons.tips_and_updates_outlined,
              size: 18, color: scheme.primary),
        ),
        const SizedBox(width: 10),
        Expanded(
          // The whole line, however long; very large text scrolls.
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: size.height * 0.28),
            child: SingleChildScrollView(
              child: Text(bar.line,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 14, height: 1.3)),
            ),
          ),
        ),
      ],
    );
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
    final back = OutlinedButton.icon(
      key: const ValueKey('walkthrough-coach-back'),
      onPressed: bar.onBack,
      style: OutlinedButton.styleFrom(
          minimumSize: const Size(110, 46),
          shape: shape,
          foregroundColor: Colors.white,
          side: BorderSide(color: scheme.primary.withValues(alpha: 0.7))),
      icon: const Icon(Icons.chevron_left),
      label: Text(tr('Back'), maxLines: 1, overflow: TextOverflow.ellipsis),
    );
    final next = bar.onNext == null
        ? null
        : FilledButton.icon(
            key: const ValueKey('walkthrough-coach-next'),
            onPressed: bar.onNext,
            style: FilledButton.styleFrom(
                minimumSize: const Size(110, 46),
                shape: shape,
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary),
            iconAlignment: IconAlignment.end,
            icon: const Icon(Icons.chevron_right),
            label:
                Text(tr('Next'), maxLines: 1, overflow: TextOverflow.ellipsis),
          );
    return Material(
      key: const ValueKey('walkthrough-coach-bar'),
      color: const Color(0xFF101010),
      child: DecoratedBox(
        decoration: BoxDecoration(
            border: Border(
                top: BorderSide(color: scheme.primary.withValues(alpha: 0.7)))),
        child: IgnorePointer(
          ignoring: dimmed,
          child: Opacity(
            opacity: dimmed ? 0.35 : 1,
            child: ExcludeFocus(
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                  child: wide
                      ? Row(children: [
                          Expanded(child: line),
                          const SizedBox(width: 16),
                          back,
                          if (next != null) ...[const SizedBox(width: 12), next],
                        ])
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            line,
                            const SizedBox(height: 12),
                            Row(children: [
                              Expanded(child: back),
                              if (next != null) ...[
                                const SizedBox(width: 12),
                                Expanded(child: next),
                              ],
                            ]),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CoachLine extends StatelessWidget {
  const _CoachLine({required this.line, required this.visible});
  final String line;
  final ValueNotifier<bool> visible;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<bool>(
      valueListenable: visible,
      builder: (context, on, _) => Offstage(
        offstage: !on,
        child: IgnorePointer(
          child: ExcludeFocus(
            child: SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding:
                      EdgeInsets.fromLTRB(12, 6 + walkthroughSafeMargin, 12, 0),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: Material(
                      key: const ValueKey('walkthrough-coach'),
                      color: const Color(0xE6101010),
                      shape: StadiumBorder(
                          side: BorderSide(
                              color: scheme.primary.withValues(alpha: 0.7))),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 7, 18, 7),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.tips_and_updates_outlined,
                                size: 18, color: scheme.primary),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(line,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13.5,
                                          height: 1.25)),
                                  Text(tr('Back: return to the setup walkthrough'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          color: Colors.white54,
                                          fontSize: 11.5)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
