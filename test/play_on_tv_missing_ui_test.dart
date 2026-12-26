// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/models/xtream_series.dart';
import 'package:nox_iptv/screens/play_on_tv/play_on_tv_host.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/parental_pin.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_resolve.dart';
import 'package:nox_iptv/services/play_on_tv/play_on_tv_sender.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vesper_ai/vesper_tools.dart'
    show VesperHost, VesperHub;
import 'package:nox_iptv/widgets/play_on_tv_sheet.dart';
import 'package:nox_iptv/widgets/top_notice_overlay.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// What the phone and the TV say about a title the TV doesn't have yet
/// (Discord, 2026-12-25: it read as a connection problem).
void main() {
  tearDown(() => L10n.apply('en'));

  group("the phone's sheet", () {
    const item = PlayOnTvItem(
        kind: PlayOnTvKind.episode, name: 'S01E01', showName: 'New Show');
    const missing = "Fire Stick doesn't have this. If it's new, run Update "
        'Content on the TV, then try again.';
    late _Sender sender;

    Future<Future<PlayOnTvAnswer?>> open(WidgetTester tester,
        {PlayOnTvItem sent = item}) async {
      sender = _Sender();
      PlayOnTv.instance.sender = sender;
      late BuildContext context;
      await tester
          .pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
        context = c;
        return const SizedBox.expand();
      }))));
      final done = showPlayOnTvSheet(context, sent);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      return done;
    }

    testWidgets('says it under the TV\'s name and stays open to try again',
        (tester) async {
      final done = await open(tester);
      sender.found();
      await tester.pumpAndSettle();
      expect(find.text('Same Wi-Fi'), findsOneWidget);

      sender.answer = PlayOnTvResult.missing;
      await tester.tap(find.text('Fire Stick'));
      await tester.pumpAndSettle();
      expect(find.text('Play on TV'), findsOneWidget, reason: 'still open');
      expect(
          find.descendant(
              of: find.byType(ListTile), matching: find.text(missing)),
          findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);

      // Update Content on the TV, the same TV tapped again.
      sender.answer = PlayOnTvResult.playing;
      await tester.tap(find.text('Fire Stick'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect((await done)?.result, PlayOnTvResult.playing);
      expect(find.text('Playing on Fire Stick'), findsOneWidget);
    });

    testWidgets('"Not open now" is only said once the search is over',
        (tester) async {
      unawaited(await open(tester));
      sender.heard(reachable: false);
      await tester.pump();
      expect(find.text('Looking…'), findsOneWidget);
      expect(find.text('Not open now'), findsNothing);
      sender.found(reachable: false);
      await tester.pumpAndSettle();
      expect(find.text('Not open now'), findsOneWidget);
    });

    // A narrow phone, and the player with the phone on its side.
    for (final size in const [Size(320, 640), Size(740, 320)]) {
      testWidgets(
          'large text on a ${size.width.round()} x ${size.height.round()} screen: nothing overflows',
          (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await L10n.apply('de');
        unawaited(await open(tester));
        sender.found();
        await tester.pumpAndSettle();
        sender.answer = PlayOnTvResult.missing;
        await tester.tap(find.text('Fire Stick'));
        await tester.pumpAndSettle();
        expect(find.textContaining('„Inhalte aktualisieren“'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    test('each answer in words', () {
      String say(PlayOnTvResult r, PlayOnTvKind k) =>
          playOnTvResultText(r, 'Fire Stick', kind: k);
      for (final k in [
        PlayOnTvKind.live,
        PlayOnTvKind.movie,
        PlayOnTvKind.episode,
        PlayOnTvKind.show
      ]) {
        expect(say(PlayOnTvResult.missing, k), missing);
      }
      // Update Content doesn't bring a Media Hub source or music.
      expect(say(PlayOnTvResult.missing, PlayOnTvKind.hub),
          "Fire Stick doesn't have this");
      expect(say(PlayOnTvResult.missing, PlayOnTvKind.music),
          "Fire Stick doesn't have this");
      expect(say(PlayOnTvResult.noanswer, PlayOnTvKind.episode),
          "Fire Stick hasn't answered yet. Look at the TV.");
      expect(say(PlayOnTvResult.offline, PlayOnTvKind.episode),
          "VesperTV isn't open on Fire Stick");
    });

    test('the code a TV sends is unchanged for older phones', () {
      expect(const PlayOnTvAnswer(PlayOnTvResult.missing).toJson(),
          {'r': 'missing'});
      expect(PlayOnTvResult.parse('missing'), PlayOnTvResult.missing);
    });
  });

  group('the TV', () {
    late PlaylistManager playlists;
    late CatalogDatabase catalog;
    late _Host host;
    late PlayOnTvHost tv;
    final navigator = GlobalKey<NavigatorState>();

    Future<void> start(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
          navigatorKey: navigator, home: const Scaffold(body: Text('tv'))));
      await tester.runAsync(() async {
        SharedPreferences.setMockInitialValues({});
        final temp = await Directory.systemTemp.createTemp('vesper_ptvm_');
        addTearDown(() => temp.delete(recursive: true));
        final storage = _DirStorage(temp);
        await storage.init();
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfi;
        catalog = CatalogDatabase(databasePath: '${temp.path}/catalog.db');
        addTearDown(catalog.close);
        playlists = PlaylistManager(storage, catalog);
        addTearDown(playlists.dispose);
        final file = File('${temp.path}/p.m3u');
        await file.writeAsString('#EXTM3U\n'
            '#EXTINF:-1 tvg-id="tsn1" group-title="SPORTS",TSN 1\n'
            'http://x/1.ts\n');
        await playlists.addPlaylist(PlaylistProfile(
            id: 'p',
            name: 'Home',
            mode: 'm3u',
            m3uUrl: Uri.file(file.path).toString(),
            sortOrder: 0,
            createdAt: DateTime(2026)));
        await playlists.loadPlaylist('p');
        host = _Host();
        tv = PlayOnTvHost(
            navigatorKey: navigator,
            playlist: playlists,
            playback: PlaybackService(storage, playlists),
            archive: ArchiveService(storage),
            storage: storage,
            pin: ParentalPin(storage),
            host: host,
            hub: _Hub());
      });
    }

    testWidgets(
        'a new series it lacks: missing, and says what to do; found '
        'after its own update', (tester) async {
      await start(tester);
      await tester.runAsync(() async {
        PlayOnTvMessage message(PlayOnTvKind kind) => PlayOnTvMessage(
            fromName: 'Pixel 8',
            item: PlayOnTvItem(
                kind: kind,
                name: kind == PlayOnTvKind.show ? 'New Show' : 'S01E01',
                playlist: playOnTvPlaylistRef(playlists.profiles.single),
                rawId: kind == PlayOnTvKind.show ? '' : 'xt_ep_900',
                seriesId: 90,
                showName: 'New Show',
                season: 1,
                episode: 1));
        for (final kind in [PlayOnTvKind.episode, PlayOnTvKind.show]) {
          TopNotice.current.value = null;
          final answer = await tv.handle(message(kind), via: 'wifi');
          expect(answer.result, PlayOnTvResult.missing);
          expect(
              TopNotice.current.value?.text,
              allOf(
                  startsWith('Pixel 8 sent '),
                  endsWith("not on this TV. If it's new, run Update Content "
                      'here.')));
        }
        expect(host.opened, isEmpty);

        await catalog.upsertSeriesCategory('p', 'NEW', [
          XtreamSeries(
              seriesId: 90,
              playlistId: 'p',
              name: 'New Show',
              categoryId: 'NEW'),
        ]);
        final answer = await tv.handle(message(PlayOnTvKind.show), via: 'wifi');
        expect(answer.result, PlayOnTvResult.playing);
        expect(host.opened, ['New Show']);
      });
    });
  });
}

/// The phone's sender with one TV, answering what the test says.
class _Sender implements PlayOnTvSender {
  final _done = Completer<List<PlayOnTvTv>>();
  void Function(List<PlayOnTvTv>)? _onUpdate;
  PlayOnTvResult answer = PlayOnTvResult.playing;

  List<PlayOnTvTv> _tv(bool reachable) => [
        PlayOnTvTv(name: 'Fire Stick', id: 'tv-1', slot: 'a', synced: true)
          ..onWifi = reachable
      ];

  /// The sync's list arrived, the search goes on.
  void heard({bool reachable = true}) => _onUpdate!(_tv(reachable));

  /// The search is over.
  void found({bool reachable = true}) => _done.complete(_tv(reachable));

  @override
  Future<List<PlayOnTvTv>> targets(
      {void Function(List<PlayOnTvTv>)? onUpdate}) {
    _onUpdate = onUpdate;
    return _done.future;
  }

  @override
  Future<PlayOnTvAnswer> send(PlayOnTvTv tv, PlayOnTvItem item,
          {int? positionMs, VoidCallback? asking}) async =>
      PlayOnTvAnswer(answer);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Host implements VesperHost {
  final opened = <String>[];
  @override
  Future<void> openSeries(XtreamSeries series) async => opened.add(series.name);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Hub implements VesperHub {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DirStorage extends StorageService {
  _DirStorage(this.dir);
  final Directory dir;
  @override
  Future<String> rawCachePath(String name, String ext) async =>
      '${dir.path}/$name.$ext';
  @override
  Future<String?> cacheFilePath(String name) async {
    final f = File('${dir.path}/$name.json');
    return await f.exists() ? f.path : null;
  }

  @override
  Future<void> writeCacheFile(String name, String content) =>
      File('${dir.path}/$name.json').writeAsString(content);
  @override
  Future<void> deleteCacheFile(String name) async {
    final f = File('${dir.path}/$name.json');
    if (await f.exists()) await f.delete();
  }
}
