// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/settings/settings_menu_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/cloud_sync_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Sync extends CloudSyncService {
  _Sync(super.storage, this.state);
  final SyncStatus state;

  @override
  SyncStatus get status => state;
}

/// Andrew12345 (Discord, 2026-12-29) couldn't find the switch that plays the
/// channel he stops on in the guide: "I've searched all logical things in
/// search". Everyday words find it, and a setting named by the words comes
/// before those that only mention them.
void main() {
  late StorageService storage;

  Future<TextEditingController> open(WidgetTester tester,
      {bool tv = true, SyncStatus sync = SyncStatus.off}) async {
    tester.view.physicalSize = const Size(960, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = tv;
    await tester.pumpWidget(MultiProvider(providers: [
      Provider.value(value: storage),
      ChangeNotifierProvider.value(value: prefs),
      ChangeNotifierProvider<CloudSyncService?>(
          create: (_) => _Sync(storage, sync)),
    ], child: const MaterialApp(home: SettingsSearchScreen())));
    await tester.pumpAndSettle();
    return tester
        .widget<SettingsSearchField>(find.byType(SettingsSearchField))
        .controller;
  }

  Future<List<String>> search(
      WidgetTester tester, TextEditingController field, String query) async {
    field.text = query;
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    return [
      for (final t
          in tester.widgetList<SettingsItemTile>(find.byType(SettingsItemTile)))
        t.item.title
    ];
  }

  const guide = 'Preview on highlight';
  const panel = 'Switch channels while moving in the side panel';

  testWidgets('everyday words find the two "without OK" switches',
      (tester) async {
    final field = await open(tester);
    for (final q in ['preview', 'autoplay', 'auto play', 'change channel']) {
      expect(await search(tester, field, q), containsAll([guide, panel]),
          reason: q);
    }
    for (final q in ['mini screen', 'small screen', 'mini player', 'epg']) {
      expect(await search(tester, field, q), contains(guide), reason: q);
    }
  });

  testWidgets('a setting named by the words comes first', (tester) async {
    final field = await open(tester);
    for (final q in ['preview', 'channel', 'guide', 'side panel']) {
      final found = await search(tester, field, q);
      final named = [
        for (final t in found) q.split(' ').every(t.toLowerCase().contains)
      ];
      expect(named.first, isTrue, reason: q);
      expect(named.lastIndexOf(true),
          lessThan(named.contains(false) ? named.indexOf(false) : named.length),
          reason: '$q: $found');
    }
    // The cap keeps them: the rest are counted.
    expect(await search(tester, field, 'channel'), contains(panel));
    expect(find.textContaining('more settings match'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // His phone is the mother ship: he looked there, also while it managed the
  // TV's profile (Manage opens these same Settings).
  testWidgets('a phone has the TV switches while Sync is on', (tester) async {
    final field = await open(tester, tv: false, sync: SyncStatus.on);
    expect(await search(tester, field, 'preview'), contains(guide));
    expect(await search(tester, field, 'moving through groups'),
        contains('Show channels while moving through groups'));
    // It is saved like on the TV, for the sync to take there.
    expect(storage.getGuideFocusPreview(), isFalse);
    await search(tester, field, guide);
    await tester.tap(find.byKey(const ValueKey('search-preview_on_highlight')));
    await tester.pumpAndSettle();
    expect(storage.getGuideFocusPreview(), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a phone on its own has no use for them', (tester) async {
    final field = await open(tester, tv: false);
    expect(await search(tester, field, 'preview'), isNot(contains(guide)));
    expect(await search(tester, field, 'moving through groups'), isEmpty);
  });
}
