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
                  child: Listener(
                    onPointerDown: (_) => _autoHide.pointerDown(
                        controlsVisible: _controlsVisible),
                    onPointerUp: (_) =>
                        _autoHide.pointerUp(controlsVisible: _controlsVisible),
                    onPointerCancel: (_) =>
                        _autoHide.pointerUp(controlsVisible: _controlsVisible),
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
    await tester.tap(find.text('VIDEO'));
    await tester.pump();
    expect(find.text('STOP'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    expect(find.text('STOP'), findsNothing);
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
