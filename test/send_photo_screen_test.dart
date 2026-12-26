// A phone sends photos to a TV: choosing, the words, which TVs, what became
// of them, and somebody else's TV with its code.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/screens/family_photos/family_photo_picker.dart';
import 'package:nox_iptv/screens/family_photos/send_photo_screen.dart';
import 'package:nox_iptv/services/family_photos/family_post.dart';

import 'family_photos_fakes.dart';

const phone = Size(390, 844);

FamilyTv tv(String name,
        {FamilyTvReach reach = FamilyTvReach.wifi,
        bool known = true,
        bool own = false}) =>
    FamilyTv(key: 'tv-$name', name: name, reach: reach, known: known, own: own);

void main() {
  late Directory folder;
  setUpAll(loadShotFonts);
  setUp(() => folder = Directory.systemTemp.createTempSync('family_send'));
  tearDown(() {
    imageCache.clear();
    try {
      folder.deleteSync(recursive: true);
    } catch (_) {}
  });

  String preview(int i) =>
      (File('${folder.path}/$i.jpg')..writeAsBytesSync(samplePhoto(i))).path;

  FamilyPosted posted(int photo, String name, FamilyPostState state,
          {bool heart = false, String words = '', String? batch}) =>
      FamilyPosted(
          id: '$photo-$name',
          photoId: 'p$photo',
          tvKey: 'tv-$name',
          tvName: name,
          words: words,
          preview: preview(photo),
          sentAt: DateTime.now().subtract(Duration(hours: photo)),
          state: state,
          batch: batch,
          heart: heart);

  /// What the picker gives next, and the files it was told to delete.
  var chosen = <List<int>>[];
  final unreadable = <String>{};

  Future<void> show(WidgetTester tester, FakePost post,
      {Size size = phone,
      double text = 1,
      Object? pickFails,
      dynamic Function(dynamic)? set}) async {
    await showPage(
        tester,
        SendPhotoScreen(
          post: post,
          pick: () async {
            if (pickFails != null) throw pickFails;
            return [
              for (final i
                  in chosen.isEmpty ? const <int>[] : chosen.removeAt(0))
                PickedPhoto('${folder.path}/picked-$i'),
            ];
          },
          make: (path) async => unreadable.contains(path)
              ? null
              : Uint8List.fromList(
                  samplePhoto(int.parse(path.split('-').last))),
        ),
        size: size,
        text: text,
        tv: false,
        set: set == null ? null : (p) => set(p));
    await settleImages(tester, rounds: 3);
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.ensureVisible(what);
    await tester.pump();
    await tester.tap(what);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// A menu has come or gone; a spinner behind it never settles.
  Future<void> later(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
  }

  bool canSend(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed != null;

  setUp(() {
    chosen = [];
    unreadable.clear();
  });

  testWidgets('as drawn: a photo, words, a TV, Send', (tester) async {
    chosen = [
      [0]
    ];
    final post = FakePost(tvs: [
      tv('Living room', own: true),
      tv('Grandma\'s TV', reach: FamilyTvReach.off),
    ]);
    await show(tester, post);
    expect(post.calls, ['look']);
    expect(post.watched, isTrue, reason: 'hearts come while it is open');
    expect(canSend(tester), isFalse);
    await shot(tester, 'send_empty');
    await tap(tester, find.text('Choose photos'));
    await settleImages(tester);
    expect(canSend(tester), isFalse, reason: 'two known TVs: which one?');
    await tester.enterText(find.byType(TextField), '  First day!  ');
    await tap(tester, find.text('Living room'));
    expect(find.text('Send to Living room'), findsOneWidget);
    await settleImages(tester);
    await tester.drag(find.byType(ListView).first, const Offset(0, 800));
    await tester.pump(const Duration(milliseconds: 300));
    await shot(tester, 'send');
    await tap(tester, find.byType(FilledButton));
    await tester.pump();
    expect(post.sent, hasLength(1));
    expect(post.sent.single.words, 'First day!');
    expect(post.sent.single.to, {'tv-Living room'});
    // The page is ready for the next one, to the same TV.
    expect(find.text('Choose photos'), findsOneWidget);
    expect(find.text('First day!'), findsNothing);
    expect(find.text('Send to Living room'), findsOneWidget);
  });

  testWidgets('a phone nobody named: asked who it is, once, before it sends',
      (tester) async {
    chosen = [
      [0],
      [1]
    ];
    final post = FakePost(tvs: [tv('Living room')])
      ..name = 'Pixel 9'
      ..named = false;
    await show(tester, post);
    await tap(tester, find.text('Choose photos'));
    await settleImages(tester);
    Future<void> send() async {
      await tap(tester, find.text('Send to Living room'));
      await tester.pumpAndSettle();
    }

    await send();
    expect(find.text('Your name on the photos'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(post.sent, isEmpty);
    expect(post.named, isFalse);

    await send();
    await tester.enterText(find.byType(TextField).last, 'Anna');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(post.name, 'Anna');
    expect(post.sent, hasLength(1));

    await tap(tester, find.text('Choose photos'));
    await settleImages(tester);
    await send();
    expect(find.text('Your name on the photos'), findsNothing);
    expect(post.sent, hasLength(2));
  });

  testWidgets('the only TV, or the ones of the last photo, are chosen already',
      (tester) async {
    await show(tester, FakePost(tvs: [tv('Living room')]));
    expect(find.text('Send to Living room'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    // One that isn't let in yet is never chosen for the viewer.
    await show(tester, FakePost(tvs: [tv('Hotel', known: false)]));
    expect(find.text('Send'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await show(
        tester,
        FakePost(tvs: [
          tv('Living room'),
          tv('Bedroom'),
          tv('Grandma')
        ], posted: [
          posted(1, 'Bedroom', FamilyPostState.arrived),
          posted(1, 'Grandma', FamilyPostState.arrived),
          posted(2, 'Living room', FamilyPostState.arrived),
        ]));
    expect(find.text('Send to 2 TVs'), findsOneWidget);
  });

  testWidgets('several at once: the same words, first one on top at the end',
      (tester) async {
    chosen = [
      [0, 1],
      [2]
    ];
    final post = FakePost(tvs: [tv('Living room')]);
    await show(tester, post);
    await tap(tester, find.text('Choose photos'));
    await settleImages(tester);
    await tap(tester, find.byIcon(Icons.add));
    await settleImages(tester);
    await shot(tester, 'send_several');
    await tester.enterText(find.byType(TextField), 'Holiday');
    await tester.pump();
    await tap(tester, find.byType(FilledButton));
    await tester.pump();
    expect([
      for (final s in post.sent) s.bytes
    ], [
      for (final i in [2, 1, 0]) samplePhoto(i).length
    ]);
    expect({for (final s in post.sent) s.words}, {'Holiday'});
    final batches = {for (final s in post.sent) s.batch!.id};
    expect(batches, hasLength(1), reason: 'the TV says "3 photos", once');
    expect(post.sent.first.batch!.count, 3);
    expect(post.sent.first.batch!.push, isFalse);

    // One on its own is sent as ever, and asks nothing.
    post.sent.clear();
    post.rooms = {'tv-Living room': 0};
    chosen = [
      [1]
    ];
    await tap(tester, find.text('Choose photos'));
    await settleImages(tester);
    await tap(tester, find.byType(FilledButton));
    await tester.pump();
    expect(post.sent.single.batch, isNull);
  });

  testWidgets('more than fits: older photos only leave after a yes',
      (tester) async {
    final post = FakePost(tvs: [tv('Living room'), tv('Cabin')]);
    post.rooms = {'tv-Living room': 40, 'tv-Cabin': 1};
    Future<void> three() async {
      post.sent.clear();
      chosen = [
        [0, 1, 2]
      ];
      await tap(tester, find.text('Choose photos'));
      await settleImages(tester);
      await tap(tester, find.byType(FilledButton));
      await later(tester);
    }

    await show(tester, post);
    await tap(tester, find.text('Living room'));
    await tap(tester, find.text('Cabin'));
    await three();
    expect(post.sent, isEmpty);
    expect(find.text('Cabin: 1 more photo fits there'), findsOneWidget);
    expect(
        find.text('To send all of them, the 2 oldest photos without a heart '
            'leave that TV for good.'),
        findsOneWidget);
    await shot(tester, 'send_room');
    await tap(tester, find.text('Cancel'));
    await later(tester);
    expect(post.sent, isEmpty);
    expect(canSend(tester), isTrue, reason: 'they are still there');

    await tap(tester, find.byType(FilledButton));
    await later(tester);
    await tap(tester, find.text('Send only the first one'));
    await later(tester);
    expect(post.sent.single.bytes, samplePhoto(0).length);
    expect(post.sent.single.batch, isNull);

    post.rooms = {'tv-Cabin': 0};
    await three();
    expect(find.text('Cabin: the album there is full'), findsOneWidget);
    expect(find.textContaining('Send only'), findsNothing);
    await tap(tester, find.text('Send all 3'));
    await later(tester);
    expect(post.sent, hasLength(3));
    expect(post.sent.first.batch!.push, isTrue);

    // It fits, or a TV that can't be asked: no question.
    for (final rooms in [
      {'tv-Living room': 3, 'tv-Cabin': 3},
      <String, int>{},
    ]) {
      post.rooms = rooms;
      await three();
      expect(post.sent, hasLength(3), reason: '$rooms');
      expect(post.sent.first.batch!.push, isFalse);
    }
  });

  testWidgets('photos sent together: one card, one line per TV',
      (tester) async {
    const batch = 'batch-0000000001';
    final post = FakePost(tvs: [
      tv('Living room')
    ], posted: [
      for (var i = 0; i < 5; i++) ...[
        posted(
            i,
            'Living room',
            i < 2
                ? FamilyPostState.arrived
                : i == 2
                    ? FamilyPostState.sending
                    : FamilyPostState.waiting,
            words: 'Holiday',
            batch: batch),
        posted(i, 'Cabin', FamilyPostState.arrived,
            words: 'Holiday', batch: batch),
      ],
      posted(7, 'Living room', FamilyPostState.arrived),
    ]);
    await show(tester, post, size: const Size(390, 1500));
    expect(find.text('5 photos'), findsOneWidget);
    expect(find.text('Holiday'), findsOneWidget);
    expect(find.text('Living room: on its way · 2 of 5'), findsOneWidget);
    expect(find.text('Cabin: arrived'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Living room: arrived'), findsOneWidget,
        reason: 'the one on its own, as before');
    await shot(tester, 'send_together');

    post.posted = [
      for (var i = 0; i < 4; i++)
        posted(i, 'Living room',
            i < 3 ? FamilyPostState.arrived : FamilyPostState.full,
            batch: batch),
    ];
    post.changed();
    await tester.pump();
    expect(find.text('Living room: the album there is full · 3 of 4'),
        findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    post.posted = [
      for (var i = 0; i < 4; i++)
        posted(i, 'Living room', FamilyPostState.arrived,
            batch: batch, heart: i < 2),
    ];
    post.changed();
    await tester.pump();
    expect(find.text('Living room: 2 hearts came back'), findsOneWidget);
    // Taken off the list: all of them.
    await tap(tester, find.byIcon(Icons.close).last);
    await later(tester);
    if (post.calls.where((c) => c.startsWith('forget')).isEmpty) {
      await tap(tester, find.text('Remove').last);
      await later(tester);
    }
    expect(post.calls.where((c) => c.startsWith('forget')), hasLength(4));
  });

  testWidgets('one that can\'t be read is left out and said; none at all too',
      (tester) async {
    chosen = [
      [0, 1]
    ];
    unreadable.add('${folder.path}/picked-0');
    final post = FakePost(tvs: [tv('Living room')]);
    await show(tester, post);
    await tap(tester, find.text('Choose photos'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('This photo can\'t be read.'), findsOneWidget);
    await tap(tester, find.byType(FilledButton));
    await tester.pump();
    expect(post.sent, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await show(tester, post, pickFails: NoPhotoPicker());
    await tap(tester, find.text('Choose photos'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('There is no way to choose a photo on this device.'),
        findsOneWidget);
  });

  testWidgets('what this phone could not save stays, to be tried again',
      (tester) async {
    chosen = [
      [0, 1, 2]
    ];
    final post = FakePost(tvs: [tv('Living room')])
      ..failWith = const FileSystemException('full')
      ..failAfter = 1;
    await show(tester, post);
    await tap(tester, find.text('Choose photos'));
    await tester.enterText(find.byType(TextField), 'Holiday');
    await tap(tester, find.byType(FilledButton));
    await tester.pump(const Duration(milliseconds: 300));
    expect(post.sent, hasLength(1));
    expect(find.text('This phone could not save the photo. Is it full?'),
        findsOneWidget);
    expect(find.text('Holiday'), findsOneWidget);
    post.failWith = null;
    await tap(tester, find.byType(FilledButton));
    await tester.pump();
    expect([
      for (final s in post.sent) s.bytes
    ], [
      for (final i in [2, 1, 0]) samplePhoto(i).length
    ]);
  });

  testWidgets('where they are: one line per TV, a heart that came back',
      (tester) async {
    final post = FakePost(tvs: [
      tv('Living room'),
      tv('Grandma\'s TV', reach: FamilyTvReach.away),
    ], posted: [
      posted(1, 'Living room', FamilyPostState.arrived,
          heart: true, words: 'First day at the beach!'),
      posted(1, 'Grandma\'s TV', FamilyPostState.waiting,
          words: 'First day at the beach!'),
      posted(3, 'Living room', FamilyPostState.arrived),
      posted(4, 'Hotel', FamilyPostState.refused),
    ]);
    await show(tester, post, size: const Size(390, 1300));
    expect(post.calls, ['look', 'retry']);
    expect(find.text('Living room: a heart came back'), findsOneWidget);
    expect(
        find.text('Grandma\'s TV: waits until the TV is on'), findsOneWidget);
    expect(find.text('Living room: arrived'), findsOneWidget);
    expect(find.text('First day at the beach!'), findsOneWidget);
    await settleImages(tester);
    await shot(tester, 'send_sent');
    // Arrived everywhere: gone at once. Still on its way: asked first.
    await tap(tester, find.byTooltip('Remove').at(1));
    await tester.pump();
    expect(post.calls.last, 'forget 3-Living room');
    await tap(tester, find.byTooltip('Remove').first);
    await tester.pumpAndSettle();
    expect(find.text('It hasn\'t arrived everywhere yet.'), findsOneWidget);
    await tap(tester, find.text('Keep sending'));
    await tester.pumpAndSettle();
    expect(post.posted, hasLength(3));
    await tap(tester, find.byTooltip('Remove').first);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Don\'t send it'));
    await tester.pumpAndSettle();
    expect(post.posted.map((p) => p.photoId), ['p4']);
  });

  testWidgets('the name, and a TV to stop sending to', (tester) async {
    final post = FakePost(tvs: [tv('Living room', own: true), tv('Grandma')]);
    await show(tester, post);
    await tap(tester, find.text('From Anna'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Aunt Anna');
    await tap(tester, find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('From Aunt Anna'), findsOneWidget);
    await tester.longPress(find.text('Living room'));
    await tester.pumpAndSettle();
    expect(find.text('Stop sending to this TV'), findsNothing);
    await tester.longPress(find.text('Grandma'));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Stop sending to this TV'));
    await tester.pumpAndSettle();
    expect(post.calls.last, 'leave tv-Grandma');
    expect(find.text('Grandma'), findsNothing);
  });

  testWidgets('somebody else\'s TV: the code, the four digits, yes',
      (tester) async {
    final post = FakePost(tvs: [tv('Living room')]);
    await show(tester, post);
    await tap(tester, find.text('Send to someone else\'s TV'));
    await tester.pumpAndSettle();
    await shot(tester, 'code');
    await tester.enterText(find.byType(TextField), '12345');
    await tester.pump();
    expect(post.joining, isNull);
    await tester.enterText(find.byType(TextField), '123456');
    await tester.pump();
    expect(post.calls.last, 'join 123456');
    post.joining!.complete(FamilyJoinResult.wrongCode);
    await tester.pump();
    await tester.pump();
    expect(find.text('That code is wrong or has run out. Ask for a new one.'),
        findsOneWidget);
    expect(find.text('123456'), findsNothing);
    await tester.enterText(find.byType(TextField), '654321');
    await tester.pump();
    post.check!('Grandma\'s TV', '4711');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('4711'), findsOneWidget);
    await shot(tester, 'code_check');
    post
      ..tvs = [...post.tvs, tv('Grandma\'s TV', reach: FamilyTvReach.away)]
      ..changed();
    post.joining!.complete(FamilyJoinResult.joined);
    await tester.pumpAndSettle();
    expect(find.text('Send to 2 TVs'), findsOneWidget);
    expect(find.text('You can send to Grandma\'s TV now.'), findsOneWidget);
    expect(post.calls, isNot(contains('cancelJoin')));
  });

  testWidgets('leaving while the TV is asked takes the question back',
      (tester) async {
    final post = FakePost();
    await show(tester, post);
    expect(find.textContaining('No TV found.'), findsOneWidget);
    await tap(tester, find.text('Send to someone else\'s TV'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '123456');
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(post.calls.last, 'cancelJoin');
    post.joining!.complete(FamilyJoinResult.noAnswer);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'it fits: small and large phones, sideways, a tablet, large '
      'text, every look', (tester) async {
    FakePost post() => FakePost(tvs: [
          tv('Living room', own: true),
          tv('Grandmother Wilhelmina\'s television in Rotterdam',
              reach: FamilyTvReach.off),
          tv('Hotel', known: false),
        ], posted: [
          posted(1, 'Living room', FamilyPostState.arrived,
              heart: true, words: 'First day at the beach!'),
          posted(3, 'Living room', FamilyPostState.sending),
        ]);
    for (final (name, size, text) in [
      ('send_large_text', const Size(360, 640), 2.0),
      ('send_sideways', const Size(844, 390), 1.0),
      ('send_sideways_large', const Size(740, 360), 1.6),
      ('send_tablet', const Size(1100, 760), 1.0),
    ]) {
      chosen = [
        [0]
      ];
      await show(tester, post(), size: size, text: text);
      await tap(tester, find.text('Choose photos'));
      await settleImages(tester);
      expect(tester.takeException(), isNull, reason: name);
      await shot(tester, name);
      await tester.pumpWidget(const SizedBox());
    }
    for (final (name, set) in looks) {
      chosen = [
        [3]
      ];
      await show(tester, post(), set: (p) => set(p));
      await tap(tester, find.text('Choose photos'));
      await settleImages(tester);
      expect(tester.takeException(), isNull, reason: name);
      await shot(tester, 'send_$name');
      await tester.pumpWidget(const SizedBox());
    }
  });
}
