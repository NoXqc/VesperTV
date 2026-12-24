// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../../l10n/l10n.dart';
import '../../../../models/viewer_profile.dart';
import '../../../../services/app_preferences.dart';
import '../../../../services/cloud_sync.dart' show SyncDeviceSlot;
import '../../../../services/cloud_sync_service.dart';
import '../../../../services/orbit_move.dart';
import '../../../../services/parental_pin.dart';
import '../../../../services/playback_service.dart';
import '../../../../services/playlist_manager.dart';
import '../../../../services/sync_map.dart';
import '../../../../services/sync_map_cursor.dart';
import '../../../../services/viewer_profile_service.dart';
import '../../../../utils/focus_look.dart';
import '../../../../utils/tv_theme.dart';
import '../../../../widgets/mode_button.dart';
import '../../../../widgets/glass_menu.dart';
import '../../../../widgets/pin_pad.dart';
import '../../../../widgets/settings_scaffold.dart';
import '../../../../widgets/top_notice_overlay.dart';
import '../../../../widgets/tv_app_bar_button.dart';
import '../../../../widgets/tv_dialog_option.dart';
import '../../sync_screen.dart' show syncErrorText;
import 'constellation_view.dart';
import 'orbit_view.dart';
import 'sync_map_list.dart';
import 'sync_map_view.dart';

/// Settings > Sync > Sync map (owner, 2026-12-23): the devices, the profiles
/// each one shows and the playlists each profile uses, as a picture the
/// remote walks through; OK connects or disconnects, nothing changes until
/// Save. Orbit or Constellation, started from the devices or from the
/// profiles, the viewer's choice; cards where a map has no room.
class SyncMapScreen extends StatefulWidget {
  const SyncMapScreen({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const SyncMapScreen()));

  /// Room for a map: a TV, a computer's window, a tablet lying down. Cards
  /// elsewhere.
  static bool roomFor(Size page) =>
      page.width >= 680 && page.height >= 400 && page.width > page.height;

  @override
  State<SyncMapScreen> createState() => _SyncMapScreenState();
}

class _SyncMapScreenState extends State<SyncMapScreen> {
  late final _sync = context.read<CloudSyncService>();
  late final _viewers = context.read<ViewerProfileService>();
  late final _playlists = context.read<PlaylistManager>();
  late final _prefs = context.read<AppPreferences>();

  final _map = FocusNode(debugLabel: 'sync map');
  final _back = FocusNode();
  final _startNode = FocusNode();
  final _lookNode = FocusNode();
  final _retry = FocusNode();

  List<SyncDeviceSlot>? _slots;
  String? _error;
  bool _loading = false;
  bool _saving = false;
  bool _asking = false;

  /// What the last Save said, until the next step on the map.
  String? _said;
  SyncMapDraft? _draft;
  SyncMapCursor _cursor = const SyncMapCursor();

  /// What [_cursor] counts from. Only [_startFrom] changes it, with the
  /// cursor: a place on one start's map means something else on the other's.
  SyncMapStart _start = SyncMapStart.devices;

  /// OK is down on a planet of Orbit: let go = its playlists, held = on or
  /// off. As HoldToActivate, a hold needs the remote's repeats too: a busy
  /// box hands a quick press over late.
  bool _okDown = false, _okRepeats = false;
  Timer? _okHeld;

  @override
  void initState() {
    super.initState();
    _sync.addListener(_changed);
    _viewers.addListener(_changed);
    _playlists.addListener(_changed);
    _map.addListener(_redraw);
    unawaited(_load());
  }

  @override
  void dispose() {
    _sync.removeListener(_changed);
    _viewers.removeListener(_changed);
    _playlists.removeListener(_changed);
    _draft?.dispose();
    _okHeld?.cancel();
    for (final n in [_map, _back, _startNode, _lookNode, _retry]) {
      n.dispose();
    }
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _slots = (await _sync.devices()).devices;
      _changed();
    } catch (e) {
      debugPrint('SyncMap: devices not listed ($e)');
      _error = syncErrorText(e, _sync) ??
          tr('Couldn\'t reach the VesperTV transfer server. Check this device\'s internet connection and try again.');
    }
    if (!mounted) return;
    setState(() => _loading = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final to = _error != null ? _retry : _map;
      if (!to.hasFocus && (to.context?.mounted ?? false)) to.requestFocus();
    });
  }

  /// A service said something changed: redraws only when it is one of the
  /// map's facts ([SyncMapDraft.update]).
  void _changed() {
    final slots = _slots;
    if (!mounted || slots == null) return;
    final data = SyncMapData.read(
        sync: _sync, viewers: _viewers, playlists: _playlists, slots: slots);
    final draft = _draft;
    if (draft != null) return draft.update(data);
    _draft = SyncMapDraft(data)..addListener(_drawn);
    _drawn();
  }

  void _drawn() {
    if (mounted) setState(() => _cursor = _settled(_cursor));
  }

  SyncMapTree get _tree => SyncMapTree(_draft!, _start);

  /// The other end of the map: what was open on it is its start now.
  void _startFrom(SyncMapStart start) {
    if (start == _start) return;
    final at = _cursor, from = _tree, to = SyncMapTree(_draft!, start);
    // From this device without a profile open: the profile in use.
    final here = !from.byProfile &&
        at.root < from.roots &&
        from.data.devices[at.root].you;
    _start = start;
    _cursor = _settled(SyncMapCursor(
        root: at.branch ?? (here ? to.home : from.firstBranch(at.root)),
        branch: at.root,
        list: at.list));
  }

  /// What the remote can move over from [at].
  SyncMapCounts _countsAt(SyncMapCursor at) {
    final tree = _tree;
    return SyncMapCounts(
        roots: tree.roots,
        branches: tree.branches,
        lists: _moonless(at) ? 0 : tree.data.lists.length,
        bar: _draft!.hasChanges);
  }

  /// Orbit draws no moons for a profile whose playlists aren't known on the
  /// device: the remote must not go to one.
  bool _moonless(SyncMapCursor at) {
    final tree = _tree;
    if (_look != SyncMapLook.orbit || tree.roots == 0 || tree.branches == 0) {
      return false;
    }
    return !tree.listsKnown(at.root.clamp(0, tree.roots - 1),
        (at.branch ?? _firstBranch(at)).clamp(0, tree.branches - 1));
  }

  SyncMapLook get _look => _prefs.syncMapLook ?? SyncMapLook.automatic(_tree);

  /// The first branch connected to the root under [at].
  int _firstBranch(SyncMapCursor at) {
    final tree = _tree;
    return tree.roots == 0
        ? 0
        : tree.firstBranch(at.root.clamp(0, tree.roots - 1));
  }

  int _firstList(SyncMapCursor at) {
    final data = _draft!.data, b = at.branch;
    if (b == null) return 0;
    final id = _tree.profile(at.root, b).id;
    final i = data.lists.indexWhere((l) => _draft!.isUsed(id, l.id));
    return i < 0 ? 0 : i;
  }

  /// [at] on something there is, with the branch its look needs: Orbit
  /// always has one in front, Constellation shows them all from a root.
  SyncMapCursor _settled(SyncMapCursor at) {
    if (_draft == null) return at;
    final counts = _countsAt(at);
    at = at.within(counts);
    if (counts.roots == 0 || counts.branches == 0) return at;
    final one = _look == SyncMapLook.orbit ||
        at.zone == SyncMapZone.branches ||
        at.zone == SyncMapZone.lists;
    if (!one) return at.to(at.zone, all: true);
    return at.branch == null ? at.to(at.zone, branch: _firstBranch(at)) : at;
  }

  void _point(SyncMapCursor at) {
    _said = null;
    _map.requestFocus();
    setState(() => _cursor = _settled(at));
  }

  void _press() {
    final draft = _draft;
    if (draft == null || _saving || draft.data.devices.isEmpty) return;
    _said = null;
    final at = _cursor, tree = _tree, b = at.branch;
    switch (at.zone) {
      case SyncMapZone.top:
        break;
      case SyncMapZone.roots:
        if (tree.branches == 0) return;
        setState(() => _cursor =
            _settled(at.to(SyncMapZone.branches, branch: _firstBranch(at))));
      case SyncMapZone.branches:
        _look == SyncMapLook.orbit ? _toPlaylists() : _toggleBranch();
      case SyncMapZone.lists:
        if (b == null || tree.data.lists.isEmpty) return;
        final device = tree.device(at.root, b);
        final profile = tree.profile(at.root, b);
        final list = tree.data.lists[at.list];
        final why = draft.toggleList(profile.id, list.id, on: device.slot);
        if (why != null) _refused(why, device, profile: profile, list: list);
      case SyncMapZone.bar:
        at.bar == 0 ? _undo() : unawaited(_save());
    }
  }

  /// Puts the profile on the device, or takes it off.
  void _toggleBranch() {
    final draft = _draft, at = _cursor, b = at.branch;
    if (draft == null || _saving || b == null) return;
    _said = null;
    final device = _tree.device(at.root, b), p = _tree.profile(at.root, b);
    final why = draft.toggleProfile(device.slot, p.id);
    if (why != null) _refused(why, device, profile: p);
  }

  /// OK on a planet (owner, 2026-12-24: "Clicking OK on a planet should move
  /// focus into the playlist"): the moon the remote was on last, or why
  /// there are none.
  void _toPlaylists() {
    final none = _noPlaylists(_cursor);
    if (none != null) return TopNotice.show(none);
    setState(() => _cursor = _settled(orbitMove(
        _cursor, SyncMapKey.up, _countsAt(_cursor),
        firstBranch: _firstBranch(_cursor))));
  }

  /// Why the planet under [at] has no moons to go to; null when it has.
  String? _noPlaylists(SyncMapCursor at) {
    final tree = _tree, b = at.branch;
    if (tree.data.lists.isEmpty || b == null) return tr('No playlist');
    if (!_moonless(at)) return null;
    // The device itself, or this one, keeps its own.
    final device = tree.device(at.root, b), p = tree.profile(at.root, b);
    return _whyText(
        SyncMapRefusal.ownLists,
        device.keepsLists(p.id)
            ? device
            : tree.data.devices.firstWhere((d) => d.you));
  }

  /// The remote is on a moon: Back goes to its planet, as OK came from it.
  bool get _onMoon =>
      _draft != null &&
      _map.hasFocus &&
      _cursor.zone == SyncMapZone.lists &&
      _look == SyncMapLook.orbit &&
      SyncMapScreen.roomFor(MediaQuery.sizeOf(context));

  void _backPressed() {
    if (_onMoon && !_saving) {
      return setState(() => _cursor = _cursor.to(SyncMapZone.branches));
    }
    unawaited(_askOnBack());
  }

  /// The page's own Back button always leaves.
  void _leave() => _saving || (_draft?.hasChanges ?? false)
      ? unawaited(_askOnBack())
      : Navigator.of(context).pop();

  void _refused(SyncMapRefusal why, SyncMapDevice device,
          {ViewerProfile? profile, SyncMapList? list}) =>
      TopNotice.show(_whyText(why, device, profile: profile, list: list));

  String _whyText(SyncMapRefusal why, SyncMapDevice device,
          {ViewerProfile? profile, SyncMapList? list}) =>
      switch (why) {
        SyncMapRefusal.notMother =>
          tr('Only the mother ship can change another device.'),
        SyncMapRefusal.locked => tr('Locked by the mother ship.'),
        SyncMapRefusal.unknown => tr(
            'Its profiles show here once it has synced with this version of VesperTV.'),
        SyncMapRefusal.inUse => tr(
            'The profile in use stays on this device. Switch to another one first.'),
        SyncMapRefusal.lastProfile => tr(
            'At least one profile stays on {device}.',
            {'device': syncMapDeviceName(device)}),
        SyncMapRefusal.shared => tr(
            '{name} is shared from another home: it is only on this device.',
            {'name': profile?.displayName ?? ''}),
        SyncMapRefusal.notTheirs =>
          tr('{name} belongs to another profile.', {'name': list?.name ?? ''}),
        SyncMapRefusal.ownLists => tr('{device} keeps its own playlists.',
            {'device': syncMapDeviceName(device)}),
      };

  void _undo() {
    _said = null;
    _draft?.undo();
  }

  Future<void> _save() async {
    final draft = _draft;
    if (draft == null || _saving || !draft.hasChanges) return;
    // A Kids profile gets a playlist only from a parent, and changes nothing
    // for the others by itself.
    if ((_viewers.isActiveRestricted || draft.givesKidsAList) &&
        context.read<ParentalPin>().isSet) {
      if (!await promptForPin(context) || !mounted) return;
    }
    setState(() => _saving = true);
    debugPrint('SyncMap: saving ${draft.changeCount} change(s)');
    var all = false;
    try {
      all = await draft.save(SyncMapServices(_sync, _viewers, _playlists));
      _stopIfGone();
    } catch (e) {
      debugPrint('SyncMap: not saved ($e)');
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _said = all ? tr('Saved. Each device follows at its next sync.') : null;
      _cursor = _settled(_cursor);
    });
    _changed();
    if (all) return;
    TopNotice.show(
        tr('Not everything could be saved. Check the map and try again.'));
  }

  /// The channel that plays belongs to a playlist this profile just lost
  /// (as Playlist Manager's Profiles row does).
  void _stopIfGone() {
    if (!mounted) return;
    final playback = context.read<PlaybackService?>();
    final id = playback?.currentChannel?.playlistId;
    if (id == null || !_playlists.profiles.any((p) => p.id == id)) return;
    if (!_playlists.playlistViewers(id).contains(_viewers.active.id)) {
      unawaited(playback!.stop());
    }
  }

  Future<void> _askOnBack() async {
    if (_asking || _saving) return;
    _asking = true;
    final choice = await showGlassMenu<String>(
      context: context,
      builder: (context) => GlassMenuDialog(
        title: Text(tr('Save your changes?')),
        children: [
          TvDialogOption(
              autofocus: true,
              onPressed: () => Navigator.of(context).pop('save'),
              child: Text(tr('Save'))),
          TvDialogOption(
              onPressed: () => Navigator.of(context).pop('discard'),
              child: Text(tr('Discard'))),
        ],
      ),
    );
    _asking = false;
    if (!mounted || choice == null) return;
    if (choice == 'save') {
      await _save();
      if (!mounted || (_draft?.hasChanges ?? false)) return;
    } else {
      _draft?.undo();
    }
    if (mounted) Navigator.of(context).pop();
  }

  // ------------------------------------------------------------------ keys

  static final _arrows = {
    LogicalKeyboardKey.arrowUp: SyncMapKey.up,
    LogicalKeyboardKey.arrowDown: SyncMapKey.down,
    LogicalKeyboardKey.arrowLeft: SyncMapKey.left,
    LogicalKeyboardKey.arrowRight: SyncMapKey.right,
  };
  static final _ok = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.gameButtonA,
  };

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (_draft == null) return KeyEventResult.ignored;
    final arrow = _arrows[event.logicalKey];
    if (arrow == null) {
      if (!_ok.contains(event.logicalKey)) return KeyEventResult.ignored;
      _okKey(event);
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) return KeyEventResult.handled;
    _okDown = false;
    final next = _look == SyncMapLook.orbit
        ? orbitMove(_cursor, arrow, _countsAt(_cursor),
            firstBranch: _firstBranch(_cursor))
        : constellationMove(_cursor, arrow, _countsAt(_cursor),
            firstBranch: _firstBranch(_cursor), firstList: _firstList(_cursor));
    if (next.zone == SyncMapZone.top) {
      if (event is KeyDownEvent) _lookNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (next != _cursor) {
      setState(() {
        _said = null;
        _cursor = _settled(next);
      });
    }
    return KeyEventResult.handled;
  }

  /// A held OK (the one that opened the page too) presses once; on a planet
  /// it waits to see whether it is held.
  void _okKey(KeyEvent event) {
    if (event is KeyDownEvent) {
      _okHeld?.cancel();
      _okDown = _look == SyncMapLook.orbit &&
          _cursor.zone == SyncMapZone.branches &&
          !_saving;
      _okRepeats = false;
      if (!_okDown) return _press();
      _okHeld = Timer(const Duration(milliseconds: 550), _holdOk);
    } else if (event is KeyRepeatEvent) {
      _okRepeats = true;
      if (!(_okHeld?.isActive ?? true)) _holdOk();
    } else if (_okDown) {
      _okDown = false;
      _okHeld?.cancel();
      _press();
    }
  }

  void _holdOk() {
    if (!mounted || !_okDown || !_okRepeats) return;
    _okDown = false;
    _toggleBranch();
  }

  /// Back and the map's two choices: Left / Right between them, Down to the
  /// map.
  KeyEventResult _topKey(FocusNode _, KeyEvent event) {
    final row = [
      for (final n in [_back, _startNode, _lookNode])
        if (n.context?.mounted ?? false) n
    ];
    final here = row.indexWhere((n) => n.hasFocus);
    if (here < 0) return KeyEventResult.ignored;
    final arrow = _arrows[event.logicalKey];
    if (arrow == null) return KeyEventResult.ignored;
    if (event is KeyUpEvent) return KeyEventResult.handled;
    switch (arrow) {
      case SyncMapKey.left:
        if (here > 0) row[here - 1].requestFocus();
      case SyncMapKey.right:
        if (here + 1 < row.length) row[here + 1].requestFocus();
      case SyncMapKey.down:
        final to = _error != null ? _retry : _map;
        // The cards (no map) have controls of their own.
        if (!(to.context?.mounted ?? false)) return KeyEventResult.ignored;
        to.requestFocus();
      case SyncMapKey.up:
        break;
    }
    return KeyEventResult.handled;
  }

  // ----------------------------------------------------------------- build

  static String _lookName(SyncMapLook look) => switch (look) {
        SyncMapLook.orbit => tr('Orbit'),
        SyncMapLook.constellation => tr('Constellation'),
      };

  @override
  Widget build(BuildContext context) {
    context.select<AppPreferences, SyncMapLook?>((p) => p.syncMapLook);
    final wanted =
        context.select<AppPreferences, SyncMapStart>((p) => p.syncMapStart);
    final draft = _draft;
    if (draft != null) {
      _startFrom(draft.data.profiles.isEmpty ? SyncMapStart.devices : wanted);
    }
    final map = SyncMapScreen.roomFor(MediaQuery.sizeOf(context));
    final look = draft == null || !map ? null : _look;
    final other = look == SyncMapLook.orbit
        ? SyncMapLook.constellation
        : SyncMapLook.orbit;
    return PopScope(
      canPop: !(draft?.hasChanges ?? false) && !_saving && !_onMoon,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _backPressed();
      },
      child: withTvThemeIfNeeded(
        context,
        (context) => Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _topKey,
          child: SettingsScaffold(
            title: look == null ? tr('Sync map') : _lookName(look),
            wide: true,
            backFocusNode: _back,
            onBack: _leave,
            actions: [
              if (look != null && draft!.data.profiles.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: TvAppBarButton.label(
                    key: const ValueKey('map-start'),
                    label: _start == SyncMapStart.devices
                        ? tr('Start from profiles')
                        : tr('Start from devices'),
                    focusNode: _startNode,
                    onTap: () => _prefs.setSyncMapStart(
                        _start == SyncMapStart.devices
                            ? SyncMapStart.profiles
                            : SyncMapStart.devices),
                  ),
                ),
              if (look != null)
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: TvAppBarButton.label(
                    key: const ValueKey('map-look'),
                    label: tr('Show as {look}', {'look': _lookName(other)}),
                    focusNode: _lookNode,
                    onTap: () {
                      _prefs.setSyncMapLook(other);
                      setState(() => _cursor = _settled(_cursor));
                    },
                  ),
                ),
            ],
            body: _body(context, draft, map),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, SyncMapDraft? draft, bool map) {
    if (_error case final error?) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(error, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(
                focusNode: _retry,
                onPressed: () => unawaited(_load()),
                child: Text(tr('Try again'))),
          ]),
        ),
      );
    }
    if (draft == null || draft.data.devices.isEmpty) {
      return Center(
          child: _loading
              ? const CircularProgressIndicator()
              : Text(tr('No device on this sync yet.')));
    }
    if (!map) {
      return Column(children: [
        if (draft.data.profiles.isNotEmpty) _startChoice(),
        Expanded(
            child:
                SyncMapCards(draft: draft, start: _start, onRefused: _refused)),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: _bar(context, draft, touch: true),
        ),
      ]);
    }
    final view = SyncMapView(
        draft: draft,
        start: _start,
        cursor: _cursor,
        focused: _map.hasFocus,
        onPoint: _point,
        onPress: _press,
        onHold: (at) {
          _point(at);
          _toggleBranch();
        });
    return Focus(
      focusNode: _map,
      autofocus: true,
      onKeyEvent: _key,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: _look == SyncMapLook.orbit
                ? OrbitView(view: view)
                : ConstellationView(view: view),
          ),
          const SizedBox(height: 8),
          // Its room is always there: the map doesn't jump when the first
          // change is made.
          ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 50),
              child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1,
                  child: _bar(context, draft))),
          const SizedBox(height: 6),
          // Back and the choices, above the map, say it themselves.
          Text(
              [_back, _startNode, _lookNode].any((n) => n.hasFocus)
                  ? ''
                  : _hint(),
              key: const ValueKey('map-hint'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, color: Colors.white70)),
        ]),
      ),
    );
  }

  /// Over the cards: what they start from.
  Widget _startChoice() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 12, 8),
        child: Row(children: [
          Text(tr('Start from'),
              style: const TextStyle(fontSize: 13, color: Colors.white70)),
          for (final (start, label) in [
            (SyncMapStart.devices, tr('Devices')),
            (SyncMapStart.profiles, tr('Profiles')),
          ]) ...[
            const SizedBox(width: 10),
            Expanded(
              child: ModeButton(
                  key: ValueKey('map-start-${start.id}'),
                  label: label,
                  selected: _start == start,
                  onTap: () => _prefs.setSyncMapStart(start)),
            ),
          ],
        ]),
      );

  String _changeText(SyncMapChange c) {
    final who = c.device != null
        ? syncMapDeviceName(c.device!)
        : c.profile!.displayName;
    final line = {'name': who, 'list': c.names.join(', ')};
    final text = c.added
        ? tr('{name}: with {list}', line)
        : tr('{name}: without {list}', line);
    if (c.profile == null) return text;
    return c.devices == 1
        ? tr('{change}, on 1 device', {'change': text})
        : tr('{change}, on {n} devices', {'change': text, 'n': c.devices});
  }

  Widget _bar(BuildContext context, SyncMapDraft draft, {bool touch = false}) {
    final accent = Theme.of(context).colorScheme.primary;
    if (!draft.hasChanges && !_saving) {
      final said = _said;
      if (touch && said == null) return const SizedBox.shrink();
      return Text(said ?? tr('Nothing changes until you save.'),
          style: TextStyle(
              fontSize: 13.5,
              fontWeight: said == null ? null : FontWeight.w600,
              color: said == null ? Colors.white60 : accent));
    }
    final n = draft.changeCount;
    void save() => unawaited(_save());
    final buttons = touch
        ? [
            TextButton(
                key: const ValueKey('map-undo'),
                style: TextButton.styleFrom(foregroundColor: Colors.white70),
                onPressed: _saving ? null : _undo,
                child: Text(tr('Undo'))),
            FilledButton(
                key: const ValueKey('map-save'),
                style: FilledButton.styleFrom(
                    backgroundColor: accent,
                    foregroundColor: Theme.of(context).colorScheme.onPrimary,
                    side: BorderSide.none),
                onPressed: _saving ? null : save,
                child: Text(tr('Save'))),
          ]
        : [
            for (final (i, id, label, run) in [
              (0, 'map-undo', tr('Undo'), _undo),
              (1, 'map-save', tr('Save'), save),
            ])
              _BarButton(
                  key: ValueKey(id),
                  label: label,
                  main: i == 1,
                  focused: _map.hasFocus &&
                      _cursor.zone == SyncMapZone.bar &&
                      _cursor.bar == i,
                  onTap: () {
                    if (!_saving) run();
                  }),
          ];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 7, 8, 7),
      decoration: BoxDecoration(
          color: Color.alphaBlend(
              accent.withValues(alpha: 0.09), const Color(0xF0101012)),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: accent.withValues(alpha: 0.4))),
      child: Row(children: [
        Expanded(
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                    _saving
                        ? tr('Saving…')
                        : n == 1
                            ? tr('1 change to save')
                            : tr('{n} changes to save', {'n': n}),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13.5,
                        height: 1.2,
                        fontWeight: FontWeight.w700)),
                Text(draft.changes.map(_changeText).join(' · '),
                    maxLines: touch ? 3 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, height: 1.3, color: Colors.white70)),
              ]),
        ),
        for (final b in buttons) ...[const SizedBox(width: 8), b],
      ]),
    );
  }

  /// What OK and the arrows do from here, or why OK does nothing.
  String _hint() {
    final at = _cursor, tree = _tree, draft = tree.draft, b = at.branch;
    final orbit = _look == SyncMapLook.orbit;
    if (at.zone == SyncMapZone.bar) {
      return tr('OK: confirm · Up: back to the map');
    }
    if (at.zone == SyncMapZone.roots || at.zone == SyncMapZone.top) {
      if (tree.byProfile) {
        return orbit
            ? tr('Left / Right: another profile · Up: its devices')
            : tr('Up / Down: another profile · Right: its devices');
      }
      final device = tree.data.devices[at.root];
      if (device.ownLists && !device.you) {
        return tr('{device} keeps its own playlists.',
            {'device': syncMapDeviceName(device)});
      }
      return orbit
          ? tr('Left / Right: another device · Up: its profiles')
          : tr('Up / Down: another device · Right: its profiles');
    }
    if (b == null) return '';
    final device = tree.device(at.root, b), p = tree.profile(at.root, b);
    if (at.zone == SyncMapZone.branches) {
      final why = draft.whyNotProfile(device.slot, p.id);
      final words = {
        'name': p.displayName,
        'device': syncMapDeviceName(device)
      };
      if (orbit) {
        final hold = why != null
            ? _whyText(why, device, profile: p)
            : tree.isOn(at.root, b)
                ? tr('Hold OK: take {name} off {device}', words)
                : tr('Hold OK: put {name} on {device}', words);
        return '${_noPlaylists(at) ?? tr('OK: its playlists')} · $hold';
      }
      final ok = why != null
          ? _whyText(why, device, profile: p)
          : tree.isOn(at.root, b)
              ? tr('OK: take {name} off {device}', words)
              : tr('OK: put {name} on {device}', words);
      return '$ok · ${tr('Right: its playlists')}';
    }
    if (tree.data.lists.isEmpty) return '';
    final list = tree.data.lists[at.list];
    final why = draft.whyNotList(p.id, list.id, on: device.slot);
    if (why != null) return _whyText(why, device, profile: p, list: list);
    return tr('OK: connect or disconnect, on every device that shows {name}',
        {'name': p.displayName});
  }
}

/// Undo / Save on the map's bar: lit by the cursor, clicked by a mouse.
class _BarButton extends StatelessWidget {
  const _BarButton(
      {super.key,
      required this.label,
      required this.main,
      required this.focused,
      required this.onTap});
  final String label;
  final bool main, focused;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final quiet = FocusLook.of(context);
    final gold = main || (focused && !quiet);
    return Semantics(
      button: true,
      focusable: true,
      focused: focused,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            height: 34,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(
                color: gold
                    ? scheme.primary.withValues(alpha: focused ? 1 : 0.75)
                    : Colors.white12,
                borderRadius: BorderRadius.circular(17),
                border: Border.all(
                    color: focused
                        ? (quiet ? FocusLook.outline : Colors.white)
                        : Colors.transparent,
                    width: 2)),
            child: Text(label,
                style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: gold ? scheme.onPrimary : Colors.white)),
          ),
        ),
      ),
    );
  }
}
