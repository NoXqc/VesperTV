// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../l10n/l10n.dart';
import '../../services/family_photos/family_album.dart';
import '../../services/family_photos/family_photo_settings.dart';
import '../../services/family_photos/family_post.dart';
import '../../services/phone_pairing_service.dart' show deviceOnVpn;
import '../../utils/desktop_platform.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/hold_to_activate.dart' show isActivateKey;
import '../../widgets/settings_scaffold.dart';
import '../../widgets/tv_dialog_option.dart';
import 'family_awake.dart';
import 'family_ui.dart';

/// Add pictures from phone (owner, 2026-12-24: "someone could upload a bunch
/// directly on their tv box"): a QR code, and how many photos have come in.
/// Its code works while this page is open ([FamilyPhotoDoor.openVisit]).
class FamilyAddScreen extends StatefulWidget {
  const FamilyAddScreen(
      {super.key, required this.door, this.awake, this.onVpn = deviceOnVpn});

  final FamilyPhotoDoor door;
  final FamilyAwake? awake;
  final Future<bool> Function() onVpn;

  static Route<void> route(FamilyPhotoDoor door) => MaterialPageRoute<void>(
      settings: const RouteSettings(name: familyAddRoute),
      builder: (_) => FamilyAddScreen(door: door));

  @override
  State<FamilyAddScreen> createState() => _FamilyAddScreenState();
}

class _FamilyAddScreenState extends State<FamilyAddScreen> {
  final _node = FocusNode(debugLabel: 'family-add');
  final _scroll = ScrollController();
  late final FamilyAwake _awake = widget.awake ?? FamilyAwake.instance;
  Timer? _holding;
  int _on = 0;

  /// The page whose code is open: one that is still sliding away must not end
  /// the code of the next.
  static _FamilyAddScreenState? _last;

  /// A VPN on this TV usually also catches the replies to a phone at home.
  bool _vpn = false;

  FamilyVisit? get _visit => widget.door.visit.value;

  @override
  void initState() {
    super.initState();
    widget.door.visit.addListener(_changed);
    _last = this;
    unawaited(widget.door.openVisit());
    unawaited(widget.onVpn().then((v) {
      if (mounted && v) setState(() => _vpn = true);
    }));
    _hold();
    // A player that closes meanwhile lets go of it for everyone.
    _holding = Timer.periodic(const Duration(seconds: 30), (_) => _hold());
  }

  @override
  void dispose() {
    _holding?.cancel();
    _awake.release(this);
    widget.door.visit.removeListener(_changed);
    if (_last == this) {
      _last = null;
      // Not in the middle of this page's own end: others listen to it.
      scheduleMicrotask(widget.door.closeVisit);
    }
    _node.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Nobody touches the remote while the photos come in: the TV stays on, as
  /// long as the code works.
  void _hold() => _visit?.stage == FamilyVisitStage.over
      ? _awake.release(this)
      : _awake.hold(this);

  void _changed() {
    if (!mounted) return;
    setState(() => _on = _on.clamp(0, math.max(0, _buttons.length - 1)));
    _hold();
  }

  List<({String label, IconData? icon, VoidCallback press})> get _buttons {
    final visit = _visit;
    final more = _moreRoom;
    return [
      if (visit?.stage case FamilyVisitStage.over || FamilyVisitStage.offline)
        (
          label: visit!.stage == FamilyVisitStage.over
              ? tr('New code')
              : tr('Try again'),
          icon: Icons.refresh,
          press: () => unawaited(widget.door.openVisit()),
        ),
      (
        label: tr('Done'),
        icon: null,
        press: () => unawaited(Navigator.of(context).maybePop()),
      ),
      if (visit?.stage == FamilyVisitStage.open && more != null)
        (
          label: tr('Make room for up to {n} photos', {'n': more}),
          icon: Icons.sd_storage_outlined,
          press: () => unawaited(_makeRoom(more)),
        ),
    ];
  }

  /// The album's next limit up; null when there is none, or when it is this
  /// TV's storage that is short.
  int? get _moreRoom {
    if (_visit?.lowStorage ?? false) return null;
    final keep = FamilyPhotos.instance.keep;
    return FamilyAlbum.keepChoices.where((n) => n > keep).firstOrNull;
  }

  Future<void> _makeRoom(int count) async {
    await FamilyPhotos.instance.setKeep(count);
    widget.door.visitRoomChanged();
  }

  // -------------------------------------------------------------- the remote

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final buttons = _buttons;
    if (isActivateKey(key)) {
      if (event is KeyDownEvent && _on < buttons.length) buttons[_on].press();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      final to = _on + (key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
      if (to >= 0 && to < buttons.length) setState(() => _on = to);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      // Large text: what doesn't fit is a scroll away.
      if (_scroll.hasClients) {
        final by = key == LogicalKeyboardKey.arrowUp ? -90.0 : 90.0;
        _scroll.jumpTo(
            (_scroll.offset + by).clamp(0.0, _scroll.position.maxScrollExtent));
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  bool get _counting {
    final v = _visit;
    return v != null && v.added + v.coming + v.missed > 0;
  }

  /// Leaving ends the code: asked while photos are still on their way.
  bool get _busy => (_visit?.coming ?? 0) > 0 && !(_visit?.stalled ?? false);

  Future<void> _askToLeave() async {
    final nav = Navigator.of(context);
    final leave = await showGlassMenu<bool>(
        context: context,
        builder: (context) => GlassMenuDialog(
              maxWidth: 420,
              title: Text(tr('Photos are still coming in')),
              children: [
                Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                    child: Text(
                        tr('Leaving this page ends the code: the ones that are not here yet stay on the phone.'),
                        style: const TextStyle(color: Colors.white70))),
                TvDialogOption(
                    autofocus: true,
                    onPressed: () => Navigator.of(context).pop(false),
                    child: Text(tr('Stay here'))),
                TvDialogOption(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: Text(tr('Leave'))),
              ],
            ));
    if (!mounted) return;
    if (leave == true) return nav.pop();
    _node.requestFocus();
  }

  // ------------------------------------------------------------------ drawing

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_busy,
        onPopInvokedWithResult: (done, _) {
          if (!done) unawaited(_askToLeave());
        },
        child: withTvThemeIfNeeded(context, _page),
      );

  static const _line = TextStyle(fontSize: 16, height: 1.4, color: familySoft);

  Widget _page(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final narrow = size.width < 680;
    final side = narrow ? 16.0 : 40.0;
    final code = _code(context, narrow ? size.width - 2 * side : 300);
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Once photos come in, how many is what there is to see: with large
        // text it would end up below the screen.
        if (_counting) ...[_state(context), const SizedBox(height: 14)],
        _steps(context),
        if (!_counting) ...[const SizedBox(height: 8), _state(context)],
      ],
    );
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.6,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(fit: StackFit.expand, children: [
          const RepaintBoundary(child: SettingsBackdrop()),
          SafeArea(
            minimum: EdgeInsets.only(top: narrow ? 8 : 26, bottom: 22),
            child: Focus(
              focusNode: _node,
              autofocus: true,
              includeSemantics: false,
              onKeyEvent: _onKey,
              onFocusChange: (_) => setState(() {}),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: side),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _title(context, narrow),
                    const SizedBox(height: 18),
                    Expanded(
                      child: SingleChildScrollView(
                        controller: _scroll,
                        child: narrow
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                    Center(child: code),
                                    const SizedBox(height: 20),
                                    text,
                                  ])
                            : Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                    code,
                                    const SizedBox(width: 40),
                                    Expanded(child: text),
                                  ]),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(spacing: 10, runSpacing: 10, children: [
                      for (final (i, b) in _buttons.indexed)
                        FamilyPill(
                          label: b.label,
                          icon: b.icon,
                          height: 44,
                          lit: i == _on && familyLit(_node),
                          onTap: b.press,
                        ),
                    ]),
                  ],
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _title(BuildContext context, bool narrow) => Row(children: [
        if (needsBackArrow || narrow)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: ExcludeFocus(
              child: IconButton(
                tooltip: tr('Back'),
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back, color: familyText),
              ),
            ),
          ),
        Expanded(
          child: Text(tr('Add pictures from phone'),
              style: TextStyle(
                  fontSize: narrow ? 23 : 28,
                  height: 1.25,
                  fontWeight: FontWeight.w700,
                  color: familyText)),
        ),
      ]);

  /// The QR code, or what is there instead of it.
  Widget _code(BuildContext context, double room) {
    final visit = _visit;
    final side = math.min(300.0, room);
    final note = switch (visit?.stage) {
      FamilyVisitStage.over => tr('This code has ended'),
      FamilyVisitStage.offline => tr(
          'No network address found. Connect this TV to your Wi-Fi or network, then try again.'),
      _ => null,
    };
    return Container(
      width: side,
      height: side,
      alignment: Alignment.center,
      padding: EdgeInsets.all(note == null ? 14 : 22),
      decoration: BoxDecoration(
        color: visit?.stage == FamilyVisitStage.open ? Colors.white : familyBox,
        borderRadius: BorderRadius.circular(18),
      ),
      child: switch (visit?.stage) {
        FamilyVisitStage.open => QrImageView(
            key: const ValueKey('family-add-code'),
            data: visit!.link,
            padding: EdgeInsets.zero,
            errorCorrectionLevel: QrErrorCorrectLevel.M,
            backgroundColor: Colors.white,
            semanticsLabel: tr('Add pictures from phone'),
          ),
        _ when note != null => SingleChildScrollView(
            child: Text(note, textAlign: TextAlign.center, style: _line)),
        _ => const CircularProgressIndicator(),
      },
    );
  }

  Widget _steps(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Column(children: [
      for (final (i, s) in [
        tr('Connect your phone to the same Wi-Fi as this TV, then scan.'),
        tr('Pick as many photos as you like and tap Send.'),
        tr('They land in the album on this TV and are saved nowhere else. The phone needs no VesperTV.'),
      ].indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 28,
                child: Text('${i + 1}',
                    style: _line.copyWith(
                        fontWeight: FontWeight.w700, color: accent)),
              ),
              Expanded(child: Text(s, style: _line)),
            ],
          ),
        ),
    ]);
  }

  /// How many came in, how many are to come, how many more fit.
  Widget _state(BuildContext context) {
    final visit = _visit;
    final accent = Theme.of(context).colorScheme.primary;
    if (visit == null ||
        (visit.stage != FamilyVisitStage.open && visit.added == 0)) {
      return const SizedBox.shrink();
    }
    final (added, coming, missed) = (visit.added, visit.coming, visit.missed);
    const small = TextStyle(fontSize: 14.5, height: 1.4, color: familyMuted);
    final all = added + coming;
    final waits = added == 0 && coming == 0 && missed == 0;
    final room = visit.room;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 13, 16, 14),
          decoration: BoxDecoration(
            color: familyBox,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: familyLine),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                    waits
                        ? tr('Waiting for your phone…')
                        : trPlural(added, '{n} photo is on this TV now',
                            '{n} photos are on this TV now'),
                    style: TextStyle(
                        fontSize: waits ? 16 : 20,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                        color: waits ? familySoft : familyText)),
              ),
              if (coming > 0) ...[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                      value: added / all,
                      minHeight: 6,
                      color: accent,
                      backgroundColor: familyLine),
                ),
                const SizedBox(height: 8),
                Text(
                    visit.stalled
                        ? tr(
                            'The phone has stopped sending. Its page has to stay open, on the same Wi-Fi.')
                        : trPlural(coming, '{n} more is on its way',
                            '{n} more are on their way'),
                    style: small),
              ],
              if (missed > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                      trPlural(
                          missed,
                          "{n} photo couldn't be added. The phone shows which one.",
                          "{n} photos couldn't be added. The phone shows which ones."),
                      style: small),
                ),
            ],
          ),
        ),
        if (visit.stage == FamilyVisitStage.open && room != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
                [
                  if (visit.lowStorage) tr('This TV is low on storage.'),
                  room > 0
                      ? trPlural(room, 'Room for {n} more photo on this TV',
                          'Room for {n} more photos on this TV')
                      : tr('The album on this TV is full.'),
                ].join(' '),
                style: small),
          ),
        if (_vpn && added == 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
                tr('Page does not open on the phone? A VPN on this TV can block it: turn the VPN off while you send the photos.'),
                style: small),
          ),
      ],
    );
  }
}
