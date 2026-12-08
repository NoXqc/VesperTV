import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/widgets/tv_top_pill.dart';

/// The Watch sub-pill hangs in room reserved under the main pill, and the
/// TV home clips the bar there: a bigger system text size (iPad Dynamic
/// Type, Android font scale) must still fit inside it.
void main() {
  for (final scale in [1.0, 1.5, 3.0]) {
    testWidgets('the sub-pill fits its room at text scale $scale',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final scope = FocusScopeNode();
      addTearDown(scope.dispose);
      TvPillItem item(String id, {bool selected = false}) => TvPillItem(
          id: id, icon: Icons.tv, label: id, selected: selected, onTap: (_) {});
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(scale)),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: TvTopPill(
                        scope: scope,
                        items: [item('watch', selected: true)],
                        subItems: [item('TV', selected: true), item('Movies')],
                        subAnchorId: 'watch',
                      ),
                    ),
                  ))));
      await tester.pumpAndSettle();
      final bar = tester.getRect(find.byType(TvTopPill));
      final slot =
          tester.getRect(find.byKey(const ValueKey('top-sub-pill-TV')));
      expect(slot.bottom, lessThanOrEqualTo(bar.bottom));
      expect(tester.takeException(), isNull);
    });
  }
}
