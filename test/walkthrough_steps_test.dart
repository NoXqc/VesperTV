// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/screens/settings/add_playlist_screen.dart';
import 'package:nox_iptv/screens/walkthrough/first_time_screen.dart';
import 'package:nox_iptv/screens/walkthrough/steps/finish_steps.dart';
import 'package:nox_iptv/screens/walkthrough/steps/groups_steps.dart';
import 'package:nox_iptv/screens/walkthrough/steps/look_steps.dart';
import 'package:nox_iptv/screens/walkthrough/steps/playlist_steps.dart';
import 'package:nox_iptv/screens/walkthrough/steps/start_steps.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_coach.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_step.dart';
import 'package:nox_iptv/screens/walkthrough/walkthrough_steps.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/services/archive_cache.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/parental_pin.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/viewer_profile_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'walkthrough_fake_host.dart';

/// Playlists without a database: the walkthrough only reads their ids.
class _Playlists extends PlaylistManager {
  _Playlists(StorageService storage) : super(storage, CatalogDatabase());

  List<PlaylistProfile> list = [];

  @override
  List<PlaylistProfile> get profiles => list;

  void add(String id) {
    list = [
      ...list,
      PlaylistProfile(
          id: id,
          name: id,
          mode: 'm3u',
          sortOrder: list.length,
          createdAt: DateTime(2026)),
    ];
    notifyListeners();
  }
}

/// Pages available on Apple TV only.
const _appleTvOnly = {'devices_remote_apple'};

/// Media Hub rows without files.
class _NoCache extends ArchiveCache {
  @override
  Future<List<ArchiveMeta>> read(
          String sourceKey, ArchiveCatalog catalog) async =>
      const [];
  @override
  Future<DateTime?> fetchedAt(String sourceKey, ArchiveCatalog catalog) async =>
      null;
  @override
  Future<void> write(String sourceKey, ArchiveCatalog catalog,
      List<ArchiveMeta> items) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StorageService storage;
  late AppPreferences prefs;
  late _Playlists playlists;
  late EpgService epg;
  late PlaybackService playback;
  late ViewerProfileService viewers;
  late ArchiveService archive;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    playlists = _Playlists(storage);
    // The other parts' pages (guide, profile, home, sports, hub) read these.
    epg = EpgService(storage);
    playback = PlaybackService(storage, playlists);
    viewers = ViewerProfileService(storage, playlists, playback);
    archive = ArchiveService(storage, cache: _NoCache());
  });

  Widget Function(Widget) providers() => (app) => MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlists),
          ChangeNotifierProvider<EpgService>.value(value: epg),
          ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ChangeNotifierProvider<ViewerProfileService>.value(value: viewers),
          ChangeNotifierProvider<ArchiveService>.value(value: archive),
          Provider<ParentalPin>(create: (_) => ParentalPin(storage)),
        ],
        child: app,
      );

  Future<void> show(
          WidgetTester tester, WalkthroughStep step, FakeWalkthroughHost host,
          {Size size = walkthroughTvSize}) =>
      pumpWalkthroughStep(tester, step, host, size: size, wrap: providers());

  bool available(WidgetTester tester, WalkthroughStep step,
      [Map<String, Object?>? answers]) {
    final context = tester.element(find.byType(Scaffold).first);
    return step.available(context, WalkthroughAnswers(answers));
  }

  Future<void> blank(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(providers()(const MaterialApp(home: Scaffold())));
  }

  /// Every page at both sizes: no overflow (a test fails on one).
  group('every page fits a TV and a phone', () {
    for (final size in [walkthroughTvSize, walkthroughPhoneSize]) {
      for (final step in <WalkthroughStep>[
        const WelcomeStep(),
        const PlaylistStep(),
        const GroupsWhyStep(),
        const LookTabsStep(),
        const LookSizeStep(),
        const LookThemeStep(),
        const LookColourStep(),
        const LookGuideStep(),
        const FinishStep(),
      ]) {
        testWidgets(
            '${step.id} at ${size.width.toInt()}x${size.height.toInt()}',
            (tester) async {
          prefs.isTelevision = size == walkthroughTvSize;
          await show(tester, step, FakeWalkthroughHost(), size: size);
          expect(tester.takeException(), isNull);
          expect(FocusManager.instance.primaryFocus?.context, isNotNull);
        });
      }
    }
  });

  testWidgets('welcome: Let\'s start = next, Not now = back (asks to leave)',
      (tester) async {
    final host = FakeWalkthroughHost();
    await show(tester, const WelcomeStep(), host);
    expect(find.text('Welcome to VesperTV'), findsOneWidget);
    await tapWalkthroughAction(tester, "Let's start");
    await tapWalkthroughAction(tester, 'Not now');
    expect(host.calls, ['next', 'back']);
  });

  testWidgets('welcome: Language uses Settings\' list and setter',
      (tester) async {
    await show(tester, const WelcomeStep(), FakeWalkthroughHost());
    await tester.tap(find.byKey(const ValueKey('walkthrough-language')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Français'));
    await tester.pumpAndSettle();
    expect(prefs.language, 'fr');
    expect(storage.getLanguage(), 'fr');
    await prefs.setLanguage('auto');
    await tester.pumpAndSettle();
  });

  group('playlist', () {
    testWidgets(
        'no playlist: Add opens Add Playlist with a coach line, a '
        'saved playlist goes on', (tester) async {
      prefs.isTelevision = true;
      final host = FakeWalkthroughHost();
      await show(tester, PlaylistStep(addRoute: () {
        playlists.add('p1');
        return MaterialPageRoute<void>(builder: (_) => const Scaffold());
      }), host);
      expect(find.text('Skip this part'), findsOneWidget);
      await tapWalkthroughAction(tester, 'Add a playlist');
      expect(host.coaches.single, contains('Xtream Codes'));
      // TV: the phone way is named.
      expect(host.coaches.single, contains('From phone'));
      expect(host.calls, ['next']);
      expect(host.answers[walkthroughPlaylistId], 'p1');
    });

    testWidgets(
        'groups picked while adding (Choose Groups First): no groups '
        'pages', (tester) async {
      addTearDown(AddPlaylistScreen.groupsChosenFirst.clear);
      final host = FakeWalkthroughHost();
      await show(tester, PlaylistStep(addRoute: () {
        playlists.add('p1');
        // What Add Playlist notes when Group Management's Done comes
        // before the download.
        AddPlaylistScreen.groupsChosenFirst.add('p1');
        return MaterialPageRoute<void>(builder: (_) => const Scaffold());
      }), host);
      await tapWalkthroughAction(tester, 'Add a playlist');
      expect(host.calls, ['next']);
      expect(host.answers[walkthroughGroupsChosen], isTrue);
      expect(available(tester, const GroupsWhyStep(), host.answers.toJson()),
          isFalse);
      expect(available(tester, const GroupsStep(), host.answers.toJson()),
          isFalse);
    });

    testWidgets('Download All: the groups pages stay', (tester) async {
      final host = FakeWalkthroughHost();
      await show(tester, PlaylistStep(addRoute: () {
        playlists.add('p1');
        return MaterialPageRoute<void>(builder: (_) => const Scaffold());
      }), host);
      await tapWalkthroughAction(tester, 'Add a playlist');
      expect(host.answers[walkthroughGroupsChosen], isFalse);
      expect(available(tester, const GroupsWhyStep(), host.answers.toJson()),
          isTrue);
    });

    testWidgets('back from Add Playlist without one: stays, says so',
        (tester) async {
      final host = FakeWalkthroughHost();
      await show(
          tester,
          PlaylistStep(
              addRoute: () =>
                  MaterialPageRoute<void>(builder: (_) => const Scaffold())),
          host);
      await tapWalkthroughAction(tester, 'Add a playlist');
      expect(host.calls, isEmpty);
      expect(find.textContaining('No playlist was added'), findsOneWidget);
      await tapWalkthroughAction(tester, 'Skip this part');
      expect(host.calls, ['skipSection']);
    });

    testWidgets('with playlists (run again): Next or Add another',
        (tester) async {
      playlists.add('p1');
      playlists.add('p2');
      final host = FakeWalkthroughHost();
      await show(tester, const PlaylistStep(), host);
      expect(find.text('You already have 2 playlists.'), findsOneWidget);
      expect(find.text('Add another playlist'), findsOneWidget);
      await tapWalkthroughAction(tester, 'Next');
      await tapWalkthroughAction(tester, 'Back');
      expect(host.calls, ['next', 'back']);
    });

    testWidgets('phone: the coach line has no phone QR', (tester) async {
      prefs.isTelevision = false;
      final host = FakeWalkthroughHost();
      await show(
          tester,
          PlaylistStep(
              addRoute: () =>
                  MaterialPageRoute<void>(builder: (_) => const Scaffold())),
          host,
          size: walkthroughPhoneSize);
      await tapWalkthroughAction(tester, 'Add a playlist');
      expect(host.coaches.single, isNot(contains('From phone')));
    });
  });

  group('groups', () {
    testWidgets('only with a playlist', (tester) async {
      await blank(tester, walkthroughTvSize);
      expect(available(tester, const GroupsWhyStep()), isFalse);
      expect(available(tester, const GroupsStep()), isFalse);
      playlists.add('p1');
      expect(available(tester, const GroupsWhyStep()), isTrue);
      expect(available(tester, const GroupsStep()), isTrue);
    });

    testWidgets('why card: Open = next, Skip = skip the part', (tester) async {
      playlists.add('p1');
      final host = FakeWalkthroughHost();
      await show(tester, const GroupsWhyStep(), host);
      await tapWalkthroughAction(tester, 'Open Group Management');
      await tapWalkthroughAction(tester, 'Skip this part');
      expect(host.calls, ['next', 'skipSection']);
    });

    testWidgets(
        'opens Group Management on the added playlist with the phone '
        'coach line, then the next page', (tester) async {
      prefs.isTelevision = true;
      playlists.add('p1');
      playlists.add('p2');
      final host = FakeWalkthroughHost({walkthroughPlaylistId: 'p1'});
      String? opened;
      await show(tester, GroupsStep(screenRoute: (id) {
        opened = id;
        return MaterialPageRoute<bool>(builder: (_) => const Scaffold());
      }), host);
      expect(opened, 'p1');
      expect(host.coaches.single, contains('Use your phone'));
      expect(host.calls, ['next']);
    });

    testWidgets('Back onto it shows the card, no second opening',
        (tester) async {
      playlists.add('p1');
      final host = FakeWalkthroughHost({'groupsOpened': true});
      await show(
          tester,
          GroupsStep(
              screenRoute: (_) =>
                  MaterialPageRoute<bool>(builder: (_) => const Scaffold())),
          host);
      expect(host.opened, isEmpty);
      await tapWalkthroughAction(tester, 'Next');
      expect(host.calls, ['next']);
    });
  });

  group('look', () {
    testWidgets('main tabs: a picture sets Settings\' Main tabs',
        (tester) async {
      prefs.isTelevision = true;
      final host = FakeWalkthroughHost();
      await show(tester, const LookTabsStep(), host);
      expect(prefs.mainTabs, 'column');
      await tester
          .tap(find.byKey(const ValueKey('walkthrough-tabs-pill_auto')));
      await tester.pumpAndSettle();
      expect(prefs.mainTabs, 'pill_auto');
      expect(storage.getMainTabs(), 'pill_auto');
      await tapWalkthroughAction(tester, 'Next');
      expect(host.calls, ['next']);
    });

    testWidgets('interface size: a picture sets it', (tester) async {
      prefs.isTelevision = true;
      await show(tester, const LookSizeStep(), FakeWalkthroughHost());
      await tester.tap(find.byKey(const ValueKey('walkthrough-size-large')));
      await tester.pumpAndSettle();
      expect(prefs.uiSize, 'large');
    });

    testWidgets('colour: a swatch sets the palette', (tester) async {
      final other = AppConstants.cyberpunkPalettes[1];
      final host = FakeWalkthroughHost();
      await show(tester, const LookColourStep(), host);
      await tester.ensureVisible(
          find.byKey(ValueKey('walkthrough-colour-${other.id}')));
      await tester.tap(find.byKey(ValueKey('walkthrough-colour-${other.id}')));
      await tester.pumpAndSettle();
      expect(prefs.palette.id, other.id);
      await tapWalkthroughAction(tester, 'Skip this part');
      expect(host.calls, ['skipSection']);
    });

    testWidgets(
        'tabs and size: TV boxes, computers, a phone on its side; '
        'never a phone held upright', (tester) async {
      prefs.isTelevision = false;
      await blank(tester, walkthroughPhoneSize);
      expect(available(tester, const LookTabsStep()), isFalse);
      expect(available(tester, const LookSizeStep()), isFalse);
      expect(available(tester, const LookColourStep()), isTrue);
      prefs.isTelevision = true;
      expect(available(tester, const LookTabsStep()), isTrue);
      expect(available(tester, const LookSizeStep()), isTrue);
    });
  });

  testWidgets('finish: Done ends the walkthrough', (tester) async {
    prefs.isTelevision = true;
    final host = FakeWalkthroughHost();
    await show(tester, const FinishStep(), host);
    expect(find.text("You're all set"), findsOneWidget);
    expect(find.textContaining('Setup walkthrough'), findsOneWidget);
    await tapWalkthroughAction(tester, 'Done');
    expect(host.calls, ['finish']);
  });

  group('First time on VesperTV?', () {
    for (final size in [walkthroughTvSize, walkthroughPhoneSize]) {
      testWidgets('Yes / No at ${size.width.toInt()}', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final answers = <bool>[];
        await tester.pumpWidget(ChangeNotifierProvider.value(
          value: prefs,
          child: FirstTimeQuestionScreen(onAnswer: answers.add),
        ));
        await tester.pumpAndSettle();
        expect(find.text('First time on VesperTV?'), findsOneWidget);
        // The remote starts on Yes.
        expect(
            find.descendant(
                of: find.byKey(const ValueKey('first-time-yes')),
                matching: find.byWidget(
                    FocusManager.instance.primaryFocus!.context!.widget)),
            findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('first-time-yes')));
        await tester.tap(find.byKey(const ValueKey('first-time-no')));
        expect(answers, [true, false]);
      });
    }
  });

  for (final lang in ['en', 'fr', 'es', 'it', 'el', 'de', 'pl', 'uk', 'pt']) {
    testWidgets('every page of the app list fits a TV and a phone in $lang',
        (tester) async {
      await L10n.apply(lang);
      addTearDown(() => L10n.apply('en'));
      prefs.isTelevision = true;
      playlists.add('p1');
      for (final size in [walkthroughTvSize, walkthroughPhoneSize]) {
        for (final step in walkthroughSteps()) {
          // Apple TV's pages only ever show on its 960x540 canvas, never on
          // a phone (its Touch surface chips don't fit 360 px in de / el).
          if (size == walkthroughPhoneSize && _appleTvOnly.contains(step.id)) {
            continue;
          }
          await show(tester, step, FakeWalkthroughHost({'groupsOpened': true}),
              size: size);
          expect(tester.takeException(), isNull,
              reason: '${step.id} $lang $size');
        }
      }
    });
  }

  group('Apple', () {
    tearDown(() {
      debugWalkthroughAppleTv = null;
      debugWalkthroughIos = null;
    });

    testWidgets(
        'First time on VesperTV?: Menu on Apple TV = No (the usual '
        'welcome screen), never a dialog', (tester) async {
      debugWalkthroughAppleTv = true;
      final answers = <bool>[];
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: prefs,
        child: FirstTimeQuestionScreen(onAnswer: answers.add),
      ));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(answers, [false]);
    });

    testWidgets('elsewhere Back answers nothing', (tester) async {
      debugWalkthroughAppleTv = false;
      final answers = <bool>[];
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: prefs,
        child: FirstTimeQuestionScreen(onAnswer: answers.add),
      ));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(answers, isEmpty);
    });

    testWidgets('Apple TV coach lines ask to allow the Local Network',
        (tester) async {
      debugWalkthroughAppleTv = true;
      prefs.isTelevision = true;
      playlists.add('p1');
      final host = FakeWalkthroughHost();
      await show(
          tester,
          GroupsStep(
              screenRoute: (_) =>
                  MaterialPageRoute<bool>(builder: (_) => const Scaffold())),
          host);
      expect(host.coaches.single, contains('devices on your network'));
      expect(host.coaches.single, contains('Use your phone'));
      final add = FakeWalkthroughHost();
      await show(
          tester,
          PlaylistStep(
              addRoute: () =>
                  MaterialPageRoute<void>(builder: (_) => const Scaffold())),
          add);
      await tapWalkthroughAction(tester, 'Add another playlist');
      expect(add.coaches.single, contains('devices on your network'));
    });

    testWidgets('Android TV: no Local Network line', (tester) async {
      debugWalkthroughAppleTv = false;
      debugWalkthroughIos = false;
      prefs.isTelevision = true;
      playlists.add('p1');
      final host = FakeWalkthroughHost();
      await show(
          tester,
          GroupsStep(
              screenRoute: (_) =>
                  MaterialPageRoute<bool>(builder: (_) => const Scaffold())),
          host);
      expect(host.coaches.single, isNot(contains('devices on your network')));
    });

    testWidgets('every page fits the Apple TV safe margins at 960x540',
        (tester) async {
      debugWalkthroughAppleTv = true;
      prefs.isTelevision = true;
      playlists.add('p1');
      for (final step in walkthroughSteps()) {
        await show(tester, step, FakeWalkthroughHost({'groupsOpened': true}));
        expect(tester.takeException(), isNull, reason: step.id);
      }
    });
  });
}
