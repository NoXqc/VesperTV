// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' as hash;
import 'package:flutter/foundation.dart';

import '../../l10n/l10n.dart';
import '../cloud_sync_service.dart';
import '../play_on_tv/play_on_tv_protocol.dart';
import '../remote_assist/assist_host.dart';
import '../storage_service.dart';

/// A mother ship someone at this TV said yes to.
class ManagerAllowed {
  const ManagerAllowed(
      {required this.slot, required this.name, required this.tokenHash});

  final String slot, name;

  /// Of the token it was given: this TV never keeps the token itself.
  final String tokenHash;

  static String hashOf(String token) =>
      hash.sha256.convert(utf8.encode(token)).toString();

  Map<String, Object?> toJson() => {'s': slot, 'n': name, 'h': tokenHash};

  static List<ManagerAllowed> listFrom(String? raw) {
    try {
      final list = jsonDecode(raw ?? '');
      return [
        if (list is List)
          for (final e in list)
            if (e is Map && e['s'] is String && e['h'] is String)
              ManagerAllowed(
                  slot: e['s'] as String,
                  name: e['n'] is String ? e['n'] as String : '',
                  tokenHash: e['h'] as String)
      ];
    } catch (_) {
      return [];
    }
  }
}

/// The TV's side of Manage > See and control: the sync's mother ship asks
/// through the household's sync, someone here says yes once, and a Remote
/// assistance session opens that only it can join
/// (dev-notes/manage-device.md).
///
/// Every rule holds on this TV, whatever the message says: only the device
/// the sync names as the mother ship; the first time only after a yes on
/// this screen; later only with the token that yes gave it.
class ManageHost {
  ManageHost({
    required this.storage,
    required this.sync,
    required this.ask,
    AssistHost? assist,
  }) : assist = assist ?? AssistHost.instance;

  final StorageService storage;
  final CloudSyncService sync;
  final AssistHost assist;

  /// "Let {name} manage this TV?" on screen; null = no answer. Itself null
  /// while nothing can be asked (Who's watching?).
  final Future<bool?> Function(String name)? Function() ask;

  /// Someone here said no: not asked again for ten minutes.
  static DateTime? _saidNo;

  static List<ManagerAllowed> allowed(StorageService storage) =>
      ManagerAllowed.listFrom(storage.getManageAllowed());

  /// No mother ship manages this TV any more: each asks again.
  static Future<void> forget(StorageService storage) async {
    await storage.setManageAllowed(null);
    _saidNo = null;
    debugPrint('Manage: permissions forgotten');
  }

  @visibleForTesting
  static void debugReset() => _saidNo = null;

  Future<PlayOnTvAnswer> handle(PlayOnTvMessage message) async {
    final ref = message.item.manage;
    if (ref == null || !AssistHost.supported) {
      return const PlayOnTvAnswer(PlayOnTvResult.failed);
    }
    if (sync.mothership?.slot != ref.slot) {
      // Made the mother ship a moment ago: the sync may not have told this
      // TV yet.
      await sync
          .syncNow()
          .timeout(const Duration(seconds: 10), onTimeout: () => 0);
    }
    if (sync.mothership?.slot != ref.slot) {
      debugPrint('Manage: asked by a device that is not the mother ship');
      return const PlayOnTvAnswer(PlayOnTvResult.notmothership);
    }
    final known = _knows(ref);
    final question = ask();
    if (!known) {
      final no = _saidNo;
      if (no != null && DateTime.now().difference(no).inMinutes < 10) {
        return const PlayOnTvAnswer(PlayOnTvResult.refused);
      }
      if (question == null) {
        return const PlayOnTvAnswer(PlayOnTvResult.notready);
      }
    }
    final name = _nameOf(ref.slot, message.fromName);
    final opened = await assist.startManaged(AssistManagedRequest(
      name: name,
      helperKey: ref.publicKey,
      ask: known
          ? null
          : () async {
              final yes = await question!(name);
              if (yes == false) _saidNo = DateTime.now();
              return yes;
            },
      grant: known ? null : () => _allow(ref.slot, name),
    ));
    if (opened == null) return const PlayOnTvAnswer(PlayOnTvResult.busy);
    debugPrint('Manage: session open for the mother ship'
        '${known ? '' : ', someone here is asked first'}');
    return PlayOnTvAnswer(PlayOnTvResult.session,
        code: opened.code, publicKey: opened.publicKey, asks: !known);
  }

  bool _knows(PlayOnTvManageRef ref) {
    final token = ref.token;
    if (token == null || token.isEmpty) return false;
    final h = ManagerAllowed.hashOf(token);
    return allowed(storage).any((a) => a.slot == ref.slot && a.tokenHash == h);
  }

  String _nameOf(String slot, String sent) {
    final name = sync.choiceOf(slot).name;
    if (name.isNotEmpty) return name;
    return sent.isEmpty ? tr('The mother ship') : sent;
  }

  Future<String> _allow(String slot, String name) async {
    final token = randomPlayOnTvId(32);
    final list = [
      for (final a in allowed(storage))
        if (a.slot != slot) a,
      ManagerAllowed(
          slot: slot, name: name, tokenHash: ManagerAllowed.hashOf(token)),
    ];
    while (list.length > 5) {
      list.removeAt(0);
    }
    await storage
        .setManageAllowed(jsonEncode([for (final a in list) a.toJson()]));
    debugPrint('Manage: the mother ship may manage this TV from now on');
    return token;
  }
}
