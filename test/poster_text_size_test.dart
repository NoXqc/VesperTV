// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/group_catalog_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/catalog_database.dart';
import 'package:nox_iptv/services/playlist_manager.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/poster_look.dart';
import 'package:nox_iptv/widgets/poster_card.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Larger text on the phone: a poster's title keeps both its lines (iPhone,
/// TestFlight, 2026-12-24: "the second line is only half visible").

const _long = 'NL | Love Is Blind: South Africa and a few more words';

class _Catalog extends CatalogDatabase {
  _Catalog(this.items);
  final List<Channel> items;

  @override
  Future<List<Channel>> getVodCategory(String playlistId, String categoryName,
          {int? limit, String? orderBy}) async =>
      items;
}

/// The height a paragraph's shown lines take, whatever box it is squeezed in.
double _needs(RenderParagraph p) {
  final painter = TextPainter(
      text: p.text,
      textDirection: TextDirection.ltr,
      textScaler: p.textScaler,
      maxLines: p.maxLines,
      ellipsis: '\u2026')
    ..layout(maxWidth: p.constraints.maxWidth);
  addTearDown(painter.dispose);
  return painter.height;
}

void _expectWhole(WidgetTester tester, String text, String reason) {
  final paragraphs = tester
      .renderObjectList<RenderParagraph>(find.text(text, findRichText: true));
  expect(paragraphs, isNotEmpty, reason: reason);
  for (final p in paragraphs) {
    expect(p.size.height, greaterThanOrEqualTo(_needs(p) - 0.01),
        reason: '"$text" cut, $reason');
  }
}

void _textSize(WidgetTester tester, double scale) {
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  tearDown(() => PosterLook.current = PosterLook.standard);

  testWidgets('normal and smaller text: every size as it always was',
      (tester) async {
    for (final scale in [0.8, 1.0]) {
      _textSize(tester, scale);
      expect(PosterLook.textGrowth, 1);
      expect(PosterLook.textExtra, 0);
      expect(PosterCard.titleHeight, 30);
      expect(PosterCard.height, 150);
      expect(PosterCard.sourceHeight, 14);
      expect(PosterCard.wideStyleHeight, 165);
    }
    _textSize(tester, 1.35);
    expect(PosterCard.posterHeight, 120, reason: 'the artwork never changes');
    expect(PosterCard.titleHeight, closeTo(40.5, 0.01));
    expect(PosterLook.textExtra, closeTo(10.5, 0.01));
    PosterLook.current = const PosterLook(showTitles: false);
    expect(PosterCard.titleHeight, 0);
    // The biggest text of an iPhone: the room stops at twice.
    PosterLook.current = PosterLook.standard;
    _textSize(tester, 3.1);
    expect(PosterCard.titleHeight, 60);
  });

  testWidgets('a card shows both lines of its title at any text size',
      (tester) async {
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final scale in [1.1, 1.24, 1.35, 1.6, 2.0, 3.1]) {
      _textSize(tester, scale);
      for (final step in [3, 5, PosterLook.sizeSteps.length - 1]) {
        PosterLook.current = PosterLook(sizeStep: step);
        for (final wide in [false, true]) {
          await tester.pumpWidget(MaterialApp(
            home: Scaffold(
              body: Center(
                child: PosterCard(
                  title: _long,
                  imageUrl: null,
                  sourceLabel: '2026 · Provider',
                  wideStyle: wide,
                  cardWidth: wide ? PosterCard.wideStyleWidth : null,
                  cardPosterHeight:
                      wide ? PosterCard.wideStylePosterHeight : null,
                  onTap: () {},
                  onFocusGained: () {},
                ),
              ),
            ),
          ));
          final reason = 'text $scale, size step $step, wide $wide';
          expect(tester.takeException(), isNull, reason: reason);
          _expectWhole(tester, _long, reason);
          _expectWhole(tester, '2026 · Provider', reason);
        }
      }
    }
  });

  testWidgets('Expand catalog on a phone: the grid makes room, also when the '
      'text size changes while it is open', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = false;
    tester.view.physicalSize = const Size(375, 812);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final catalog = _Catalog([
      for (var i = 0; i < 30; i++)
        Channel(
            id: 'p::m$i',
            rawId: 'm$i',
            playlistId: 'p',
            name: 'Movie number $i with a long enough name',
            group: 'NETFLIX',
            url: 'https://x/m$i.mkv',
            onDemand: true),
    ]);
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        Provider<CatalogDatabase>.value(value: catalog),
        ChangeNotifierProvider.value(value: prefs),
        ChangeNotifierProvider<PlaylistManager>(
            create: (_) => PlaylistManager(storage, catalog)),
      ],
      child: const MaterialApp(
        home: GroupCatalogScreen(
            category: 'vod', playlistId: 'p', title: 'NETFLIX'),
      ),
    ));
    await tester.pumpAndSettle();

    /// Each row's top and the bottom of the titles above it.
    double pitch() {
      final tops = {
        for (final e in find.byType(PosterCard).evaluate())
          tester.getTopLeft(find.byWidget(e.widget)).dy
      }.toList()
        ..sort();
      return tops[1] - tops[0];
    }

    final normal = pitch();
    expect(normal, 150 + 10 + 8, reason: 'today\'s grid at normal text');
    for (final scale in [1.35, 2.0, 1.0]) {
      _textSize(tester, scale);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(pitch(), closeTo(normal + 30 * (scale - 1), 0.01));
      _expectWhole(
          tester, 'Movie number 0 with a long enough name', 'text $scale');
    }
  });
}
