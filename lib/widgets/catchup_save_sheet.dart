// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/epg_program.dart';
import '../models/playlist_profile.dart';
import '../models/stream_drm.dart';
import '../services/catchup_copy.dart';
import '../services/catchup_format.dart';
import '../services/catchup_save.dart';
import '../services/catchup_session.dart';
import '../services/device_memory_service.dart';
import '../services/epg_service.dart';
import '../services/playlist_manager.dart';
import '../services/recording_service.dart';
import '../services/storage_service.dart';
import '../utils/time_format.dart';
import 'download_sheet.dart';
import 'glass_menu.dart';
import 'hold_to_activate.dart';
import 'top_notice_overlay.dart';
import 'tv_menu_tile.dart';

/// Recording a past programme from its channel's catch-up (owner,
/// 2026-12-24): what the guide, the Channel schedule and a replay open.
/// `RecordingService.saveCatchup` does the work, where downloads work
/// (Android and Windows).

String _size(int bytes) => bytes >= 1024 * 1024 * 1024
    ? '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB'
    : '${(bytes / (1024 * 1024)).round()} MB';

/// A save the menus show for [programme]: on its way, saved or stopped. One
/// that came to nothing can be asked for again, so it doesn't count.
RecordingEntry? catchupSaveOf(Channel live, EpgProgram programme,
    [RecordingService? service]) {
  if (!RecordingService.catchupSupported) return null;
  final r = (service ?? RecordingService.instance).catchupFor(live, programme);
  if (r == null ||
      r.state == RecState.missed ||
      (r.state == RecState.failed && r.bytes == 0)) {
    return null;
  }
  return r;
}

/// Whether [programme] on [live] can be recorded from the catch-up, or was.
bool offersCatchupSave(Channel live, EpgProgram programme, DateTime now,
        [RecordingService? service]) =>
    RecordingService.catchupSupported &&
    (CatchupSavePlan.possible(live, programme, now) ||
        catchupSaveOf(live, programme, service) != null);

/// How far a save got, 0-100.
int catchupSavePercent(RecordingEntry r) {
  if (r.state == RecState.done) return 100;
  if (r.durationSec > 0 && r.savedSec > 0) {
    return (r.savedSec * 100 ~/ r.durationSec).clamp(0, 99);
  }
  final p = r.progress;
  return p == null ? 0 : (p * 100).floor().clamp(0, 99);
}

/// The save's state in a few words: its card in Recordings, the menus.
String catchupSaveStatus(RecordingEntry r, DateTime now) => switch (r.state) {
      RecState.recording => '${catchupSavePercent(r)}% · ${_size(r.bytes)}',
      RecState.queued => switch (r.note) {
          'connection' => tr('Waits for a free connection'),
          'tunnel' => tr('Waits for WireGuard'),
          _ => tr('Waiting its turn'),
        },
      RecState.scheduled ||
      RecState.waiting =>
        downloadStartLabel(r.startAt, now),
      RecState.done => [
          TimeFormat.day(r.gameStart),
          if (r.shortSec > 0)
            tr('{m} min missing', {'m': (r.shortSec / 60).ceil()})
          else
            _size(r.bytes),
        ].join(' · '),
      RecState.stopped =>
        tr('Stopped · {pct}', {'pct': '${catchupSavePercent(r)}%'}),
      RecState.interrupted =>
        tr('Interrupted · {pct}', {'pct': '${catchupSavePercent(r)}%'}),
      RecState.missed => tr('Missed'),
      RecState.failed => tr('Failed'),
      RecState.cancelled => '',
    };

/// Why it stopped, in the viewer's language; '' = nothing to say. The
/// recorder's own words are English, and the odd ones mean nothing to a
/// viewer.
String catchupSaveProblem(String error) {
  if (error.isEmpty) return '';
  const known = {
    CopyRefused.gone,
    CopyRefused.cantSave,
    'Recording size cap reached',
    'Storage almost full',
    'Not enough storage space',
    'Bigger than the space left for recordings',
  };
  if (known.contains(error)) return tr(error);
  final code = RegExp(r'\bHTTP (\d{3})\b').firstMatch(error)?.group(1);
  if (code != null) {
    return tr(
        'The provider refused the recording (HTTP {code})', {'code': code});
  }
  return tr('The connection was cut.');
}

PlaylistProfile? _profileOf(BuildContext context, Channel live) {
  try {
    return context
        .read<PlaylistManager>()
        .profiles
        .where((p) => p.id == live.playlistId)
        .firstOrNull;
  } on ProviderNotFoundException {
    return null;
  }
}

/// Record this show, for a past programme: asks first (what it costs, now
/// or tonight), or opens the menu of the one already there. [inPlayer]: a
/// full-screen player is open, so nothing here plays (OK on the programme
/// plays it there).
Future<void> openCatchupSave(
  BuildContext context,
  Channel live,
  EpgProgram programme, {
  RecordingService? service,
  bool inPlayer = false,
}) async {
  if (!RecordingService.catchupSupported) return;
  final rs = service ?? RecordingService.instance;
  // The replay's own choice (.ts or .m3u8), as the players learned it.
  final ext = CatchupFormat(context.read<StorageService>()).extFor(live);
  final profile = _profileOf(context, live);
  await rs.init();
  if (!context.mounted) return;
  final before = catchupSaveOf(live, programme, rs);
  if (before != null) {
    return catchupSaveMenu(context, before, service: rs, inPlayer: inPlayer);
  }
  CatchupSavePlan? planAt(DateTime now) => CatchupSavePlan.of(
        live,
        programme,
        profile,
        now: now,
        ext: ext,
        before: rs.settings.minutesBefore,
        after: rs.settings.minutesAfter,
      );
  final plan = planAt(DateTime.now());
  if (plan == null) {
    TopNotice.show(tr(StreamDrm.of(live.httpHeaders) != null
        ? CopyRefused.cantSave
        : CopyRefused.gone));
    return;
  }
  final vol = await rs.currentVolume();
  final room = await rs.hasRoom();
  if (!context.mounted) return;
  if (!room) {
    TopNotice.show(tr('Not enough free space to record'));
    return;
  }
  final connections = profile?.maxConnections ?? 1;
  final at = await showGlassMenu<DateTime>(
    context: context,
    builder: (_) => SwallowHeldActivate(
        child: _CatchupSaveSheet(
      plan: plan,
      volume: vol,
      service: rs,
      busy: (rs.streamsInUse[live.playlistId] ?? 0) >=
          (connections < 1 ? 1 : connections),
    )),
  );
  if (at == null) return;
  final now = DateTime.now();
  final later = at.isAfter(now.add(const Duration(minutes: 1)));
  try {
    // The sheet can have been open a while: what is in the archive now.
    await rs.saveCatchup(planAt(now) ?? plan,
        at: later ? at : null, maxConnections: connections);
  } on StateError {
    TopNotice.show(tr('Not enough free space to record'));
    return;
  }
  await rs.askNotifications();
  final name = _nameOf(live, programme);
  TopNotice.show(
      // The computer's tab is Downloads.
      RecordingService.supported
          ? (later
              ? tr('{title} is set for {when}. It shows in Recordings.',
                  {'title': name, 'when': downloadStartLabel(at, now)})
              : tr('Saving {title} from the catch-up. It shows in Recordings.',
                  {'title': name}))
          : (later
              ? tr('{title} is set for {when}. It shows in Downloads.',
                  {'title': name, 'when': downloadStartLabel(at, now)})
              : tr('Saving {title} from the catch-up. It shows in Downloads.',
                  {'title': name})),
      icon: Icons.radio_button_checked);
}

/// Record during a replay: the show at [at] (the hour, when the guide has
/// none). One still on can't be saved yet.
Future<void> openReplaySave(
    BuildContext context, Channel live, DateTime at) async {
  final show = replayedShow(context.read<EpgService>(), live, at);
  if (show.stop.isAfter(DateTime.now())) {
    TopNotice.show(
        tr('This show is still on. It can be recorded once it has ended.'));
    return;
  }
  await openCatchupSave(context, live, show, inPlayer: true);
}

/// What a replay of [live] shows at [at].
EpgProgram replayedShow(EpgService epg, Channel live, DateTime at) {
  final listed = CatchupSession.programmeAt(epg.getPrograms(live.epgId), at);
  if (listed != null) return listed;
  final t = at.toLocal();
  final hour = DateTime(t.year, t.month, t.day, t.hour);
  final now = DateTime.now();
  final end = hour.add(const Duration(hours: 1));
  return EpgProgram(
      channelId: live.epgId,
      title: '',
      start: hour,
      stop: end.isAfter(now) ? now : end);
}

String _nameOf(Channel live, EpgProgram p) =>
    p.title.trim().isEmpty ? live.name : p.title.trim();

class _CatchupSaveSheet extends StatefulWidget {
  const _CatchupSaveSheet({
    required this.plan,
    required this.volume,
    required this.service,
    required this.busy,
  });

  final CatchupSavePlan plan;
  final RecordingVolume? volume;
  final RecordingService service;

  /// The playlist's connections are all in use on this device.
  final bool busy;

  @override
  State<_CatchupSaveSheet> createState() => _CatchupSaveSheetState();
}

class _CatchupSaveSheetState extends State<_CatchupSaveSheet> {
  late int _at;
  bool _later = false;

  /// The latest start that still leaves it an hour in the archive.
  DateTime get _last =>
      widget.plan.leaves.toLocal().subtract(const Duration(hours: 1));

  DateTime _startOf(int at) => RecordingService.nextStart(at, DateTime.now());

  @override
  void initState() {
    super.initState();
    _at = widget.service.settings.downloadAt;
    // The time it usually downloads at, else the nearest before it that is
    // still in the archive.
    _later = _shift(0);
  }

  /// Moves the start by [step] half hours, past the times it is no longer
  /// in the archive; false when there is none.
  bool _shift(int step) {
    var at = (_at + step * 30) % (24 * 60);
    for (var i = 0; i < 48; i++) {
      if (_startOf(at).isBefore(_last)) {
        _at = at;
        return true;
      }
      at = (at + (step > 0 ? 30 : -30)) % (24 * 60);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    final p = plan.programme;
    final now = DateTime.now();
    final vol = widget.volume;
    final device = RecordingService.supported
        ? tr('This device')
        : '${tr('This computer')} (${vol?.path ?? ''})';
    final where = vol == null
        ? device
        : vol.network
            ? tr('Network folder')
            : vol.removable
                ? tr('USB drive / SD card')
                : device;
    final free = vol != null && vol.free >= 0
        ? tr('{free} free', {'free': _size(vol.free)})
        : null;
    final television = DeviceTypeService.television;
    final start = p.start.toLocal(), stop = p.stop.toLocal();
    final from = plan.from.toLocal(), until = plan.until.toLocal();
    // Settings > Recording's Start early / Keep recording.
    final extra = start.difference(from).inMinutes > 0 ||
        until.difference(stop).inMinutes > 0;
    return GlassMenuDialog(
      title: Text(tr('Record this show'),
          maxLines: 1, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_nameOf(plan.live, p),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                      '${plan.live.name} · ${TimeFormat.dayTime(start)} - '
                      '${TimeFormat.hm.format(stop)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(fontSize: 13, color: Colors.white70)),
                  const SizedBox(height: 8),
                  Text(tr('It is saved from the channel\'s catch-up over one connection to your provider. On an account with only one, it waits while you watch and carries on after.'),
                      style: const TextStyle(
                          fontSize: 13.5, height: 1.35, color: Colors.white70)),
                  if (plan.startGone) ...[
                    const SizedBox(height: 6),
                    Text(
                        tr('The beginning already left the catch-up: the recording starts at {time}.',
                            {'time': TimeFormat.hm.format(plan.from.toLocal())}),
                        style: const TextStyle(
                            fontSize: 13.5, color: Colors.amberAccent)),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    [
                      if (extra)
                        tr('With the extra minutes: {from} - {to}', {
                          'from': TimeFormat.hm.format(from),
                          'to': TimeFormat.hm.format(until),
                        }),
                      tr('In the catch-up until {when}',
                          {'when': TimeFormat.dayTime(plan.leaves.toLocal())}),
                      tr('Saves to {where}', {'where': where}) +
                          (free == null ? '' : ' ($free)'),
                    ].join('\n'),
                    style: const TextStyle(fontSize: 12, color: Colors.white54),
                  ),
                ],
              ),
            ),
            TvMenuTile(
              autofocus: true,
              icon: Icons.radio_button_checked,
              title: tr('Record now'),
              subtitle: widget.busy ? tr('Waits for a free connection') : null,
              onTap: () => Navigator.of(context).pop(DateTime.now()),
            ),
            if (_later)
              CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                      setState(() => _shift(-1)),
                  const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                      setState(() => _shift(1)),
                },
                child: TvMenuTile(
                  icon: Icons.nightlight_round,
                  title: downloadStartLabel(_startOf(_at), now),
                  subtitle: [
                    television
                        ? changeTimeHint()
                        : tr('Tap the arrows to change the time'),
                    // A computer has no background service: the app runs it.
                    if (!RecordingService.supported)
                      tr('VesperTV has to be open then (minimized is fine).'),
                  ].join('\n'),
                  trailing: television
                      ? changeTimeArrows
                      : Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                              icon: const Icon(Icons.chevron_left),
                              onPressed: () => setState(() => _shift(-1))),
                          IconButton(
                              icon: const Icon(Icons.chevron_right),
                              onPressed: () => setState(() => _shift(1))),
                        ]),
                  onTap: () => Navigator.of(context).pop(_startOf(_at)),
                ),
              ),
            TvMenuTile(
              icon: Icons.close,
              title: tr('Cancel'),
              onTap: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}

/// The menu of a programme saved from catch-up, whatever its state (its
/// card in Recordings, the guide, the Channel schedule): Play, Save the
/// rest, Record now, Stop, Delete.
Future<void> catchupSaveMenu(BuildContext context, RecordingEntry r,
    {RecordingService? service, bool inPlayer = false}) async {
  final rs = service ?? RecordingService.instance;
  final now = DateTime.now();
  final active = r.state == RecState.recording || r.state == RecState.queued;
  final waiting = r.state == RecState.scheduled || r.state == RecState.waiting;
  final done = r.state == RecState.done;
  // Out of the catch-up: nothing more comes.
  final rest = r.canSaveRest && r.endAt.isAfter(now);
  // One that only waits for the archive to have its end isn't hurried.
  final hurry =
      waiting && r.startAt.isAfter(now.add(const Duration(minutes: 10)));
  final playable = r.playable && !inPlayer;
  if (inPlayer && !active && !waiting && !rest) {
    // Only Delete would be left, one press away.
    TopNotice.show(RecordingService.supported
        ? tr('Already recorded. It shows in Recordings.')
        : tr('Already recorded. It shows in Downloads.'));
    return;
  }
  final problem = catchupSaveProblem(r.error);
  final note = [
    if (done && r.shortSec > 0)
      tr('{m} min are missing: the catch-up did not have them.',
          {'m': (r.shortSec / 60).ceil()}),
    if (!active && problem.isNotEmpty) problem,
  ].join('\n');
  final action = await showGlassMenu<String>(
    context: context,
    builder: (context) => SwallowHeldActivate(
      child: GlassMenuDialog(
        title: Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                    [
                      '${r.channelName} · ${TimeFormat.dayTime(r.gameStart)}',
                      catchupSaveStatus(r, now),
                      if (note.isNotEmpty) note,
                    ].join('\n'),
                    style:
                        const TextStyle(fontSize: 13, color: Colors.white70)),
              ),
            ),
            if (playable)
              TvMenuTile(
                autofocus: true,
                icon: Icons.play_arrow,
                title: tr('Play'),
                subtitle:
                    done ? _size(r.bytes) : tr('What has been recorded so far'),
                onTap: () => Navigator.of(context).pop('play'),
              ),
            if (rest)
              TvMenuTile(
                autofocus: !playable,
                icon: Icons.radio_button_checked,
                title: tr('Save the rest'),
                subtitle: tr('In the catch-up until {when}',
                    {'when': TimeFormat.dayTime(r.endAt)}),
                onTap: () => Navigator.of(context).pop('rest'),
              ),
            if (hurry)
              TvMenuTile(
                autofocus: !playable,
                icon: Icons.radio_button_checked,
                title: tr('Record now'),
                subtitle: tr('Instead of {time}',
                    {'time': TimeFormat.hm.format(r.startAt)}),
                onTap: () => Navigator.of(context).pop('rest'),
              ),
            if (active || waiting)
              TvMenuTile(
                autofocus: !playable && !hurry,
                icon: waiting ? Icons.event_busy : Icons.stop_circle_outlined,
                title: waiting ? tr('Cancel recording') : tr('Stop recording'),
                subtitle: active ? tr('Keeps what has been recorded') : null,
                onTap: () => Navigator.of(context).pop('stop'),
              ),
            if (!active && !waiting)
              TvMenuTile(
                autofocus: !playable && !rest,
                icon: Icons.delete_outline,
                title: tr('Delete recording'),
                subtitle: r.bytes > 0
                    ? tr('Frees {size}', {'size': _size(r.bytes)})
                    : tr('Removes it from the list'),
                onTap: () => Navigator.of(context).pop('delete'),
              ),
          ]),
        ),
      ),
    ),
  );
  if (!context.mounted) return;
  switch (action) {
    case 'play':
      await playDownload(context, r);
    case 'rest':
      await rs.resumeDownload(r);
    case 'stop':
      await rs.stop(r);
    case 'delete':
      await rs.delete(r);
  }
}
