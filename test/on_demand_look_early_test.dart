import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/on_demand_lists.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/on_demand_look.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Picking the Media Hub look for Movies / TV Shows starts their rows right
/// there: the first read takes 10-15 s (owner, 2026-12-27).
class _Lists extends OnDemandLists {
  _Lists(super.catalog);
  final asked = <ArchiveType>[];
  @override
  Future<void> refresh(ArchiveType type, List<String> playlistIds,
          {DateTime? now}) async =>
      asked.add(type);
}

class _Playlist extends PlaylistManager {
  _Playlist(super.storage, super.db) : lists = _Lists(db);
  final _Lists lists;
  @override
  // ignore: overridden_fields
  late final OnDemandLists onDemandLists = lists;
}

void main() {
  testWidgets('the lists are read when the look is picked, not for Categories',
      (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    final playlist = _Playlist(storage, CatalogDatabase());
    addTearDown(playlist.dispose);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider<PlaylistManager>.value(value: playlist),
      ],
      child: const MaterialApp(home: SettingsMenuScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();

    Future<void> pick(String name) async {
      final row = find.text('Movies & TV Shows look');
      await tester.scrollUntilVisible(row, 300,
          scrollable: find.byType(Scrollable).last);
      await tester.tap(row);
      await tester.pumpAndSettle();
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
    }

    await pick('Full picture');
    expect(prefs.onDemandLook, OnDemandLook.full);
    expect(playlist.lists.asked, [ArchiveType.movie, ArchiveType.series]);
    await pick('Categories');
    expect(prefs.onDemandLook, OnDemandLook.categories);
    expect(playlist.lists.asked, hasLength(2));
  });
}
