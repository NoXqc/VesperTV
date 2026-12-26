// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../services/family_photos/family_album.dart';
import '../../services/family_photos/family_photo.dart';
import '../../services/user_activity.dart';
import '../../utils/refined_finish.dart';
import '../../utils/tv_theme.dart';
import '../../widgets/hold_to_activate.dart' show isActivateKey;
import '../../widgets/pin_pad.dart' show pinPadRoute;
import '../../widgets/vesper_keyboard.dart';
import 'family_show_starter.dart';
import 'family_ui.dart';

/// "Hey superstar, Anna sent you a photo." (owner, 2026-12-23): a note at the
/// bottom right over whatever plays, with Look now and Later. It never takes
/// a press meant for something else: it comes when the remote has rested, over
/// no other question, and its buttons listen a moment later. Nobody answers =
/// it leaves, and the photo waits in the album, marked new.
class FamilyHello {
  FamilyHello({
    required this.navigatorKey,
    required this.allowed,
    required this.lookNow,
    FamilyAlbum? album,
  }) : _album = album ?? FamilyAlbum.instance;

  final GlobalKey<NavigatorState> navigatorKey;

  /// The pop-up is on and somebody is in (not Who's watching, not the
  /// splash).
  final bool Function() allowed;

  /// Look now: opens the new photos, this one first.
  final void Function(FamilyPhoto photo) lookNow;

  final FamilyAlbum _album;

  static const every = Duration(seconds: 2);
  static const quiet = Duration(seconds: 3);
  static const stays = Duration(seconds: 20);
  static const deaf = Duration(milliseconds: 800);

  final _waiting = <String>[];
  StreamSubscription<FamilyPhoto>? _arrivals;
  Timer? _timer;
  bool _showing = false;

  /// Photos that are still on their way with ones that came in: the pop-up
  /// waits for the last of them, and says how many they are in one go.
  final _coming = <String, ({int left, int looks})>{};

  /// No photo of a batch for this many looks (30 seconds): the phone is
  /// gone, and the pop-up says what came.
  static const _patience = 15;

  void attach() => _arrivals = _album.arrived.listen((p) {
        final batch = p.batch;
        // Somebody stands at this TV and sees them come in.
        if (batch != null && batch.watched) return;
        if (batch != null && batch.count > 1) {
          final left = (_coming.remove(batch.id)?.left ?? batch.count) - 1;
          if (left > 0) _coming[batch.id] = (left: left, looks: 0);
        }
        _waiting.add(p.id);
        _timer ??= Timer.periodic(every, (_) => _try());
      });

  bool _moreComing() {
    _coming
      ..updateAll((_, b) => (left: b.left, looks: b.looks + 1))
      ..removeWhere((_, b) => b.looks > _patience);
    return _coming.isNotEmpty;
  }

  void dispose() {
    unawaited(_arrivals?.cancel());
    _timer?.cancel();
  }

  void _try() {
    // Looked at, or deleted, since: nothing to say.
    _waiting.removeWhere((id) => !(_album.byId(id)?.fresh ?? false));
    if (_waiting.isEmpty) return _rest();
    if (_moreComing()) return;
    final nav = navigatorKey.currentState;
    if (_showing || nav == null || !allowed() || _busy(nav)) return;
    final photos = [for (final id in _waiting.reversed) _album.byId(id)!];
    _waiting.clear();
    _rest();
    unawaited(_show(nav, photos));
  }

  /// Nothing waits: no timer.
  void _rest() {
    _timer?.cancel();
    _timer = null;
  }

  bool _busy(NavigatorState nav) {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) return true;
    if (!UserActivity.restedFor(quiet) || VesperKeyboard.isOpen) return true;
    final field = FocusManager.instance.primaryFocus?.context;
    if (field != null &&
        field.mounted &&
        field.findAncestorStateOfType<EditableTextState>()?.widget.readOnly ==
            false) {
      return true;
    }
    // Another menu or question; the photos themselves (the show has the new
    // one too).
    final top = FamilyShowStarter.topRoute(nav);
    final name = top?.settings.name ?? '';
    return top is PopupRoute ||
        name == pinPadRoute ||
        name.startsWith('family-');
  }

  Future<void> _show(NavigatorState nav, List<FamilyPhoto> photos) async {
    _showing = true;
    debugPrint('FamilyPhotos: the pop-up shows (${photos.length} new)');
    Route<void>? route;
    void close() {
      final r = route;
      if (r != null && r.isActive) nav.removeRoute(r);
    }

    final leaves = Timer(stays, close);
    try {
      final look = await showGeneralDialog<bool>(
        context: nav.context,
        barrierDismissible: true,
        barrierLabel: tr('Later, in my album'),
        barrierColor: Colors.transparent,
        transitionDuration: GlassBlur.motion(const Duration(milliseconds: 260)),
        routeSettings: const RouteSettings(name: 'family-hello'),
        transitionBuilder: (_, open, __, child) => FadeTransition(
          opacity: open,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.06), end: Offset.zero)
                .animate(
                    CurvedAnimation(parent: open, curve: Curves.easeOutCubic)),
            child: child,
          ),
        ),
        pageBuilder: (context, _, __) {
          route = ModalRoute.of(context);
          return withTvThemeIfNeeded(
              context, (_) => FamilyHelloCard(album: _album, photos: photos));
        },
      );
      if (look == true) lookNow(photos.first);
    } finally {
      leaves.cancel();
      _showing = false;
    }
  }
}

/// The note itself (the drawing's: photo at a slant, greeting, who, the
/// words, two buttons).
class FamilyHelloCard extends StatefulWidget {
  const FamilyHelloCard({super.key, required this.album, required this.photos});

  final FamilyAlbum album;

  /// Newest first.
  final List<FamilyPhoto> photos;

  /// The splash's kind words that speak to someone, a few more.
  static const greetings = [
    'Hey superstar',
    'Hey beautiful Human',
    'Hello, wonderful you',
    'Hey sunshine',
    'Hey legend',
  ];

  /// The same photo always says the same; the next one, most likely, another.
  static String greetingFor(FamilyPhoto p) =>
      tr(greetings[p.id.codeUnits.fold(0, (a, b) => a + b) % greetings.length]);

  /// "Anna sent you a photo.", "Anna sent you 4 photos.", "Anna and Grandpa
  /// sent you 3 photos."
  static String line(List<FamilyPhoto> photos) {
    final names = {for (final p in photos) p.senderName}.toList();
    final n = photos.length;
    if (n == 1) return tr('{name} sent you a photo.', {'name': names.first});
    return switch (names.length) {
      1 => tr('{name} sent you {n} photos.', {'name': names.first, 'n': n}),
      2 => tr('{name} and {other} sent you {n} photos.',
          {'name': names[0], 'other': names[1], 'n': n}),
      _ => tr('{n} new photos from your family.', {'n': n}),
    };
  }

  @override
  State<FamilyHelloCard> createState() => _FamilyHelloCardState();
}

class _FamilyHelloCardState extends State<FamilyHelloCard> {
  final _node = FocusNode();
  bool _later = false, _done = false, _deaf = true;
  late final Timer _hears;

  @override
  void initState() {
    super.initState();
    _hears = Timer(FamilyHello.deaf, () => _deaf = false);
  }

  @override
  void dispose() {
    _hears.cancel();
    _node.dispose();
    super.dispose();
  }

  void _answer(bool look) {
    if (_done || _deaf) return;
    _done = true;
    Navigator.of(context).pop(look);
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final left = key == LogicalKeyboardKey.arrowLeft;
    if (left || key == LogicalKeyboardKey.arrowRight) {
      if (event is KeyDownEvent && _later == left) {
        setState(() => _later = !left);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.handled;
    }
    if (isActivateKey(key)) {
      if (event is KeyDownEvent) _answer(!_later);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored; // Back = later
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final photo = widget.photos.first;
    final px = MediaQuery.devicePixelRatioOf(context);
    final words = widget.photos.length == 1 ? photo.words : '';
    return SafeArea(
      minimum: const EdgeInsets.all(22),
      child: Align(
        alignment: Alignment.bottomRight,
        child: Semantics(
          scopesRoute: true,
          explicitChildNodes: true,
          namesRoute: true,
          liveRegion: true,
          label: tr('New photo'),
          child: Material(
            type: MaterialType.transparency,
            child: Focus(
              focusNode: _node,
              autofocus: true,
              onKeyEvent: _key,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 432),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF0E0E11),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                      width: 1.5,
                      color: scheme.primary.withValues(alpha: 0.55)),
                ),
                child: ListenableBuilder(
                  listenable: _node,
                  builder: (context, _) => Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Transform.rotate(
                          angle: -0.0436,
                          child: Container(
                            width: 138,
                            height: 92,
                            decoration: BoxDecoration(
                              color: familyBox,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(width: 3, color: familyText),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Image(
                              image: ResizeImage.resizeIfNeeded(
                                  (160 * px).round(),
                                  null,
                                  FileImage(widget.album.file(photo))),
                              fit: BoxFit.cover,
                              alignment: const Alignment(0, -0.4),
                              excludeFromSemantics: true,
                              errorBuilder: (_, __, ___) => const Icon(
                                  Icons.photo_outlined,
                                  color: familyMuted),
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${FamilyHelloCard.greetingFor(photo)},',
                                  style: TextStyle(
                                      fontSize: 21,
                                      height: 1.2,
                                      fontWeight: FontWeight.w700,
                                      color: scheme.primary)),
                              const SizedBox(height: 5),
                              Text(FamilyHelloCard.line(widget.photos),
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 17,
                                      height: 1.3,
                                      fontWeight: FontWeight.w500,
                                      color: familyText)),
                              if (words.isNotEmpty) ...[
                                const SizedBox(height: 5),
                                Text('“$words”',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 14,
                                        height: 1.35,
                                        color: familyMuted)),
                              ],
                            ],
                          ),
                        ),
                      ]),
                      const SizedBox(height: 14),
                      Wrap(spacing: 10, runSpacing: 8, children: [
                        FamilyPill(
                            label: tr('Look now'),
                            icon: Icons.photo_outlined,
                            height: 44,
                            lit: familyLit(_node) && !_later,
                            onTap: () => _answer(true)),
                        FamilyPill(
                            label: tr('Later, in my album'),
                            height: 44,
                            lit: familyLit(_node) && _later,
                            onTap: () => _answer(false)),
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
