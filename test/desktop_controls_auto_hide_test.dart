import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/desktop_controls_auto_hide.dart';

class _AutoHideHarness extends StatefulWidget {
  const _AutoHideHarness({required this.playing});

  final ValueNotifier<bool> playing;

  @override
  State<_AutoHideHarness> createState() => _AutoHideHarnessState();
}

class _AutoHideHarnessState extends State<_AutoHideHarness> {
  bool _controlsVisible = true;
  late final DesktopControlsAutoHide _autoHide = DesktopControlsAutoHide(
    onHide: () {
      if (!mounted || !_controlsVisible) return;
      setState(() => _controlsVisible = false);
    },
    isPlaying: () => widget.playing.value,
    isObstructed: () => false,
  );

  @override
  void initState() {
    super.initState();
    widget.playing.addListener(_onPlaying);
    _autoHide.arm(controlsVisible: _controlsVisible);
  }

  void _onPlaying() {
    _autoHide.onPlayingChanged(
      widget.playing.value,
      controlsVisible: _controlsVisible,
    );
  }

  @override
  void dispose() {
    widget.playing.removeListener(_onPlaying);
    _autoHide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            _autoHide.cancel();
            setState(() => _controlsVisible = !_controlsVisible);
            _autoHide.arm(controlsVisible: _controlsVisible);
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              const Center(child: Text('VIDEO')),
              if (_controlsVisible)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: DesktopControlsHold(
                    autoHide: _autoHide,
                    controlsVisible: () => _controlsVisible,
                    child: Container(
                      height: 80,
                      color: Colors.black54,
                      alignment: Alignment.center,
                      child: ElevatedButton(
                        onPressed: () {},
                        child: const Text('STOP'),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

void main() {
  testWidgets('auto-hides after 3 s while playing and stays hidden on hover',
      (tester) async {
    final playing = ValueNotifier<bool>(true);
    addTearDown(playing.dispose);

    await tester.pumpWidget(_AutoHideHarness(playing: playing));
    expect(find.text('STOP'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 2900));
    expect(find.text('STOP'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('STOP'), findsNothing);

    // Moving the mouse over the video must not bring the bar back.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(200, 200));
    await tester.pump();
    await mouse.moveTo(const Offset(400, 300));
    await tester.pump();
    await mouse.moveTo(const Offset(400, 580));
    await tester.pump();
    expect(find.text('STOP'), findsNothing);

    // Clicking anywhere on the screen brings the bar back, then auto-hides in 3 s.
    await mouse.moveTo(tester.getCenter(find.text('VIDEO')));
    await tester.tap(find.text('VIDEO'));
    await tester.pump();
    expect(find.text('STOP'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    expect(find.text('STOP'), findsNothing);
  });

  // A Windows viewer (Discord, 2026-12-25): the bar went away after 3 s with
  // the mouse on its way to a button.
  testWidgets('stays while the mouse is over it, hides 3 s after it left',
      (tester) async {
    final playing = ValueNotifier<bool>(true);
    addTearDown(playing.dispose);
    await tester.pumpWidget(_AutoHideHarness(playing: playing));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(200, 200));
    await tester.pump(const Duration(seconds: 2));
    await mouse.moveTo(const Offset(400, 580));
    await tester.pump(const Duration(seconds: 30));
    expect(find.text('STOP'), findsOneWidget);

    // A click on the bar doesn't start the countdown under the mouse.
    await tester.tap(find.text('STOP'));
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('STOP'), findsOneWidget);

    await mouse.moveTo(const Offset(400, 200));
    await tester.pump(const Duration(milliseconds: 2900));
    expect(find.text('STOP'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('STOP'), findsNothing);
    // Hidden, the bar still doesn't come back for the mouse.
    await mouse.moveTo(const Offset(410, 580));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('STOP'), findsNothing);
  });

  testWidgets('a mouse lying where the bar comes up by itself: hides anyway',
      (tester) async {
    final playing = ValueNotifier<bool>(true);
    addTearDown(playing.dispose);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(400, 580));

    await tester.pumpWidget(_AutoHideHarness(playing: playing));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('STOP'), findsNothing);
  });

  testWidgets('a click that opens the bar under the mouse keeps it there',
      (tester) async {
    final playing = ValueNotifier<bool>(true);
    addTearDown(playing.dispose);
    await tester.pumpWidget(_AutoHideHarness(playing: playing));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('STOP'), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(400, 540));
    await mouse.down(const Offset(400, 540));
    await mouse.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('STOP'), findsOneWidget);

    // Clicked away with the mouse on it, then opened again elsewhere: the
    // old hold is gone with the bar.
    await mouse.moveTo(const Offset(400, 200));
    await mouse.down(const Offset(400, 200));
    await mouse.up();
    await tester.pump();
    expect(find.text('STOP'), findsNothing);
    await mouse.down(const Offset(400, 200));
    await mouse.up();
    await tester.pump();
    expect(find.text('STOP'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('STOP'), findsNothing);
  });

  testWidgets('a part that goes away with the mouse on it lets the bar hide',
      (tester) async {
    var visible = true;
    final autoHide = DesktopControlsAutoHide(
      onHide: () => visible = false,
      isPlaying: () => true,
      isObstructed: () => false,
    );
    addTearDown(autoHide.dispose);
    Widget part(bool shown) => Align(
        alignment: Alignment.topLeft,
        child: shown
            ? DesktopControlsHold(
                autoHide: autoHide,
                controlsVisible: () => visible,
                child: const SizedBox(width: 100, height: 100))
            : const SizedBox());

    autoHide.arm(controlsVisible: true);
    await tester.pumpWidget(part(true));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(300, 300));
    await mouse.moveTo(const Offset(50, 50));
    await tester.pump(const Duration(seconds: 10));
    expect(visible, isTrue);
    await tester.pumpWidget(part(false));
    await tester.pump(const Duration(seconds: 3));
    expect(visible, isFalse);
  });

  testWidgets('clicking while visible hides immediately', (tester) async {
    final playing = ValueNotifier<bool>(true);
    addTearDown(playing.dispose);

    await tester.pumpWidget(_AutoHideHarness(playing: playing));
    expect(find.text('STOP'), findsOneWidget);

    await tester.tap(find.text('VIDEO'));
    await tester.pump();
    expect(find.text('STOP'), findsNothing);
  });

  testWidgets('stays visible while paused and hides 3 s after resuming',
      (tester) async {
    final playing = ValueNotifier<bool>(true);
    addTearDown(playing.dispose);

    await tester.pumpWidget(_AutoHideHarness(playing: playing));
    await tester.pump(const Duration(seconds: 1));

    playing.value = false;
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('STOP'), findsOneWidget);

    playing.value = true;
    await tester.pump(const Duration(milliseconds: 2900));
    expect(find.text('STOP'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('STOP'), findsNothing);
  });

  testWidgets('holding pointer on control bar pauses auto-hide until release',
      (tester) async {
    final playing = ValueNotifier<bool>(true);
    addTearDown(playing.dispose);

    await tester.pumpWidget(_AutoHideHarness(playing: playing));
    await tester.pump(const Duration(seconds: 2));

    final gesture =
        await tester.startGesture(tester.getCenter(find.text('STOP')));
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('STOP'), findsOneWidget);

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 2900));
    expect(find.text('STOP'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('STOP'), findsNothing);
  });

  testWidgets('defers hiding while a modal/drawer is open, then hides after',
      (tester) async {
    var visible = true;
    var playing = true;
    var obstructed = true;
    final autoHide = DesktopControlsAutoHide(
      onHide: () => visible = false,
      isPlaying: () => playing,
      isObstructed: () => obstructed,
    );
    addTearDown(autoHide.dispose);

    autoHide.arm(controlsVisible: visible);
    await tester.pump(const Duration(seconds: 3));
    expect(visible, isTrue);

    obstructed = false;
    await tester.pump(const Duration(seconds: 3));
    expect(visible, isFalse);
  });

  testWidgets('duplicate playing=true events do not reset an active countdown',
      (tester) async {
    var visible = true;
    final autoHide = DesktopControlsAutoHide(
      onHide: () => visible = false,
      isPlaying: () => true,
      isObstructed: () => false,
    );
    addTearDown(autoHide.dispose);

    autoHide.arm(controlsVisible: visible);
    await tester.pump(const Duration(seconds: 2));
    autoHide.onPlayingChanged(true, controlsVisible: visible);
    await tester.pump(const Duration(seconds: 1));
    expect(visible, isFalse);
  });

  testWidgets('cancel resets held pointer count so next show still auto-hides',
      (tester) async {
    var visible = true;
    final autoHide = DesktopControlsAutoHide(
      onHide: () => visible = false,
      isPlaying: () => true,
      isObstructed: () => false,
    );
    addTearDown(autoHide.dispose);

    autoHide.pointerDown(controlsVisible: visible);
    autoHide.cancel();
    autoHide.arm(controlsVisible: visible);
    await tester.pump(const Duration(seconds: 3));
    expect(visible, isFalse);
  });

  testWidgets('dispose cancels pending hide callback', (tester) async {
    var hidden = false;
    final autoHide = DesktopControlsAutoHide(
      onHide: () => hidden = true,
      isPlaying: () => true,
      isObstructed: () => false,
    );

    autoHide.arm(controlsVisible: true);
    await tester.pump(const Duration(seconds: 1));
    autoHide.dispose();
    await tester.pump(const Duration(seconds: 5));
    expect(hidden, isFalse);
  });
}
