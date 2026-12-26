// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/screens/music/music_now_playing.dart';
import 'package:nox_iptv/screens/music/music_rear_settings.dart';
import 'package:nox_iptv/screens/music/music_settings_screen.dart';
import 'package:nox_iptv/services/auto_start.dart';
import 'package:nox_iptv/services/music/music_engine.dart';
import 'package:nox_iptv/services/music/music_lyrics.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/music/music_rear_screen.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/top_notice_overlay.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// V-Musik on the back of a phone (owner, 2026-12-25): the switches, "Send to
/// rear screen" and the lyrics Dart sends to RearMusic.kt.
class _Engine implements MusicEngine {
  final _events = StreamController<MusicEngineEvent>.broadcast();

  @override
  Stream<MusicEngineEvent> get events => _events.stream;

  void song(int index, String id) =>
      _events.add(MusicEngineEvent(kind: 'song', index: index, id: id));

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

const _a = MusicTrack(videoId: 'a', title: 'A');
const _b = MusicTrack(videoId: 'b', title: 'B');

void main() {
  const channel = MethodChannel('vespertv/music_rear');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  late StorageService storage;
  late List<MethodCall> calls;
  late bool phoneHasOne;
  late Object? showAnswer;

  setUp(() async {
    L10n.code = 'en';
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    calls = [];
    phoneHasOne = true;
    showAnswer = 'shown';
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'available' => phoneHasOne,
        'show' => showAnswer,
        _ => null,
      };
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> fromAndroid(String method, bool on) =>
      messenger.handlePlatformMessage(channel.name,
          channel.codec.encodeMethodCall(MethodCall(method, on)), (_) {});

  /// Android's own word that the page came or went.
  Future<void> visible(bool on) => fromAndroid('visible', on);

  List<String> sent(String method) => [
        for (final c in calls)
          if (c.method == method) '${c.arguments}'
      ];

  test('off until turned on, kept, and this device only', () async {
    final rear = MusicRearScreen(storage: () => storage, supported: true);
    await rear.load();
    expect(rear.available, isTrue);
    expect(rear.on, isFalse);
    expect(sent('set'), isEmpty);

    await rear.setOn(true);
    expect(calls.last.method, 'set');
    expect((calls.last.arguments as Map)['on'], isTrue);
    expect((calls.last.arguments as Map)['labels'],
        containsPair('next', 'Next song'));

    calls.clear();
    final again = MusicRearScreen(storage: () => storage, supported: true);
    await again.load();
    expect(again.on, isTrue);
    expect(sent('set'), hasLength(1), reason: 'Android hears it at the start');

    expect(storage.exportForTransfer(),
        isNot(contains(AppConstants.keyMusicRearScreen)));
    expect(
        storage.exportForBackup(), contains(AppConstants.keyMusicRearScreen));
  });

  test('also locked: off until turned on, this device only, says what it needs',
      () async {
    const autoStart = MethodChannel('vespertv/auto_start');
    var overlay = false;
    AutoStart.debugSupported = true;
    addTearDown(() => AutoStart.debugSupported = null);
    messenger.setMockMethodCallHandler(
        autoStart, (_) async => {'overlay': overlay, 'overlaySettings': true});
    addTearDown(() => messenger.setMockMethodCallHandler(autoStart, null));

    final rear = MusicRearScreen(storage: () => storage, supported: true);
    await rear.load();
    await rear.setOn(true);
    expect((calls.last.arguments as Map)['locked'], isFalse);
    await rear.checkAllowed();
    expect(rear.needsPermission, isFalse, reason: 'nobody asked for it');

    await rear.setLocked(true);
    expect((calls.last.arguments as Map)['locked'], isTrue);
    expect(rear.needsPermission, isTrue);
    overlay = true;
    await rear.checkAllowed();
    expect(rear.needsPermission, isFalse);

    calls.clear();
    final again = MusicRearScreen(storage: () => storage, supported: true);
    await again.load();
    expect(again.locked, isTrue);
    expect((calls.last.arguments as Map)['locked'], isTrue);
    expect(storage.exportForTransfer(),
        isNot(contains(AppConstants.keyMusicRearLocked)));
    expect(
        storage.exportForBackup(), contains(AppConstants.keyMusicRearLocked));
  });

  test('kept lit: only with the locked phone, this device only', () async {
    final rear = MusicRearScreen(storage: () => storage, supported: true);
    await rear.load();
    await rear.setOn(true);
    await rear.setLit(true);
    expect((calls.last.arguments as Map)['lit'], isFalse,
        reason: 'the phone may not even keep the page when it locks');
    await rear.setLocked(true);
    expect((calls.last.arguments as Map)['lit'], isTrue);

    final again = MusicRearScreen(storage: () => storage, supported: true);
    await again.load();
    expect(again.lit, isTrue);
    expect((calls.last.arguments as Map)['lit'], isTrue);
    expect(storage.exportForTransfer(),
        isNot(contains(AppConstants.keyMusicRearLit)));
    expect(storage.exportForBackup(), contains(AppConstants.keyMusicRearLit));
  });

  test('a phone without the screen, or not Android: nothing', () async {
    phoneHasOne = false;
    final rear = MusicRearScreen(storage: () => storage, supported: true);
    await rear.load();
    expect(rear.available, isFalse);
    expect(calls.map((c) => c.method), ['available']);

    calls.clear();
    final other = MusicRearScreen(storage: () => storage, supported: false);
    await other.load();
    expect(other.available, isFalse);
    expect(calls, isEmpty);
  });

  test('sent there with the switch off: the other switches go along', () async {
    await storage.setMusicRearLocked(true);
    await storage.setMusicRearLit(true);
    final rear = MusicRearScreen(storage: () => storage, supported: true);
    await rear.load();
    expect(calls.map((c) => c.method), ['available'],
        reason: 'switched off: Android hears nothing');

    expect(await rear.send(), MusicRearResult.shown);
    expect(calls.map((c) => c.method), ['available', 'set', 'show']);
    expect(calls[1].arguments,
        allOf(containsPair('on', false), containsPair('locked', true)));
    expect(calls[1].arguments, containsPair('lit', true));
    expect(rear.on, isFalse);
    expect(storage.getMusicRearScreen(), isFalse, reason: 'for this time');

    showAnswer = 'noSong';
    expect(await rear.send(), MusicRearResult.noSong);
    showAnswer = null;
    expect(await rear.send(), MusicRearResult.refused);
  });

  testWidgets("the player's button sends the song there and takes it back",
      (tester) async {
    final before = MusicRearScreen.instance;
    final hook = MusicPlayer.storageHook;
    addTearDown(() {
      MusicRearScreen.instance = before;
      MusicPlayer.storageHook = hook;
      MusicPlayer.instance.debugReset();
      TopNotice.current.value = null;
    });
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    MusicPlayer.storageHook = storage;
    await storage.setMusicQueue(jsonEncode({
      'songs': [_a.toJson()],
      'index': 0,
      'positionMs': 0,
    }));
    MusicPlayer.instance.restore();
    expect(MusicPlayer.instance.current?.title, 'A');

    // Another phone: no button.
    final rear = MusicRearScreen.instance =
        MusicRearScreen(storage: () => storage, supported: true);
    const page = MaterialApp(home: MusicNowPlaying());
    await tester.pumpWidget(page);
    await tester.pump();
    expect(find.byKey(const ValueKey('music-rear-button')), findsNothing);

    await rear.load();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page);
    await tester.pump();
    await tester.tap(find.byTooltip('Send to rear screen'));
    await tester.pump();
    expect(sent('show'), hasLength(1));
    await fromAndroid('there', true);
    await tester.pump();

    await tester.tap(find.byTooltip('Take off the rear screen'));
    await tester.pump();
    expect(sent('hide'), hasLength(1));
    expect(sent('show'), hasLength(1));
    await fromAndroid('there', false);
    await tester.pump();
    expect(find.byTooltip('Send to rear screen'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  });

  test('lyrics only while the page shows, for the song that plays', () async {
    final engine = _Engine();
    final player = MusicPlayer(
        engine: () => engine, library: () => null, storage: () => null);
    final asked = <String>[];
    final slow = Completer<MusicLyrics?>();
    final rear = MusicRearScreen(
        storage: () => storage,
        player: player,
        supported: true,
        lyrics: (song) {
          asked.add(song.videoId);
          if (song == _a) return slow.future;
          return Future.value(const MusicLyrics(lines: [
            (at: Duration(seconds: 1), text: 'one'),
            (at: Duration(milliseconds: 2500), text: 'two'),
          ]));
        });
    await rear.load();
    player.autoplay = false;
    await player.playList(const [_a, _b]);
    await pumpEventQueue();
    expect(asked, isEmpty, reason: 'the page is not there');

    await visible(true);
    expect(asked, ['a']);
    engine.song(1, 'b');
    await pumpEventQueue();
    expect(asked, ['a', 'b']);
    final lyrics = calls.where((c) => c.method == 'lyrics').toList();
    expect(lyrics, hasLength(1));
    expect(lyrics.single.arguments, {
      'id': 'b',
      'at': [1000, 2500],
      'text': ['one', 'two'],
    });

    // A's come at last: B plays.
    slow.complete(const MusicLyrics(lines: [(at: Duration.zero, text: 'x')]));
    await pumpEventQueue();
    expect(sent('lyrics'), hasLength(1));

    await visible(false);
    engine.song(0, 'a');
    await pumpEventQueue();
    expect(asked, ['a', 'b']);
    player.debugReset();
  });

  testWidgets('V-Musik settings: a section only on a phone that has one',
      (tester) async {
    final before = MusicRearScreen.instance;
    addTearDown(() => MusicRearScreen.instance = before);
    const autoStart = MethodChannel('vespertv/auto_start');
    AutoStart.debugSupported = true;
    addTearDown(() => AutoStart.debugSupported = null);
    messenger.setMockMethodCallHandler(
        autoStart, (_) async => {'overlay': false, 'overlaySettings': true});
    addTearDown(() => messenger.setMockMethodCallHandler(autoStart, null));
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    MusicRearScreen.instance =
        MusicRearScreen(storage: () => storage, supported: true);
    await tester.pumpWidget(const MaterialApp(home: MusicSettingsScreen()));
    await tester.pump();
    expect(find.text('Rear screen'), findsNothing);

    await MusicRearScreen.instance.load();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(const MaterialApp(home: MusicSettingsScreen()));
    await tester.pump();
    await tester.tap(find.text('Rear screen'));
    await tester.pumpAndSettle();
    expect(find.byType(MusicRearSettingsScreen), findsOneWidget);
    expect(find.text('Send to rear screen'), findsOneWidget,
        reason: 'also with the switch off');
    await tester.ensureVisible(find.text('Show the song on the rear screen'));
    await tester.tap(find.text('Show the song on the rear screen'));
    await tester.pumpAndSettle();
    expect(storage.getMusicRearScreen(), isTrue);

    expect(find.text('Keep it lit while music plays'), findsNothing);
    expect(find.text('Allow Display over other apps'), findsNothing);
    await tester.ensureVisible(find.text('Also when the phone is locked'));
    await tester.tap(find.text('Also when the phone is locked'));
    await tester.pumpAndSettle();
    expect(storage.getMusicRearLocked(), isTrue);
    expect(find.text('Allow Display over other apps'), findsOneWidget);
    await tester.ensureVisible(find.text('Keep it lit while music plays'));
    await tester.tap(find.text('Keep it lit while music plays'));
    await tester.pumpAndSettle();
    expect(storage.getMusicRearLit(), isTrue);
  });
}
