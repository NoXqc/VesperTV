import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../models/archive_models.dart';
import '../services/archive_service.dart';
import '../services/archive_stream_session.dart';

/// How the search under the cover ended: a stream to play, the list (the
/// viewer asked for it, or nothing could be chosen), or Back.
class ArchiveAutoPick {
  const ArchiveAutoPick.play(ArchiveStreamOption this.option)
      : cancelled = false;
  const ArchiveAutoPick.list()
      : option = null,
        cancelled = false;
  const ArchiveAutoPick.cancelled()
      : option = null,
        cancelled = true;
  final ArchiveStreamOption? option;
  final bool cancelled;
}

/// What Play shows while Auto-play preferred stream (or Largest file)
/// chooses: the title's poster and "Finding source…", then "Loading…" until
/// the player is up, instead of a source list that closes by itself
/// (Etherune, Discord, 2026-12-27). The list only opens when nothing can be
/// chosen, a link fails, or with the cover's own button.
class ArchiveAutoPlayCover {
  ArchiveAutoPlayCover._(this._navigator);

  /// Puts the cover over the page of [context].
  factory ArchiveAutoPlayCover.show(BuildContext context,
      {required ArchiveMeta meta, String details = ''}) {
    final cover = ArchiveAutoPlayCover._(Navigator.of(context));
    final route = PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 150),
        reverseTransitionDuration: const Duration(milliseconds: 150),
        pageBuilder: (_, __, ___) =>
            _CoverPage(cover: cover, meta: meta, details: details),
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child));
    cover._route = route;
    unawaited(cover._navigator.push(route).whenComplete(cover._gone));
    return cover;
  }

  final NavigatorState _navigator;
  late final Route<void> _route;
  final _finding = ValueNotifier<bool>(true);
  Completer<ArchiveAutoPick>? _decision;
  bool _closed = false, _cancelled = false;

  /// Back was pressed: nothing may start playing any more.
  bool get cancelled => _cancelled;

  void _gone() {
    if (!_closed) _cancelled = true;
    _closed = true;
    _decide(const ArchiveAutoPick.cancelled());
  }

  void _decide(ArchiveAutoPick pick) {
    final decision = _decision;
    if (decision != null && !decision.isCompleted) decision.complete(pick);
  }

  void _chooseFromList() => _decide(const ArchiveAutoPick.list());

  /// Waits for every source of [session], then asks [autoSelect].
  Future<ArchiveAutoPick> find(
      ArchiveStreamSession session,
      Future<ArchiveStreamOption?> Function(List<ArchiveStreamOption>)
          autoSelect) async {
    if (_closed) return const ArchiveAutoPick.cancelled();
    final decision = _decision = Completer<ArchiveAutoPick>();
    var asked = false;
    Future<void> check() async {
      if (asked || decision.isCompleted) return;
      if (!session.active) {
        _decide(const ArchiveAutoPick.cancelled());
        return;
      }
      if (!session.complete) return;
      asked = true;
      try {
        final option = await autoSelect(session.options);
        _decide(option == null
            ? const ArchiveAutoPick.list()
            : ArchiveAutoPick.play(option));
      } catch (error) {
        debugPrint('ArchiveAutoPlayCover: choosing failed '
            '(${error.runtimeType})');
        _decide(const ArchiveAutoPick.list());
      }
    }

    void changed() => unawaited(check());
    session.addListener(changed);
    changed();
    final pick = await decision.future;
    session.removeListener(changed);
    if (pick.option != null) _finding.value = false;
    return pick;
  }

  /// Takes the cover away; not a Back.
  void close() {
    if (_closed) return;
    _closed = true;
    if (_navigator.mounted && _route.isActive) _navigator.removeRoute(_route);
  }

  /// Takes the cover away once [player], just pushed over it, fills the
  /// screen: the title's page never shows in between.
  void closeUnder(ModalRoute<Object?> player) {
    final animation = player.animation;
    if (animation == null || animation.isCompleted) {
      close();
      return;
    }
    late final AnimationStatusListener listener;
    listener = (status) {
      if (status != AnimationStatus.completed &&
          status != AnimationStatus.dismissed) {
        return;
      }
      animation.removeStatusListener(listener);
      close();
    };
    animation.addStatusListener(listener);
  }
}

class _CoverPage extends StatefulWidget {
  const _CoverPage(
      {required this.cover, required this.meta, required this.details});
  final ArchiveAutoPlayCover cover;
  final ArchiveMeta meta;
  final String details;

  @override
  State<_CoverPage> createState() => _CoverPageState();
}

class _CoverPageState extends State<_CoverPage> {
  final _page = FocusNode(debugLabel: 'archive-auto-play-cover');

  @override
  void initState() {
    super.initState();
    widget.cover._finding.addListener(_phase);
  }

  @override
  void dispose() {
    widget.cover._finding.removeListener(_phase);
    _page.dispose();
    super.dispose();
  }

  void _phase() {
    if (!mounted) return;
    // The button goes: its focus must stay on this page (Esc, Back).
    _page.requestFocus();
    setState(() {});
  }

  void _back() => Navigator.of(context).maybePop();

  @override
  Widget build(BuildContext context) {
    final meta = widget.meta;
    final size = MediaQuery.sizeOf(context);
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final finding = widget.cover._finding.value;
    final posterHeight = size.height * .46;
    return CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _back},
        child: Focus(
            focusNode: _page,
            // Only without the button, or the remote never reaches it.
            autofocus: !finding,
            child: Scaffold(
                backgroundColor: Colors.black,
                body: Stack(fit: StackFit.expand, children: [
                  if (meta.backgroundUrl case final url?)
                    Opacity(
                        opacity: .28,
                        child: CachedNetworkImage(
                            imageUrl: url,
                            fit: BoxFit.cover,
                            memCacheWidth:
                                (size.width * ratio).round().clamp(1, 1280),
                            errorWidget: (_, __, ___) =>
                                const SizedBox.shrink())),
                  SafeArea(
                      child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (meta.posterUrl case final url?) ...[
                                  Flexible(
                                      child: ConstrainedBox(
                                          constraints: BoxConstraints(
                                              maxHeight: posterHeight),
                                          child: ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              child: CachedNetworkImage(
                                                  imageUrl: url,
                                                  fit: BoxFit.contain,
                                                  memCacheHeight:
                                                      (posterHeight * ratio)
                                                          .round()
                                                          .clamp(1, 1200),
                                                  errorWidget: (_, __, ___) =>
                                                      const SizedBox
                                                          .shrink())))),
                                  const SizedBox(height: 18),
                                ],
                                Text(meta.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 24,
                                        fontWeight: FontWeight.w700)),
                                if (widget.details.isNotEmpty)
                                  Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(widget.details,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                              color: Colors.white70,
                                              fontSize: 16))),
                                const SizedBox(height: 18),
                                Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2.5)),
                                      const SizedBox(width: 12),
                                      Flexible(
                                          child: Text(
                                              finding
                                                  ? tr('Finding source…')
                                                  : tr('Loading…'),
                                              style: const TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 17))),
                                    ]),
                                const SizedBox(height: 10),
                                // Its room stays, so nothing jumps when it
                                // goes.
                                SizedBox(
                                    height: 48,
                                    child: finding
                                        ? TextButton(
                                            autofocus: true,
                                            onPressed:
                                                widget.cover._chooseFromList,
                                            child: Text(tr('Choose a stream')))
                                        : null),
                              ]))),
                  // Touch and mouse; a remote has its own Back.
                  SafeArea(
                      child: Align(
                          alignment: AlignmentDirectional.topStart,
                          child: ExcludeFocus(
                              child: IconButton(
                                  tooltip: MaterialLocalizations.of(context)
                                      .backButtonTooltip,
                                  icon: const Icon(Icons.arrow_back,
                                      color: Colors.white70),
                                  onPressed: _back)))),
                ]))));
  }
}
