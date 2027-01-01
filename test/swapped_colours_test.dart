import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/widgets/native_video_hole.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_android/src/messages.g.dart';
import 'package:video_player_android/video_player_android.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

class _Api extends AndroidVideoPlayerApi {
  @override
  Future<TexturePlayerIds> createForTextureView(
          CreationOptions options) async =>
      TexturePlayerIds(playerId: 4, textureId: 9);
}

/// What the stick's graphics chip makes of [c]: BT.709 with U and V swapped.
Color _swapped(Color c) {
  const kr = 0.2126, kb = 0.0722, kg = 1 - kr - kb;
  final y = kr * c.r + kg * c.g + kb * c.b;
  final u = (c.b - y) / (2 * (1 - kb)), v = (c.r - y) / (2 * (1 - kr));
  final r = y + 2 * (1 - kr) * u, b = y + 2 * (1 - kb) * v;
  final g = (y - kr * r - kb * b) / kg;
  double cut(double x) => x.clamp(0.0, 1.0);
  return Color.from(alpha: 1, red: cut(r), green: cut(g), blue: cut(b));
}

/// Andrew12345 (Discord, 2026-12-30), a Fire TV Stick 4K Max: blue people in
/// Multiview and in trailers, a blue flash on every channel change.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    AndroidVideoPlayer.swappedColours = false;
    NativeVideoSurface.active = false;
  });

  testWidgets('the swapped colours come back as they were', (tester) async {
    const wanted = {
      'skin': Color(0xFFE0AC8C),
      'dark skin': Color(0xFF8D5524),
      'grass': Color(0xFF4C8C3A),
      'sky': Color(0xFF87B5D9),
      'white': Color(0xFFFFFFFF),
      'grey': Color(0xFF808080),
      'black': Color(0xFF000000),
    };
    // A chip that swaps them turns skin blue, as on the photo.
    final blue = _swapped(wanted['skin']!);
    expect(blue.b, greaterThan(blue.r + 0.25));
    for (final MapEntry(key: name, value: colour) in wanted.entries) {
      final key = GlobalKey();
      await tester.pumpWidget(Center(
          child: RepaintBoundary(
              key: key,
              child: ColorFiltered(
                  colorFilter: AndroidVideoPlayer.unswapColours,
                  child: SizedBox(
                      width: 8,
                      height: 8,
                      child: ColoredBox(color: _swapped(colour)))))));
      final data = await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()!
                as RenderRepaintBoundary)
            .toImage();
        return image.toByteData(format: ui.ImageByteFormat.rawRgba);
      });
      final got = [for (var i = 0; i < 3; i++) data!.getUint8(4 * 36 + i)];
      final want = [colour.r, colour.g, colour.b];
      for (var i = 0; i < 3; i++) {
        expect(got[i], closeTo(want[i] * 255, 3), reason: '$name $got');
      }
    }
  });

  test('only on such a box: a texture is put right, else drawn as before',
      () async {
    final player = AndroidVideoPlayer(
        pluginApi: _Api(), videoEventStreamProvider: (_) => const Stream.empty());
    final id = await player.createWithOptions(VideoCreationOptions(
        dataSource: DataSource(
            sourceType: DataSourceType.network, uri: 'https://x/live.ts'),
        viewType: VideoViewType.textureView));
    Widget view() =>
        player.buildViewWithOptions(VideoViewOptions(playerId: id!));
    expect(view(), isA<Texture>());
    AndroidVideoPlayer.swappedColours = true;
    final fixed = view() as ColorFiltered;
    expect(fixed.colorFilter, AndroidVideoPlayer.unswapColours);
    expect((fixed.child! as Texture).textureId, 9);
  });

  test('Multiview: every screen on its own surface, on such a box only two',
      () {
    NativeVideoSurface.active = true;
    expect([for (var n = 0; n < 4; n++) NativeMultiviewTiles.forNewScreen(n)],
        everyElement(isTrue));
    AndroidVideoPlayer.swappedColours = true;
    expect([for (var n = 0; n < 4; n++) NativeMultiviewTiles.forNewScreen(n)],
        [true, true, false, false]);
    NativeVideoSurface.active = false;
    expect(NativeMultiviewTiles.forNewScreen(0), isFalse);
  });

  test('a channel change says whether its last picture may be copied',
      () async {
    final sent = <Object?>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('vespertv/native_surface');
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent.add((call.arguments as Map)['keepPicture']);
      return {'accepted': true};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await NativeVideoSurface.replaceLive(3, 'http://x/1.ts', hls: false);
    AndroidVideoPlayer.swappedColours = true;
    await NativeVideoSurface.replaceLive(3, 'http://x/2.ts', hls: false);
    expect(sent, [true, false]);
  });

  test('the switch: off until turned on, at once, this device only', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService();
    await storage.init();
    final prefs = AppPreferences(storage);
    addTearDown(prefs.dispose);
    expect(prefs.swappedColours, isFalse);
    prefs.setSwappedColours(true);
    expect(AndroidVideoPlayer.swappedColours, isTrue);
    final restarted = StorageService();
    await restarted.init();
    expect(restarted.getSwappedColours(), isTrue);
    expect(restarted.exportForTransfer().keys,
        isNot(contains(AppConstants.keySwappedColours)));
    expect(restarted.exportForSync().keys,
        isNot(contains(AppConstants.keySwappedColours)));
  });
}
