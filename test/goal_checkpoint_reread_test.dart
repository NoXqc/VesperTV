import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/sports.dart';
import 'package:nox_iptv/services/goals_alerts.dart';
import 'package:nox_iptv/services/sports_phone_notifications.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// The goal alerts' checkpoint is saved natively, behind the app's own copy of
/// the settings (which reads back only in `poll`): one read-back per poll, and
/// a poll always meets the last checkpoint saved.
class _Store extends SharedPreferencesStorePlatform {
  final data = <String, Object>{};
  int reads = 0;
  @override
  Future<Map<String, Object>> getAll() async {
    reads++;
    return Map.of(data);
  }

  @override
  Future<Map<String, Object>> getAllWithParameters(
          GetAllParameters parameters) =>
      getAll();
  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    data[key] = value;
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

SportsGame _game(DateTime start, String home) => SportsGame(
    id: 'g',
    league: sportsLeagueById('nhl')!,
    start: start,
    state: GameState.live,
    statusText: '2nd',
    home: SportsTeam(
        id: 'h',
        name: 'Home',
        shortName: 'Home',
        abbreviation: 'H',
        score: home),
    away: const SportsTeam(
        id: 'a',
        name: 'Away',
        shortName: 'Away',
        abbreviation: 'A',
        score: '0'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('one read-back per poll; every save meets the last checkpoint',
      () async {
    final store = _Store();
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = store;
    final storage = StorageService();
    await storage.init();
    await storage.setGoalsAlert(true);
    await storage.setSportsFollowedTeams(['nhl|h']);

    // Android's side: compare and set, straight into the store.
    const key = 'flutter.vesper_goal_phone_checkpoint';
    final answers = <bool>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SportsPhoneNotifications.channel,
        (call) async {
      if (call.method != 'checkpoint') return null;
      final args = call.arguments as Map;
      final ok = store.data[key] == args['expected'];
      if (ok) store.data[key] = args['data'] as Object;
      answers.add(ok);
      return ok;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(
        SportsPhoneNotifications.channel, null));

    var now = DateTime.now();
    var game = _game(now, '0');
    final goals = GoalsAlerts(storage,
        persistSamples: true,
        now: () => now,
        loadGames: (_, __) async => [game]);
    addTearDown(goals.dispose);
    goals.saveCheckpoint = (expected, data) =>
        SportsPhoneNotifications.commit(storage, expected, data);

    final before = store.reads;
    expect(await goals.poll(), isEmpty);
    now = now.add(const Duration(seconds: 30));
    game = _game(now, '1');
    expect(await goals.poll(), hasLength(1), reason: 'the goal');
    now = now.add(const Duration(seconds: 30));
    expect(await goals.poll(), isEmpty, reason: 'told once');
    now = now.add(const Duration(seconds: 30));
    game = _game(now, '2');
    expect(await goals.poll(), hasLength(1));

    expect(answers, [true, true, true, true]);
    expect(store.reads - before, 4);
  });
}
