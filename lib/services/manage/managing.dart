// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import '../../l10n/l10n.dart';
import '../../widgets/top_notice_overlay.dart';
import '../cloud_sync_service.dart';
import '../play_on_tv/play_on_tv_protocol.dart' show PlayOnTvResult;
import '../playlist_manager.dart';
import '../storage_service.dart';
import '../viewer_profile_service.dart';

/// One profile being managed: for another device of the sync, or wherever
/// it shows.
class ManagedProfile {
  const ManagedProfile(
      {required this.viewerId,
      required this.name,
      required this.devices,
      required this.back,
      this.everywhere = false});

  final String viewerId;

  final String name;

  /// The devices it is managed for: each one's place on the sync and its
  /// name ("Mom's TV"). Empty: not known (no answer from the sync).
  final Map<String, String> devices;

  /// Opened as a profile (Sync > Profiles), not as one device's.
  final bool everywhere;

  String get device => devices.values.join(', ');

  /// The profile this device goes back to.
  final String back;
}

/// **Manage** a profile of another device from here (owner, 2026-12-25: "my
/// mom is in my Sync and I want to edit her playlist or adjust their
/// settings"): this device opens that profile, every page edits it, and the
/// sync carries the changes there. dev-notes/manage-device.md.
///
/// While it lasts nothing plays here ([on] is checked by both players,
/// V-Musik and the history writers), so none of it lands in that person's
/// Continue Watching. It ends with Done, another profile picked, or the
/// app's next start ([restoreAtStart]).
class Managing extends ChangeNotifier {
  Managing._();
  static final instance = Managing._();

  ManagedProfile? _now;
  ManagedProfile? get now => _now;

  /// A profile is being managed here.
  static bool get on => instance._now != null;

  StorageService? _storage;
  CloudSyncService? _sync;
  PlaylistManager? _playlist;
  ViewerProfileService? _viewers;
  Future<Map<String, PlayOnTvResult>> Function(Set<String> slots)? _nudge;
  bool _switching = false;

  /// Away long enough for a locked profile to ask its PIN again
  /// (main.dart's relock): Done asks it too.
  bool backNeedsPin = false;

  /// Before the services load: a start always opens this device's own
  /// profile (VesperTV was closed or killed while managing).
  static Future<void> restoreAtStart(StorageService storage) async {
    final raw = storage.getManaging();
    if (raw == null) return;
    try {
      final m = jsonDecode(raw);
      if (m is Map &&
          m['b'] is String &&
          storage.getActiveViewerId() == m['v']) {
        await storage.setActiveViewerId(m['b'] as String);
        debugPrint('Managing: ended by the restart, back to the own profile');
      }
    } catch (_) {}
    await storage.setManaging(null);
  }

  void attach(
      {required StorageService storage,
      required CloudSyncService sync,
      required PlaylistManager playlist,
      required ViewerProfileService viewers,
      Future<Map<String, PlayOnTvResult>> Function(Set<String> slots)? nudge}) {
    _viewers?.removeListener(_viewerChanged);
    _storage = storage;
    _sync = sync;
    _playlist = playlist;
    _nudge = nudge;
    _viewers = viewers..addListener(_viewerChanged);
  }

  /// Another profile was picked here (Home's cards, Vesper): it's over.
  void _viewerChanged() {
    final now = _now, viewers = _viewers;
    if (now == null || viewers == null || _switching) return;
    if (viewers.active.id != now.viewerId) _clear('another profile opened');
  }

  void _clear(String why) {
    if (_now == null) return;
    _now = null;
    backNeedsPin = false;
    _sync?.onSent = null;
    debugPrint('Managing: over ($why)');
    unawaited(_storage?.setManaging(null));
    notifyListeners();
  }

  /// Opens [viewerId]'s profile here for [devices]. The sync runs first, so
  /// what that person changed on their own device is here before anything is
  /// edited. False: a PIN wasn't given. [unlocked]: it just was.
  Future<bool> start(BuildContext context,
      {required String viewerId,
      required Map<String, String> devices,
      bool everywhere = false,
      bool unlocked = false}) async {
    final storage = _storage, sync = _sync, viewers = _viewers;
    if (storage == null || sync == null || viewers == null || _now != null) {
      return false;
    }
    final back = storage.getActiveViewerId();
    final target = viewers.profiles.where((p) => p.id == viewerId).firstOrNull;
    if (target == null || back == viewerId) return false;
    await sync.freshenProfile(viewerId).timeout(const Duration(seconds: 12),
        onTimeout: () => debugPrint('Managing: the sync is slow, going on'));
    if (!context.mounted) return false;
    _switching = true;
    // Set first: the new home builds behind this page and must not start
    // that profile's last channel.
    _now = ManagedProfile(
        viewerId: viewerId,
        name: target.displayName,
        devices: devices,
        everywhere: everywhere,
        back: back);
    try {
      await storage.setManaging(jsonEncode({'v': viewerId, 'b': back}));
      if (!context.mounted ||
          !await viewers.switchTo(context, viewerId, unlocked: unlocked)) {
        _clear('not opened');
        return false;
      }
    } finally {
      _switching = false;
    }
    // Each change goes up within seconds, and their devices take it then.
    sync.onSent = _tell;
    debugPrint('Managing: a profile is open here for ${devices.length} other '
        'device(s)');
    notifyListeners();
    // A playlist only that person uses isn't loaded on this device.
    unawaited(_playlist?.profilesHereChanged());
    return true;
  }

  /// Done: back to this device's own profile, and the changes go out.
  /// False: its PIN wasn't given, nothing changed.
  Future<bool> finish(BuildContext context) async {
    final now = _now, sync = _sync, viewers = _viewers;
    if (now == null || sync == null || viewers == null) return true;
    if (_switching) return false;
    _switching = true;
    try {
      final back = viewers.profiles.any((p) => p.id == now.back)
          ? now.back
          : viewers.profiles.first.id;
      if (!await viewers.switchTo(context, back,
          unlocked: !backNeedsPin && back == now.back)) {
        return false;
      }
    } finally {
      _switching = false;
    }
    _clear('done');
    unawaited(_send(sync, now));
    return true;
  }

  bool _telling = false;

  /// Something went up while managing: their devices sync now.
  void _tell() {
    final now = _now, nudge = _nudge;
    if (now == null || nudge == null || _telling || now.devices.isEmpty) return;
    _telling = true;
    unawaited(nudge(now.devices.keys.toSet()).whenComplete(() {
      _telling = false;
    }));
  }

  Future<void> _send(CloudSyncService sync, ManagedProfile was) async {
    await sync.noteManaged(was.devices.keys);
    if (!await sync.syncFresh() ||
        sync.profileSyncError(was.viewerId) != null) {
      TopNotice.show(
          tr("Not sent yet: the sync didn't answer. It goes out by itself later."),
          duration: const Duration(seconds: 8));
      return;
    }
    // A TV with VesperTV open answers once it has them.
    final answers = await _nudge?.call(was.devices.keys.toSet()).timeout(
            const Duration(seconds: 40),
            onTimeout: () => const <String, PlayOnTvResult>{}) ??
        const <String, PlayOnTvResult>{};
    TopNotice.show(sentText(was, answers),
        duration: const Duration(seconds: 8));
  }

  /// What Done says: who has the changes now, and when the others do.
  @visibleForTesting
  static String sentText(
      ManagedProfile was, Map<String, PlayOnTvResult> answers) {
    if (was.devices.isEmpty) {
      return tr(
          'Sent. Every device that shows {name} gets it within a few minutes.',
          {'name': was.name});
    }
    final here = <String>[], closed = <String>[], others = <String>[];
    var later = false;
    for (final d in was.devices.entries) {
      switch (answers[d.key]) {
        case PlayOnTvResult.synced:
          here.add(d.value);
        case PlayOnTvResult.syncedlater:
          here.add(d.value);
          later = true;
        case PlayOnTvResult.offline:
          closed.add(d.value);
        default:
          others.add(d.value);
      }
    }
    return [
      if (here.isNotEmpty)
        tr('Already on {devices}.', {'devices': here.join(', ')}),
      if (later) tr('Some of it shows once VesperTV starts again there.'),
      if (closed.isNotEmpty)
        tr('{devices}: when VesperTV opens there.',
            {'devices': closed.join(', ')}),
      if (others.isNotEmpty)
        tr('{devices}: within a few minutes.', {'devices': others.join(', ')}),
    ].join(' ');
  }

  DateTime? _toldAt;

  /// True (with a short message) when a play must not start here now.
  static bool blocksPlay() {
    final now = instance._now;
    if (now == null) return false;
    final at = DateTime.now();
    final last = instance._toldAt;
    if (last == null || at.difference(last).inSeconds >= 8) {
      instance._toldAt = at;
      TopNotice.show(playText);
    }
    debugPrint('Managing: play refused');
    return true;
  }

  static String get playText => tr(
      'Nothing plays while you manage {name}, so their watch history stays theirs. Press Done first.',
      {'name': instance._now?.name ?? ''});

  @visibleForTesting
  void debugSet(ManagedProfile? now) {
    _now = now;
    _telling = false;
    backNeedsPin = false;
    _toldAt = null;
    notifyListeners();
  }
}
