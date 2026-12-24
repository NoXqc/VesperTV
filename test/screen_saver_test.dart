// The screen saver as a thing of its own: its settings, films and shows on
// it, OK opens one, and when it starts by itself.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/family_photos/family_awake.dart';
import 'package:nox_iptv/screens/family_photos/family_picture.dart';
import 'package:nox_iptv/screens/family_photos/family_show.dart';
import 'package:nox_iptv/screens/family_photos/family_show_starter.dart';
import 'package:nox_iptv/screens/family_photos/screen_saver_items.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/box_in_use.dart';
import 'package:nox_iptv/services/device_memory_service.dart';
import 'package:nox_iptv/services/family_photos/family_album.dart';
import 'package:nox_iptv/services/family_photos/family_photo_settings.dart';
import 'package:nox_iptv/services/screen_saver_art.dart';
import 'package:nox_iptv/services/screen_saver_settings.dart';
import 'package:nox_iptv/services/screen_saver_state.dart';
import 'package:nox_iptv/services/sleep_timer.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'family_photos_fakes.dart';

SaverTitle film(String name) => SaverTitle(
    source: const ArchiveSource(
        manifestUrl: 'https://films.example/manifest.json', name: 'Films'),
    meta: ArchiveMeta(
        id: 'id-$name',
        type: ArchiveType.movie,
        name: name,
        year: '2024',
        genres: const ['Drama'],
        rating: '7.8'),
    picture: 'https://pictures.example/$name.jpg');

/// Pictures from a folder instead of the network.
class _Art extends ScreenSaverArt {
  _Art(this.folder, this.titles)
      : super(hub: ArchiveService(StorageService()), tmdbKey: () => null);
  final Directory folder;
  List<SaverTitle> titles;
  bool logos = false, may = true;
  int looks = 0, asked = 0;
  Completer<void>? wait;
  final gone = <String>{};

  @override
  bool get mayHave => may;
  @override
  Future<List<SaverTitle>> gather() async {
    looks++;
    await wait?.future;
    return titles;
  }

  File _made(String name, int w, int h) {
    final f = File('${folder.path}/$name.jpg');
    if (!f.existsSync()) f.writeAsBytesSync(makePhoto(w, h, seed: 1));
    return f;
  }

  @override
  Future<File?> picture(SaverTitle t, {int width = 1920}) async {
    asked++;
    if (gone.contains(t.meta.name)) return null;
    return t.meta.name.startsWith('small')
        ? _made('small', 320, 180)
        : _made('wide', 1280, 720);
  }

  @override
  Future<File?> logo(SaverTitle t) async =>
      logos ? _made('logo', 500, 120) : null;
}

void main() {
  late Directory folder;
  late List<bool> screen;
  final navigator = GlobalKey<NavigatorState>();
  final opened = <String>[];
  final keys = <LogicalKeyboardKey>[];
  setUpAll(loadShotFonts);
  setUp(() {
    folder = Directory.systemTemp.createTempSync('screen_saver');
    screen = [];
    opened.clear();
    keys.clear();
    ScreenSaver.ended();
    DeviceTypeService.television = true;
    FamilyAwake.instance = FamilyAwake(
        set: (on) async => screen.add(on),
        isOn: () async => screen.isNotEmpty && screen.last,
        playing: () => false);
  });
  tearDown(() {
    DeviceTypeService.television = false;
    try {
      folder.deleteSync(recursive: true);
    } catch (_) {}
  });

  final page = find.byType(FamilyShow);

  Future<void> run(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds * 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (i % 5 == 0) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 12)));
      }
    }
  }

  Future<FamilyAlbum> album(WidgetTester tester, int count) async =>
      (await tester.runAsync(
          () => makeAlbum(folder, count: count, now: DateTime.now())))!;

  Future<void> start(WidgetTester tester, _Art art,
      {FamilyAlbum? photos,
      Size size = const Size(960, 540),
      double text = 1,
      String language = 'en'}) async {
    keys.clear();
    await showPage(
        tester,
        Scaffold(
            body: Focus(
                autofocus: true,
                onKeyEvent: (_, e) {
                  keys.add(e.logicalKey);
                  return KeyEventResult.handled;
                },
                child: const SizedBox.expand())),
        size: size,
        text: text,
        language: language,
        navigator: navigator);
    final from = photos ?? await album(tester, 0);
    unawaited(FamilyShow.start(navigator.currentState!,
        album: from,
        photos: photos == null ? const [] : null,
        titles: art.titles,
        art: art,
        onOpen: (_, t) => opened.add(t.meta.name)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await settleImages(tester, rounds: 10);
  }

  testWidgets('a film: its name or logo, what it is, OK opens it',
      (tester) async {
    const name = 'The Long Night of the Winter Stars';
    final art = _Art(folder, [film(name)]);
    await start(tester, art);
    await tester.pump(FamilyShow.fade);
    expect(find.text(name), findsOneWidget);
    expect(find.text('2024 · Drama · ★ 7.8  ·  OK opens it'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await shot(tester, 'saver_film');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    expect(page, findsNothing);
    expect(opened, [name]);
    expect(keys, isEmpty, reason: 'the page under it never sees that press');
    expect(screen, [true, false]);
    await tester.pump(const Duration(milliseconds: 120));

    art.logos = true;
    await start(tester, art);
    expect(find.byType(RawImage), findsWidgets);
    expect(find.text(name), findsNothing);
    await shot(tester, 'saver_logo');
    await tester.tapAt(const Offset(200, 200));
    await tester.pumpAndSettle();
    expect(opened, hasLength(1), reason: 'a touch only closes it');
  });

  testWidgets('any other button only closes it', (tester) async {
    final art = _Art(folder, [film('One')]);
    for (final key in [
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.mediaPlayPause,
      LogicalKeyboardKey.contextMenu,
    ]) {
      await start(tester, art);
      expect(page, findsOneWidget);
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 120));
      expect(page, findsNothing);
    }
    expect(opened, isEmpty);
    expect(keys, isEmpty);
  });

  testWidgets('OK on a family photo opens nothing', (tester) async {
    final photos = await album(tester, 1);
    await start(tester, _Art(folder, const []), photos: photos);
    expect(page, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(opened, isEmpty);
    await tester.pump(const Duration(milliseconds: 120));
  });

  testWidgets('photos and films take turns; two pictures in memory at most',
      (tester) async {
    final photos = await album(tester, 2);
    final art = _Art(folder, [for (var i = 0; i < 4; i++) film('Film $i')]);
    await start(tester, art, photos: photos);
    final seen = <String>[];
    var most = 0;
    for (var i = 0; i < 9; i++) {
      await run(tester, 14);
      most = max(most, FamilyPicture.alive);
      seen.add(find.textContaining('From ').evaluate().isEmpty ? 'f' : 'p');
    }
    expect(most, lessThanOrEqualTo(2));
    expect(seen.join(), contains('fp'));
    expect(seen.join(), contains('pf'));
    expect(seen.join(), isNot(contains('ppp')));
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await settleImages(tester);
    expect(FamilyPicture.alive, 0);
  });

  testWidgets('a picture too small for a TV or gone is passed over for good',
      (tester) async {
    final art = _Art(folder, [film('small one'), film('Gone'), film('Good')])
      ..gone.add('Gone');
    await start(tester, art);
    expect(find.text('Good'), findsOneWidget);
    await run(tester, 40);
    expect(find.text('Good'), findsOneWidget);
    // Not asked for at every look: the lost ones are out, the only one left
    // comes round every 12 s.
    expect(art.asked, lessThan(9));
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    art.titles = [film('small two')];
    await start(tester, art);
    expect(page, findsNothing, reason: 'nothing to show: it goes away');
    expect(ScreenSaver.up, isFalse);
  });

  for (final language in [
    'en',
    'fr',
    'es',
    'it',
    'el',
    'de',
    'pl',
    'uk',
    'pt'
  ]) {
    testWidgets('it fits: $language', (tester) async {
      for (final (size, text) in const [
        (Size(960, 540), 1.0),
        (Size(960, 540), 1.8),
        (Size(390, 844), 1.3),
      ]) {
        await start(
            tester,
            _Art(folder, [
              film(
                  'Une très longue histoire de Noël racontée aux enfants sages')
            ]),
            size: size,
            text: text,
            language: language);
        expect(page, findsOneWidget);
        expect(tester.takeException(), isNull, reason: '$language $size $text');
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
      }
    });
  }

  group('its settings', () {
    late StorageService storage;
    final saver = ScreenSaverSettings.instance;
    final photos = FamilyPhotos.instance;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = StorageService();
      await storage.init();
      FamilyPhotos.debugKeepsAlbum = true;
      photos.attach(storage);
      saver.attach(storage);
    });
    tearDown(() => FamilyPhotos.debugKeepsAlbum = null);

    List<String> ids() =>
        [for (final i in screenSaverSection(() {}).items) i.id];
    List<String> choices() => [
          for (final o
              in (screenSaverSection(() {}).items.first as SettingsChoice)
                  .options)
            o.value,
        ];

    test('nothing chosen: as before, the photos once Family photos is on',
        () async {
      expect(saver.on, isFalse);
      expect(ids(), ['screen_saver']);
      expect(choices(), ['off', 'art']);
      await photos.setOn(true);
      expect((saver.photos, saver.art), (true, false));
      expect(choices(), ['off', 'photos', 'art', 'both']);
      expect(ids(), hasLength(4));
      // The times keep the names they were saved under on 1434 / 1435.
      await storage.setFamilyPhotosInt('idle', 20);
      await storage.setFamilyPhotosInt('after_sleep', 60);
      expect((saver.idleMinutes, saver.afterSleepMinutes), (20, 60));
    });

    test('both, then Family photos off: the pictures go on without them',
        () async {
      await photos.setOn(true);
      await saver.setPictures(ScreenSaverPictures.both);
      expect((saver.photos, saver.art), (true, true));
      await photos.setOn(false);
      expect((saver.photos, saver.art), (false, true));
      await photos.setOn(true);
      expect(saver.pictures, ScreenSaverPictures.both);
      await saver.setPictures(ScreenSaverPictures.off);
      expect(saver.on, isFalse);
    });

    test('a phone has none; a value from another version = the standard',
        () async {
      await saver.setPictures(ScreenSaverPictures.art);
      FamilyPhotos.debugKeepsAlbum = false;
      expect(saver.on, isFalse);
      FamilyPhotos.debugKeepsAlbum = true;
      await storage.setFamilyPhotosInt('show', 9);
      expect(saver.on, isFalse);
    });
  });

  group('it starts by itself', () {
    late DateTime clock;
    FamilyShowStarter? starter;
    late FamilyAwake awake;
    late int shows;
    var idle = 10;
    setUp(() {
      clock = DateTime(2026, 12, 24, 20);
      shows = 0;
      idle = 10;
      BoxInUse.playerOpen = null;
      BoxInUse.playerScreens = 0;
    });
    tearDown(() {
      BoxInUse.playerOpen = null;
      SleepTimer.instance.debugReset();
    });

    Future<void> begin(WidgetTester tester, _Art? Function() art) async {
      await tester.pumpWidget(MaterialApp(
          navigatorKey: navigator, home: const Scaffold(body: SizedBox())));
      final from = await album(tester, 0);
      // Here, not in setUp: its futures belong to the test's own time.
      awake = FamilyAwake(
          set: (on) async => screen.add(on),
          isOn: () async => screen.isNotEmpty && screen.last,
          playing: () => BoxInUse.playerOpen?.call() ?? false);
      starter = FamilyShowStarter(
          navigatorKey: navigator,
          afterSleepMinutes: () => 30,
          idleMinutes: () => idle,
          photosOn: () => false,
          art: art,
          album: from,
          awake: awake,
          now: () => clock,
          show: (_) {
            shows++;
            return Completer<void>().future; // it stays up
          })
        ..attach();
    }

    void end() {
      starter?.dispose();
      starter = null;
    }

    Future<void> later(WidgetTester tester, Duration by) async {
      final end = clock.add(by);
      while (clock.isBefore(end)) {
        clock = clock.add(FamilyShowStarter.every);
        unawaited(starter!.look());
        await tester.pump();
      }
    }

    testWidgets('films with an empty album; asked for only when it is due',
        (tester) async {
      final art = _Art(folder, [film('One')]);
      await begin(tester, () => art);
      await later(tester, const Duration(minutes: 9));
      expect((art.looks, shows), (0, 0));
      expect(screen, contains(true));
      await later(tester, const Duration(minutes: 1, seconds: 15));
      expect((art.looks, shows), (1, 1));
      end();
    });

    testWidgets('somebody comes while the pictures load: it stays away',
        (tester) async {
      final art = _Art(folder, [film('One')])..wait = Completer();
      await begin(tester, () => art);
      await later(tester, const Duration(minutes: 11));
      expect((art.looks, shows), (1, 0));
      expect(screen.last, isTrue, reason: 'the TV stays on meanwhile');
      BoxInUse.playerOpen = () => true;
      art.wait!.complete();
      await tester.pump();
      expect(shows, 0);
      expect(awake.held, isFalse);
      expect(screen.last, isTrue, reason: 'the player has the TV on now');
      end();
    });

    testWidgets('a key while the pictures load: nothing comes, the TV let go',
        (tester) async {
      final art = _Art(folder, [film('One')])..wait = Completer();
      await begin(tester, () => art);
      await later(tester, const Duration(minutes: 11));
      expect((art.looks, shows, awake.held), (1, 0, true));
      idle = 30; // as a key does: it isn't due any more
      art.wait!.complete();
      await tester.pump();
      expect((shows, awake.held), (0, false));
      expect(screen.last, isFalse);
      end();
    });

    testWidgets('no pictures: nothing comes up, the TV is let go',
        (tester) async {
      final art = _Art(folder, const []);
      await begin(tester, () => art);
      await later(tester, const Duration(minutes: 10, seconds: 30));
      expect((art.looks, shows), (1, 0));
      art.may = false;
      await later(tester, const Duration(minutes: 30));
      expect((art.looks, shows), (1, 0));
      expect(screen.last, isFalse);
      end();
    });

    testWidgets('after the Sleep timer, the TV held on meanwhile',
        (tester) async {
      final art = _Art(folder, [film('One')])..wait = Completer();
      idle = 0;
      await begin(tester, () => art);
      unawaited(starter!.sleepTimerStopped());
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      expect((art.looks, shows), (1, 0));
      expect(screen.last, isTrue);
      art.wait!.complete();
      await tester.pump();
      expect(shows, 1);
      end();
    });

    testWidgets('off: nothing is asked, nothing held', (tester) async {
      final art = _Art(folder, [film('One')]);
      await begin(tester, () => null);
      await later(tester, const Duration(minutes: 30));
      expect((art.looks, shows), (0, 0));
      expect(screen, isEmpty);
      end();
    });
  });
}
