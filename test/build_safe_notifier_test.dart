import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/utils/build_safe_notifier.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'catchup_back_to_now_test.dart' show CuPlaylist, CuStorage;

class _Count extends ChangeNotifier with BuildSafeNotifier {
  int value = 0;
  void up() {
    value++;
    notifyListeners();
  }
}

class _OffPlaylist extends CuPlaylist {
  _OffPlaylist(super.storage);
  @override
  bool isPlaylistEnabled(String playlistId) => false;
  @override
  bool isPlaylistOffForViewer(String playlistId) => true;
}

/// Runs [onInit] from its initState, as the player page starts its channel.
class _Page extends StatefulWidget {
  const _Page(this.onInit);
  final VoidCallback onInit;
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

/// A change told while a page is being built must reach the pages that
/// listen, that time and every time after. In a release build it was lost
/// and the app never heard the player again (2026-12-23); a debug build
/// says "markNeedsBuild() called during build", which fails these tests.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ValueNotifier<bool>> pump<T extends ChangeNotifier>(
      WidgetTester tester,
      T service,
      String Function(T) text,
      VoidCallback onInit) async {
    final open = ValueNotifier(false);
    addTearDown(open.dispose);
    await tester.pumpWidget(ChangeNotifierProvider<T>.value(
      value: service,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Column(children: [
          Builder(builder: (context) => Text(text(context.watch<T>()))),
          ValueListenableBuilder<bool>(
              valueListenable: open,
              builder: (_, on, __) => on ? _Page(onInit) : const SizedBox()),
        ]),
      ),
    ));
    return open;
  }

  testWidgets('a change from a page being built is told after the frame, once',
      (tester) async {
    final count = _Count();
    addTearDown(count.dispose);
    var told = 0;
    count.addListener(() => told++);
    final open = await pump<_Count>(tester, count, (c) => '${c.value}', () {
      count.up();
      count.up();
    });
    open.value = true;
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(told, 1);
    await tester.pump();
    expect(find.text('2'), findsOneWidget);
    // Still heard afterwards, at once.
    count.up();
    expect(told, 2);
    await tester.pump();
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('gone before the frame ends: nothing is told', (tester) async {
    final count = _Count();
    var told = 0;
    count.addListener(() => told++);
    await tester.pumpWidget(_Page(() {
      count.up();
      count.dispose();
    }));
    expect(tester.takeException(), isNull);
    expect(told, 0);
  });

  testWidgets(
      'a player page opened on a channel it may not play: the message shows',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('vespertv/stats'), (_) async => null);
    // Disposing the player lets the screen sleep again: unanswered, that
    // call failed after the test, about one run in sixteen.
    messenger.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async => const StandardMessageCodec().encodeMessage([null]));
    final storage = CuStorage();
    await storage.init();
    final playlist = _OffPlaylist(storage);
    final playback = PlaybackService(storage, playlist);
    addTearDown(() {
      playback.dispose();
      playlist.dispose();
    });
    final channel = Channel(
        id: 'p::1',
        rawId: '1',
        playlistId: 'p',
        name: 'One',
        group: 'News',
        url: 'http://host:80/live/u/pw/1.ts');
    final open = await pump<PlaybackService>(tester, playback,
        (p) => p.error ?? 'nothing', () => playback.play(channel));
    expect(find.text('nothing'), findsOneWidget);
    open.value = true;
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(find.textContaining('off for this profile'), findsOneWidget);
    // And the player is still heard.
    playback.setPendingResumeChannel(channel);
    playback.error = null;
    playback.notifyListeners();
    await tester.pump();
    expect(find.text('nothing'), findsOneWidget);
  });
}
