import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// Settings fed the same value on a timer (a movie's length each 5 s, the
/// launcher rows' state) are saved once, and what is saved stays the same as
/// when every call wrote. A position is always written, at once.
class _Store extends SharedPreferencesStorePlatform {
  final data = <String, Object>{};
  final writes = <String>[];

  @override
  Future<Map<String, Object>> getAll() async => Map.of(data);
  @override
  Future<Map<String, Object>> getAllWithParameters(
          GetAllParameters parameters) =>
      getAll();
  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    data[key] = value;
    writes.add(key);
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    data.remove(key);
    return true;
  }

  @override
  Future<bool> clear() async {
    data.clear();
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const movie = 'p::xt_vod_7';
  const duration = 'flutter.${AppConstants.keyLastDurationPrefix}$movie';
  const position = 'flutter.${AppConstants.keyLastPositionPrefix}$movie';
  const launcher = 'flutter.${AppConstants.keyLauncherState}';

  late _Store store;
  late StorageService storage;
  setUp(() async {
    store = _Store();
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() => SharedPreferences.setMockInitialValues({}));
    storage = StorageService();
    await storage.init();
    store.writes.clear();
  });

  test('a movie: its length saved once, its position every time', () async {
    for (var i = 1; i <= 4; i++) {
      await storage.setLastPosition(movie, i * 5000);
      await storage.setLastDuration(movie, 7200000);
      expect(store.data[position], i * 5000);
      expect(store.data[duration], 7200000);
    }
    expect(store.writes, [position, duration, position, position, position]);
    expect(storage.getWatchedFraction(movie), 20000 / 7200000);
  });

  test('the same position twice is written twice', () async {
    await storage.setLastPosition(movie, 5000);
    await storage.setLastPosition(movie, 5000);
    expect(store.writes, [position, position]);
  });

  test('another length, or one gone meanwhile, is saved', () async {
    await storage.setLastDuration(movie, 7200000);
    await storage.setLastDuration(movie, 7100000);
    expect(store.data[duration], 7100000);
    await storage.clearPlaybackPositions();
    expect(store.data[duration], isNull);
    await storage.setLastDuration(movie, 7100000);
    expect(store.data[duration], 7100000);
    // A paused title from Trakt, then its real length.
    await storage.setResumeFraction(movie, 0.42);
    expect(store.data[duration], StorageService.resumeFractionScale);
    await storage.setLastDuration(movie, 7100000);
    expect(store.data[duration], 7100000);
  });

  test('a length of 0 where none was saved is still a saved 0', () async {
    await storage.setLastDuration(movie, 0);
    expect(store.data[duration], 0);
  });

  test("each profile's length is its own", () async {
    await storage.setLastDuration(movie, 7200000);
    await storage.setActiveViewerId('kid');
    store.writes.clear();
    await storage.setLastDuration(movie, 7200000);
    expect(store.writes.single, startsWith(duration));
    expect(store.writes.single, isNot(duration));
  });

  test('the launcher rows: saved when the text changed', () async {
    await storage.setLauncherState('{"a":[1,2]}');
    // Another String with the same text (settings read back from disk).
    await storage.reloadPreferences();
    await storage.setLauncherState(['{"a":', '[1,2]}'].join());
    expect(store.writes, [launcher]);
    await storage.setLauncherState('{"a":[1,3]}');
    expect(store.writes, [launcher, launcher]);
    expect(storage.getLauncherState(), '{"a":[1,3]}');
    expect(store.data[launcher], '{"a":[1,3]}');
  });
}
