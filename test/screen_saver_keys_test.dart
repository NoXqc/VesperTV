// Any key ends the photo screen saver and does nothing else: the app's own
// key listeners (learned remote buttons, channel numbers) are asked about
// every key, also one the screen saver has taken.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/channel_numbers.dart';
import 'package:nox_iptv/services/remote_buttons.dart';
import 'package:nox_iptv/services/screen_saver_state.dart';
import 'package:nox_iptv/services/sleep_timer.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _bookmark = LogicalKeyboardKey(0x11000000ae);
const _place = PhysicalKeyboardKey(0x700a0);

KeyDownEvent _down(LogicalKeyboardKey key, PhysicalKeyboardKey place) =>
    KeyDownEvent(physicalKey: place, logicalKey: key, timeStamp: Duration.zero);
KeyUpEvent _up(LogicalKeyboardKey key, PhysicalKeyboardKey place) =>
    KeyUpEvent(physicalKey: place, logicalKey: key, timeStamp: Duration.zero);

class _Target implements ChannelNumberTarget {
  @override
  bool get takesNumbers => true;
  @override
  List<Channel> get numberedList => const [];
  @override
  List<Channel> allNumbered() => const [];
  @override
  String? get numberPlaylistId => null;
  @override
  void playNumbered(Channel channel) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(ScreenSaver.ended);

  test('a learned button that ends it does not act; the next press does',
      () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final ran = <String>[];
    final buttons = RemoteButtons.instance
      ..attach(storage)
      ..isActive = (() => true)
      ..learning = null
      ..runner = (action) async => ran.add(action);
    await buttons.reset();
    await buttons
        .saveBinding(const RemoteBinding(keyId: 0x11000000ae, short: 'guide'));
    final press = _down(_bookmark, _place);
    ScreenSaver.began();
    expect(buttons.handle(press), isFalse);
    // The show took it: asked again with the same event, still not ours.
    ScreenSaver.ended(press);
    expect(buttons.handle(press), isFalse);
    expect(buttons.handle(_up(_bookmark, _place)), isFalse);
    expect(ran, isEmpty);
    expect(buttons.handle(_down(_bookmark, _place)), isTrue);
    expect(ran, ['guide']);
  });

  testWidgets('a number key that ends it types no channel', (tester) async {
    final keys = ChannelNumberKeys.instance;
    final target = _Target();
    keys.register(target);
    addTearDown(() => keys.unregister(target));
    final press = _down(LogicalKeyboardKey.digit5, PhysicalKeyboardKey.digit5);
    ScreenSaver.began();
    expect(keys.handle(press), isFalse);
    ScreenSaver.ended(press);
    expect(keys.handle(press), isFalse);
    expect(
        keys.handle(
            _down(LogicalKeyboardKey.digit5, PhysicalKeyboardKey.digit5)),
        isTrue);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the Sleep timer tells the show once playback has stopped',
      (tester) async {
    final timer = SleepTimer.instance..debugReset();
    timer.now = () => tester.binding.clock.now();
    final order = <String>[];
    timer
      ..onExpire = (() async => order.add('stopped'))
      ..onStopped = (() async => order.add('show'));
    timer.start(const Duration(minutes: 15));
    await tester.pump(const Duration(minutes: 15));
    await tester.pump();
    expect(order, ['stopped', 'show']);
    timer.start(const Duration(minutes: 15));
    timer.cancel();
    await tester.pump(const Duration(minutes: 16));
    expect(order, hasLength(2));
    timer.debugReset();
  });
}
