// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../../utils/build_safe_notifier.dart';
import '../../../utils/desktop_platform.dart';
import '../../cloud_sync_service.dart';
import '../../device_memory_service.dart' show DeviceTypeService;
import '../../play_on_tv/play_on_tv.dart';
import '../../play_on_tv/play_on_tv_sender.dart' show PlayOnTvSyncedDevice;
import '../../storage_service.dart';
import '../family_photo.dart';
import '../family_post.dart';
import 'family_invite_host.dart';
import 'family_notes.dart';
import 'family_outbox.dart';
import 'family_relay.dart';
import 'family_wire.dart';

/// What the post needs from the rest of the app.
class FamilyPostNeeds {
  const FamilyPostNeeds({
    required this.notes,
    required this.folder,
    required this.identity,
    required this.defaultName,
    this.profileName,
    this.accesses = _noAccesses,
    this.devicesOn = _noDevices,
    required this.discover,
    required this.relay,
    this.client,
  });

  final FamilyNotes notes;

  /// Where the photos on their way are kept.
  final Future<Directory> Function() folder;
  final Future<PlayOnTvIdentity> Function() identity;
  final String Function() defaultName;

  /// The profile's, when somebody gave it one.
  final String? Function()? profileName;

  /// The syncs this phone is on (the household's first), and their devices.
  final Future<List<PlayOnTvSyncAccess>> Function() accesses;
  final Future<List<PlayOnTvSyncedDevice>> Function(PlayOnTvSyncAccess)
      devicesOn;

  /// TVs on the Wi-Fi that take photos.
  final Future<List<PlayOnTvTv>> Function() discover;
  final FamilyRelay relay;
  final http.Client? client;

  static Future<List<PlayOnTvSyncAccess>> _noAccesses() async => const [];
  static Future<List<PlayOnTvSyncedDevice>> _noDevices(
          PlayOnTvSyncAccess _) async =>
      const [];
}

/// The phone's side of Family photos: keeps what is sent until each TV has
/// it (dev-notes/family-photos.md "How a photo travels"). The Wi-Fi first,
/// the relay when the TV isn't here and this phone has its card.
///
/// Nothing runs for someone who never sent a photo. With photos waiting:
/// tried when VesperTV comes to the front, when the page opens, and every
/// minute while in front. Hearts are asked for then too, and by themselves
/// only while the page is open or a photo has just arrived ([_newsGap]).
class FamilyPost extends ChangeNotifier
    with BuildSafeNotifier
    implements FamilyPhotoPost {
  FamilyPost(
      {DateTime Function()? now,
      this.retryEvery = _minute,
      this.heartsEvery = const Duration(seconds: 10)})
      : _now = now ?? DateTime.now;

  static final FamilyPost instance = FamilyPost();
  static const _minute = Duration(minutes: 1);

  final DateTime Function() _now;
  final Duration retryEvery;

  /// How soon a heart shows on the open page, from a TV on the Wi-Fi.
  final Duration heartsEvery;

  /// Hearts came back from a TV: its name, how many.
  void Function(String tvName, int hearts)? onHearts;

  FamilyPostNeeds? _needs;
  late http.Client _client;

  /// A phone, a tablet or a computer; a TV never sends.
  static bool get canSend => !DeviceTypeService.television && !isAppleTv;

  /// After `PlayOnTv.instance.attach`.
  void attach(StorageService storage, CloudSyncService sync) {
    if (!canSend) return;
    final play = PlayOnTv.instance;
    wire(FamilyPostNeeds(
      notes: StorageFamilyNotes(storage),
      folder: () async => Directory(
          '${(await getApplicationSupportDirectory()).path}/family_photos_out'),
      identity: play.identity,
      defaultName: play.sender.name,
      profileName: () => _profileName(storage),
      accesses: sync.playOnTvAccesses,
      devicesOn: (access) async => access.viewer == null
          ? await play.sender.syncedDevices()
          : await play.sender.syncedDevicesOn?.call(access) ?? const [],
      discover: () => play.sender.discover(probe: PlayOnTvBeacon.photoProbe),
      relay: FamilyRelay.shared,
    ));
    // Once the app's own start is over: what waits goes out.
    Timer(const Duration(seconds: 8), () => unawaited(_wake()));
  }

  /// The profile in use, unless it is still called "Main".
  static String? _profileName(StorageService storage) {
    final p = storage
        .getViewerProfiles()
        .where((p) => p.id == storage.getActiveViewerId())
        .firstOrNull;
    if (p == null || (p.isMain && p.name == 'Main')) return null;
    final name = p.name.trim();
    return name.isEmpty ? null : name;
  }

  @visibleForTesting
  void wire(FamilyPostNeeds needs) {
    _needs = needs;
    _client = needs.client ?? http.Client();
    _box = FamilyOutbox(needs.folder);
  }

  FamilyOutbox _box = FamilyOutbox(() async => throw StateError('not wired'));
  Future<void>? _loading;

  Future<void> _load() => _loading ??= () async {
        final needs = _needs;
        if (needs == null) return;
        _tvs = _Tv.listFrom(needs.notes.read(_kTvs));
        await _box.load();
        await _tidy();
        notifyListeners();
      }();

  // ------------------------------------------------------------------- name

  static const _kName = 'name', _kTvs = 'tvs';

  @override
  String get name {
    final given = _givenName;
    if (given.isNotEmpty) return given;
    final other = familyText(_needs?.defaultName() ?? '', 40);
    return other.isEmpty ? 'Phone' : other;
  }

  @override
  bool get named => _givenName.isNotEmpty;

  /// Typed here, else the profile's.
  String get _givenName {
    final saved = familyText(_needs?.notes.read(_kName) ?? '', 40);
    return saved.isNotEmpty
        ? saved
        : familyText(_needs?.profileName?.call() ?? '', 40);
  }

  @override
  Future<void> setName(String name) async {
    final clean = familyText(name, 40);
    await _needs?.notes.write(_kName, clean.isEmpty ? null : clean);
    notifyListeners();
  }

  // -------------------------------------------------------------------- TVs

  List<_Tv> _tvs = [];

  _Tv? _tv(String key) => _tvs.where((t) => t.key == key).firstOrNull;

  bool _waitsFor(_Tv tv) =>
      _box.entries.any((e) => e.tvKey == tv.key && _onItsWay(e));

  static bool _onItsWay(FamilyOutboxEntry e) =>
      e.state == FamilyPostState.waiting ||
      e.state == FamilyPostState.sending ||
      e.state == FamilyPostState.asking;

  @override
  List<FamilyTv> get tvs {
    if (_needs != null) unawaited(_load());
    final list = [
      for (final t in _tvs)
        if (t.known || t.wifi || t.own || _waitsFor(t))
          FamilyTv(
            key: t.key,
            name: t.name,
            reach: t.wifi
                ? FamilyTvReach.wifi
                : t.away
                    ? FamilyTvReach.away
                    : FamilyTvReach.off,
            own: t.own,
            known: t.known || t.own,
          ),
    ];
    return list
      ..sort((a, b) {
        if (a.reach != b.reach) return a.reach.index.compareTo(b.reach.index);
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
  }

  @override
  bool get looking => _looking != null;
  Future<void>? _looking;

  @override
  Future<void> lookForTvs() {
    if (_needs == null) return Future.value();
    return _looking ??= () async {
      try {
        await _look();
      } catch (e) {
        debugPrint('FamilyPhotos: looking for TVs failed (${e.runtimeType})');
      } finally {
        _looking = null;
        notifyListeners();
      }
      // Behind the list: the TVs of this home give their card, hearts come
      // in, what waits goes out.
      unawaited(_afterLook());
    }();
  }

  Future<List<PlayOnTvSyncAccess>> _accesses() async {
    try {
      return await _needs!.accesses();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _look() async {
    await _load();
    final needs = _needs!;
    notifyListeners();
    final me = await needs.identity();
    final accesses = await _accesses();
    for (final t in _tvs) {
      t.met = false;
    }
    var complete = true;
    final onWifi = needs.discover();
    await Future.wait([
      for (final a in accesses)
        needs.devicesOn(a).then((devices) {
          for (final d in devices) {
            _meetSynced(d, me.id);
          }
          notifyListeners();
        }).catchError((Object e) {
          complete = false;
          debugPrint('FamilyPhotos: a sync\'s devices are unavailable '
              '(${e.runtimeType})');
        }),
    ]);
    final found = await onWifi;
    for (final t in _tvs) {
      t.wifi = false;
    }
    for (final tv in found) {
      final id = tv.id;
      if (id == null || id == me.id || tv.address == null) continue;
      _meetOnWifi(tv, accesses);
    }
    if (complete) {
      // Left the sync (or this phone did): one like any other now.
      for (final t in _tvs) {
        if (!t.met) t.own = false;
      }
    }
    notifyListeners();
    // A TV that didn't hear the probe may still answer where it was last
    // time (a router that keeps such packets to itself).
    await Future.wait([
      for (final t in _tvs)
        if (!t.wifi && t.host != null && (t.known || t.own))
          _hello(t, accesses).then((h) => t.wifi = h != null),
    ]);
    await _askWhoIsOn(_tvs);
    await _saveTvs();
    debugPrint('FamilyPhotos: ${tvs.length} TV(s): '
        '${_tvs.where((t) => t.wifi).length} on the Wi-Fi, '
        '${_tvs.where((t) => !t.wifi && t.away).length} open elsewhere, '
        '${_tvs.where((t) => t.known).length} with a card');
  }

  Future<void> _askWhoIsOn(Iterable<_Tv> which) async {
    final places = {
      for (final t in which)
        if (t.known) t.place!,
    };
    final on = await _needs!.relay.on(places);
    for (final t in which) {
      t.away = on != null && t.place != null && on.contains(t.place);
      t.askedAt = _now();
    }
  }

  void _meetSynced(PlayOnTvSyncedDevice d, String myId) {
    if (d.kind != 'tv' && d.kind != 'computer') return;
    if (d.receiverId != null && d.receiverId == myId) return;
    final id = d.receiverId;
    var tv = (id == null ? null : _tvs.where((t) => t.id == id).firstOrNull) ??
        _tvs.where((t) => t.slots.contains(d.slot)).firstOrNull ??
        _sameName(d.name, id);
    // It takes photos only once that is turned on there (off to start).
    if (tv == null && !(d.features?.contains(kFamilyPhotosFeature) ?? false)) {
      return;
    }
    if (tv == null) {
      _tvs.add(tv = _Tv(key: id ?? 'slot:${d.slot}', name: d.name));
    }
    if (id != null) tv = _giveId(tv, id);
    tv
      ..name = d.name
      ..kind = d.kind
      ..own = true
      ..met = true
      ..slots.add(d.slot);
    if (d.lanHost != null && d.lanPort != null && !tv.wifi) {
      tv
        ..host = d.lanHost
        ..port = d.lanPort;
    }
  }

  void _meetOnWifi(PlayOnTvTv found, List<PlayOnTvSyncAccess> accesses) {
    final id = found.id!;
    final own = found.syncTag.isNotEmpty &&
        accesses.any((a) => a.keys.tagFor(id) == found.syncTag);
    var tv = _tvs.where((t) => t.id == id).firstOrNull ??
        (own ? _sameName(found.name, id) : null);
    if (tv == null) _tvs.add(tv = _Tv(key: id, name: found.name));
    tv = _giveId(tv, id);
    tv
      ..name = found.name
      ..kind = found.kind
      ..own = tv.own || own
      ..met = tv.met || own
      ..wifi = true
      ..missedAt = null
      ..host = found.address!.address
      ..port = found.port;
  }

  /// A TV of this home whose sync label doesn't say its id yet, and the same
  /// TV on the Wi-Fi.
  _Tv? _sameName(String name, String? id) => _tvs
      .where((t) =>
          t.own &&
          (t.id == null || id == null) &&
          t.name.toLowerCase() == name.toLowerCase())
      .firstOrNull;

  /// [tv] turns out to be the TV [id]: two records of one TV become one.
  _Tv _giveId(_Tv tv, String id) {
    if (tv.id == id) return tv;
    final other = _tvs.where((t) => t.id == id && t != tv).firstOrNull;
    if (other == null) {
      // Another id under an old slot: that TV was set up anew.
      if (tv.id != null) {
        tv
          ..pub = null
          ..place = null;
      }
      return tv..id = id;
    }
    _tvs.remove(tv);
    other
      ..slots.addAll(tv.slots)
      ..own = other.own || tv.own
      ..met = other.met || tv.met
      ..wifi = other.wifi || tv.wifi;
    for (final e in _box.entries) {
      if (e.tvKey == tv.key) e.tvKey = other.key;
    }
    return other;
  }

  Future<void> _saveTvs() async {
    final sent = {for (final e in _box.entries) e.tvKey};
    await _needs?.notes.write(
        _kTvs,
        jsonEncode([
          for (final t in _tvs)
            if (t.known || sent.contains(t.key)) t.toJson(),
        ]));
  }

  @override
  Future<void> leave(String tvKey) async {
    await _load();
    final tv = _tv(tvKey);
    if (tv == null) return;
    _tvs.remove(tv);
    await _box.drop([
      for (final e in _box.entries)
        if (e.tvKey == tvKey && e.state != FamilyPostState.arrived) e,
    ]);
    debugPrint('FamilyPhotos: a TV was taken off this phone\'s list');
    notifyListeners();
    await _saveTvs();
  }

  // ------------------------------------------------------------------- code

  FamilyInviteGuest? _guest;

  @override
  Future<FamilyJoinResult> join(String code,
      {void Function(String tvName, String check)? onCheck}) async {
    final needs = _needs;
    final digits = familyCode(code);
    if (needs == null) return FamilyJoinResult.unavailable;
    if (digits == null) return FamilyJoinResult.wrongCode;
    await _load();
    cancelJoin();
    final guest = _guest = FamilyInviteGuest(needs.relay);
    final me = await needs.identity();
    final (result, card) = await guest.join(digits,
        myKey: me.publicKeyText, myName: name, onCheck: onCheck);
    if (_guest == guest) _guest = null;
    if (card == null) return result;
    var tv = _tvs.where((t) => t.id == card.id).firstOrNull;
    if (tv == null) _tvs.add(tv = _Tv(key: card.id, name: card.name));
    tv
      ..learn(card)
      ..quietUntil = null
      ..away = true
      ..askedAt = _now();
    // What it refused before goes again.
    for (final e in _box.entries) {
      if (e.tvKey == tv.key && e.state == FamilyPostState.refused) {
        e
          ..state = FamilyPostState.waiting
          ..queuedAt = _now();
      }
    }
    notifyListeners();
    await _saveTvs();
    unawaited(_pump());
    return result;
  }

  @override
  void cancelJoin() {
    _guest?.cancel();
    _guest = null;
  }

  // ----------------------------------------------------------------- outbox

  /// How long a photo waits for its TV, and what arrived stays on the list.
  static const _patience = Duration(days: 30);
  static const _maxArrived = 100;

  @override
  List<FamilyPosted> get posted {
    if (_needs != null) unawaited(_load());
    final list = [
      for (final e in _box.entries)
        FamilyPosted(
          id: e.id,
          photoId: e.photoId,
          tvKey: e.tvKey,
          tvName: e.tvName,
          words: e.words,
          sentAt: e.sentAt,
          state: e.state,
          heart: e.heart,
          preview: _box.path(e.photoId),
          batch: e.batch?.id,
        ),
    ];
    return list..sort((a, b) => b.sentAt.compareTo(a.sentAt));
  }

  @override
  Future<void> send(Uint8List jpeg,
      {String words = '',
      required Iterable<String> to,
      FamilyBatch? batch}) async {
    await _load();
    final tvs = [
      for (final key in to.toSet())
        if (_tv(key) case final tv?) tv,
    ];
    if (tvs.isEmpty) return;
    final photoId = randomPlayOnTvId();
    await _box.addPhoto(photoId, jpeg);
    final now = _now();
    for (final tv in tvs) {
      tv.quietUntil = null;
      _box.entries.add(FamilyOutboxEntry(
        id: randomPlayOnTvId(),
        photoId: photoId,
        tvKey: tv.key,
        tvName: tv.name,
        words: familyText(words, FamilyPhoto.maxWords),
        sentAt: now,
        batch: batch,
      ));
    }
    debugPrint('FamilyPhotos: a photo for ${tvs.length} TV(s) '
        '(${jpeg.length ~/ 1024} KB)');
    await _box.save();
    await _saveTvs();
    notifyListeners();
    unawaited(_pump());
  }

  @override
  Future<Map<String, int>> roomOn(Iterable<String> tvs) async {
    await _load();
    final rooms = <String, int>{};
    await Future.wait([
      for (final key in tvs.toSet())
        // One that doesn't know this phone would ask its viewer.
        if (_tv(key) case final tv? when tv.known && _canReach(tv))
          _deliver(tv, FamilyLetterKind.card)
              .timeout(const Duration(seconds: 6))
              .then((reply) {
            if (reply?.room case final room?) rooms[key] = room;
          }).catchError((Object _) {}),
    ]);
    return rooms;
  }

  @override
  Future<void> retry() async {
    await _load();
    for (final e in _box.entries) {
      if (e.state == FamilyPostState.refused ||
          e.state == FamilyPostState.full ||
          e.state == FamilyPostState.failed) {
        e
          ..state = FamilyPostState.waiting
          ..queuedAt = _now();
      }
    }
    for (final t in _tvs) {
      t.quietUntil = t.missedAt = null;
    }
    notifyListeners();
    await _box.save();
    await lookForTvs();
  }

  @override
  Future<void> forget(String postedId) async {
    await _load();
    await _box.drop([
      for (final e in _box.entries)
        if (e.id == postedId) e,
    ]);
    notifyListeners();
  }

  /// Gives up on what waited too long, and lets go of what is long there.
  Future<void> _tidy() async {
    final now = _now();
    var changed = false;
    for (final e in _box.entries) {
      if (e.state == FamilyPostState.waiting &&
          now.difference(e.queuedAt) > _patience) {
        e.state = FamilyPostState.failed;
        changed = true;
        debugPrint('FamilyPhotos: a photo waited 30 days: given up');
      }
    }
    var arrived = 0;
    final byAge = [..._box.entries]
      ..sort((a, b) => b.sentAt.compareTo(a.sentAt));
    final gone = [
      for (final e in byAge)
        if (e.state == FamilyPostState.arrived
            ? now.difference(e.sentAt) > _patience || ++arrived > _maxArrived
            : !_onItsWay(e) && now.difference(e.queuedAt) > _patience * 2)
          e,
    ];
    if (gone.isNotEmpty) {
      await _box.drop(gone);
    } else if (changed) {
      await _box.save();
    }
  }

  // --------------------------------------------------------------- sending

  bool _front = true;
  Timer? _tick;
  int _ticks = 0;

  /// VesperTV came to the front / left it.
  void resume() {
    _front = true;
    if (_needs != null) unawaited(_wake());
  }

  void hidden() {
    _front = false;
    _tick?.cancel();
    _tick = null;
    _newsTick?.cancel();
    _newsTick = null;
  }

  /// Quietly: only when something waits, or hearts may have come.
  Future<void> _wake({bool news = true}) async {
    if (_needs == null) return;
    await _load();
    await _tidy();
    if (!_front) return;
    // Coming back, the TV is searched for again: it may be on now, maybe at
    // another address. The minute's try in between uses what is known.
    if (_box.entries.any((e) =>
        e.state == FamilyPostState.waiting &&
        (news || !_canReach(_tv(e.tvKey))))) {
      return lookForTvs();
    }
    unawaited(_pump());
    if (news) await _news();
  }

  /// There is an address to try without searching the network.
  static bool _canReach(_Tv? tv) => tv != null && (tv.host != null || tv.known);

  Future<void> _afterLook() async {
    _behind++;
    try {
      for (final t in [..._tvs]) {
        if (t.own && t.wifi && !t.known) {
          await _deliver(t, FamilyLetterKind.card);
          notifyListeners();
        }
      }
      unawaited(_pump());
      await _news();
    } finally {
      _behind--;
    }
  }

  int _behind = 0;

  @visibleForTesting
  bool get ticking => _tick != null;

  /// Something is on its way or being asked right now.
  @visibleForTesting
  bool get busy =>
      _looking != null || _behind > 0 || _tvs.any((t) => t.working);

  void _arm() {
    if (_tick != null ||
        !_front ||
        !_box.entries.any((e) => e.state == FamilyPostState.waiting)) {
      return;
    }
    _tick = Timer(retryEvery, () {
      _tick = null;
      _ticks++;
      // Every fifth minute the network is searched again: the TV may have
      // another address by now.
      if (_ticks % 5 == 0) {
        unawaited(lookForTvs());
      } else {
        unawaited(_wake(news: false));
      }
    });
  }

  /// A worker for each TV something waits for.
  Future<void> _pump() async {
    final now = _now();
    await Future.wait([
      for (final tv in [..._tvs])
        if (!tv.working &&
            _canReach(tv) &&
            !(tv.quietUntil?.isAfter(now) ?? false) &&
            _next(tv) != null)
          _work(tv),
    ]);
    _arm();
  }

  FamilyOutboxEntry? _next(_Tv tv) => _box.entries
      .where((e) => e.tvKey == tv.key && e.state == FamilyPostState.waiting)
      .firstOrNull;

  /// One photo after another, until one can't go now.
  Future<void> _work(_Tv tv) async {
    tv.working = true;
    try {
      for (var e = _next(tv); e != null; e = _next(tv)) {
        void now(FamilyPostState state) {
          if (e!.state == state || !_box.entries.contains(e)) return;
          e.state = state;
          notifyListeners();
        }

        now(FamilyPostState.sending);
        FamilyVerdict? verdict;
        try {
          final reply = await _deliver(tv, FamilyLetterKind.photo,
              entry: e, asking: () => now(FamilyPostState.asking));
          verdict = reply?.verdict;
        } catch (error) {
          debugPrint('FamilyPhotos: sending failed (${error.runtimeType})');
        }
        now(switch (verdict) {
          FamilyVerdict.saved ||
          FamilyVerdict.duplicate =>
            FamilyPostState.arrived,
          FamilyVerdict.refused => FamilyPostState.refused,
          FamilyVerdict.failed => FamilyPostState.failed,
          FamilyVerdict.full => FamilyPostState.full,
          _ => FamilyPostState.waiting,
        });
        if (verdict == FamilyVerdict.full) {
          // The rest of them won't fit either.
          for (final other in _box.entries) {
            if (other.tvKey == tv.key &&
                other.state == FamilyPostState.waiting &&
                other.batch?.id == e.batch?.id) {
              other.state = FamilyPostState.full;
            }
          }
        }
        if (verdict == FamilyVerdict.refused) {
          // This phone, not this photo: the others needn't try.
          for (final other in _box.entries) {
            if (other.tvKey == tv.key &&
                other.state == FamilyPostState.waiting) {
              other.state = FamilyPostState.refused;
            }
          }
        }
        if (verdict == FamilyVerdict.noanswer) {
          // Nobody looked at the question: not again and again.
          tv.quietUntil = _now().add(const Duration(minutes: 15));
        }
        if (e.state == FamilyPostState.arrived) {
          tv.arrivedAt = tv.newsAt = _now();
          tv.newsHold = null;
          _armNews();
        }
        await _box.save();
        if (e.state == FamilyPostState.waiting) break;
      }
    } finally {
      tv.working = false;
      notifyListeners();
    }
  }

  bool _watched = false;
  Timer? _newsTick;

  @override
  set watched(bool value) {
    if (_watched == value) return;
    _watched = value;
    _armNews();
  }

  /// Somebody who has just got a photo sends the heart within minutes.
  static const _heartLikely = Duration(minutes: 15);

  /// How long [tv] is left alone after it was asked for hearts. On the
  /// Wi-Fi it is a small question; elsewhere the relay counts them (240 an
  /// hour for one TV).
  Duration _newsGap(_Tv tv) =>
      tv.newsHold ??
      heartsEvery *
          (_watched
              ? tv.wifi
                  ? 1
                  : 6
              : tv.wifi
                  ? 3
                  : 12);

  Duration _newsWait(_Tv tv, DateTime now) => tv.newsAt == null
      ? Duration.zero
      : _newsGap(tv) - now.difference(tv.newsAt!);

  /// The next question for hearts, while one may come: the page is open, or
  /// a photo has just arrived.
  void _armNews() {
    _newsTick?.cancel();
    _newsTick = null;
    if (!_front) return;
    final now = _now();
    Duration? next;
    for (final tv in _tvs) {
      final fresh =
          tv.arrivedAt != null && now.difference(tv.arrivedAt!) < _heartLikely;
      if (!(_watched || fresh) ||
          !_canReach(tv) ||
          !_box.entries.any(
              (e) => e.tvKey == tv.key && e.state == FamilyPostState.arrived)) {
        continue;
      }
      final wait = _newsWait(tv, now);
      if (next == null || wait < next) next = wait;
    }
    if (next == null) return;
    final least = heartsEvery ~/ 10;
    _newsTick = Timer(next < least ? least : next, () => unawaited(_news()));
  }

  /// Hearts on photos of the last 30 days, [_newsGap] apart for each TV.
  Future<void> _news() async {
    try {
      await _askHearts();
    } finally {
      _armNews();
    }
  }

  Future<void> _askHearts() async {
    for (final tv in [..._tvs]) {
      if (!_front) return;
      final now = _now();
      final mine = [
        for (final e in _box.entries)
          if (e.tvKey == tv.key && e.state == FamilyPostState.arrived) e,
      ];
      if (mine.isEmpty ||
          !_canReach(tv) ||
          _newsWait(tv, now) > Duration.zero) {
        continue;
      }
      tv
        ..newsAt = now
        // Until it answers: not on right now, tried again in a while.
        ..newsHold = heartsEvery * 6;
      final FamilyReply? reply;
      try {
        reply = await _deliver(tv, FamilyLetterKind.news);
      } catch (_) {
        continue;
      }
      final hearts = reply?.hearts;
      if (hearts == null) {
        // It doesn't want to hear from this phone.
        if (reply != null) tv.newsHold = heartsEvery * 60;
        continue;
      }
      tv.newsHold = null;
      var changed = false, came = 0;
      for (final e in mine) {
        final heart = hearts.contains(e.photoId);
        if (e.heart == heart) continue;
        e.heart = heart;
        changed = true;
        if (heart) came++;
      }
      if (changed) {
        debugPrint('FamilyPhotos: $came heart(s) came back');
        notifyListeners();
        await _box.save();
        if (came > 0) onHearts?.call(tv.name, came);
      }
    }
  }

  // --------------------------------------------------------------- delivery

  /// The answer of [tv] to one letter, over the Wi-Fi or else the relay;
  /// null = it isn't reached now.
  Future<FamilyReply?> _deliver(_Tv tv, FamilyLetterKind kind,
      {FamilyOutboxEntry? entry, VoidCallback? asking}) async {
    final needs = _needs!;
    final me = await needs.identity();
    final jpeg = entry == null ? null : await _box.photo(entry.photoId);
    if (entry != null && jpeg == null) {
      return const FamilyReply(FamilyVerdict.failed);
    }
    final bodyKey = jpeg == null ? null : familyRandom(32);
    final letter = FamilyLetter(
      kind: kind,
      senderKey: me.publicKeyText,
      senderName: name,
      photoId: entry?.photoId ?? '',
      words: entry?.words ?? '',
      sentAt: entry?.sentAt.millisecondsSinceEpoch ?? 0,
      bodyKey: bodyKey,
      batch: entry?.batch,
    );
    // Sealed once, whatever way it goes.
    Uint8List? sealed;
    Future<Uint8List?> photo() async => jpeg == null
        ? null
        : sealed ??= await sealFamilyPhoto(bodyKey!, jpeg, entry!.photoId);

    // Away from home its address there answers nothing, slowly: tried once a
    // minute when there is the other way.
    final justMissed = tv.missedAt != null &&
        _now().difference(tv.missedAt!) < const Duration(minutes: 1);
    if (tv.host != null && !(justMissed && tv.known && !needs.relay.gone)) {
      final accesses = await _accesses();
      for (var turn = 0; turn < 2; turn++) {
        final hello = await _hello(tv, accesses);
        tv.wifi = hello != null;
        if (hello == null) break;
        final (reply, again) =
            await _overWifi(tv, hello, me, letter, photo, asking);
        if (reply != null) {
          _logged(kind, 'over the Wi-Fi', reply);
          await _learn(tv, reply);
          return reply;
        }
        if (!again) break;
      }
    }
    if (!tv.known || needs.relay.gone) return null;
    // Asked first: a photo isn't uploaded for a TV that is off.
    if (!tv.away ||
        tv.askedAt == null ||
        _now().difference(tv.askedAt!) > const Duration(minutes: 1)) {
      await _askWhoIsOn([tv]);
    }
    if (!tv.away) return null;
    final reply = await _throughRelay(tv, me, letter, photo);
    if (reply != null) {
      _logged(kind, 'through the relay', reply);
      await _learn(tv, reply);
    }
    return reply;
  }

  /// Hearts are asked for every few seconds on the open page: only what
  /// went wrong is worth a line.
  static void _logged(FamilyLetterKind kind, String via, FamilyReply reply) {
    if (kind == FamilyLetterKind.news && reply.verdict == FamilyVerdict.ok) {
      return;
    }
    debugPrint('FamilyPhotos: ${kind.name} $via: ${reply.verdict.name}');
  }

  Future<void> _learn(_Tv tv, FamilyReply reply) async {
    final card = reply.card;
    if (card == null || !_tvs.contains(tv) || card.id != tv.id) return;
    if (tv.learn(card)) {
      await _saveTvs();
      notifyListeners();
    }
  }

  /// `hello` of the TV at [tv]'s address, when it is that TV.
  Future<_Hello?> _hello(_Tv tv, List<PlayOnTvSyncAccess> accesses) async {
    final hello = await _askHello(tv, accesses);
    tv.missedAt = hello == null ? _now() : null;
    return hello;
  }

  Future<_Hello?> _askHello(_Tv tv, List<PlayOnTvSyncAccess> accesses) async {
    final host = tv.host, port = tv.port;
    if (host == null || port == null) return null;
    final base =
        Uri(scheme: 'http', host: host, port: port, path: kFamilyPhotosPath);
    final Map<Object?, Object?> json;
    try {
      final res = await _client
          .get(base.resolve('hello'))
          .timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return null;
      json = jsonDecode(res.body) as Map;
    } catch (_) {
      return null;
    }
    final id = json['id'], challenge = json['c'], pub = json['pub'];
    if (id is! String || challenge is! String || pub is! String) return null;
    final tags = json['st'];
    final access = tags is! List
        ? null
        : accesses.where((a) => tags.contains(a.keys.tagFor(id))).firstOrNull;
    if (tv.id == null) {
      // Only its sync label was known: it must be one of that sync.
      if (access == null) return null;
      _giveId(tv, id);
    }
    // An old address that is somebody else's TV by now, or something that
    // only says it is this one.
    if (tv.id != id || (tv.pub != null && tv.pub != pub)) return null;
    return _Hello(base, challenge, pub, access);
  }

  /// (answer, true = ask for a new challenge and try once more).
  Future<(FamilyReply?, bool)> _overWifi(
      _Tv tv,
      _Hello hello,
      PlayOnTvIdentity me,
      FamilyLetter letter,
      Future<Uint8List?> Function() photo,
      VoidCallback? asking) async {
    final access = hello.access;
    final theirs = decodePlayOnTvB64(hello.pub);
    if (theirs == null || theirs.length != 32) return (null, false);
    final mode = access != null ? 'sync' : 'pair';
    final key = access?.keys.key ?? await me.pairKey(theirs);
    final body = FamilyEnvelope(
      open: {
        'm': mode,
        'c': hello.challenge,
        if (access != null)
          's': access.keys.tagFor(tv.id!)
        else
          'k': me.publicKeyText,
      },
      letter: await sealFamilyJson(
          key, letter.toJson(), FamilyAad.lan(mode, tv.id!, hello.challenge)),
      photo: await photo(),
    ).pack();
    // A TV that doesn't know this phone asks its viewer, up to a minute.
    final asks = access == null && !tv.known;
    final hint = asks && asking != null
        ? Timer(const Duration(milliseconds: 1500), asking)
        : null;
    try {
      final res = await _client
          .post(hello.base.resolve('send'),
              headers: {'content-type': 'application/octet-stream'}, body: body)
          .timeout(Duration(seconds: asks ? 100 : 60));
      switch (res.statusCode) {
        case 200:
          return (
            FamilyReply.fromJson(await openFamilyJson(
                key, res.bodyBytes, FamilyAad.answer(hello.challenge))),
            false
          );
        case 409:
          return (null, true);
        case 413:
          return (const FamilyReply(FamilyVerdict.failed), false);
        case 429 || 503:
          return (const FamilyReply(FamilyVerdict.busy), false);
      }
      return (null, false);
    } catch (_) {
      return (null, false);
    } finally {
      hint?.cancel();
    }
  }

  Future<FamilyReply?> _throughRelay(_Tv tv, PlayOnTvIdentity me,
      FamilyLetter letter, Future<Uint8List?> Function() photo) async {
    final theirs = decodePlayOnTvB64(tv.pub);
    if (theirs == null || theirs.length != 32) return null;
    final key = await me.pairKey(theirs);
    final id = randomPlayOnTvId();
    final (sent, bytes) = await _needs!.relay.send(
        tv.place!,
        id,
        FamilyEnvelope(
          letter: await sealFamilyJson(
              key, letter.toJson(), FamilyAad.relay(tv.place!, id)),
          photo: await photo(),
        ).pack());
    switch (sent) {
      case FamilySent.answered:
        // It couldn't open the letter: it doesn't know this phone (any
        // more).
        if (bytes == null || bytes.length < 2) {
          return const FamilyReply(FamilyVerdict.refused);
        }
        return FamilyReply.fromJson(
            await openFamilyJson(key, bytes, FamilyAad.answer(id)));
      case FamilySent.off:
        tv.away = false;
        return null;
      case FamilySent.busy:
        return const FamilyReply(FamilyVerdict.busy);
      case FamilySent.noAnswer || FamilySent.unreachable:
        return null;
    }
  }
}

class _Hello {
  const _Hello(this.base, this.challenge, this.pub, this.access);
  final Uri base;
  final String challenge, pub;

  /// The sync this phone and the TV are both on.
  final PlayOnTvSyncAccess? access;
}

class _Tv {
  _Tv({
    required this.key,
    required this.name,
    this.id,
    this.pub,
    this.place,
    Set<String>? slots,
    this.host,
    this.port,
    this.kind = 'tv',
    this.own = false,
  }) : slots = slots ?? {};

  /// What the pages and the photos on their way call it: never changes.
  final String key;
  String name, kind;
  String? id, pub, place;

  /// Its places on this phone's syncs.
  final Set<String> slots;
  String? host;
  int? port;
  bool own;

  /// Its card is here: it let this phone in.
  bool get known => id != null && pub != null && place != null;

  // This run only.
  bool wifi = false, away = false, working = false;

  /// Seen on a sync by the look going on.
  bool met = false;
  DateTime? askedAt, quietUntil;

  /// Asked for hearts; a photo arrived there.
  DateTime? newsAt, arrivedAt;

  /// It gave no hearts: left alone this long instead of the usual.
  Duration? newsHold;

  /// When its address last gave no answer.
  DateTime? missedAt;

  /// True when something is new.
  bool learn(FamilyCard card) {
    if (id == card.id &&
        pub == card.publicKey &&
        place == card.place &&
        name == card.name) {
      return false;
    }
    id = card.id;
    pub = card.publicKey;
    place = card.place;
    name = card.name;
    kind = card.kind;
    return true;
  }

  Map<String, Object?> toJson() => {
        'y': key,
        'n': name,
        'd': kind,
        if (id != null) 'i': id,
        if (pub != null) 'p': pub,
        if (place != null) 'a': place,
        if (slots.isNotEmpty) 's': slots.toList(),
        if (host != null) 'h': host,
        if (port != null) 'o': port,
        if (own) 'w': true,
      };

  static List<_Tv> listFrom(String? raw) {
    String? text(Object? v) => v is String ? v : null;
    try {
      final list = jsonDecode(raw ?? '');
      return [
        if (list is List)
          for (final e in list)
            if (e is Map && e['y'] is String && e['n'] is String)
              _Tv(
                key: e['y'] as String,
                name: e['n'] as String,
                kind: text(e['d']) ?? 'tv',
                id: text(e['i']),
                pub: text(e['p']),
                place: text(e['a']),
                slots: {
                  if (e['s'] is List)
                    for (final s in e['s'] as List)
                      if (s is String) s,
                },
                host: text(e['h']),
                port: e['o'] is num ? (e['o'] as num).toInt() : null,
                own: e['w'] == true,
              ),
      ];
    } catch (_) {
      return [];
    }
  }
}
