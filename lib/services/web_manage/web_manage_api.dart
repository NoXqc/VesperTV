// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../l10n/l10n.dart';
import '../../models/channel.dart';
import '../../models/playlist_profile.dart';
import '../../models/viewer_profile.dart';
import '../../utils/smart_add_parser.dart';
import '../../utils/xtream.dart';
import '../cloud_sync.dart' show SyncDeviceSlot, kSyncMaxDevices;
import '../cloud_sync_service.dart';
import '../epg_service.dart';
import '../m3u_parser.dart';
import '../playlist_dns.dart';
import '../playlist_manager.dart';
import '../playlist_user_agent.dart';
import '../playlists_here.dart';
import '../storage_service.dart';
import '../sync_map.dart';
import '../viewer_profile_service.dart';
import '../xtream_api_service.dart';
import '../xtream_switch.dart';
import 'viewer_layer.dart';
import 'web_manage_host.dart';

/// A request that can't be done; [why] is what the page words.
class _No implements Exception {
  const _No(this.why, [this.more = const {}]);
  final String why;
  final Map<String, Object?> more;
}

/// What a logged-in page can do ([WebManage]): the same things as Settings,
/// through the same services. The page gets names, hosts and user names,
/// never a password or a playlist link (a link holds the login). Nothing
/// here opens a page, switches a profile or stops what plays.
///
/// Answers are `{…}` or `{"error": why, …}`; the page has the words.
class WebManageApi implements WebManageHandler {
  WebManageApi(
      {required this.storage,
      required this.sync,
      required this.viewers,
      required this.playlists,
      this.epg,
      this.nudge,
      Future<void> Function(PlaylistProfile playlist)? tryLogin,
      Future<bool> Function(PlaylistProfile playlist)? tryLink,
      Future<PlaylistProfile?> Function(PlaylistProfile m3u)? asXtream})
      : _tryLogin = tryLogin ?? _authenticate,
        _tryLink = tryLink ?? _readsAsPlaylist,
        _asXtream = asXtream ?? XtreamSwitch.profileFor;

  final StorageService storage;
  final CloudSyncService sync;
  final ViewerProfileService viewers;
  final PlaylistManager playlists;
  final EpgService? epg;

  /// Tells the devices at these places to sync now (Play on TV's doorbell).
  final Future<void> Function(Set<String> slots)? nudge;

  /// Tests answer for the provider.
  final Future<void> Function(PlaylistProfile playlist) _tryLogin;
  final Future<bool> Function(PlaylistProfile playlist) _tryLink;
  final Future<PlaylistProfile?> Function(PlaylistProfile m3u) _asXtream;

  static const _loginLimit = Duration(seconds: 25);

  static Future<void> _authenticate(PlaylistProfile p) => XtreamApiService(
          server: p.xtreamServer!,
          username: p.xtreamUsername!,
          password: p.xtreamPassword!,
          playlistId: p.id,
          userAgent: PlaylistUserAgent.of(p))
      .authenticate()
      .timeout(_loginLimit);

  static Future<bool> _readsAsPlaylist(PlaylistProfile p) =>
      M3uParser.answersWithPlaylist(p.m3uUrl!,
          limit: _loginLimit, userAgent: PlaylistUserAgent.of(p));

  @override
  Future<String> shipName() async => await sync.deviceName() ?? '';

  @override
  Future<Map<String, Object?>> handle(
      String method, Map<String, Object?> params) async {
    try {
      return switch (method) {
        'overview' => await _opened(),
        'save' => await _save(params),
        'editList' => await _editList(params),
        'addList' => await _addList(params),
        'groups' => await _groups(params),
        'channels' => await _channels(params),
        'saveChannels' => await _saveChannels(params),
        _ => throw const _No('unknown'),
      };
    } on _No catch (e) {
      return {'error': e.why, ...e.more};
    }
  }

  // ------------------------------------------------------ what there is

  List<SyncDeviceSlot> _slots = const [];
  int? _max;

  Future<SyncMapData> _facts({bool fresh = true}) async {
    if (fresh || _slots.isEmpty) {
      try {
        final got = await sync.devices().timeout(const Duration(seconds: 15));
        if (got.devices.isNotEmpty) {
          _slots = got.devices;
          _max = got.max;
        }
      } catch (e) {
        debugPrint('WebManage: the devices list didn\'t come ($e)');
      }
      if (_slots.isEmpty) throw const _No('sync');
    }
    return SyncMapData.read(
        sync: sync, viewers: viewers, playlists: playlists, slots: _slots);
  }

  /// The page opens: with what the other devices said since the last sync
  /// (which profiles they show). Without an answer, as this device knows it.
  Future<Map<String, Object?>> _opened() async {
    await sync
        .syncFresh()
        .timeout(const Duration(seconds: 6), onTimeout: () => false);
    return _overview();
  }

  Future<Map<String, Object?>> _overview({bool fresh = true}) async {
    final data = await _facts(fresh: fresh);
    final byId = {for (final p in playlists.profiles) p.id: p};
    return {
      'ship': await shipName(),
      // On the viewer's own server there is no limit.
      'max': sync.server == null ? _max ?? kSyncMaxDevices : null,
      'devices': [
        for (final d in data.devices)
          {
            'id': d.slot,
            'name': d.name,
            'kind': d.kind,
            'seen': d.seen?.millisecondsSinceEpoch,
            'you': d.you,
            'editable': d.editable && d.known,
            'known': d.known,
            'ownLists': d.ownLists,
            'shown': [...?data.shown[d.slot]],
          }
      ],
      'profiles': [
        for (final p in data.profiles)
          {
            'id': p.id,
            'name': p.displayName,
            'color': kProfileColors[p.colorIndex % kProfileColors.length]
                    .toARGB32() &
                0xFFFFFF,
            'kids': p.isRestricted,
            'active': p.id == data.activeId,
            // From another home: theirs to change.
            'guest': data.guests.contains(p.id),
            'lists': [...?data.uses[p.id]],
          }
      ],
      'lists': [
        for (final l in data.lists)
          if (byId[l.id] case final p?) _listFacts(p),
      ],
    };
  }

  /// A playlist for the page: whose server it is on, never how to log in.
  static Map<String, Object?> _listFacts(PlaylistProfile p) => {
        'id': p.id,
        'name': p.name,
        'kind': p.isXtream
            ? 'xtream'
            : p.localFile
                ? 'file'
                : 'm3u',
        if (p.isXtream) ...{
          'server': _withoutLogin(p.xtreamServer),
          'user': p.xtreamUsername ?? '',
        } else if (!p.localFile)
          'host': hostOf(p.m3uUrl),
        if (_ownGuide(p) case final guide?) 'guide': hostOf(guide),
        if (p.owner case final owner?) 'owner': owner,
      };

  /// The guide link the viewer typed, or null (none, or the panel's own).
  static String? _ownGuide(PlaylistProfile p) {
    final url = (p.epgUrl ?? '').trim();
    return url.isEmpty || url == _panelGuide(p) ? null : url;
  }

  static String? _panelGuide(PlaylistProfile p) => p.isXtream
      ? XtreamHelper.buildEpgUrl(
          server: p.xtreamServer ?? '',
          username: p.xtreamUsername ?? '',
          password: p.xtreamPassword ?? '')
      : null;

  @visibleForTesting
  static String hostOf(String? url) {
    final u = Uri.tryParse((url ?? '').trim());
    if (u == null || u.host.isEmpty) return '';
    return u.hasPort ? '${u.host}:${u.port}' : u.host;
  }

  /// A server address without a login somebody put in it.
  static String _withoutLogin(String? server) {
    final u = Uri.tryParse(server ?? '');
    if (u == null || u.host.isEmpty) return '';
    return Uri(
            scheme: u.scheme,
            host: u.host,
            port: u.hasPort ? u.port : null,
            path: u.path)
        .toString();
  }

  // ------------------------------------------------ who sees what

  static List<(String, String, bool)> _triples(Object? json) => [
        if (json is List)
          for (final c in json)
            if (c case [final String a, final String b, final bool on])
              (a, b, on)
      ];

  /// `shown`: [device, profile, on]; `uses`: [profile, playlist, on]. The
  /// sync map's own rules decide; what they refuse comes back.
  Future<Map<String, Object?>> _save(Map<String, Object?> p) async {
    final data = await _facts();
    final draft = SyncMapDraft(data);
    final refused = <Object>[];
    // What comes on first: a device's last profile can't go, but it can be
    // swapped for another.
    int onFirst((String, String, bool) a, (String, String, bool) b) =>
        (b.$3 ? 1 : 0) - (a.$3 ? 1 : 0);
    final slots = <String>{};
    for (final (slot, profile, on) in _triples(p['shown'])..sort(onFirst)) {
      if (!data.shown.containsKey(slot) ||
          !data.profiles.any((x) => x.id == profile) ||
          draft.isOn(slot, profile) == on) {
        continue;
      }
      final why = data.guests.contains(profile)
          ? SyncMapRefusal.shared
          : draft.toggleProfile(slot, profile);
      why == null
          ? slots.add(slot)
          : refused.add({'device': slot, 'profile': profile, 'why': why.name});
    }
    final people = <String>{};
    for (final (profile, list, on) in _triples(p['uses'])..sort(onFirst)) {
      if (!data.profiles.any((x) => x.id == profile) ||
          !data.lists.any((l) => l.id == list) ||
          draft.isUsed(profile, list) == on) {
        continue;
      }
      final why = data.guests.contains(profile)
          ? SyncMapRefusal.shared
          : draft.toggleList(profile, list);
      why == null
          ? people.add(profile)
          : refused.add({'profile': profile, 'list': list, 'why': why.name});
    }
    if (draft.hasChanges) {
      if (!await draft.save(SyncMapServices(sync, viewers, playlists))) {
        refused.add({'why': SyncMapRefusal.locked.name});
      }
      debugPrint('WebManage: saved who sees what (${slots.length} device(s), '
          '${people.length} profile(s))');
      _tell({
        for (final d in data.devices)
          if (!d.you && slots.contains(d.slot)) d.slot,
        ..._showing(data, people),
      });
    }
    return {
      ...await _overview(fresh: false),
      if (refused.isNotEmpty) 'refused': refused
    };
  }

  /// The other devices that show one of [people].
  static Set<String> _showing(SyncMapData data, Iterable<String> people) => {
        for (final d in data.devices)
          if (!d.you && people.any(data.shown[d.slot]!.contains)) d.slot
      };

  // ------------------------------------------------ a playlist's login

  static String _text(Map<String, Object?> p, String key) =>
      p[key] is String ? (p[key] as String).trim() : '';

  /// [url] is something a server could be at ("http://" alone isn't).
  static void _needHost(String url, [String why = 'address']) {
    final u = Uri.tryParse(url);
    final host = u?.host ?? '';
    if (u == null ||
        !(u.isScheme('http') || u.isScheme('https')) ||
        host.isEmpty ||
        host == 'http' ||
        host == 'https' ||
        host.contains('%')) {
      throw _No(why);
    }
  }

  /// A typed guide link; '' = none typed.
  static String _guideOf(Map<String, Object?> p) {
    final url = _text(p, 'guide');
    if (url.isNotEmpty) _needHost(url, 'guideLink');
    return url;
  }

  Future<Map<String, Object?>> _editList(Map<String, Object?> p) async {
    final was =
        playlists.profiles.where((l) => l.id == _text(p, 'id')).firstOrNull;
    if (was == null) throw const _No('gone');
    final name = _text(p, 'name').isEmpty ? was.name : _text(p, 'name');
    final typedGuide = _guideOf(p);
    final guide = typedGuide.isNotEmpty
        ? typedGuide
        : p['ownGuide'] == true
            ? null
            : _ownGuide(was);
    PlaylistProfile next;
    if (was.isXtream) {
      var server = _text(p, 'server'), user = _text(p, 'user');
      var pass = _text(p, 'pass');
      // The whole get.php link in the address field.
      if (XtreamHelper.fromM3uUrl(server) case final login?) {
        server = login.server;
        user = login.username;
        pass = login.password;
      }
      if (user.isEmpty) user = was.xtreamUsername ?? '';
      if (pass.isEmpty) pass = was.xtreamPassword ?? '';
      // Left as the page showed it.
      if (server.isEmpty || server == _withoutLogin(was.xtreamServer)) {
        server = was.xtreamServer ?? '';
      } else {
        server = XtreamHelper.normalizeServer(server);
        _needHost(server);
      }
      PlaylistProfile withGuide(String? epg) => was.withLogin(
          name: name,
          mode: 'xtream',
          xtreamServer: server,
          xtreamUsername: user,
          xtreamPassword: pass,
          epgUrl: epg);
      next = withGuide(guide ?? _panelGuide(withGuide(null)));
      // Another server and another user is another provider: its backup
      // servers must not get the new login (as Edit login does it).
      if (hostOf(server) != hostOf(was.xtreamServer) &&
          user != was.xtreamUsername) {
        next = next.copyWith(backupServers: <String>[]);
      }
    } else {
      final link = was.localFile ? '' : _text(p, 'link');
      if (link.isNotEmpty) _needHost(link);
      next = was.withLogin(
          name: name,
          mode: 'm3u',
          m3uUrl: link.isEmpty ? was.m3uUrl : link,
          epgUrl: guide,
          localFile: was.localFile);
    }
    final login = was.xtreamServer != next.xtreamServer ||
        was.xtreamUsername != next.xtreamUsername ||
        was.xtreamPassword != next.xtreamPassword ||
        was.m3uUrl != next.m3uUrl;
    if (login) {
      _refuseCopy(next);
      next = await _tried(next,
          mayBeXtream:
              playlists.xtreamSwitchBlocker(next, userAsked: true) == null);
    }
    // Removed on the TV while the login was tried.
    if (!playlists.profiles.any((l) => l.id == was.id)) {
      throw const _No('gone');
    }
    if (was.mode != next.mode) {
      await playlists.switchPlaylistType(next);
    } else {
      await playlists.updatePlaylist(next);
    }
    debugPrint('WebManage: playlist changed${login ? ' (login)' : ''}');
    final newGuide = login || was.epgUrl != next.epgUrl;
    if (login || newGuide) _read(next, list: login, guide: newGuide);
    final data = await _facts(fresh: false);
    _tell({
      for (final d in data.devices)
        if (!d.you) d.slot
    });
    return {'id': next.id, ...await _overview(fresh: false)};
  }

  Future<Map<String, Object?>> _addList(Map<String, Object?> p) async {
    final data = await _facts(fresh: false);
    final asked = _ids(p['people']);
    final people = {
      for (final v in data.profiles)
        if (!data.guests.contains(v.id) && asked.contains(v.id)) v.id
    };
    if (people.isEmpty) throw const _No('nobody');
    final guide = _guideOf(p);
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    PlaylistProfile make(
        {String? server, String user = '', String pass = '', String? link}) {
      final name = _text(p, 'name');
      final made = PlaylistProfile(
          id: id,
          name: name.isEmpty ? hostOf(server ?? link) : name,
          mode: server == null ? 'm3u' : 'xtream',
          m3uUrl: link,
          xtreamServer: server,
          xtreamUsername: server == null ? null : user,
          xtreamPassword: server == null ? null : pass,
          epgUrl: guide.isEmpty ? null : guide,
          sortOrder: playlists.profiles.length,
          createdAt: DateTime.now());
      return guide.isEmpty && server != null
          ? made.copyWith(epgUrl: _panelGuide(made))
          : made;
    }

    final List<PlaylistProfile> tries;
    switch (_text(p, 'kind')) {
      case 'xtream':
        final typed = _text(p, 'server');
        final login = XtreamHelper.fromM3uUrl(typed);
        final server = login?.server ?? XtreamHelper.normalizeServer(typed);
        final user = login?.username ?? _text(p, 'user');
        final pass = login?.password ?? _text(p, 'pass');
        _needHost(server);
        if (user.isEmpty || pass.isEmpty) throw const _No('fields');
        tries = [make(server: server, user: user, pass: pass)];
      case 'm3u':
        final link = _text(p, 'link');
        _needHost(link);
        tries = [make(link: link)];
      case 'message':
        final read = parseSmartAddText(_text(p, 'message'));
        if (read.serverCandidates.isEmpty ||
            read.username.isEmpty ||
            read.password.isEmpty) {
          throw const _No('message');
        }
        // A message often names several addresses: the first that answers.
        tries = [
          for (final s in read.serverCandidates.take(4))
            make(
                server: XtreamHelper.normalizeServer(s),
                user: read.username,
                pass: read.password)
        ];
      default:
        throw const _No('fields');
    }
    PlaylistProfile? made;
    _No? first;
    for (final t in tries) {
      _refuseCopy(t);
      try {
        made = await _tried(t);
        break;
      } on _No catch (e) {
        first ??= e;
      }
    }
    if (made == null) throw first!;
    await playlists.addPlaylist(made);
    await playlists.setPlaylistProfiles(id, people);
    debugPrint('WebManage: playlist added');
    _read(made, list: true, guide: true, all: true);
    _tell(_showing(data, people));
    return {'id': id, ...await _overview(fresh: false)};
  }

  /// The same login (or link) is a playlist already.
  void _refuseCopy(PlaylistProfile p) {
    for (final o in playlists.profiles) {
      if (o.id == p.id || o.isXtream != p.isXtream) continue;
      final same = p.isXtream
          ? hostOf(o.xtreamServer) == hostOf(p.xtreamServer) &&
              o.xtreamUsername == p.xtreamUsername
          : (o.m3uUrl ?? '').trim() == p.m3uUrl;
      if (same) throw _No('copy', {'name': o.name});
    }
  }

  /// [p] once its server answered to it. Throws the reason when it didn't:
  /// nothing is saved before this.
  Future<PlaylistProfile> _tried(PlaylistProfile p,
      {bool mayBeXtream = true}) async {
    // A playlist's own DNS counts for the new address too.
    if (PlaylistDns.supported) PlaylistDns.instance.notePlaylists([p]);
    try {
      if (p.isXtream) {
        await _tryLogin(p);
        return p;
      }
      // A panel's M3U link reads through its login, as everywhere else.
      if (mayBeXtream) {
        if (await _asXtream(p) case final xtream?) return xtream;
      }
      if (!await _tryLink(p)) throw const _No('noPlaylist');
      return p;
    } on _No {
      rethrow;
    } catch (e) {
      final why = whyNot(e);
      debugPrint('WebManage: a login refused ($why, ${e.runtimeType})');
      throw _No(why);
    }
  }

  /// Why a login didn't work, for the page's words: never the error's own
  /// text, which may hold the link.
  @visibleForTesting
  static String whyNot(Object e) {
    if (e is XtreamAccountInactive) return 'expired';
    if (e is TimeoutException ||
        e is SocketException ||
        e is HandshakeException ||
        e is http.ClientException) {
      return 'noAnswer';
    }
    final status = switch (e) {
      XtreamHttpError() => e.statusCode,
      M3uHttpError() => e.code,
      _ => null,
    };
    return status == 401 ||
            status == 403 ||
            '$e'.contains(tr('Invalid Xtream username/password'))
        ? 'login'
        : 'noAnswer';
  }

  /// Reads a changed playlist again, behind the page's answer. Nothing on
  /// this screen speaks of it; not at all when nobody here uses it.
  void _read(PlaylistProfile p,
      {bool list = false, bool guide = false, bool all = false}) {
    if (!PlaylistsHere.used(storage, p)) return;
    Future<void> run() async {
      if (list) await playlists.loadPlaylistQuietly(p.id);
      final now = playlists.profiles.where((l) => l.id == p.id).firstOrNull;
      final url = now?.epgUrl ?? '';
      if (guide && url.isNotEmpty) {
        await epg?.refresh(url,
            knownChannelIds: playlists.knownChannelIdsFor(p.id));
      }
      if (all && (now?.isXtream ?? false)) {
        await playlists.warmAllCategories(p.id);
      }
    }

    unawaited(run().catchError(
        (Object e) => debugPrint('WebManage: reading the playlist failed '
            '(${e.runtimeType})')));
  }

  // ------------------------------------------- channels, per profile

  static const _page = 200;

  Future<ViewerLayer> _layer(Map<String, Object?> p,
      {bool fresh = false}) async {
    final viewer =
        viewers.profiles.where((v) => v.id == _text(p, 'profile')).firstOrNull;
    if (viewer == null || sync.isSharedHere(viewer.id)) {
      throw const _No('gone');
    }
    final listId = _text(p, 'list');
    final live = playlists.editorSession(listId);
    if (live == null) throw const _No('gone');
    // What they changed on their own device comes first.
    if (fresh) {
      await sync
          .freshenProfile(viewer.id)
          .timeout(const Duration(seconds: 12), onTimeout: () {});
    }
    if (live.allLiveChannels.isEmpty) {
      await live.ensureLiveChannelsLoaded();
      // A playlist nobody on this device uses isn't read at a start.
      if (live.allLiveChannels.isEmpty && !live.isLoading) {
        await live.restoreOrLoad();
        await live.ensureLiveChannelsLoaded();
      }
      if (live.allLiveChannels.isEmpty) throw const _No('notRead');
    }
    final layer = await ViewerLayer.open(
        playlists: playlists,
        playlistId: listId,
        viewer: viewer,
        activeViewerId: viewers.active.id);
    return layer ?? (throw const _No('gone'));
  }

  Future<Map<String, Object?>> _groups(Map<String, Object?> p) async {
    final layer = await _layer(p, fresh: true);
    final counts = layer.counts();
    return {
      'copies': layer.hidesCopies,
      'favs': layer.favorites().length,
      'groups': [
        for (final g in layer.groups())
          {
            't': g.title,
            'n': counts[g.title] ?? 0,
            if (g.hidden) 'h': true,
            // Renamed: what the provider calls it.
            if (g.provider.length != 1 || g.provider.first != g.title)
              'was': g.provider.take(3).join(', '),
            if (layer.refuses(g)) 'no': true,
          }
      ],
    };
  }

  Future<Map<String, Object?>> _channels(Map<String, Object?> p) async {
    final layer = await _layer(p);
    final list = p['favs'] == true
        ? layer.favorites()
        : layer.channelsOf('${p['group'] ?? ''}');
    final from = p['from'] is int ? (p['from'] as int).clamp(0, 1 << 30) : 0;
    return {
      'total': list.length,
      'channels': [
        for (final c in list.skip(from).take(_page)) _channelFacts(layer, c)
      ],
    };
  }

  static Map<String, Object?> _channelFacts(ViewerLayer layer, Channel c) {
    final name = layer.nameOf(c), own = layer.edits.ruleName(c);
    return {
      'id': c.rawId,
      'n': name,
      // Renamed: the name it has without.
      if (name != own) 'was': own,
      if (layer.isHidden(c)) 'h': true,
      if (layer.isFavorite(c)) 'f': true,
    };
  }

  static Map<String, String> _names(Object? json) => {
        if (json is Map)
          for (final e in json.entries)
            if (e.key is String && e.value is String)
              e.key as String: e.value as String
      };

  static Set<String> _ids(Object? json) => {
        if (json is List)
          for (final x in json)
            if (x is String) x
      };

  Future<Map<String, Object?>> _saveChannels(Map<String, Object?> p) async {
    final layer = await _layer(p, fresh: true);
    final refused = <String>[];
    await layer.saveChannels(
        names: _names(p['names']),
        hide: _ids(p['hide']),
        show: _ids(p['show']));
    await layer.setFavorites(_ids(p['star']), true);
    await layer.setFavorites(_ids(p['unstar']), false);
    final groups = {for (final g in layer.groups()) g.title: g};
    for (final hidden in const [true, false]) {
      final now = <LayerGroup>[];
      for (final t in _ids(p[hidden ? 'hideGroups' : 'showGroups'])) {
        final g = groups[t];
        if (g == null) continue;
        !hidden && layer.refuses(g) ? refused.add(t) : now.add(g);
      }
      if (now.isNotEmpty) await layer.setGroups(now, hidden: hidden);
    }
    // Last: the hides above name the groups as the page saw them.
    for (final e in _names(p['groupNames']).entries) {
      if (await layer.renameGroup(e.key, e.value) == null) refused.add(e.key);
    }
    debugPrint('WebManage: channels saved for one profile');
    final data = await _facts(fresh: false);
    _tell(_showing(data, {layer.viewer.id}));
    return {'ok': true, if (refused.isNotEmpty) 'refused': refused};
  }

  // ------------------------------------------- on to the other devices

  Timer? _later;
  final _waiting = <String>{};

  @visibleForTesting
  static Duration tellAfter = const Duration(seconds: 2);

  /// The change goes up, and the devices at [slots] take it now when
  /// VesperTV is open there. Saves close together go as one.
  void _tell(Set<String> slots) {
    _waiting.addAll(slots);
    _later?.cancel();
    _later = Timer(tellAfter, () => unawaited(_send()));
  }

  Future<void> _send() async {
    final slots = {..._waiting};
    _waiting.clear();
    try {
      // The other devices' own records come in first: the note is written
      // into them, and over an old copy it would take back what a device
      // said since (which profiles it shows).
      var sent = await sync.syncFresh();
      if (sent && slots.isNotEmpty) {
        await sync.noteManaged(slots);
        sent = await sync.syncFresh();
      }
      if (!sent) {
        // The next save tells them.
        _waiting.addAll(slots);
        debugPrint('WebManage: the sync didn\'t answer, it goes up later');
        return;
      }
      if (slots.isNotEmpty) await nudge?.call(slots);
    } catch (e) {
      debugPrint('WebManage: sending failed (${e.runtimeType})');
    }
  }
}
