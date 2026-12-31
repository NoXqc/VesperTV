// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/looks.dart';
import 'package:nox_iptv/utils/theme_own.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner, 2026-12-29: "Each themes should save their own focus and colors
/// ... It should remember for each themes".
void main() {
  late StorageService storage;
  late AppPreferences prefs;

  Future<void> start([Map<String, Object> saved = const {}]) async {
    SharedPreferences.setMockInitialValues(saved);
    storage = StorageService();
    await storage.init();
    prefs = AppPreferences(storage);
    await prefs.init();
  }

  /// The app closed and opened again on what it saved.
  Future<void> restart() async {
    final p = await SharedPreferences.getInstance();
    await start({for (final k in p.getKeys()) k: p.get(k)!});
  }

  void colour(String id) => prefs
      .setPalette(AppConstants.cyberpunkPalettes.firstWhere((p) => p.id == id));

  final eclipse =
      AppConstants.cyberpunkPalettes.firstWhere((p) => p.id == 'eclipse');

  test("the owner's two themes, switched back and forth", () async {
    await start();
    prefs.setTheme('vesper');
    prefs.setLook(AppLook.vesper, 'blue');
    colour('dark_gold');
    prefs.setTheme('filament');
    // First time: the colours of the theme before come along.
    expect(prefs.palette.id, 'dark_gold');
    prefs.setLook(AppLook.filament, 'black');
    colour(eclipse.id);
    prefs.setQuietFocus(true);
    prefs.setColumnLines('white');

    prefs.setTheme('vesper');
    expect((prefs.themeId, prefs.lookVersion), ('vesper', 'blue'));
    expect(prefs.palette.id, 'dark_gold');
    expect(prefs.quietFocus, isFalse);
    expect(prefs.columnLines, isNot('white'));

    await restart();
    expect(prefs.palette.id, 'dark_gold');
    prefs.setTheme('filament');
    expect((prefs.themeId, prefs.lookVersion), ('filament', 'black'));
    expect(prefs.palette.id, eclipse.id);
    expect(prefs.quietFocus, isTrue);
    expect(prefs.columnLines, 'white');
    // And it is what is saved, for the next start and the sync.
    expect(storage.getPaletteId(), eclipse.id);
    expect(storage.getQuietFocus(), isTrue);
    expect(storage.getColumnLines(), 'white');
  });

  test('every theme comes back as it was left, in any order', () async {
    await start();
    const palettes = AppConstants.cyberpunkPalettes;
    const shades = {
      'vesper': 'forest',
      'filament': 'oxblood',
      'dunes': 'black_sun',
    };
    const ids = ['dark', 'oled', 'vesper', 'frost', 'filament', 'dunes'];
    for (final (i, id) in ids.indexed) {
      prefs.setTheme(id);
      if (shades[id] case final shade?) {
        prefs.setLook(AppLook.of(id)!, shade);
      }
      prefs.setPalette(palettes[i]);
      prefs.setQuietFocus(i.isOdd);
    }
    for (final id in [
      'frost',
      'dark',
      'dunes',
      'oled',
      'filament',
      'vesper',
      'oled',
      'frost',
      'dark',
      'vesper'
    ]) {
      // Settings' picture shows what a press gives.
      final (shade, shown) = (prefs.themeShade(id), prefs.themePalette(id));
      prefs.setTheme(id);
      final i = ids.indexOf(id);
      expect(prefs.themeId, id);
      expect(prefs.palette.id, palettes[i].id, reason: id);
      expect(shown.id, palettes[i].id, reason: id);
      expect(prefs.quietFocus, i.isOdd, reason: id);
      expect(prefs.lookVersion, shades[id] ?? '', reason: id);
      expect(shade, shades[id] ?? '', reason: id);
    }
  });

  test('another shade of the theme in use keeps its colours', () async {
    await start();
    prefs.setTheme('vesper');
    colour(eclipse.id);
    prefs.setLook(AppLook.vesper, 'oxblood');
    expect(prefs.palette.id, eclipse.id);
    expect(storage.getThemesOwn(), isNot(contains('"vesper"')),
        reason: 'the theme in use has its own in the usual keys');
  });

  test('Vesper AI and the setup change themes with the same memory', () async {
    await start();
    prefs.setTheme('dark');
    colour('dark_gold');
    // The AI's settings use the single switches.
    prefs.setVesper('forest');
    colour(eclipse.id);
    prefs.setVesper('');
    expect((prefs.themeId, prefs.palette.id), ('dark', 'dark_gold'));
    prefs.setVesper('blue');
    // A shade asked for by name wins over the one it had.
    expect((prefs.lookVersion, prefs.palette.id), ('blue', eclipse.id));
    prefs.setOledBlack(true);
    prefs.setLook(AppLook.vesper);
    expect((prefs.lookVersion, prefs.palette.id), ('blue', eclipse.id));
  });

  test('something unreadable or from a newer version changes nothing',
      () async {
    await start();
    prefs.setTheme('dark');
    colour('dark_gold');
    await storage.setThemesOwn('nonsense');
    prefs.setTheme('frost');
    expect((prefs.themeId, prefs.palette.id), ('frost', 'dark_gold'));
    await storage.setThemesOwn('{"dunes":{"palette":"not_yet_made",'
        '"quiet":true,"lines":"","shade":"not_yet_made"},"dark":7}');
    prefs.setTheme('dunes');
    expect(prefs.palette.id, 'dark_gold');
    expect(prefs.lookVersion, AppLook.dunes.first);
    expect(prefs.quietFocus, isTrue);
    expect(ThemeOwn.decode('[1]'), isEmpty);
  });

  // Owner, 2026-12-29: "replace platinum with Ivory".
  group('Platinum before', () {
    const saved = 'minimal';

    test('is Ivory, and gold on Filament as its light was', () async {
      for (final chosen in [
        <String, Object>{},
        {AppConstants.keyPaletteId: saved},
      ]) {
        await start(chosen);
        expect(prefs.palette.id, 'ivory');
        // What is saved stays for the other devices until it changes.
        expect(storage.getPaletteId(), saved);
        await start({...chosen, AppConstants.keyFilament: 'black'});
        expect((prefs.themeId, prefs.palette.id), ('filament', 'dark_gold'));
      }
    });

    test('a theme change keeps what is on screen, after a restart too',
        () async {
      await start({AppConstants.keyPaletteId: saved});
      prefs.setTheme('filament');
      expect(prefs.palette.id, 'ivory');
      await restart();
      expect((prefs.themeId, prefs.palette.id), ('filament', 'ivory'));

      await start({
        AppConstants.keyPaletteId: saved,
        AppConstants.keyFilament: 'black',
      });
      prefs.setTheme('dark');
      expect(prefs.palette.id, 'dark_gold');
      await restart();
      expect((prefs.themeId, prefs.palette.id), ('dark', 'dark_gold'));
    });

    test('in what each theme keeps for itself', () async {
      await start();
      prefs.setTheme('dark');
      colour('aqua');
      await storage.setThemesOwn('{"filament":{"palette":"$saved",'
          '"quiet":false,"lines":""},"frost":{"palette":"$saved",'
          '"quiet":false,"lines":""}}');
      expect(prefs.themePalette('filament').id, 'dark_gold');
      expect(prefs.themePalette('frost').id, 'ivory');
      prefs.setTheme('filament');
      expect(prefs.palette.id, 'dark_gold');
      prefs.setTheme('frost');
      expect(prefs.palette.id, 'ivory');
      expect(storage.getPaletteId(), 'ivory');
    });
  });

  test('each profile has its own', () async {
    await start();
    prefs.setTheme('vesper');
    colour('dark_gold');
    prefs.setTheme('filament');
    colour(eclipse.id);
    await storage.setActiveViewerId('alice');
    prefs.reloadPaletteForViewer();
    expect(storage.getThemesOwn(), isNull);
    prefs.setTheme('vesper');
    prefs.setPalette(AppConstants.cyberpunkPalettes.last);
    await storage.setActiveViewerId(AppConstants.mainViewerId);
    prefs.reloadPaletteForViewer();
    expect((prefs.themeId, prefs.palette.id), ('filament', eclipse.id));
    prefs.setTheme('vesper');
    expect(prefs.palette.id, 'dark_gold');
  });
}
