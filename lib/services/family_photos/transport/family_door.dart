// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';

import '../../../utils/build_safe_notifier.dart';
import '../../../utils/desktop_platform.dart';
import '../../cloud_sync_service.dart';
import '../../play_on_tv/play_on_tv.dart';
import '../../play_on_tv/play_on_tv_receiver.dart';
import '../../storage_service.dart';
import '../family_album.dart';
import '../family_photo.dart';
import '../family_post.dart';
import 'family_invite_host.dart';
import 'family_notes.dart';
import 'family_relay.dart';
import 'family_visit_host.dart';
import 'family_visit_page.dart';
import 'family_wire.dart';

/// "Let {name} send photos to this TV?" on screen: true = yes, false = no
/// (not asked again for 10 minutes), null = no answer (Back, left alone, the
/// question taken away). Must complete by itself within a minute or so.
typedef FamilyAskAllow = Future<bool?> Function(String name);

/// What the door needs from the rest of the app.
class FamilyDoorNeeds {
  const FamilyDoorNeeds({
    required this.notes,
    required this.album,
    required this.enabled,
    required this.identity,
    required this.name,
    this.kind = 'tv',
    required this.accesses,
    required this.relay,
    this.otherQuestion = _never,
    this.address = _nowhere,
    this.page = FamilyVisitPage.html,
    this.overPage = FamilyVisitPage.over,
  });

  final FamilyNotes notes;
  final FamilyAlbum album;

  /// Family photos is on here (its setting is the app's).
  final bool Function() enabled;
  final Future<PlayOnTvIdentity> Function() identity;

  /// This TV's name on the phones, and 'tv' or 'computer'.
  final String Function() name;
  final String kind;

  /// Every sync this TV is on: the household's and its profiles'.
  final Future<List<PlayOnTvSyncAccess>> Function() accesses;
  final FamilyRelay relay;

  /// Play on TV is asking its viewer about a phone right now.
  final bool Function() otherQuestion;

  /// Where this TV answers on the home network now.
  final Future<({String host, int port})?> Function() address;

  /// The page a phone's browser gets from the QR code, and the one it gets
  /// when that code has ended.
  final Future<String> Function() page;
  final String Function() overPage;

  static bool _never() => false;
  static Future<({String host, int port})?> _nowhere() async => null;
}

/// The TV's side of Family photos: takes photos while VesperTV is open and
/// hands them to the album (dev-notes/family-photos.md "How a photo
/// travels").
///
/// Two ways in: this TV's own small server on the home network (Play on
/// TV's, [PlayOnTvPhotos]) and one poll on the relay, only while somebody is
/// let in. Who may send: a phone of one of this TV's syncs at once, anyone
/// else after the viewer said yes ([askAllow], or the code page). Being
/// allowed to PLAY here says nothing about photos: they have their own list.
class FamilyDoor extends ChangeNotifier
    with BuildSafeNotifier
    implements FamilyPhotoDoor, PlayOnTvPhotos {
  FamilyDoor({
    this.askTimeout = const Duration(seconds: 75),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static final FamilyDoor instance = FamilyDoor();

  final DateTime Function() _now;

  /// The longest a question counts as open, whatever [askAllow] does.
  final Duration askTimeout;

  FamilyDoorNeeds? _needs;

  /// Set by the app; null = nobody new is let in over the Wi-Fi.
  FamilyAskAllow? askAllow;

  /// Past the splash, a profile chosen: a question can be shown.
  bool Function()? ready;
  bool get _isReady => ready?.call() ?? true;

  /// A TV box, an Apple TV or a computer.
  static bool get canReceive => PlayOnTv.canReceive;

  /// After `PlayOnTv.instance.attach`. [enabled] is asked each time;
  /// [enabledChanged] tells when its answer changed.
  void attach(StorageService storage, CloudSyncService sync, FamilyAlbum album,
      {required bool Function() enabled}) {
    if (!canReceive) return;
    final play = PlayOnTv.instance;
    wire(FamilyDoorNeeds(
      notes: StorageFamilyNotes(storage),
      album: album,
      enabled: enabled,
      identity: play.identity,
      name: () => play.name,
      kind: isDesktop ? 'computer' : 'tv',
      accesses: sync.playOnTvAccesses,
      relay: FamilyRelay.shared,
      otherQuestion: () => play.asking,
      address: play.address,
    ));
    play.photos = this;
    unawaited(play.photosChanged());
  }

  @visibleForTesting
  void wire(FamilyDoorNeeds needs) {
    _needs = needs;
    _senders = _Sender.listFrom(needs.notes.read(_kSenders));
    _removed = _stringsFrom(needs.notes.read(_kRemoved));
    _taken = _stringsFrom(needs.notes.read(_kTaken));
    notifyListeners();
  }

  /// Family photos was turned on or off.
  Future<void> enabledChanged() async {
    debugPrint('FamilyPhotos: turned ${taking ? 'on' : 'off'} here');
    if (!taking) {
      _run++;
      closeInvite();
      closeVisit();
    }
    await PlayOnTv.instance.photosChanged();
    notifyListeners();
  }

  @override
  bool get taking => _needs?.enabled() ?? false;

  // ---------------------------------------------------------------- senders

  static const _kSenders = 'senders',
      _kRemoved = 'removed',
      _kTaken = 'taken',
      _kPlace = 'place';
  static const _maxSenders = 40, _maxRemoved = 60, _maxTaken = 400;

  List<_Sender> _senders = [];

  /// Phones taken off the list: refused until a code lets them in again.
  List<String> _removed = [];

  /// Ids of photos that came in, deleted ones too: a photo sent again (a
  /// lost answer, a copy of the message) doesn't come back.
  List<String> _taken = [];

  @override
  List<FamilySender> get senders => [
        for (final own in [true, false])
          for (final s in _senders)
            if (s.own == own)
              FamilySender(key: s.key, name: s.name, own: s.own, since: s.since)
      ];

  _Sender? _sender(String key) =>
      _senders.where((s) => s.key == key).firstOrNull;

  @override
  Future<void> remove(String senderKey) async {
    final before = _senders.length;
    _senders.removeWhere((s) => s.key == senderKey);
    if (_senders.length == before) return;
    _removed
      ..remove(senderKey)
      ..add(senderKey);
    while (_removed.length > _maxRemoved) {
      _removed.removeAt(0);
    }
    debugPrint('FamilyPhotos: a phone was taken off the list '
        '(${_senders.length} left)');
    notifyListeners();
    await _saveSenders();
  }

  Future<void> _letIn(String key, String name, {required bool own}) async {
    _removed.remove(key);
    _blocked.remove(key);
    _senders
      ..removeWhere((s) => s.key == key)
      ..add(_Sender(key: key, name: name, own: own, since: _now()));
    while (_senders.length > _maxSenders) {
      _senders.removeAt(0);
    }
    debugPrint('FamilyPhotos: a phone may send here now '
        '(${own ? 'own' : 'let in'}, ${_senders.length} in all)');
    notifyListeners();
    await _saveSenders();
    _follow();
  }

  Future<void> _saveSenders() async {
    final notes = _needs?.notes;
    if (notes == null) return;
    await notes.write(
        _kSenders, jsonEncode([for (final s in _senders) s.toJson()]));
    await notes.write(_kRemoved, jsonEncode(_removed));
  }

  static List<String> _stringsFrom(String? raw) {
    try {
      final list = jsonDecode(raw ?? '');
      return [
        if (list is List)
          for (final e in list)
            if (e is String) e,
      ];
    } catch (_) {
      return [];
    }
  }

  // --------------------------------------------------------- the home network

  bool _listening = false;

  @override
  void listening(bool on) {
    _listening = on;
    if (on) {
      _follow();
      // Back in front: the address may be another one.
      unawaited(_visitHost?.reached());
    } else {
      _run++;
    }
  }

  /// One-time challenges handed out by `hello`.
  final _challenges = <String, DateTime>{};
  static const _challengeLife = Duration(seconds: 90);

  /// Requests per address in the current minute.
  final _hits = <String, int>{};
  int _hitsMinute = 0;

  /// A photo is two requests, and a phone sends a batch of them as fast as
  /// this TV takes them.
  static const _hitsPerMinute = 600;

  /// Photos being read off the network now: memory for a few at most.
  int _reading = 0;
  static const _readingAtOnce = 4;

  bool _count(String address) {
    final minute = _now().millisecondsSinceEpoch ~/ 60000;
    if (minute != _hitsMinute) {
      _hitsMinute = minute;
      _hits.clear();
    }
    return (_hits[address] = (_hits[address] ?? 0) + 1) <= _hitsPerMinute;
  }

  @override
  Future<void> serve(HttpRequest request, String address) async {
    final res = request.response;
    final needs = _needs;
    if (needs == null || !taking) return _status(res, 404);
    final path = request.uri.path;
    if (path.startsWith(kFamilyVisitPath)) {
      return _serveVisit(needs, request, address);
    }
    if (!_count(address)) return _status(res, 429);
    if (request.method == 'GET' && path == '${kFamilyPhotosPath}hello') {
      final hello = await _hello(needs);
      res
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(hello));
      await res.close();
      return;
    }
    if (request.method != 'POST' || path != '${kFamilyPhotosPath}send') {
      return _status(res, 404);
    }
    if (request.contentLength > kFamilyMaxRequest) return _status(res, 413);
    if (_reading >= _readingAtOnce) return _status(res, 503);
    _reading++;
    final Uint8List? body;
    try {
      body = await _read(request).timeout(const Duration(seconds: 60));
    } on TimeoutException {
      return _status(res, 408);
    } finally {
      _reading--;
    }
    if (body == null) return _status(res, 413);
    final (status, answer) = await _fromWifi(needs, body);
    if (answer == null) return _status(res, status);
    res
      ..headers.contentType = ContentType.binary
      ..add(answer);
    await res.close();
  }

  /// Add pictures from phone, in the phone's browser ([FamilyVisitHost]).
  Future<void> _serveVisit(
      FamilyDoorNeeds needs, HttpRequest request, String address) async {
    final res = request.response;
    final host = _visitHost;
    final path = request.uri.path.substring(kFamilyVisitPath.length);
    final mine = host != null && path.split('/').first == host.id;
    // Guessing addresses counts like any stranger's request.
    if (!(mine ? host.count() : _count(address))) return _status(res, 429);
    final open = mine && host.isOpen;
    if (request.method == 'GET') {
      if (open && path != host.id) return _status(res, 404);
      // A code that has ended says so: an old page opened again, a code
      // scanned from a picture.
      final html = open ? await needs.page() : needs.overPage();
      res
        ..statusCode = open ? 200 : 410
        ..headers.contentType = ContentType.html
        ..headers.set('X-Content-Type-Options', 'nosniff')
        ..headers.set('X-Frame-Options', 'DENY')
        ..headers.set('Referrer-Policy', 'no-referrer')
        ..headers.set(
            'Content-Security-Policy',
            "default-src 'none'; script-src 'unsafe-inline'; "
                "style-src 'unsafe-inline'; img-src blob: data:; "
                "connect-src 'self'; base-uri 'none'; form-action 'none'; "
                "frame-ancestors 'none'")
        ..add(utf8.encode(html));
      return res.close();
    }
    if (request.method != 'POST') return _status(res, 405);
    if (!open) return _status(res, 410);
    if (request.contentLength > kFamilyMaxRequest) return _status(res, 413);
    if (_reading >= _readingAtOnce) return _status(res, 503);
    _reading++;
    final Uint8List? body;
    try {
      body = await _read(request).timeout(const Duration(seconds: 60));
    } on TimeoutException {
      return _status(res, 408);
    } finally {
      _reading--;
    }
    if (body == null) return _status(res, 413);
    final (status, answer) =
        await host.answer(path.substring(host.id.length + 1), body);
    if (answer == null) return _status(res, status);
    res
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(answer));
    await res.close();
  }

  static Future<void> _status(HttpResponse res, int status) async {
    res.statusCode = status;
    await res.close();
  }

  static Future<Uint8List?> _read(HttpRequest request) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in request) {
      bytes.add(chunk);
      if (bytes.length > kFamilyMaxRequest) return null;
    }
    return bytes.takeBytes();
  }

  Future<Map<String, Object?>> _hello(FamilyDoorNeeds needs) async {
    final me = await needs.identity();
    final now = _now();
    _challenges.removeWhere((_, t) => now.difference(t) > _challengeLife);
    if (_challenges.length >= 64) _challenges.remove(_challenges.keys.first);
    final challenge = randomPlayOnTvId();
    _challenges[challenge] = now;
    return {
      'v': kFamilyVersion,
      'id': me.id,
      'n': needs.name(),
      'k': needs.kind,
      'pub': me.publicKeyText,
      // Says "on that sync" to a phone of the sync, nothing to anyone else.
      'st': [for (final a in await _accesses(needs)) a.keys.tagFor(me.id)],
      'c': challenge,
    };
  }

  Future<List<PlayOnTvSyncAccess>> _accesses(FamilyDoorNeeds needs) async {
    try {
      return await needs.accesses();
    } catch (_) {
      return const [];
    }
  }

  /// The HTTP status and the sealed answer (null = nothing to say to someone
  /// this TV can't read).
  Future<(int, Uint8List?)> _fromWifi(
      FamilyDoorNeeds needs, Uint8List body) async {
    final envelope = FamilyEnvelope.unpack(body);
    if (envelope == null) return (400, null);
    final open = envelope.open;
    final challenge = open['c'];
    if (challenge is! String) return (400, null);
    final issued = _challenges.remove(challenge);
    if (issued == null || _now().difference(issued) > _challengeLife) {
      debugPrint('FamilyPhotos: a message with an old or unknown challenge');
      return (409, null);
    }
    final me = await needs.identity();
    final sync = open['m'] == 'sync';
    final List<int>? key;
    if (sync) {
      key = (await _accesses(needs))
          .where((a) => a.keys.tagFor(me.id) == open['s'])
          .firstOrNull
          ?.keys
          .key;
    } else {
      final text = open['k'];
      key = text is String ? await _pairKey(me, text) : null;
    }
    final letter = key == null
        ? null
        : FamilyLetter.fromJson(await openFamilyJson(key, envelope.letter,
            FamilyAad.lan(sync ? 'sync' : 'pair', me.id, challenge)));
    if (key == null ||
        letter == null ||
        (!sync && letter.senderKey != open['k']) ||
        decodePlayOnTvB64(letter.senderKey)?.length != 32) {
      debugPrint('FamilyPhotos: a message this TV can\'t open');
      return (403, null);
    }
    final reply = await _answer(needs, letter, envelope.photo,
        own: sync, mayAsk: true, via: 'the Wi-Fi');
    return (
      200,
      await sealFamilyJson(key, reply.toJson(), FamilyAad.answer(challenge))
    );
  }

  /// Keys shared with phones, worked out once a run (X25519 takes a TV box
  /// tens of milliseconds). Null = not a phone's key.
  final _pairKeys = <String, List<int>>{};
  Future<List<int>?> _pairKey(PlayOnTvIdentity me, String keyText) async {
    final known = _pairKeys[keyText];
    if (known != null) return known;
    final theirs = decodePlayOnTvB64(keyText);
    if (theirs == null || theirs.length != 32) return null;
    final key = await me.pairKey(theirs);
    if (_pairKeys.length > 200) _pairKeys.clear();
    return _pairKeys[keyText] = key;
  }

  // ----------------------------------------------------------------- letters

  Future<FamilyReply> _answer(
      FamilyDoorNeeds needs, FamilyLetter letter, Uint8List? photo,
      {required bool own, required bool mayAsk, required String via}) async {
    final key = letter.senderKey;
    final name = letter.senderName.isEmpty ? 'Phone' : letter.senderName;
    if (_removed.contains(key)) {
      debugPrint('FamilyPhotos: a phone taken off the list was refused');
      return const FamilyReply(FamilyVerdict.refused);
    }
    final known = _sender(key);
    if (known == null) {
      if (own) {
        await _letIn(key, name, own: true);
      } else if (!mayAsk || letter.kind != FamilyLetterKind.photo) {
        return const FamilyReply(FamilyVerdict.refused);
      } else {
        final no = await _ask(needs, key, name);
        if (no != null) return FamilyReply(no);
      }
    } else if (known.name != name || (own && !known.own)) {
      known
        ..name = name
        ..own = known.own || own;
      notifyListeners();
      await _saveSenders();
    }
    final card = await _card(needs);
    switch (letter.kind) {
      case FamilyLetterKind.card:
        return FamilyReply(FamilyVerdict.ok,
            card: card, room: (await needs.album.room()).places);
      case FamilyLetterKind.news:
        await needs.album.load();
        return FamilyReply(FamilyVerdict.ok,
            card: card,
            hearts: needs.album.photos
                .where((p) => p.heart && p.senderKey == key)
                .take(300)
                .map((p) => p.id)
                .toSet());
      case FamilyLetterKind.photo:
        final verdict = await _take(needs, letter, photo, name);
        debugPrint('FamilyPhotos: a photo over $via '
            '(${(photo?.length ?? 0) ~/ 1024} KB): ${verdict.name}');
        return FamilyReply(verdict, card: card);
    }
  }

  Future<FamilyVerdict> _take(FamilyDoorNeeds needs, FamilyLetter letter,
      Uint8List? sealed, String name) async {
    if (_taken.contains(letter.photoId)) return FamilyVerdict.duplicate;
    final jpeg = sealed == null || letter.bodyKey == null
        ? null
        : await openFamilyPhoto(letter.bodyKey!, sealed, letter.photoId);
    if (jpeg == null) return FamilyVerdict.failed;
    final now = _now();
    final sent = DateTime.fromMillisecondsSinceEpoch(letter.sentAt);
    final result = await needs.album.take(FamilyPhotoDelivery(
      id: letter.photoId,
      senderKey: letter.senderKey,
      senderName: name,
      words: letter.words,
      // A phone whose clock is wrong: when it came.
      sentAt: letter.sentAt <= 0 || sent.isAfter(now) ? now : sent,
      jpeg: jpeg,
      batch: letter.batch,
    ));
    if (result.arrived && !_taken.contains(letter.photoId)) {
      _taken.add(letter.photoId);
      while (_taken.length > _maxTaken) {
        _taken.removeAt(0);
      }
      await needs.notes.write(_kTaken, jsonEncode(_taken));
    }
    return FamilyVerdict.of(result);
  }

  Future<FamilyCard> _card(FamilyDoorNeeds needs) async {
    final me = await needs.identity();
    return FamilyCard(
      id: me.id,
      publicKey: me.publicKeyText,
      place: familyPlace(await _token(needs)),
      name: needs.name(),
      kind: needs.kind,
    );
  }

  Future<String>? _tokenOnce;
  Future<String> _token(FamilyDoorNeeds needs) => _tokenOnce ??= () async {
        final saved = needs.notes.read(_kPlace);
        if (saved != null && saved.length == 43) return saved;
        final token = familyB64(familyRandom(32));
        await needs.notes.write(_kPlace, token);
        return token;
      }();

  // ---------------------------------------------------------------- question

  bool _asking = false;

  @override
  bool get asking =>
      _asking || _invite.value?.stage == FamilyInviteStage.asking;

  final _askTimes = <DateTime>[];
  final _blocked = <String, DateTime>{};

  /// Asks the viewer about a phone nobody let in yet: null = yes. The same
  /// guards as Play on TV: one question at a time, five in 10 minutes, and a
  /// no lasts 10 minutes.
  Future<FamilyVerdict?> _ask(
      FamilyDoorNeeds needs, String key, String name) async {
    final now = _now();
    final until = _blocked[key];
    if (until != null && now.isBefore(until)) return FamilyVerdict.refused;
    final ask = askAllow;
    if (ask == null || !_isReady) return FamilyVerdict.notready;
    _askTimes.removeWhere((t) => now.difference(t).inMinutes >= 10);
    if (asking || needs.otherQuestion() || _askTimes.length >= 5) {
      return FamilyVerdict.busy;
    }
    _askTimes.add(now);
    _asking = true;
    bool? ok;
    try {
      debugPrint('FamilyPhotos: asking the viewer about a new phone');
      ok = await ask(name).timeout(askTimeout, onTimeout: () => null);
    } catch (_) {
      ok = null;
    } finally {
      _asking = false;
    }
    if (ok == null) {
      debugPrint('FamilyPhotos: the question got no answer');
      if (_isReady) return FamilyVerdict.noanswer;
      // Who's watching? took over: not a question either.
      _askTimes.remove(now);
      return FamilyVerdict.notready;
    }
    if (!ok) {
      _blocked[key] = _now().add(const Duration(minutes: 10));
      debugPrint('FamilyPhotos: the viewer said no');
      return FamilyVerdict.refused;
    }
    await _letIn(key, name, own: false);
    return null;
  }

  // ------------------------------------------------------------------- relay

  /// Goes up whenever a poll that runs must end.
  int _run = 0;
  int? _polling;

  @visibleForTesting
  bool get polling => _polling != null && _polling == _run;

  bool get _shouldPoll {
    final needs = _needs;
    return needs != null &&
        _listening &&
        taking &&
        _senders.isNotEmpty &&
        !needs.relay.gone;
  }

  /// Starts the poll when it should run and doesn't.
  void _follow() {
    if (!_shouldPoll || _polling == _run) return;
    unawaited(_pollLoop(_run));
  }

  Future<void> _pollLoop(int run) async {
    final needs = _needs!;
    _polling = run;
    var failures = 0;
    var told = false;
    try {
      final token = await _token(needs);
      while (run == _run && _shouldPoll) {
        final asked = Stopwatch()..start();
        final took = await needs.relay.take(token);
        Duration wait;
        switch (took) {
          case FamilyTaken(:final id, :final sealed):
            failures = 0;
            // Also just after VesperTV left the screen: it is here now.
            await _fromRelay(needs, token, id, sealed);
            wait = Duration.zero;
          case FamilyNothing(wait: final pause):
            failures = 0;
            // A server that answers "nothing" at once isn't asked in a
            // flurry.
            wait = pause > Duration.zero || asked.elapsedMilliseconds > 2000
                ? pause
                : const Duration(seconds: 3);
          case FamilyTakeFailed():
            failures++;
            wait = Duration(seconds: min(60, 2 << min(failures, 5)));
        }
        if (!told && failures == 0 && !needs.relay.gone) {
          told = true;
          debugPrint('FamilyPhotos: listening for photos from elsewhere');
        }
        if (wait > Duration.zero && run == _run) {
          await Future<void>.delayed(wait);
        }
      }
    } catch (e) {
      debugPrint('FamilyPhotos: the poll ended (${e.runtimeType})');
    } finally {
      if (_polling == run) _polling = null;
    }
  }

  Future<void> _fromRelay(
      FamilyDoorNeeds needs, String token, String id, Uint8List sealed) async {
    // One zero byte: "I couldn't open it".
    var answer = Uint8List(1);
    try {
      final envelope = FamilyEnvelope.unpack(sealed);
      final me = await needs.identity();
      final aad = FamilyAad.relay(familyPlace(token), id);
      // The message doesn't say who it is from: the key that opens it does.
      // A phone taken off the list still gets its "no".
      for (final keyText in [
        if (envelope != null) ...[for (final s in _senders) s.key, ..._removed]
      ]) {
        final key = await _pairKey(me, keyText);
        if (key == null) continue;
        final letter = FamilyLetter.fromJson(
            await openFamilyJson(key, envelope!.letter, aad));
        if (letter == null || letter.senderKey != keyText) continue;
        final reply = await _answer(needs, letter, envelope.photo,
            own: false, mayAsk: false, via: 'the relay');
        answer =
            await sealFamilyJson(key, reply.toJson(), FamilyAad.answer(id));
        break;
      }
      if (answer.length == 1) {
        debugPrint('FamilyPhotos: a message this TV can\'t open (relay)');
      }
    } catch (e) {
      debugPrint('FamilyPhotos: a message failed (${e.runtimeType})');
    }
    await needs.relay.answer(token, id, answer);
  }

  // --------------------------------------------------------------- code page

  final _invite = ValueNotifier<FamilyInvite?>(null);
  @override
  ValueListenable<FamilyInvite?> get invite => _invite;
  FamilyInviteHost? _host;

  @override
  Future<void> openInvite() async {
    final needs = _needs;
    if (needs == null || !taking) return;
    closeInvite();
    late final FamilyInviteHost host;
    host = _host = FamilyInviteHost(
      relay: needs.relay,
      tvName: needs.name,
      letIn: (key, name) async {
        await _letIn(key, name, own: _sender(key)?.own ?? false);
        return _card(needs);
      },
      show: (state) {
        if (_host == host) _invite.value = state;
      },
      now: _now,
    );
    await host.open();
  }

  @override
  Future<void> answerInvite(bool allow) async => _host?.answer(allow);

  @override
  void closeInvite() {
    final host = _host;
    _host = null;
    host?.close();
    _invite.value = null;
  }

  // ------------------------------------------------- add pictures from phone

  final _visit = ValueNotifier<FamilyVisit?>(null);
  @override
  ValueListenable<FamilyVisit?> get visit => _visit;
  FamilyVisitHost? _visitHost;

  @override
  Future<void> openVisit() async {
    final needs = _needs;
    closeVisit();
    if (needs == null || !taking) {
      _visit.value = const FamilyVisit(FamilyVisitStage.offline);
      return;
    }
    late final FamilyVisitHost host;
    host = _visitHost = FamilyVisitHost(
      album: needs.album,
      tvName: needs.name,
      address: needs.address,
      show: (state) {
        if (_visitHost == host) _visit.value = state;
      },
      now: _now,
    );
    await host.open();
  }

  @override
  void visitRoomChanged() => unawaited(_visitHost?.roomChanged());

  @override
  void closeVisit() {
    final host = _visitHost;
    _visitHost = null;
    host?.close();
    _visit.value = null;
  }
}

class _Sender {
  _Sender({
    required this.key,
    required this.name,
    required this.own,
    required this.since,
  });
  final String key;
  String name;
  bool own;
  final DateTime since;

  Map<String, Object?> toJson() => {
        'k': key,
        'n': name,
        if (own) 'o': true,
        't': since.millisecondsSinceEpoch,
      };

  static List<_Sender> listFrom(String? raw) {
    try {
      final list = jsonDecode(raw ?? '');
      return [
        if (list is List)
          for (final e in list)
            if (e is Map && e['k'] is String && e['n'] is String)
              _Sender(
                key: e['k'] as String,
                name: e['n'] as String,
                own: e['o'] == true,
                since: DateTime.fromMillisecondsSinceEpoch(
                    e['t'] is num ? (e['t'] as num).toInt() : 0),
              ),
      ];
    } catch (_) {
      return [];
    }
  }
}
