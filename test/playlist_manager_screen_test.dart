import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/widgets/glass_filter_chip.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/screens/settings/playlist_manager_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/m3u_refusal.dart';
import 'package:nox_iptv/services/playlist_dns.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/playlist_wireguard.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/tv_text_field_gate.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Playlists extends PlaylistManager {
  _Playlists() : super(StorageService(), CatalogDatabase());
  final entries = [
    for (var i = 1; i <= 2; i++)
      PlaylistProfile(
          id: '$i',
          name: 'Playlist $i',
          mode: 'm3u',
          m3uUrl: 'https://example.com/list$i',
          enabled: i == 1,
          sortOrder: i,
          createdAt: DateTime(2026)),
  ];
  final changes = <String>[];
  final saved = <PlaylistProfile>[];
  @override
  Future<void> updatePlaylist(PlaylistProfile profile) async {
    saved.add(profile);
    final i = entries.indexWhere((p) => p.id == profile.id);
    if (i >= 0) entries[i] = profile;
    notifyListeners();
  }

  @override
  List<PlaylistProfile> get profiles => entries;
  Map<String, int>? summary;
  @override
  Map<String, int>? summaryFor(String id) => summary;
  M3uRefusal? refusal;
  @override
  M3uRefusal? m3uRefusalOf(String playlistId) => refusal;
  @override
  DateTime? lastLoadedFor(String id) => null;
  @override
  Future<void> removePlaylist(String id) async {
    changes.add('delete:$id');
    entries.removeWhere((p) => p.id == id);
    notifyListeners();
  }

  @override
  Future<void> setPlaylistEnabled(String id, bool enabled) async {
    changes.add('enable:$id');
    entries.firstWhere((p) => p.id == id).enabled = enabled;
    notifyListeners();
  }

  // One profile: the switch is the playlist's own (playlist_profiles_test
  // covers several).
  @override
  bool isPlaylistEnabled(String id) =>
      entries.any((p) => p.id == id && p.enabled);
  @override
  Future<void> setPlaylistShown(String id, bool shown) =>
      setPlaylistEnabled(id, shown);
}

Future<_Playlists> _open(WidgetTester tester, Size size,
    {bool xtream = false}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final playlists = _Playlists();
  if (xtream) {
    for (var i = 0; i < playlists.entries.length; i++) {
      playlists.entries[i] = playlists.entries[i].copyWith(mode: 'xtream');
    }
  }
  final prefs = AppPreferences(StorageService())
    ..layoutMode = 'auto'
    ..palette = AppConstants.cyberpunkPalettes.first;
  await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<PlaylistManager>.value(value: playlists),
        ChangeNotifierProvider<AppPreferences>.value(value: prefs),
      ],
      child: MaterialApp(
          theme: ThemeData.dark(), home: const PlaylistManagerScreen())));
  await tester.pumpAndSettle();
  return playlists;
}

Finder _row(String id) => find.byKey(ValueKey('playlist-row-$id'));

Finder _tabChip(String name) => find.byKey(ValueKey('playlist-tab-$name'));

Future<void> _showTab(WidgetTester tester, String name) async {
  await tester.ensureVisible(_tabChip(name));
  await tester.tap(_tabChip(name));
  await tester.pumpAndSettle();
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

String? get _focus => FocusManager.instance.primaryFocus?.debugLabel;

void main() {
  for (final size in [const Size(1280, 720), const Size(1920, 1080)]) {
    testWidgets('Xtream enabled switch reachable across all panels at $size',
        (tester) async {
      final playlists = await _open(tester, size, xtream: true);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Playlist 2');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(
          FocusManager.instance.primaryFocus?.debugLabel, 'Playlist enabled');
      expect(playlists.changes, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(playlists.entries.last.enabled, isTrue);
      expect(playlists.changes, ['enable:2']);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel,
          'Playlist content controls');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(
          FocusManager.instance.primaryFocus?.debugLabel, 'Playlist enabled');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Playlist 2');
      expect(playlists.changes, ['enable:2']);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('D-pad highlighting updates the pane without enabling a playlist',
      (tester) async {
    final playlists = await _open(tester, const Size(1440, 900));
    // The row and the pane's header both name the playlist.
    expect(find.text('Playlist 1'), findsNWidgets(2));
    expect(find.text('Playlist 2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('Playlist 2'), findsNWidgets(2));
    expect(find.text('Playlist 1'), findsOneWidget);
    expect(playlists.entries.last.enabled, isFalse);
    expect(playlists.changes, isEmpty);
    expect(find.byType(Scaffold), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('Playlist 2'), findsNWidgets(2));
    expect(
        FocusScope.of(FocusManager.instance.primaryFocus!.context!).debugLabel,
        'Playlist details');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Playlist 2');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'Playlist 2');
    expect(find.byType(PlaylistManagerScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('click selects inline and deleting keeps the manager open',
      (tester) async {
    final playlists = await _open(tester, const Size(1280, 720));
    await tester.tap(_row('2'));
    await tester.pumpAndSettle();
    expect(find.text('Playlist 2'), findsNWidgets(2));
    expect(
        FocusScope.of(FocusManager.instance.primaryFocus!.context!).debugLabel,
        'Playlist details');
    await tester.tap(find.byTooltip('Delete playlist'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(playlists.changes, ['delete:2']);
    expect(find.byType(PlaylistManagerScreen), findsOneWidget);
    expect(find.text('Playlist 1'), findsNWidgets(2));
    expect(_row('2'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow layout keeps selection and readable details on one page',
      (tester) async {
    await _open(tester, const Size(390, 844));
    await tester.ensureVisible(_row('2'));
    await tester.tap(_row('2'));
    await tester.pumpAndSettle();
    await _showTab(tester, 'login');
    await tester.ensureVisible(find.text('https://example.com/list2'));
    await tester.pumpAndSettle();
    expect(find.text('https://example.com/list2'), findsOneWidget);
    expect(find.byType(Scaffold), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Discord "Custom useragent support" (2026-12-07): the playlist's own
  // User agent row, on every platform, with the playlist's choice in it.
  testWidgets('the selected playlist shows its User agent row', (tester) async {
    final playlists = await _open(tester, const Size(1920, 1080));
    await _showTab(tester, 'connection');
    expect(find.text('User agent'), findsOneWidget);
    expect(find.byType(PlaylistUserAgentChoice), findsOneWidget);
    expect(find.text('Default'), findsOneWidget);
    playlists.entries[0] =
        playlists.entries[0].copyWith(userAgentPreset: 'vlc');
    playlists.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('VLC'), findsOneWidget);
    expect(find.textContaining('Sends: VLC/'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('deleting the last playlist leaves Add Playlist on the same page',
      (tester) async {
    final playlists = await _open(tester, const Size(1280, 720));
    playlists.entries.removeLast();
    playlists.notifyListeners();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete playlist'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Add Playlist'), findsOneWidget);
    expect(find.textContaining('No playlists yet'), findsOneWidget);
    expect(find.byType(PlaylistManagerScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Owner, 2026-12-10: the pane's two long columns scrolled apart; it is a
  // row of tabs now, each one a screenful.
  group('playlist tabs', () {
    testWidgets('tap switches the content; Overview first', (tester) async {
      await _open(tester, const Size(1280, 720), xtream: true);
      expect(find.text('Playlist enabled'), findsOneWidget);
      expect(find.text('Group Management'), findsOneWidget);
      expect(find.text('Update content every'), findsNothing);
      expect(find.text('Server'), findsNothing);
      await _showTab(tester, 'updates');
      expect(find.text('Update content every'), findsOneWidget);
      expect(find.text('Playlist enabled'), findsNothing);
      await _showTab(tester, 'connection');
      expect(find.text('User agent'), findsOneWidget);
      expect(find.text('Backup Servers'), findsOneWidget);
      expect(find.text('Update content every'), findsNothing);
      await _showTab(tester, 'login');
      expect(find.text('Server'), findsOneWidget);
      expect(find.text('Username'), findsOneWidget);
      expect(find.text('Backup Servers'), findsNothing);
      await _showTab(tester, 'overview');
      expect(find.text('Playlist enabled'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an Xtream login picks what an update reads', (tester) async {
      final playlists =
          await _open(tester, const Size(1280, 720), xtream: true);
      await _showTab(tester, 'updates');
      expect(find.text('What an update reads'), findsOneWidget);
      expect(find.text('Update Live TV every'), findsOneWidget);
      Finder row(String title) => find.widgetWithText(SwitchListTile, title);
      // Movies off: only that part is left out.
      await tester.ensureVisible(row('Movies'));
      await tester.tap(row('Movies'));
      await tester.pumpAndSettle();
      expect(playlists.saved.last.updateVod, isFalse);
      expect(playlists.saved.last.updateLive, isTrue);
      expect(playlists.saved.last.updateSeries, isTrue);
      expect(playlists.entries.first.customUpdateParts, isTrue);
      // Live TV on its own interval, then the same as above again.
      final liveEvery = find.ancestor(
          of: find.text('Update Live TV every'),
          matching: find.byType(DropdownButtonFormField<int>));
      await tester.ensureVisible(liveEvery);
      await tester.tap(liveEvery);
      await tester.pumpAndSettle();
      await tester.tap(find.text('3 hours').last);
      await tester.pumpAndSettle();
      expect(playlists.saved.last.liveSyncHours, 3);
      await tester.ensureVisible(liveEvery);
      await tester.tap(liveEvery);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Same as above').last);
      await tester.pumpAndSettle();
      expect(playlists.saved.last.liveSyncHours, isNull);
      // Live TV off hides its interval; everything off says so.
      await tester.ensureVisible(row('Live TV'));
      await tester.tap(row('Live TV'));
      await tester.pumpAndSettle();
      expect(find.text('Update Live TV every'), findsNothing);
      await tester.ensureVisible(row('TV Shows'));
      await tester.tap(row('TV Shows'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Everything is off'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an M3U link has no parts to pick', (tester) async {
      await _open(tester, const Size(1280, 720));
      await _showTab(tester, 'updates');
      expect(find.text('What an update reads'), findsNothing);
    });

    testWidgets('an M3U link updates on a schedule too; a file does not',
        (tester) async {
      final playlists = await _open(tester, const Size(1280, 720));
      await _showTab(tester, 'updates');
      expect(find.text('Update content every'), findsOneWidget);
      expect(find.text('Update automatically'), findsOneWidget);
      expect(find.textContaining('Live stream format'), findsNothing);
      expect(find.text('Full Catalog Sync'), findsNothing);
      // Movies and shows come with an Xtream login: said only when the
      // list has none.
      expect(find.textContaining('no movies or TV shows'), findsNothing);
      playlists.summary = {'tv': 40, 'vod': 0, 'series': 0};
      playlists.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.textContaining('no movies or TV shows'), findsOneWidget);
      playlists.summary = {'tv': 40, 'vod': 3, 'series': 0};
      playlists.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.textContaining('no movies or TV shows'), findsNothing);
      // No Backup Servers for an M3U link; the User agent is there.
      await _showTab(tester, 'connection');
      expect(find.text('Backup Servers'), findsNothing);
      expect(find.text('User agent'), findsOneWidget);
      await _showTab(tester, 'login');
      expect(find.text('M3U URL'), findsOneWidget);
      expect(find.text('https://example.com/list1'), findsOneWidget);
      // A playlist from a file: no schedule, Update Content reads the copy.
      playlists.entries[0] = playlists.entries[0].copyWith(localFile: true);
      playlists.notifyListeners();
      await tester.pumpAndSettle();
      await _showTab(tester, 'updates');
      expect(find.text('Update content every'), findsNothing);
      expect(find.textContaining('choose it again'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('DNS and WireGuard show on Connection where they exist',
        (tester) async {
      PlaylistDns.debugSupported = false;
      PlaylistWireGuard.debugSupported = false;
      addTearDown(() {
        PlaylistDns.debugSupported = null;
        PlaylistWireGuard.debugSupported = null;
      });
      await _open(tester, const Size(1280, 720), xtream: true);
      await _showTab(tester, 'connection');
      expect(find.text('DNS'), findsNothing);
      expect(find.text('WireGuard'), findsNothing);
      PlaylistDns.debugSupported = true;
      PlaylistWireGuard.debugSupported = true;
      final playlists = Provider.of<PlaylistManager>(
          tester.element(find.byType(PlaylistManagerScreen)),
          listen: false);
      playlists.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('DNS'), findsOneWidget);
      expect(find.text('WireGuard'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a tunnel: everything, or live TV only (with the remote)',
        (tester) async {
      final wg = PlaylistWireGuard.instance;
      PlaylistDns.debugSupported = false;
      PlaylistWireGuard.debugSupported = true;
      wg.debugReset();
      addTearDown(() {
        PlaylistDns.debugSupported = null;
        PlaylistWireGuard.debugSupported = null;
        wg.debugReset();
      });
      final key = base64.encode(List.filled(32, 1));
      final tunnel = await wg.add('''
[Interface]
PrivateKey = $key
Address = 10.0.0.2/32

[Peer]
PublicKey = $key
AllowedIPs = 0.0.0.0/0
Endpoint = vpn.example.net:51820
''', name: 'My VPN');
      await _open(tester, const Size(960, 540), xtream: true);
      await _showTab(tester, 'connection');
      expect(find.text('What goes through it'), findsNothing);
      await wg.assign('1', tunnel.id);
      await tester.pumpAndSettle();
      expect(find.text('What goes through it'), findsOneWidget);
      expect(find.text('Everything'), findsOneWidget);

      // Down from the tab reaches it past the tunnel's own box.
      final scope = find.byKey(const ValueKey('1:wireguard-scope'));
      bool onScope() {
        final at = FocusManager.instance.primaryFocus?.context;
        return at != null &&
            find
                .descendant(of: scope, matching: find.byWidget(at.widget))
                .evaluate()
                .isNotEmpty;
      }

      for (var i = 0; i < 4 && !onScope(); i++) {
        await _key(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(onScope(), isTrue, reason: 'on $_focus');
      await _key(tester, LogicalKeyboardKey.select);
      await _key(tester, LogicalKeyboardKey.arrowDown);
      await _key(tester, LogicalKeyboardKey.select);
      expect(wg.isLiveOnly('1'), isTrue);
      expect(wg.isLiveOnly('2'), isFalse);
      expect(
          find.textContaining('Movies and TV shows play over your own '
              'internet connection'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      // The tunnel taken off: nothing to choose.
      await wg.assign('1', null);
      await tester.pumpAndSettle();
      expect(find.text('What goes through it'), findsNothing);
    });

    testWidgets('D-pad: Up to the tab, Left / Right between tabs, Down in',
        (tester) async {
      await _open(tester, const Size(1280, 720));
      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(_focus, 'Playlist enabled');
      await _key(tester, LogicalKeyboardKey.arrowUp);
      expect(_focus, 'Playlist tab overview');
      // Right moves the tab and shows it.
      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(_focus, 'Playlist tab updates');
      expect(find.text('Update content every'), findsOneWidget);
      // The M3U link's schedule: Down to its menu, Up back to the tab.
      await _key(tester, LogicalKeyboardKey.arrowDown);
      expect(_focus, isNot(startsWith('Playlist tab')));
      await _key(tester, LogicalKeyboardKey.arrowUp);
      expect(_focus, 'Playlist tab updates');
      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(_focus, 'Playlist tab connection');
      expect(find.text('User agent'), findsOneWidget);
      await _key(tester, LogicalKeyboardKey.arrowDown);
      expect(_focus, isNot(startsWith('Playlist tab')));
      expect(
          find.descendant(
              of: find.byType(PlaylistUserAgentChoice),
              matching: find.byType(DropdownButtonFormField<String>)),
          findsOneWidget);
      await _key(tester, LogicalKeyboardKey.arrowUp);
      expect(_focus, 'Playlist tab connection');
      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(_focus, 'Playlist tab login');
      // The last tab: Right stays.
      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(_focus, 'Playlist tab login');
      await _key(tester, LogicalKeyboardKey.arrowLeft);
      await _key(tester, LogicalKeyboardKey.arrowLeft);
      await _key(tester, LogicalKeyboardKey.arrowLeft);
      expect(_focus, 'Playlist tab overview');
      expect(find.text('Playlist enabled'), findsOneWidget);
      // Left from the first tab = back to the list.
      await _key(tester, LogicalKeyboardKey.arrowLeft);
      expect(_focus, 'Playlist 1');
      expect(tester.takeException(), isNull);
    });

    testWidgets('D-pad on an Xtream Updates tab: Down to the menu, Up back',
        (tester) async {
      await _open(tester, const Size(1280, 720), xtream: true);
      await _key(tester, LogicalKeyboardKey.arrowRight);
      await _key(tester, LogicalKeyboardKey.arrowUp);
      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(_focus, 'Playlist tab updates');
      await _key(tester, LogicalKeyboardKey.arrowDown);
      expect(_focus, isNot(startsWith('Playlist tab')));
      expect(
          FocusManager.instance.primaryFocus!.context!
              .findAncestorWidgetOfExactType<DropdownButtonFormField<int>>(),
          isNotNull);
      // Down walks the rest, Up returns up to the dropdown, then its tab.
      await _key(tester, LogicalKeyboardKey.arrowDown);
      await _key(tester, LogicalKeyboardKey.arrowUp);
      await _key(tester, LogicalKeyboardKey.arrowUp);
      expect(_focus, 'Playlist tab updates');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Left from a control goes back to the list', (tester) async {
      await _open(tester, const Size(1280, 720), xtream: true);
      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(_focus, 'Playlist enabled');
      await _key(tester, LogicalKeyboardKey.arrowUp);
      await _key(tester, LogicalKeyboardKey.arrowRight);
      await _key(tester, LogicalKeyboardKey.arrowRight);
      await _key(tester, LogicalKeyboardKey.arrowDown);
      await _key(tester, LogicalKeyboardKey.arrowLeft);
      expect(_focus, 'Playlist 1');
      // Right again lands on the tab showing (Connection), not on a node
      // that is not there.
      await _key(tester, LogicalKeyboardKey.arrowRight);
      expect(_focus, 'Playlist tab connection');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Left moves along a row of buttons; the left edge goes back',
        (tester) async {
      await _open(tester, const Size(1280, 720));
      Focus.of(tester.element(find.byIcon(Icons.delete_outline)))
          .requestFocus();
      await tester.pumpAndSettle();
      final delete = FocusManager.instance.primaryFocus;
      await _key(tester, LogicalKeyboardKey.arrowLeft);
      // The Edit button on its left, not the list.
      expect(FocusManager.instance.primaryFocus,
          Focus.of(tester.element(find.byIcon(Icons.edit_outlined))));
      expect(FocusManager.instance.primaryFocus, isNot(delete));
      // Nothing in its band on the left of Edit (the tabs are below): the
      // list.
      await _key(tester, LogicalKeyboardKey.arrowLeft);
      expect(_focus, 'Playlist 1');
      // Left from the first tab (nothing further left) = the list too.
      await _key(tester, LogicalKeyboardKey.arrowRight);
      await _key(tester, LogicalKeyboardKey.arrowUp);
      expect(_focus, 'Playlist tab overview');
      await _key(tester, LogicalKeyboardKey.arrowLeft);
      expect(_focus, 'Playlist 1');
    });

    testWidgets('Down from a tab shows a first control that is scrolled away',
        (tester) async {
      await _open(tester, const Size(960, 540), xtream: true);
      await _showTab(tester, 'connection');
      final body = find.byKey(const ValueKey('playlist-tab-body-connection'));
      final scroll = tester.state<ScrollableState>(
          find.descendant(of: body, matching: find.byType(Scrollable)).first);
      expect(scroll.position.maxScrollExtent, greaterThan(0),
          reason: 'a long tab');
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      Focus.of(tester.element(_tabChip('connection'))).requestFocus();
      await tester.pumpAndSettle();
      await _key(tester, LogicalKeyboardKey.arrowDown);
      final focused = FocusManager.instance.primaryFocus!;
      expect(focused.debugLabel, isNot(startsWith('Playlist tab')));
      final viewport = tester.getRect(body);
      expect(focused.rect.top, greaterThanOrEqualTo(viewport.top - 1));
      expect(focused.rect.bottom, lessThanOrEqualTo(viewport.bottom + 1));
      expect(scroll.position.pixels, lessThan(scroll.position.maxScrollExtent),
          reason: 'it scrolled back up to the first control');
    });

    testWidgets('an M3U link\'s last refused update shows on its Updates tab',
        (tester) async {
      final playlists = await _open(tester, const Size(1280, 720));
      await _showTab(tester, 'updates');
      expect(
          find.byKey(const ValueKey('playlist-update-refused')), findsNothing);
      playlists.refusal = M3uRefusal(
          at: DateTime(2026, 12, 10, 8, 30), kind: 'cut', size: 20, saved: 200);
      playlists.notifyListeners();
      await tester.pumpAndSettle();
      final cut = find.byKey(const ValueKey('playlist-update-refused'));
      expect(
          tester.widget<Text>(cut).data,
          allOf(contains('20 entries'), contains('has 200'),
              contains('Update Content applies the new list anyway')));
      playlists.refusal =
          M3uRefusal(at: DateTime(2026, 12, 10, 8, 30), kind: 'html');
      playlists.notifyListeners();
      await tester.pumpAndSettle();
      expect(
          tester.widget<Text>(cut).data,
          allOf(contains('did not give a playlist'),
              isNot(contains('Update Content'))));
      // A plain failure (no answer, HTTP error) is not shown.
      playlists.refusal =
          M3uRefusal(at: DateTime(2026, 12, 10, 8, 30), kind: 'other');
      playlists.notifyListeners();
      await tester.pumpAndSettle();
      expect(cut, findsNothing);
    });

    testWidgets('Up out of a scrolled tab brings the page back to its top',
        (tester) async {
      // Owner's Homatics (1256): back up on the Connection tab, the tabs had
      // focus but the section titles stayed scrolled away.
      await _open(tester, const Size(960, 540), xtream: true);
      await _showTab(tester, 'connection');
      final body = find.byKey(const ValueKey('playlist-tab-body-connection'));
      final scroll = tester.state<ScrollableState>(
          find.descendant(of: body, matching: find.byType(Scrollable)).first);
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      Focus.of(tester.element(find.text('Add backup server'))).requestFocus();
      await tester.pumpAndSettle();
      bool onTab() =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<GlassFilterChip>() !=
          null;
      for (var i = 0; i < 12 && !onTab(); i++) {
        await _key(tester, LogicalKeyboardKey.arrowUp);
      }
      expect(onTab(), isTrue, reason: 'Up reached the tabs');
      expect(scroll.position.pixels, 0);
    });

    testWidgets('another playlist starts on Overview', (tester) async {
      await _open(tester, const Size(1280, 720));
      await _showTab(tester, 'login');
      expect(find.text('M3U URL'), findsOneWidget);
      await tester.tap(_row('2'));
      await tester.pumpAndSettle();
      expect(find.text('Playlist enabled'), findsOneWidget);
      expect(find.text('M3U URL'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a narrow screen scrolls the tabs and keeps the content',
        (tester) async {
      await _open(tester, const Size(390, 844), xtream: true);
      expect(_tabChip('overview'), findsOneWidget);
      await _showTab(tester, 'updates');
      expect(find.text('Update content every'), findsOneWidget);
      await _showTab(tester, 'connection');
      expect(find.text('Backup Servers'), findsOneWidget);
      await _showTab(tester, 'login');
      await tester.ensureVisible(find.text('Server'));
      expect(find.text('Server'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Overview fits a 960 x 540 pane without scrolling',
        (tester) async {
      await _open(tester, const Size(960, 540), xtream: true);
      final body = find.byKey(const ValueKey('playlist-tab-body-overview'));
      final scroll = tester.state<ScrollableState>(
          find.descendant(of: body, matching: find.byType(Scrollable)).first);
      expect(scroll.position.maxScrollExtent, 0);
      // (Test fonts are far wider than the real ones, so only Overview,
      // the busiest tab, is measured here; the others on the emulator.)
    });
  });

  group('playlistPaneLeft', () {
    Future<void> pumpRow(WidgetTester tester,
        {required List<String> back,
        required FocusNode left,
        required FocusNode right,
        Widget? field}) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: FocusScope(
                  child: Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      onKeyEvent: (_, event) =>
                          playlistPaneLeft(event, () => back.add('list')),
                      child: Column(children: [
                        Row(children: [
                          TextButton(
                              focusNode: left,
                              onPressed: () {},
                              child: const Text('One')),
                          TextButton(
                              focusNode: right,
                              onPressed: () {},
                              child: const Text('Two')),
                        ]),
                        if (field != null) field,
                      ]))))));
    }

    testWidgets(
        'the right button of a row goes to the left one, the left '
        'button back to the list', (tester) async {
      final back = <String>[];
      final left = FocusNode(), right = FocusNode();
      addTearDown(left.dispose);
      addTearDown(right.dispose);
      await pumpRow(tester, back: back, left: left, right: right);
      right.requestFocus();
      await tester.pumpAndSettle();
      await _key(tester, LogicalKeyboardKey.arrowLeft);
      expect(left.hasFocus, isTrue);
      expect(back, isEmpty);
      await _key(tester, LogicalKeyboardKey.arrowLeft);
      expect(back, ['list']);
    });

    testWidgets('Left in a text field being typed in is the cursor\'s',
        (tester) async {
      final back = <String>[];
      final left = FocusNode(), right = FocusNode(), field = FocusNode();
      final controller = TextEditingController(text: 'nba');
      addTearDown(left.dispose);
      addTearDown(right.dispose);
      addTearDown(field.dispose);
      addTearDown(controller.dispose);
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage)..isTelevision = true;
      await tester.pumpWidget(ChangeNotifierProvider.value(
          value: prefs,
          child: MaterialApp(
              home: Scaffold(
                  body: FocusScope(
                      child: Focus(
                          canRequestFocus: false,
                          skipTraversal: true,
                          onKeyEvent: (_, event) =>
                              playlistPaneLeft(event, () => back.add('list')),
                          child: Column(children: [
                            TvTextFieldGate(
                              focusNode: field,
                              builder: (context, readOnly) => TextField(
                                  controller: controller,
                                  focusNode: field,
                                  readOnly: readOnly),
                            ),
                          ])))))));
      controller.selection = const TextSelection.collapsed(offset: 3);
      field.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select); // opens typing
      await tester.pumpAndSettle();
      expect(TvTextFieldGate.isEditing(field), isTrue);
      await _key(tester, LogicalKeyboardKey.arrowLeft);
      expect(back, isEmpty, reason: 'not back to the list');
      expect(controller.selection.baseOffset, 2, reason: 'the cursor moved');
    });
  });
}
