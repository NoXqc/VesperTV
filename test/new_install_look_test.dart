import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/playlist_profile.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/hub_look.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner, 2026-12-19: new users start with OLED black, transparent column
/// lines and Dark / Gold (Platinum, Ivory since, "is pretty much silver"); a theme picked
/// in setup wins; existing users keep exactly what they had.
void main() {
  setUp(() => StorageService.debugDecideNewLook = true);
  tearDown(() => StorageService.debugDecideNewLook = false);

  Future<StorageService> start(Map<String, Object> saved) async {
    SharedPreferences.setMockInitialValues(saved);
    final s = StorageService();
    await s.init();
    return s;
  }

  test('a new install: OLED black, no lines, Dark / Gold', () async {
    final s = await start({});
    expect(s.newLookDefaults, isTrue);
    expect(s.getOledBlack(), isTrue);
    expect(s.getColumnLines(), 'none');
    expect(s.getPaletteId(), 'dark_gold');
  });

  test('a theme picked in setup wins', () async {
    final s = await start({});
    await s.setPaletteId('aqua');
    await s.setOledBlack(false);
    await s.setColumnLines('white');
    expect(s.getPaletteId(), 'aqua');
    expect(s.getOledBlack(), isFalse);
    expect(s.getColumnLines(), 'white');
  });

  test('an existing install keeps the old defaults, also after restarts',
      () async {
    final playlist = PlaylistProfile(
        id: 'p',
        name: 'p',
        mode: 'xtream',
        enabled: true,
        sortOrder: 0,
        createdAt: DateTime(2026));
    SharedPreferences.setMockInitialValues({});
    final before = StorageService();
    await before.init(migrate: false);
    await before.setPlaylists([playlist]);
    final s = StorageService();
    await s.init();
    expect(s.newLookDefaults, isFalse);
    expect(s.getOledBlack(), isFalse);
    expect(s.getColumnLines(), '');
    expect(s.getPaletteId(), 'minimal'); // Platinum: Ivory now
    // Decided once: removing the playlists later doesn't flip it.
    await s.setPlaylists([]);
    final again = StorageService();
    await again.init();
    expect(again.newLookDefaults, isFalse);
  });

  test('the Media Hub: Slices for everyone, updated installs too; Classic stays '
      'when picked', () async {
    // Owner, 2026-12-22: "Existing users should switch. But keeping classic
    // as a fallback is good".
    HubLook look(StorageService s) => HubLook.decode(s.getHubLook());
    expect(look(await start({})), HubLook.slices);
    final updated = await start({AppConstants.keyPaletteId: 'red'});
    expect(updated.newLookDefaults, isFalse);
    expect(look(updated), HubLook.slices);
    await updated.setHubLook('classic');
    final again = StorageService();
    await again.init();
    expect(look(again), HubLook.classic);
  });

  test('an install that already picked a theme keeps it (no playlist)',
      () async {
    final s = await start({AppConstants.keyPaletteId: 'red'});
    expect(s.newLookDefaults, isFalse);
    expect(s.getOledBlack(), isFalse);
  });
}
