import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/apple_tv_render_size.dart';

/// Apple TV, 1053 (owner): Group Management (a page inside Settings) was
/// slow with a channel playing behind; only some pages covered it. Every
/// full page now does, menus and dialogs don't.
void main() {
  testWidgets('a full page covers the guide, a dialog does not, back uncovers',
      (tester) async {
    final calls = <bool>[];
    AppleTvRenderSize.debugCoverChanged = calls.add;
    addTearDown(() => AppleTvRenderSize.debugCoverChanged = null);
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
        navigatorKey: nav,
        navigatorObservers: [AppleTvRenderSize.coverObserver],
        home: const Text('guide')));
    nav.currentState!
        .push(MaterialPageRoute<void>(builder: (_) => const Text('Settings')));
    await tester.pumpAndSettle();
    expect(calls, [true]);
    nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => const Text('Group management')));
    await tester.pumpAndSettle();
    expect(calls, [true], reason: 'still covered, no second change');
    showDialog<void>(
        context: nav.currentContext!, builder: (_) => const Text('menu'));
    await tester.pumpAndSettle();
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(calls, [true], reason: 'a dialog never changes it');
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(calls, [true]);
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(calls, [true, false], reason: 'back on the guide');
  });
}
