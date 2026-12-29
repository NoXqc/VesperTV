import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/services/tv_pip.dart';
import 'package:nox_iptv/widgets/search_list_tiles.dart';
import 'package:nox_iptv/widgets/settings_step_row.dart';
import 'package:nox_iptv/widgets/tv_pip_panel.dart';

/// A thicker border on focus counts in a Container's size: the control grew
/// and pushed what is beside and under it (Sports Trak's top row, owner,
/// 2026-12-23; the player bar, Etherune, 2026-12-28: player_bar_ring_test).
/// The same mistake was in these.
void main() {
  setUp(() => L10n.code = 'en');

  /// [box] keeps its place and size while [node] takes the focus, half way
  /// through the change too.
  Future<void> still(WidgetTester tester, Finder box, FocusNode node) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final resting = tester.getRect(box);
    node.requestFocus();
    await tester.pump();
    for (final ms in const [0, 60, 200]) {
      await tester.pump(Duration(milliseconds: ms));
      expect(node.hasFocus, isTrue);
      final now = tester.getRect(box);
      for (final (a, b) in [
        (now.left, resting.left),
        (now.top, resting.top),
        (now.width, resting.width),
        (now.height, resting.height),
      ]) {
        expect(a, moreOrLessEquals(b, epsilon: 0.01), reason: '$ms ms');
      }
    }
  }

  Widget page(Widget child) =>
      MaterialApp(home: Scaffold(body: Center(child: child)));

  testWidgets("Search's Row / List switch", (tester) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    await tester.pumpWidget(page(SearchViewSwitch(
        focusNode: node, list: false, scale: 1, onChanged: (_) {})));
    await still(tester, find.byType(SearchViewSwitch), node);
  });

  testWidgets('the steps of Posters and Guide font', (tester) async {
    // In a list, as on its page: alone it fills the screen and can't grow.
    await tester.pumpWidget(page(ListView(children: [
      SettingsStepRow(
          id: 'size',
          keyPrefix: 'row',
          title: 'Size',
          value: '100 %',
          step: 2,
          count: 5,
          onStep: (_) {}),
    ])));
    await still(tester, find.byType(SettingsStepRow),
        Focus.of(tester.element(find.text('Size'))));
  });

  testWidgets('the buttons of the picture-in-picture panel', (tester) async {
    await tester.pumpWidget(page(const SizedBox(
        width: 500,
        child: TvPipPanelBody(
            corner: TvPipCorner.bottomRight,
            size: TvPipSize.medium,
            sound: false))));
    for (final size in TvPipSize.values) {
      final button = find.byKey(TvPipPanelBody.sizeKey(size));
      final inside = find.descendant(of: button, matching: find.byType(Text));
      await still(
          tester, button, Focus.of(tester.element(inside.first)));
    }
  });
}
