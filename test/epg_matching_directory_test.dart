import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/models/epg_program.dart';
import 'package:nox_iptv/screens/settings/epg_channel_matching_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/epg_service.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A guide's channel directory; counts the copies handed out and how often
/// what a channel airs now is asked.
class _Epg extends EpgService {
  _Epg(super.storage, this.directory, this.onNow);
  final Map<String, String> directory;
  final Set<String> onNow;
  int copies = 0, asked = 0;

  @override
  Map<String, String> get channelCatalog {
    copies++;
    return Map.unmodifiable(directory);
  }

  @override
  String? channelCatalogName(String id) => directory[id];
  @override
  bool get hasChannelCatalog => directory.isNotEmpty;

  @override
  EpgProgram? currentProgramInCatalog(String id) {
    asked++;
    return onNow.contains(id)
        ? EpgProgram(
            channelId: id,
            title: 'Show on $id',
            start: DateTime(2026, 12, 23, 20),
            stop: DateTime(2026, 12, 23, 21))
        : null;
  }
}

class _Playlists extends PlaylistManager {
  _Playlists(super.storage, super.catalogDb, this.live);

  /// Its live channels.
  final List<Channel> live;
  @override
  List<Channel> visibleChannels(
          {String? playlistId, String? groupTitle, required String category}) =>
      live;
}

void main() {
  late _Epg epg;
  late _Playlists playlists;
  late AppPreferences prefs;

  Future<void> pump(WidgetTester tester,
      {required Map<String, String> directory,
      Set<String> onNow = const {}}) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
    epg = _Epg(storage, directory, onNow);
    // The odd ones assigned to the guide channel of their number.
    playlists = _Playlists(storage, CatalogDatabase(), [
      for (var i = 0; i < 30; i++)
        Channel(
            id: 'p::$i',
            rawId: '$i',
            playlistId: 'p',
            name: 'Channel $i',
            group: 'g',
            url: 'https://example.test/$i')
          ..epgIdOverride = i.isOdd ? 'id$i' : null
    ]);
    tester.view.physicalSize = const Size(1280, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
        providers: [
          Provider<StorageService>.value(value: storage),
          ChangeNotifierProvider<AppPreferences>.value(value: prefs),
          ChangeNotifierProvider<PlaylistManager>.value(value: playlists),
          ChangeNotifierProvider<EpgService>.value(value: epg),
        ],
        child: MaterialApp(
            theme: ThemeData.dark(),
            home: const Scaffold(body: EpgChannelMatchingScreen()))));
    await tester.pumpAndSettle();
  }

  Future<void> done(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    playlists.dispose();
    prefs.dispose();
  }

  List<String> titles(WidgetTester tester) => [
        for (final t in tester.widgetList<ListTile>(find.byType(ListTile)))
          (t.title! as Text).data!
      ];

  testWidgets('assigned rows name their guide channel, without a copy each',
      (tester) async {
    await pump(tester, directory: {
      for (var i = 0; i < 25; i++) 'id$i': 'Guide $i',
    });
    expect(titles(tester), [for (var i = 0; i < 30; i++) 'Channel $i']);
    expect(find.text('Assigned: Guide 7'), findsOneWidget);
    expect(find.text('Assigned: id27'), findsOneWidget,
        reason: 'not in the directory: its id');
    expect(find.textContaining('No EPG feed'), findsNothing);
    expect(epg.copies, 0);
    await done(tester);
  });

  testWidgets('no guide read yet: the page says so', (tester) async {
    await pump(tester, directory: {});
    expect(find.textContaining('No EPG feed'), findsOneWidget);
    expect(find.text('Assigned: id7'), findsOneWidget);
    await done(tester);
  });

  testWidgets('the guide list: on now first, by name in each part',
      (tester) async {
    final directory = {
      for (final n in [5, 3, 11, 8, 1, 20, 2, 14, 9, 7, 6, 17, 4, 13])
        'c$n': n.isEven ? 'espn $n' : 'ESPN $n',
      // The same name twice.
      'x1': 'TSN',
      'x2': 'TSN',
    };
    final onNow = {'c3', 'c8', 'c20', 'c9', 'x2'};
    await pump(tester, directory: directory, onNow: onNow);
    epg.asked = 0;
    await tester.tap(find.text('Channel 2'));
    await tester.pumpAndSettle();

    final expected = directory.entries.toList()
      ..sort((a, b) {
        final aHas = onNow.contains(a.key), bHas = onNow.contains(b.key);
        if (aHas != bHas) return aHas ? -1 : 1;
        return a.value.compareTo(b.value);
      });
    expect(titles(tester), [for (final e in expected) e.value]);
    // Once per entry for the order, once per row on screen: per build.
    expect(epg.asked % (2 * directory.length), 0);
    expect(epg.asked, lessThanOrEqualTo(4 * directory.length));
    await done(tester);
  });
}
