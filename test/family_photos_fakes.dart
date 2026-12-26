// What the Family photos tests share: photos made on the spot, an album in a
// temporary folder, the phone's side as a fake, and pictures of the pages.
// FAMILY_SHOTS=<folder> saves the pictures; <folder>/photos/*.jpg are shown in
// them when there are any.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nox_iptv/l10n/l10n.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/family_photos/family_album.dart';
import 'package:nox_iptv/services/family_photos/family_photo.dart';
import 'package:nox_iptv/services/family_photos/family_post.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart' show AppConstants;
import 'package:nox_iptv/utils/time_format.dart';
import 'package:nox_iptv/utils/tv_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final shots = Platform.environment['FAMILY_SHOTS'];

/// A photo: sky, sea and a sun, so a cut or a turned one is seen.
Uint8List makePhoto(int w, int h, {int seed = 0}) {
  final p = img.Image(width: w, height: h);
  for (final x in p) {
    final up = x.y / h;
    x
      ..r = (40 + 60 * seed + 160 * up).clamp(0, 255)
      ..g = (60 + 90 * up) % 256
      ..b = (200 - 120 * up).clamp(0, 255);
  }
  img.fillCircle(p,
      x: w ~/ 2,
      y: h ~/ 3,
      radius: w ~/ 10,
      color: img.ColorRgb8(255, 210, 120));
  return img.encodeJpg(p, quality: 80);
}

final _made = <String, Uint8List>{};

Uint8List samplePhoto(int i) {
  const names = ['beach', 'dog', 'flowers', 'cake', 'tent', 'snow'];
  const sizes = [
    (320, 180),
    (320, 240),
    (180, 240),
    (320, 240),
    (320, 180),
    (180, 240),
  ];
  final n = i % names.length;
  return _made[names[n]] ??= () {
    final real = File('$shots/photos/${names[n]}.jpg');
    if (shots != null && real.existsSync()) return real.readAsBytesSync();
    return makePhoto(sizes[n].$1, sizes[n].$2, seed: n % 4);
  }();
}

String photoId(int i) => 'photo-${'$i'.padLeft(12, '0')}';

/// [count] photos, the newest is number 0. Real files: call it in runAsync.
Future<FamilyAlbum> makeAlbum(
  Directory folder, {
  int count = 8,
  int fresh = 0,
  Set<int> hearts = const {},
  List<String> names = const ['Anna', 'Anna', 'Mom', 'Uncle Joe'],
  List<String>? words,
  required DateTime now,
}) async {
  final album = FamilyAlbum(directory: folder, now: () => now);
  await album.load();
  const ago = [0, 0, 0, 3, 130, 310, 320, 330];
  for (var i = count - 1; i >= 0; i--) {
    final name = names[i % names.length];
    final result = await album.take(FamilyPhotoDelivery(
      id: photoId(i),
      senderKey: 'key-$name',
      senderName: name,
      words: words?[i % words.length] ?? '',
      sentAt: now.subtract(
          Duration(days: i < ago.length ? ago[i] : 330 + i, minutes: 5 * i)),
      jpeg: samplePhoto(i),
    ));
    if (result != FamilyPhotoResult.saved) throw StateError('$result');
    if (i >= fresh) await album.seen(photoId(i));
    if (hearts.contains(i)) await album.setHeart(photoId(i), true);
  }
  return album;
}

class FakePost extends ChangeNotifier implements FamilyPhotoPost {
  FakePost({List<FamilyTv>? tvs, List<FamilyPosted>? posted})
      : tvs = tvs ?? [],
        posted = posted ?? [];
  @override
  String name = 'Anna';
  @override
  bool named = true;
  @override
  List<FamilyTv> tvs;
  @override
  List<FamilyPosted> posted;
  @override
  bool looking = false;
  @override
  bool watched = false;
  final sent =
      <({int bytes, String words, Set<String> to, FamilyBatch? batch})>[];

  /// What the TVs say to "how many more fit".
  Map<String, int> rooms = {};
  final calls = <String>[];
  Object? failWith;
  int failAfter = 0;
  Completer<FamilyJoinResult>? joining;
  void Function(String tv, String check)? check;

  void changed() => notifyListeners();

  @override
  Future<void> setName(String value) async {
    name = value;
    named = true;
    notifyListeners();
  }

  @override
  Future<void> lookForTvs() async => calls.add('look');
  @override
  Future<void> send(Uint8List jpeg,
      {String words = '',
      required Iterable<String> to,
      FamilyBatch? batch}) async {
    if (failWith != null && sent.length >= failAfter) throw failWith!;
    sent.add((bytes: jpeg.length, words: words, to: to.toSet(), batch: batch));
  }

  @override
  Future<Map<String, int>> roomOn(Iterable<String> tvs) async => {
        for (final e in rooms.entries)
          if (tvs.contains(e.key)) e.key: e.value,
      };

  @override
  Future<void> retry() async => calls.add('retry');
  @override
  Future<void> forget(String postedId) async {
    calls.add('forget $postedId');
    posted = [
      for (final p in posted)
        if (p.id != postedId) p,
    ];
    notifyListeners();
  }

  @override
  Future<FamilyJoinResult> join(String code,
      {void Function(String tvName, String check)? onCheck}) {
    calls.add('join $code');
    check = onCheck;
    return (joining = Completer()).future;
  }

  @override
  void cancelJoin() => calls.add('cancelJoin');
  @override
  Future<void> leave(String tvKey) async {
    calls.add('leave $tvKey');
    tvs = [
      for (final t in tvs)
        if (t.key != tvKey) t,
    ];
    notifyListeners();
  }
}

Future<void> loadShotFonts() async {
  // The test font's letters are twice as wide as any real one's: nothing
  // would fit where everything does.
  final fonts = '${Platform.environment['FLUTTER_ROOT']}'
      '/bin/cache/artifacts/material_fonts';
  if (!Directory(fonts).existsSync()) return;
  // Their capitals differ from one Flutter install to the next, and Linux
  // (GitHub's test run) minds.
  final here = {
    for (final f in Directory(fonts).listSync().whereType<File>())
      f.uri.pathSegments.last.toLowerCase(): f
  };
  for (final (family, files) in [
    (
      'Roboto',
      [
        'roboto-light.ttf',
        'roboto-regular.ttf',
        'roboto-medium.ttf',
        'roboto-bold.ttf',
      ]
    ),
    ('MaterialIcons', ['materialicons-regular.otf']),
  ]) {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(
          Future.value(ByteData.sublistView(await here[f]!.readAsBytes())));
    }
    await loader.load();
  }
}

/// [page] under the app's own theme, as on a TV ([tv]) or a phone.
Future<AppPreferences> showPage(
  WidgetTester tester,
  Widget page, {
  Size size = const Size(960, 540),
  double text = 1,
  String language = 'en',
  bool tv = true,
  bool still = false,
  FutureOr<void> Function(AppPreferences prefs)? set,
  GlobalKey<NavigatorState>? navigator,
  EdgeInsets padding = EdgeInsets.zero,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1
    ..padding = FakeViewPadding(
        top: padding.top,
        bottom: padding.bottom,
        left: padding.left,
        right: padding.right);
  addTearDown(tester.view.reset);
  L10n.code = language;
  TimeFormat.use24h = true;
  SharedPreferences.setMockInitialValues({});
  final storage = StorageService();
  await storage.init();
  final prefs = AppPreferences(storage)..isTelevision = tv;
  await prefs.init();
  await set?.call(prefs);
  FocusManager.instance.highlightStrategy = tv
      ? FocusHighlightStrategy.alwaysTraditional
      : FocusHighlightStrategy.alwaysTouch;
  addTearDown(() => FocusManager.instance.highlightStrategy =
      FocusHighlightStrategy.automatic);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: prefs,
      child: RepaintBoundary(
        key: const ValueKey('shot'),
        child: MaterialApp(
          navigatorKey: navigator,
          debugShowCheckedModeBanner: false,
          theme: tvThemeFor(prefs.palette, prefs.refinedFinish,
              quiet: prefs.quietFocus),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(text), disableAnimations: still),
            child: child!,
          ),
          home: page,
        ),
      ),
    ),
  );
  await tester.pump();
  return prefs;
}

/// Lets files be read and pictures be decoded, then draws them.
Future<void> settleImages(WidgetTester tester, {int rounds = 6}) async {
  for (var i = 0; i < rounds; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> shot(WidgetTester tester, String name) async {
  if (shots == null) return;
  final box = tester
      .renderObject<RenderRepaintBoundary>(find.byKey(const ValueKey('shot')));
  await tester.runAsync(() async {
    final image = await box.toImage(pixelRatio: 1.5);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$shots/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
  });
}

/// The looks a page has to stand in.
final looks = <(String, void Function(AppPreferences))>[
  ('quiet', (p) => p.setQuietFocus(true)),
  (
    'eclipse',
    (p) => p.setPalette(
        AppConstants.cyberpunkPalettes.firstWhere((c) => c.id == 'eclipse'))
  ),
  ('filament', (p) => p.setFilament('oxblood')),
  ('frost', (p) => p.setFrostTheme(true)),
  ('refined', (p) => p.setRefinedFinish(true)),
];
