// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../services/app_preferences.dart';
import '../services/news/news_speech.dart';
import '../services/storage_service.dart';
import '../utils/route_observer.dart';
import 'glass_menu.dart';
import 'mode_button.dart';
import 'tv_menu_tile.dart';

/// News "Read it" / "Stop reading" (NewsSpeech): only where the device can
/// speak. It never takes the first focus. The page it sits on stops the
/// reading when it closes or when another page (a player, the full story)
/// opens over it: never talking over a video. Scrolling down the article is
/// not leaving it: the row is kept while it reads (GitHub #58, 2026-12-23:
/// the page's list dropped it, and the reading stopped).
class NewsReadButton extends StatefulWidget {
  const NewsReadButton({
    super.key,
    required this.storyKey,
    required this.text,
    required this.lang,
    this.title,
    this.focusNode,
    this.speedFocusNode,
  });

  final FocusNode? focusNode;

  /// Optional focus node for the reading-speed button shown beside
  /// "Stop reading" on Android.
  final FocusNode? speedFocusNode;

  /// The story's key ([NewsStory.key]) plus what is read (story / reader).
  final String storyKey;

  /// What is read, built when pressed.
  final String Function() text;
  final String lang;

  /// Story headline shown in the background-reading notification on phones.
  final String? title;

  @override
  State<NewsReadButton> createState() => _NewsReadButtonState();
}

class _NewsReadButtonState extends State<NewsReadButton>
    with RouteAware, AutomaticKeepAliveClientMixin {
  PageRoute<void>? _route;
  FocusNode? _ownReadFocus;
  FocusNode? _ownSpeedFocus;
  bool _wasMine = false;

  FocusNode get _readFocus =>
      widget.focusNode ??
      (_ownReadFocus ??= FocusNode(debugLabel: 'news-read-aloud'));

  FocusNode get _speedFocus =>
      widget.speedFocusNode ??
      (_ownSpeedFocus ??= FocusNode(debugLabel: 'news-read-speed'));

  StorageService? _readStorage() {
    try {
      return context.read<StorageService?>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  AppPreferences? _readPrefs() {
    try {
      return context.read<AppPreferences?>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    _wasMine = _mine;
    NewsSpeech.instance.reading.addListener(_onReadingChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    NewsSpeech.instance.attachStorage(_readStorage());
    final prefs = _readPrefs();
    if (prefs != null) {
      NewsSpeech.instance.setTelevision(prefs.isTelevision);
    }
    final route = ModalRoute.of(context);
    if (route != _route && route is PageRoute<void>) {
      appRouteObserver.unsubscribe(this);
      _route = route;
      appRouteObserver.subscribe(this, route);
    }
  }

  bool get _mine => NewsSpeech.instance.reading.value == widget.storyKey;

  @override
  bool get wantKeepAlive => _mine;

  void _onReadingChanged() {
    final nowMine = _mine;
    if (_wasMine && !nowMine && _speedFocus.hasFocus) {
      // Speed button disappears when reading stops: keep focus on Read it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_readFocus.canRequestFocus) _readFocus.requestFocus();
      });
    }
    _wasMine = nowMine;
    updateKeepAlive();
  }

  @override
  void didPushNext() {
    if (_mine) unawaited(NewsSpeech.instance.stop('another page opened'));
  }

  @override
  void dispose() {
    NewsSpeech.instance.reading.removeListener(_onReadingChanged);
    appRouteObserver.unsubscribe(this);
    if (_mine) unawaited(NewsSpeech.instance.stop('left the page'));
    _ownReadFocus?.dispose();
    _ownSpeedFocus?.dispose();
    super.dispose();
  }

  Future<void> _pickSpeed() async {
    final current = NewsSpeech.instance.rate.value;
    final picked = await showGlassMenu<double>(
      context: context,
      builder: (dialogContext) => GlassMenuDialog(
        maxWidth: 340,
        title: Text(tr('Reading speed'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
        children: [
          for (final s in NewsSpeech.speeds)
            TvMenuTile(
              key: ValueKey('news-speed-$s'),
              autofocus: s == current,
              leading: Icon(
                s == current ? Icons.check_circle : Icons.circle_outlined,
                color: s == current
                    ? Theme.of(dialogContext).colorScheme.primary
                    : Colors.white54,
              ),
              title: NewsSpeech.speedLabel(s),
              trailing: const SizedBox.shrink(),
              onTap: () => Navigator.of(dialogContext).pop(s),
            ),
        ],
      ),
    );
    if (picked != null) {
      await NewsSpeech.instance.setRate(picked, storage: _readStorage());
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (!NewsSpeech.available) return const SizedBox.shrink();
    return ValueListenableBuilder<String?>(
      valueListenable: NewsSpeech.instance.reading,
      builder: (context, reading, _) {
        final on = reading == widget.storyKey;
        final button = ModeButton(
          key: const ValueKey('news-read-aloud'),
          label: on ? tr('Stop reading') : tr('Read it'),
          icon: on ? Icons.stop_circle_outlined : Icons.record_voice_over,
          selected: on,
          focusNode: _readFocus,
          onTap: () => unawaited(on
              ? NewsSpeech.instance.stop('Stop pressed')
              : NewsSpeech.instance.start(
                  widget.storyKey,
                  widget.text(),
                  lang: widget.lang,
                  title: widget.title,
                  stopLabel: tr('Stop'),
                  channelName: tr('News'),
                )),
        );
        if (!NewsSpeech.supportsSpeed) return button;
        return ValueListenableBuilder<double>(
          valueListenable: NewsSpeech.instance.rate,
          builder: (context, speed, _) => Row(
            children: [
              Expanded(child: button),
              if (on) ...[
                const SizedBox(width: 8),
                SizedBox(
                  width: 96,
                  child: ModeButton(
                    key: const ValueKey('news-read-speed'),
                    label: NewsSpeech.speedLabel(speed),
                    icon: Icons.speed,
                    selected: false,
                    focusNode: _speedFocus,
                    onTap: () => unawaited(_pickSpeed()),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
