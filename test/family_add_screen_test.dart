// Add pictures from phone on the TV: the code, how many came in, room, and
// the ways out (owner, 2026-12-24).
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/family_photos/family_add_screen.dart';
import 'package:nox_iptv/screens/family_photos/family_awake.dart';
import 'package:nox_iptv/services/family_photos/family_album.dart';
import 'package:nox_iptv/services/family_photos/family_photo_settings.dart';
import 'package:nox_iptv/services/family_photos/family_post.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'family_photos_fakes.dart';

const link = 'http://192.168.1.46:47632/vtv-photo/add/'
    'q3kP0a7Zs1dLw8YvUe5RtA#Zx1cV5bN8mQ2wE4rT6yU7iO9pA3sD0fG1hJ2kL4zX6c';

class FakeDoor extends ChangeNotifier implements FamilyPhotoDoor {
  final calls = <String>[];
  FamilyVisit first =
      const FamilyVisit(FamilyVisitStage.open, link: link, room: 466);
  @override
  final ValueNotifier<FamilyVisit?> visit = ValueNotifier(null);
  @override
  Future<void> openVisit() async {
    calls.add('open');
    visit.value = first;
  }

  @override
  void visitRoomChanged() => calls.add('room');
  @override
  void closeVisit() {
    calls.add('close');
    visit.value = null;
  }

  @override
  List<FamilySender> get senders => const [];
  @override
  final ValueNotifier<FamilyInvite?> invite = ValueNotifier(null);
  @override
  Future<void> remove(String key) async {}
  @override
  Future<void> openInvite() async {}
  @override
  Future<void> answerInvite(bool allow) async {}
  @override
  void closeInvite() {}
}

void main() {
  late FakeDoor door;
  late List<bool> awake;
  late FamilyAwake switch_;
  late GlobalKey<NavigatorState> nav;
  setUpAll(loadShotFonts);
  setUp(() {
    door = FakeDoor();
    awake = [];
    nav = GlobalKey();
  });

  /// The page over another one.
  Future<void> open(WidgetTester tester,
      {Size size = const Size(960, 540),
      double text = 1,
      String language = 'en',
      bool vpn = false,
      dynamic Function(dynamic)? set}) async {
    await showPage(tester, const Text('Album'),
        size: size,
        text: text,
        language: language,
        navigator: nav,
        set: set == null ? null : (p) => set(p));
    // Made here: its queue has to run on the test's own clock.
    switch_ = FamilyAwake(
        set: (on) async => awake.add(on),
        isOn: () async => false,
        playing: () => false);
    final storage = StorageService();
    await storage.init();
    FamilyPhotos.instance.attach(storage);
    nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => FamilyAddScreen(
            door: door, awake: switch_, onVpn: () async => vpn)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> says(WidgetTester tester, FamilyVisit visit) async {
    door.visit.value = visit;
    await tester.pump();
  }

  String lit(WidgetTester tester) => tester
      .widgetList<Semantics>(find.byType(Semantics))
      .where((s) => s.properties.focused == true)
      .map((s) => s.properties.label)
      .join(' + ');

  /// Real time for the disk, and the test's own clock, in turns.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    expect(done(), isTrue, reason: 'it never happened');
  }

  final page = find.byType(FamilyAddScreen);

  testWidgets('the code, then the count; Done closes it and ends the code',
      (tester) async {
    await open(tester);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('Waiting for your phone…'), findsOneWidget);
    expect(find.text('Room for 466 more photos on this TV'), findsOneWidget);
    expect(lit(tester), 'Done');
    expect(awake, contains(true), reason: 'nobody touches the remote now');
    await shot(tester, 'add');

    await says(
        tester,
        const FamilyVisit(FamilyVisitStage.open,
            link: link, added: 12, coming: 22, room: 454));
    expect(find.text('12 photos are on this TV now'), findsOneWidget);
    expect(find.text('22 more are on their way'), findsOneWidget);
    expect(find.text('Waiting for your phone…'), findsNothing);
    await shot(tester, 'add_coming');
    await says(
        tester,
        const FamilyVisit(FamilyVisitStage.open,
            link: link, added: 33, missed: 1, room: 433));
    expect(find.text('33 photos are on this TV now'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.textContaining('1 photo couldn\'t be added'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(door.calls, ['open', 'close']);
    await switch_.settled;
    expect(awake.last, isFalse);
  });

  testWidgets(
      'leaving while photos come in is asked first; a phone that '
      'stopped is not waited for', (tester) async {
    await open(tester);
    const coming = FamilyVisit(FamilyVisitStage.open,
        link: link, added: 3, coming: 9, room: 400);
    await says(tester, coming);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Photos are still coming in'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.select); // Stay here
    await tester.pumpAndSettle();
    expect(page, findsOneWidget);
    expect(door.calls, ['open']);
    expect(lit(tester), 'Done');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(door.calls, ['open', 'close']);

    await open(tester);
    await says(
        tester,
        const FamilyVisit(FamilyVisitStage.open,
            link: link, added: 3, coming: 9, stalled: true, room: 400));
    expect(
        find.textContaining('The phone has stopped sending'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(page, findsNothing);
  });

  testWidgets('Back and in again at once: the old page leaves the new code be',
      (tester) async {
    await open(tester);
    nav.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60)); // still sliding away
    nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => FamilyAddScreen(
            door: door, awake: switch_, onVpn: () async => false)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(page, findsOneWidget);
    expect(door.calls, ['open', 'open']);
    expect(find.byType(QrImageView), findsOneWidget);
    nav.currentState!.pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(door.calls.last, 'close');
  });

  testWidgets('more room, one step at a time, up to the most there is',
      (tester) async {
    // Its own album: the limit is kept there, on a real disk.
    final disk = Directory.systemTemp.createTempSync('vesper-add-');
    final before = FamilyAlbum.instance;
    FamilyAlbum.instance =
        FamilyAlbum(directory: disk, freeBytes: () async => -1);
    addTearDown(() {
      FamilyAlbum.instance = before;
      disk.deleteSync(recursive: true);
    });
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(lit(tester), 'Make room for up to 1000 photos');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await until(tester, () => door.calls.length == 2);
    expect(FamilyPhotos.instance.keep, 1000);
    expect(door.calls, ['open', 'room']);
    await says(tester,
        const FamilyVisit(FamilyVisitStage.open, link: link, room: 966));
    expect(find.textContaining('Make room'), findsNothing);
    expect(lit(tester), 'Done');
    // A TV short of storage has no more room to give.
    var set = false;
    unawaited(FamilyPhotos.instance.setKeep(100).then((_) => set = true));
    await until(tester, () => set);
    await says(
        tester,
        const FamilyVisit(FamilyVisitStage.open,
            link: link, room: 0, lowStorage: true));
    expect(find.textContaining('Make room'), findsNothing);
    expect(
        find.text('This TV is low on storage. The album on this TV is full.'),
        findsOneWidget);
  });

  testWidgets('no network, a code that has ended: a way to a new one',
      (tester) async {
    door.first = const FamilyVisit(FamilyVisitStage.offline);
    await open(tester);
    expect(find.byType(QrImageView), findsNothing);
    expect(find.textContaining('No network address found'), findsOneWidget);
    expect(lit(tester), 'Try again');
    door.first = const FamilyVisit(FamilyVisitStage.open, link: link, room: 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('Room for 1 more photo on this TV'), findsOneWidget);

    await switch_.settled;
    await says(tester, const FamilyVisit(FamilyVisitStage.over, added: 5));
    expect(find.text('This code has ended'), findsOneWidget);
    expect(find.text('5 photos are on this TV now'), findsOneWidget);
    await switch_.settled;
    expect(awake.last, isFalse, reason: 'the TV may sleep again');
    await shot(tester, 'add_over');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(lit(tester), 'New code');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(find.byType(QrImageView), findsOneWidget);
  });

  testWidgets('it fits: every language at large text, every look',
      (tester) async {
    const busy = FamilyVisit(FamilyVisitStage.open,
        link: link, added: 120, coming: 80, missed: 3, stalled: true, room: 0);
    for (final (name, size, text) in [
      ('tv', const Size(960, 540), 1.0),
      ('tv_large', const Size(960, 540), 1.6),
      ('computer', const Size(1600, 900), 1.0),
      ('small_window', const Size(420, 700), 1.3),
    ]) {
      for (final language in [
        'en', 'fr', 'es', 'it', 'el', 'de', 'pl', 'uk', 'pt' //
      ]) {
        await open(tester,
            size: size, text: text, language: language, vpn: true);
        expect(tester.takeException(), isNull, reason: '$name $language');
        await shot(tester, 'add_${name}_$language');
        await says(tester, busy);
        expect(tester.takeException(), isNull, reason: '$name $language busy');
        await shot(tester, 'add_${name}_${language}_busy');
        await tester.pumpWidget(const SizedBox());
      }
    }
    for (final (name, set) in looks) {
      await open(tester, set: (p) => set(p));
      expect(tester.takeException(), isNull, reason: name);
      await shot(tester, 'add_look_$name');
      await tester.pumpWidget(const SizedBox());
    }
  });
}
