// The phone player's brightness (owner, 2026-12-31): the level belongs to the
// player, the phone gets its own back; where the slider sits.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/screen_brightness.dart';
import 'package:nox_iptv/widgets/player_brightness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('vespertv/brightness');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<String> calls;
  late double phone;
  late DateTime clock;

  setUp(() {
    calls = [];
    phone = 0.6;
    clock = DateTime(2026, 12, 31, 21);
    messenger.setMockMethodCallHandler(channel, (call) async {
      final level = (call.arguments as Map?)?['level'] as double?;
      calls.add(level == null
          ? call.method
          : '${call.method} ${level.toStringAsFixed(2)}');
      return call.method == 'get' ? phone : null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> settle() => Future<void>.delayed(Duration.zero);
  ScreenBrightness make() => ScreenBrightness(now: () => clock);

  test('starts where the phone is, sets nothing until moved', () async {
    final b = make()..open();
    await settle();
    expect(b.shown, 0.6);
    expect(b.level, isNull);
    b.close();
    await settle();
    expect(calls, ['get']);
  });

  test('a fast finger: the newest level next, the last one always lands',
      () async {
    final b = make()..open();
    await settle();
    calls.clear();
    for (var i = 1; i <= 30; i++) {
      b.set(i / 100);
    }
    await settle();
    expect(calls.length, lessThan(5));
    expect(calls.last, 'set 0.30');
  });

  test('the next title keeps the level, without a flash in between', () async {
    final b = make()..open();
    b.set(0.2);
    await settle();
    calls.clear();
    // Its page replaces this one, in either order.
    b.open();
    b.close();
    await settle();
    b.close();
    b.open();
    await settle();
    expect(calls, isNot(contains('release')));
    expect(b.level, 0.2);
    // Back to the guide, then another channel: the phone's in between.
    b.close();
    await settle();
    expect(calls.last, 'release');
    clock = clock.add(const Duration(minutes: 20));
    b.open();
    await settle();
    expect(calls.last, 'set 0.20');
  });

  test('forgotten an hour after the player closed', () async {
    final b = make()..open();
    b.set(0.1);
    await settle();
    b.close();
    await settle();
    clock = clock.add(const Duration(hours: 9));
    calls.clear();
    b.open();
    await settle();
    expect(b.level, isNull);
    expect(b.shown, 0.6);
    expect(calls, ['get']);
  });

  test('iPhone: moved in Control Centre = the phone\'s own counts', () async {
    final b = make()..open();
    b.set(0.1);
    await settle();
    await messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec()
            .encodeMethodCall(const MethodCall('changed', 0.9)),
        (_) {});
    expect(b.level, isNull);
    expect(b.shown, 0.9);
    calls.clear();
    b.close();
    await settle();
    expect(calls, isEmpty);
  });

  test('no brightness here: nothing to show', () async {
    messenger.setMockMethodCallHandler(channel, null);
    final b = make()..open();
    await settle();
    expect(b.shown, isNull);
  });

  // The top bar's buttons end 52 under the status bar; the round play button
  // is 76 high in the middle; the bottom bar takes about 130.
  for (final (size, safeTop) in const [
    (Size(956, 440), 0.0), // the owner's Xiaomi, on its side
    (Size(932, 430), 0.0),
    (Size(667, 375), 0.0), // iPhone SE
    (Size(640, 360), 0.0),
    (Size(430, 932), 59.0),
    (Size(412, 900), 32.0),
    (Size(360, 640), 24.0),
    (Size(1280, 800), 24.0),
    (Size(890, 626), 24.0),
  ]) {
    test('at $size it touches neither the top bar nor the buttons', () {
      final top = PlayerBrightness.top(size, safeTop);
      expect(top, greaterThanOrEqualTo(safeTop + 52));
      expect(top + PlayerBrightness.height,
          lessThanOrEqualTo(size.height / 2 - 38 - 12));
      expect(PlayerBrightness.width(size), lessThanOrEqualTo(size.width - 144));
    });
  }
}
