import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/archive_detail_screen.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/detail_header.dart';

/// German Fire TV user (video 2026-11-21): on a TV-sized Media Hub title page
/// the German labels wrap the buttons onto three rows, and Right on Trailer
/// (end of row 1) jumped by screen position to a poster far below instead of
/// going on to the next button.
void main() {
  const source =
      ArchiveSource(manifestUrl: 'https://fixture.test', name: 'AIOStreams');
  const meta = ArchiveMeta(
      id: 'tt1',
      type: ArchiveType.movie,
      name: 'Fixture movie',
      posterUrl: 'https://fixture.test/poster.jpg',
      description: 'A description long enough to take a few lines on the '
          'page, like the real one in the video.');

  tearDown(() => L10n.apply('en'));

  Future<void> pumpPage(WidgetTester tester) async {
    // An Android TV box: 960 x 540 logical.
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    await L10n.apply('de');
    final storage = StorageService();
    await storage.init();
    // Started earlier: Resume + Restart, as in the video.
    await storage.setLastPosition(
        ArchiveService.channelId(source, meta.id, episode: false), 600000);
    final hub = ArchiveService(storage);
    // By touch every name shows; a TV shows the focused one's.
    final prefs = AppPreferences(storage);
    await prefs.init();
    prefs.isTelevision = true;
    await tester.pumpWidget(MultiProvider(
      providers: [
        Provider.value(value: storage),
        ChangeNotifierProvider.value(value: hub),
        ChangeNotifierProvider.value(value: prefs),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: const ArchiveDetailScreen(source: source, preview: meta),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
  }

  List<DetailPillButton> pillsOf(WidgetTester tester) => tester
      .widgetList<DetailPillButton>(find.byType(DetailPillButton))
      .toList();

  String? focusedLabel(List<DetailPillButton> pills) {
    final focus = FocusManager.instance.primaryFocus;
    for (final pill in pills) {
      if (pill.focusNode == focus) return pill.label;
    }
    return null;
  }

  testWidgets('Right walks the wrapped buttons in order, never to a poster',
      (tester) async {
    await pumpPage(tester);
    final pills = pillsOf(tester);
    final labels = [for (final p in pills) p.label];
    expect(labels, contains('Merkliste'));
    // Small round icons since 2026-12-21: one line, also in German (the
    // video's case took three). Only the focused one shows its name.
    final tops = {
      for (final p in pills) tester.getTopLeft(find.byWidget(p)).dy.round()
    };
    expect(tops.length, 1);
    // The one rare action here is its own button, not a menu of one.
    expect(labels.last, tr('Customize title page'));

    pills.first.focusNode.requestFocus();
    await tester.pump();
    final walked = [focusedLabel(pills)];
    for (var i = 1; i < pills.length; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      walked.add(focusedLabel(pills));
    }
    expect(walked, labels);

    // Right on the last button stays there.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focusedLabel(pills), labels.last);

    // And Left walks back to the first.
    for (var i = 1; i < pills.length; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
    }
    expect(focusedLabel(pills), labels.first);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('only the name of the button in use shows', (tester) async {
    await pumpPage(tester);
    final pills = pillsOf(tester);
    final list = pills.firstWhere((p) => p.label == 'Merkliste');
    expect(find.text('Merkliste'), findsNothing);
    list.focusNode.requestFocus();
    await tester.pump();
    await tester.pump();
    expect(find.text('Merkliste'), findsOneWidget);
    // Its buttons are at most a normal line high, names included.
    expect(tester.getSize(find.byWidget(list)).height, lessThan(66));
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 2));
  });
}
