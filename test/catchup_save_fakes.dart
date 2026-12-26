// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:nox_iptv/models/catchup.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/services/catchup_save.dart';
import 'package:nox_iptv/services/recording_service.dart';

/// The recorder without files or a native side: what the screens ask of it.
class FakeRecordings extends RecordingService {
  FakeRecordings() : super.forTesting(Directory.systemTemp);

  final list = <RecordingEntry>[];
  final saved = <(CatchupSavePlan, DateTime?, int)>[];
  final did = <String>[];
  bool room = true;
  Map<String, int> streams = {};

  @override
  List<RecordingEntry> get items => list;
  @override
  Future<void> init() async {}
  @override
  Future<void> refreshStatus() async {}
  @override
  Future<bool> hasRoom() async => room;
  @override
  Map<String, int> get streamsInUse => streams;
  @override
  Future<void> askNotifications() async {}
  @override
  Future<RecordingVolume?> currentVolume() async => const RecordingVolume(
      path: '/rec', free: 40 << 30, total: 64 << 30, removable: false);
  @override
  RecordingEntry? catchupFor(Channel channel, EpgProgram programme) => list
      .where((r) =>
          r.isCatchup &&
          r.channelId == channel.id &&
          r.gameStart.isAtSameMomentAs(programme.start))
      .firstOrNull;
  @override
  Future<RecordingEntry> saveCatchup(CatchupSavePlan plan,
      {DateTime? at, int maxConnections = 1}) async {
    saved.add((plan, at, maxConnections));
    return entry(plan.programme.start, state: RecState.queued);
  }

  @override
  Future<void> resumeDownload(RecordingEntry r, {DateTime? at}) async =>
      did.add('resume');
  @override
  Future<void> stop(RecordingEntry r) async => did.add('stop');
  @override
  Future<void> delete(RecordingEntry r) async => did.add('delete');
}

Channel live({int days = 2, Map<String, String> headers = const {}}) => Channel(
      id: 'p1::espn',
      rawId: 'espn',
      playlistId: 'p1',
      name: 'ESPN',
      group: 'Sports',
      url: 'http://tv.example:8080/live/user/pass/7.ts',
      streamId: '7',
      catchupDays: days,
      catchupKind: CatchupKind.xc,
      httpHeaders: headers,
    );

/// A one hour show that ended [ago].
EpgProgram show({Duration ago = const Duration(hours: 3)}) {
  final stop = DateTime.now().subtract(ago);
  return EpgProgram(
      channelId: 'espn',
      title: 'The Game',
      start: stop.subtract(const Duration(hours: 1)),
      stop: stop);
}

RecordingEntry entry(DateTime start,
        {RecState state = RecState.done,
        String kind = 'catchup',
        int bytes = 0,
        int savedSec = 0,
        int shortSec = 0,
        String note = '',
        String error = '',
        DateTime? startAt,
        DateTime? endAt}) =>
    RecordingEntry(
      id: 'cu1',
      title: 'The Game',
      league: 'ESPN',
      gameKey: '',
      leagueId: '',
      gameStart: start,
      startAt: startAt ?? DateTime.now().subtract(const Duration(minutes: 5)),
      endAt: endAt ?? DateTime.now().add(const Duration(days: 1)),
      channelId: 'p1::espn',
      channelName: 'ESPN',
      playlistId: 'p1',
      url: 'http://tv.example/x.ts',
      path: '/rec/the_game.ts',
      program: 'The Game',
      kind: kind,
      state: state,
      bytes: bytes,
      savedSec: savedSec,
      shortSec: shortSec,
      durationSec: 3600,
      note: note,
      error: error,
    );
