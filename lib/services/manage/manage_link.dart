// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../play_on_tv/play_on_tv_protocol.dart';
import '../play_on_tv/play_on_tv_sender.dart';
import '../remote_assist/assist_helper.dart';
import '../storage_service.dart';

/// The mother ship's side of Manage > See and control: asks the TV at
/// [slot] through the sync, and keeps the permission it gives
/// (services/manage/manage_host.dart is the TV's side).
class ManageLink {
  ManageLink(
      {required this.storage,
      required this.sender,
      required this.ownSlot,
      required this.slot});

  final StorageService storage;
  final PlayOnTvSender sender;

  /// This device's place on the sync (it must be the mother ship).
  final String ownSlot;

  /// The TV's place.
  final String slot;

  static Map<String, String> _tokens(StorageService storage) {
    try {
      final m = jsonDecode(storage.getManageTokens() ?? '');
      return {
        if (m is Map)
          for (final e in m.entries)
            if (e.key is String && e.value is String)
              e.key as String: e.value as String
      };
    } catch (_) {
      return {};
    }
  }

  /// [AssistHelperSession.connect]'s invite.
  Future<AssistInvite> invite(List<int> publicKey) async {
    final answer = await sender.askManage(
        slot,
        PlayOnTvManageRef(
            slot: ownSlot,
            publicKey: publicKey,
            token: _tokens(storage)[slot]));
    final code = answer.code, key = answer.publicKey;
    if (answer.result == PlayOnTvResult.session &&
        code != null &&
        key != null &&
        key.length == 32) {
      return AssistInvite(code: code, hostKey: key, asks: answer.asks);
    }
    return AssistInvite.no(switch (answer.result) {
      PlayOnTvResult.offline => AssistEndReason.notOpen,
      PlayOnTvResult.update => AssistEndReason.cannot,
      PlayOnTvResult.notmothership => AssistEndReason.notMothership,
      PlayOnTvResult.notready => AssistEndReason.notReady,
      PlayOnTvResult.refused => AssistEndReason.denied,
      PlayOnTvResult.busy => AssistEndReason.busy,
      _ => AssistEndReason.unreachable,
    });
  }

  /// The TV's permission for the next times.
  void keep(String token) {
    unawaited(storage
        .setManageTokens(jsonEncode({..._tokens(storage), slot: token})));
    debugPrint('Manage: the TV said yes, kept for the next times');
  }
}
