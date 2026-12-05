// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../l10n/l10n.dart';
import '../../services/app_preferences.dart';
import '../../services/cloud_sync_service.dart' show describeSyncDevice;
import '../../services/music/music_player.dart';
import '../../services/music/ytm_account.dart';
import '../../services/music/ytm_client.dart';
import '../../services/music/ytm_link.dart';
import '../../widgets/top_notice_overlay.dart';
import 'music_google_sign_in.dart';
import 'music_widgets.dart';
import 'spotify_import_screen.dart';

/// Opens V-Musik settings (owner, 2026-12-05: "I also don't see the settings
/// for Musik"): the YouTube Music account, the merged bars (phones) and the
/// sound.
Future<void> openMusicSettings(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => const MusicSettingsScreen(),
        settings: const RouteSettings(name: 'music-settings')));

/// Signs this profile in to YouTube Music with Google's page on this device
/// (phones, computers, "Sign in on this TV"). The name, null when it didn't
/// happen; says why on screen through [onError].
Future<YtmSignIn?> signInToYouTubeMusicHere(BuildContext context,
    {required void Function(String why) onError}) async {
  final cookies = await MusicGoogleSignIn.open(context);
  if (cookies == null) return null;
  try {
    final signIn = await linkYouTubeMusic(cookies);
    if (signIn == null) onError(tr("Google didn't sign you in. Try again."));
    return signIn;
  } on MusicUnavailable {
    onError(musicUnavailableText());
    return null;
  }
}

class MusicSettingsScreen extends StatefulWidget {
  const MusicSettingsScreen({super.key});

  @override
  State<MusicSettingsScreen> createState() => _MusicSettingsScreenState();
}

class _MusicSettingsScreenState extends State<MusicSettingsScreen> {
  final _accounts = YtmAccounts.instance;
  final _player = MusicPlayer.instance;

  /// Use your phone: the server waiting for the phone, and its QR.
  YtmLinkServer? _server;
  String? _qr;
  bool _busy = false;
  String? _error;
  final _firstNode = FocusNode(debugLabel: 'music-settings-first');
  final _cancelNode = FocusNode(debugLabel: 'music-settings-cancel');

  /// "Sign in on this TV": the remote comes back to it from Google's page
  /// (apple session on 1198: nothing showed focus after Back).
  final _hereNode = FocusNode(debugLabel: 'music-settings-here');

  @override
  void initState() {
    super.initState();
    _accounts.addListener(_changed);
    _player.addListener(_changed);
    _player.restore();
    unawaited(_accounts.load());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tv) _firstNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _accounts.removeListener(_changed);
    _player.removeListener(_changed);
    unawaited(_server?.stop());
    _firstNode.dispose();
    _cancelNode.dispose();
    _hereNode.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  bool get _tv => context.read<AppPreferences?>()?.isTelevision ?? false;

  Future<void> _signInHere() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final signIn =
        await signInToYouTubeMusicHere(context, onError: (why) => _error = why);
    if (!mounted) return;
    setState(() => _busy = false);
    if (signIn != null) {
      _signedIn(signIn);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_tv) return;
        (_hereNode.context != null ? _hereNode : _firstNode).requestFocus();
      });
    }
  }

  void _signedIn(YtmSignIn signIn) {
    TopNotice.show(
        tr('Signed in as {name}.', {'name': signIn.name ?? 'YouTube Music'}));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tv) _firstNode.requestFocus();
    });
  }

  Future<void> _usePhone() async {
    setState(() => _error = null);
    final label = await describeSyncDevice();
    final server =
        YtmLinkServer(viewerId: _accounts.viewer(), tvName: label.name);
    final url = await server.start();
    if (!mounted) {
      unawaited(server.stop());
      return;
    }
    if (url == null) {
      setState(() => _error =
          tr("This device has no Wi-Fi address, so a phone can't reach it."));
      return;
    }
    setState(() {
      _server = server;
      _qr = url;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _cancelNode.requestFocus();
    });
    final signIn = await server.result;
    if (!mounted) return;
    setState(() {
      _server = null;
      _qr = null;
    });
    if (signIn != null) {
      _signedIn(signIn);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tv) _firstNode.requestFocus();
      });
    }
  }

  Future<void> _signOut() async {
    await _accounts.unlink();
    TopNotice.show(tr('Signed out of YouTube Music on this device.'));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _tv) _firstNode.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final tv = context.watch<AppPreferences?>()?.isTelevision ?? false;
    final phone = !tv && MediaQuery.sizeOf(context).width < 600;
    final accent = Theme.of(context).colorScheme.primary;
    return Scaffold(
      backgroundColor: MusicStyle.background,
      appBar: AppBar(
        backgroundColor: MusicStyle.background,
        foregroundColor: Colors.white,
        title: Text(tr('V-Musik settings')),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
            children: [
              _title(tr('YouTube Music account'), first: true),
              ..._account(tv: tv, accent: accent),
              // Everything V-Musik has lives here (owner, 2026-12-05:
              // "almost as if V-Musik is a standalone app within Vesper").
              _title(tr('Import')),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(MusicStyle.corner)),
                leading: const Icon(Icons.move_down, color: Colors.white70),
                title: Text(tr('Import from Spotify'),
                    style:
                        const TextStyle(color: Colors.white, fontSize: 16.5)),
                subtitle: Text(
                    tr(
                        'Your whole library, one playlist, or through YouTube Music'),
                    style:
                        const TextStyle(color: MusicStyle.muted, fontSize: 14)),
                trailing:
                    const Icon(Icons.chevron_right, color: Colors.white38),
                onTap: () => unawaited(openSpotifyImport(context)),
              ),
              if (AppPreferences.musicSupported) ...[
                _title(tr('Startup')),
                _switch(
                  title: tr('Open VesperTV on V-Musik'),
                  subtitle: tr(
                      'This device only (never synced). No channel plays at start.'),
                  value:
                      context.watch<AppPreferences?>()?.startSection == 'music',
                  onChanged: (on) => context
                      .read<AppPreferences?>()
                      ?.setStartSection(on ? 'music' : 'tv'),
                ),
              ],
              if (phone) ...[
                _title(tr('Look')),
                _switch(
                  title: tr('Merge the bars when scrolling'),
                  subtitle: tr(
                      'Like Square: scrolled down, the player and the tabs become one bar. Its Home button brings the tabs back; the top of the page shows both again.'),
                  value: _player.mergeBars,
                  onChanged: _player.setMergeBars,
                ),
              ],
              _title(tr('Sound')),
              _switch(
                title: tr('Same loudness for every song'),
                subtitle: tr("Turns loud songs down to YouTube Music's level."),
                value: _player.levelling,
                onChanged: (on) => unawaited(_player.setLevelling(on)),
              ),
              _switch(
                title: tr('Keep playing similar songs'),
                subtitle: tr(
                    'When an album or playlist ends, a radio of its last song carries on.'),
                value: _player.autoplay,
                onChanged: _player.setAutoplay,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _title(String text, {bool first = false}) => Padding(
        padding: EdgeInsets.fromLTRB(4, first ? 8 : 26, 4, 10),
        child: Text(text.toUpperCase(), style: MusicStyle.kicker),
      );

  Widget _switch({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    FocusNode? focusNode,
  }) =>
      SwitchListTile(
        focusNode: focusNode,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MusicStyle.corner)),
        title: Text(title,
            style: const TextStyle(color: Colors.white, fontSize: 16.5)),
        subtitle: Text(subtitle,
            style: const TextStyle(color: MusicStyle.muted, fontSize: 14)),
        value: value,
        onChanged: onChanged,
      );

  Widget _text(String text, {Color color = MusicStyle.muted}) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
        child: Text(text, style: TextStyle(color: color, fontSize: 15)),
      );

  List<Widget> _account({required bool tv, required Color accent}) {
    final qr = _qr;
    if (qr != null) {
      return [
        Center(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(MusicStyle.corner)),
            child: QrImageView(data: qr, size: 220),
          ),
        ),
        const SizedBox(height: 16),
        _text(
            tr('Scan this with an Android phone that has VesperTV, on the same Wi-Fi as this TV. Sign in to Google there: the sign-in comes straight here.'),
            color: Colors.white70),
        if (MusicGoogleSignIn.supported)
          _text(tr('On an iPhone, use Sign in on this TV.')),
        const Row(children: [
          SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            focusNode: _cancelNode,
            onPressed: () => unawaited(_server?.stop()),
            child: Text(tr('Cancel')),
          ),
        ),
      ];
    }
    final signIn = _accounts.current;
    final privacy = _text(tr(
        'The sign-in stays on this device, for this profile only. It never goes into sync, backups, Transfer or Send log, and never to VesperTV.'));
    if (signIn != null && !signIn.expired) {
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
          child: Row(children: [
            MusicArt(
                url: signIn.photo, size: 56, round: true, icon: Icons.person),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(signIn.name ?? 'YouTube Music',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w600)),
                  Text(signIn.handle ?? tr('Signed in to YouTube Music'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: MusicStyle.muted, fontSize: 14.5)),
                ],
              ),
            ),
          ]),
        ),
        _switch(
          focusNode: _firstNode,
          title: tr('Add songs played here to my YouTube history'),
          subtitle: tr(
              "YouTube Music's own Quick picks then learn from what you play in V-Musik."),
          value: signIn.history,
          onChanged: (on) => unawaited(_accounts.setHistory(on)),
        ),
        const SizedBox(height: 8),
        privacy,
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: OutlinedButton.icon(
              onPressed: () => unawaited(_signOut()),
              icon: const Icon(Icons.logout),
              label: Text(tr('Sign out')),
            ),
          ),
        ),
      ];
    }
    final phoneButton = tv || Platform.isLinux;
    final hereButton = MusicGoogleSignIn.supported;
    final buttons = <Widget>[
      if (phoneButton)
        FilledButton.icon(
          focusNode: _firstNode,
          onPressed: _busy ? null : () => unawaited(_usePhone()),
          icon: const Icon(Icons.qr_code),
          label: Text(tr('Use your phone')),
        ),
      if (hereButton)
        (phoneButton
            ? OutlinedButton.icon(
                focusNode: _hereNode,
                onPressed: _busy ? null : () => unawaited(_signInHere()),
                icon: const Icon(Icons.login),
                label: Text(tr('Sign in on this TV')),
              )
            : FilledButton.icon(
                focusNode: _firstNode,
                onPressed: _busy ? null : () => unawaited(_signInHere()),
                icon: const Icon(Icons.login),
                label: Text(tr('Sign in with Google')),
              )),
    ];
    return [
      if (signIn != null)
        _text(
            tr(
                'YouTube Music signed this device out. Sign in again to see your own music.'),
            color: const Color(0xFFF2C94C))
      else
        _text(
            tr('Optional: sign in to see your own Quick picks and mixes, liked songs, playlists, albums and artists from YouTube Music.'),
            color: Colors.white70),
      privacy,
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Wrap(spacing: 12, runSpacing: 10, children: buttons),
      ),
      if (_busy)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 14, 8, 0),
          child: Row(children: [
            const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Text(tr('Checking with YouTube Music…'),
                style: const TextStyle(color: MusicStyle.muted)),
          ]),
        ),
      if (_error case final error?)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 14, 8, 0),
          child: Text(error, style: TextStyle(color: accent, fontSize: 15)),
        ),
      if (signIn != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => unawaited(_signOut()),
              child: Text(tr('Sign out')),
            ),
          ),
        ),
    ];
  }
}

/// Phone: opened by a TV's "Use your phone" page. Signs in to Google here
/// and sends the sign-in to that TV over the Wi-Fi; this phone keeps
/// nothing.
Future<void> openMusicLinkForTv(NavigatorState navigator, YtmLinkCode code) =>
    navigator.push(MaterialPageRoute(
        builder: (_) => MusicLinkForTvScreen(code: code),
        settings: const RouteSettings(name: 'music-link-tv')));

class MusicLinkForTvScreen extends StatefulWidget {
  const MusicLinkForTvScreen({super.key, required this.code});

  final YtmLinkCode code;

  @override
  State<MusicLinkForTvScreen> createState() => _MusicLinkForTvScreenState();
}

class _MusicLinkForTvScreenState extends State<MusicLinkForTvScreen> {
  bool _busy = false;
  String? _done;
  String? _error;

  String get _tvName => widget.code.tvName;

  Future<void> _go() async {
    setState(() => _error = null);
    final cookies = await MusicGoogleSignIn.open(context);
    if (cookies == null || !mounted) return;
    setState(() => _busy = true);
    String? error;
    String? done;
    try {
      final name = await sendSignInToTv(widget.code, cookies);
      done = name.isEmpty ? 'YouTube Music' : name;
    } on YtmLinkRefused catch (e) {
      error = e.google
          ? tr("Google didn't sign you in. Try again.")
          : tr(
              "The TV didn't take it. Open Use your phone on the TV again and scan its new QR.");
    } catch (_) {
      error = tr("Couldn't reach {tv}. Is this phone on the same Wi-Fi?",
          {'tv': _tvName});
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _done = done;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final done = _done;
    return Scaffold(
      backgroundColor: MusicStyle.background,
      appBar: AppBar(
        backgroundColor: MusicStyle.background,
        foregroundColor: Colors.white,
        title: Text(tr('YouTube Music account')),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 40),
        children: [
          Icon(done == null ? Icons.tv : Icons.check_circle,
              size: 56, color: accent),
          const SizedBox(height: 16),
          Text(
              done == null
                  ? tr('Sign in to YouTube Music for {tv}', {'tv': _tvName})
                  : tr('Done: {name} is signed in on {tv}.',
                      {'name': done, 'tv': _tvName}),
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          if (done == null) ...[
            Text(
                tr('Your Google sign-in goes straight to the TV over your Wi-Fi. This phone keeps nothing.'),
                style: const TextStyle(color: MusicStyle.muted, fontSize: 16)),
            const SizedBox(height: 22),
            if (!MusicGoogleSignIn.supported)
              Text(tr("This device can't show Google's sign-in page."),
                  style: TextStyle(color: accent))
            else
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  autofocus: true,
                  onPressed: _busy ? null : () => unawaited(_go()),
                  icon: const Icon(Icons.login),
                  label: Text(tr('Sign in with Google')),
                ),
              ),
            if (_busy)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Row(children: [
                  const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 10),
                  Text(tr('Sending to {tv}…', {'tv': _tvName}),
                      style: const TextStyle(color: MusicStyle.muted)),
                ]),
              ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child:
                    Text(error, style: TextStyle(color: accent, fontSize: 15)),
              ),
          ] else
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                autofocus: true,
                onPressed: () => Navigator.of(context).pop(),
                child: Text(tr('Close')),
              ),
            ),
        ],
      ),
    );
  }
}
