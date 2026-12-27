import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/archive_playback.dart';
import 'package:nox_iptv/services/archive_playback_preferences.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/archive_stream_session.dart';
import 'package:nox_iptv/services/playback_service.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/archive_auto_play_cover.dart';
import 'package:nox_iptv/widgets/archive_stream_picker.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Play with Auto-play preferred stream: the poster and "Finding source…",
/// never a source list that closes by itself.

const _source =
    ArchiveSource(manifestUrl: 'https://a.example/manifest.json', name: 'A');
const _meta = ArchiveMeta(
    id: 'tt2709692',
    name: 'The Grinch',
    type: ArchiveType.movie,
    year: '2018',
    genres: ['Animation', 'Family']);

ArchiveStreamOption _stream(int n) => ArchiveStreamOption(
    source: _source,
    stream: ArchiveStream(url: 'https://media.example/$n.mkv', name: 'S$n'));

ArchiveStreamSession _session() =>
    ArchiveStreamSession(isCurrent: () => true)..addSource(_source.key, 'A');

class _Hub extends ArchiveService {
  _Hub(super.storage, this.session);
  final ArchiveStreamSession session;
  @override
  ArchiveStreamSession searchStreams(ArchiveSource source, ArchiveMeta meta,
          {ArchiveVideo? episode, bool force = false}) =>
      session;
}

class _Playback extends ChangeNotifier implements PlaybackService {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      fail('Playback was used: ${invocation.memberName}');
}

Future<void> _app(WidgetTester tester, void Function(BuildContext) onPlay,
    {ArchiveStreamSession? session, bool autoPlay = false}) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final storage = StorageService();
  await storage.init();
  if (autoPlay) {
    await const ArchivePlaybackPreferences(autoPlay: true).save(storage);
  }
  final hub = _Hub(storage, session ?? _session());
  final playback = _Playback();
  addTearDown(hub.dispose);
  addTearDown(playback.dispose);
  await tester.pumpWidget(RepaintBoundary(
      key: const ValueKey('preview'),
      child: MultiProvider(
          providers: [
            Provider<StorageService>.value(value: storage),
            ChangeNotifierProvider<ArchiveService>.value(value: hub),
            ChangeNotifierProvider<PlaybackService>.value(value: playback),
          ],
          child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                  brightness: Brightness.dark,
                  colorScheme: ColorScheme.fromSeed(
                      seedColor: const Color(0xFFE6B84A),
                      primary: const Color(0xFFE6B84A),
                      brightness: Brightness.dark)),
              home: Builder(
                  builder: (ctx) => Scaffold(
                      body: TextButton(
                          onPressed: () => onPlay(ctx),
                          child: const Text('Play'))))))));
  await tester.tap(find.text('Play'));
  await _settle(tester);
}

/// The cover's spinner never stops: no pumpAndSettle.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  group('the cover', () {
    late ArchiveAutoPlayCover cover;
    ArchiveAutoPick? result;
    late ArchiveStreamSession session;
    late Future<ArchiveStreamOption?> Function(List<ArchiveStreamOption>) auto;

    setUp(() {
      result = null;
      session = _session();
      auto = (options) async => options.firstOrNull;
    });
    tearDown(() => session.dispose());

    Future<void> open(WidgetTester tester) => _app(tester, (ctx) async {
          cover = ArchiveAutoPlayCover.show(ctx,
              meta: _meta, details: '2018 · Animation, Family');
          result = await cover.find(session, auto);
        });

    testWidgets('waits for the search, then says Loading until closed',
        (tester) async {
      await open(tester);
      expect(find.text('The Grinch'), findsOneWidget);
      expect(find.text('Finding source…'), findsOneWidget);
      expect(find.byType(ArchiveStreamPicker), findsNothing);
      if (Platform.environment['MEDIAHUB_EXPERIENCE_PREVIEW'] == '1') {
        await tester.runAsync(() async {
          final image = await tester
              .renderObject<RenderRepaintBoundary>(
                  find.byKey(const ValueKey('preview')))
              .toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await File('build/auto_play_cover.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      session.finish(_source.key, [_stream(1), _stream(2)]);
      await _settle(tester);
      expect(result?.option?.stream.name, 'S1');
      expect(find.text('Loading…'), findsOneWidget);
      expect(find.text('Choose a stream'), findsNothing);
      cover.close();
      await _settle(tester);
      expect(find.text('Play'), findsOneWidget);
      expect(find.text('The Grinch'), findsNothing);
      expect(cover.cancelled, isFalse);
    });

    testWidgets('Back cancels, during the search and after it', (tester) async {
      await open(tester);
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(result?.cancelled, isTrue);
      expect(cover.cancelled, isTrue);

      session = _session()..finish(_source.key, [_stream(1)]);
      result = null;
      await tester.tap(find.text('Play'));
      await _settle(tester);
      expect(result?.option, isNotNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(tester);
      expect(cover.cancelled, isTrue);
      expect(find.text('Play'), findsOneWidget);
    });

    testWidgets('OK on the remote asks for the list', (tester) async {
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await _settle(tester);
      expect(result, isNotNull);
      expect(result!.option, isNull);
      expect(result!.cancelled, isFalse);
    });

    testWidgets('a choice that throws ends in the list', (tester) async {
      auto = (_) async => throw StateError('x');
      await open(tester);
      session.finish(_source.key, [_stream(1)]);
      await _settle(tester);
      expect(result?.option, isNull);
      expect(result?.cancelled, isFalse);
    });

    testWidgets('goes away under the player, not when the player closes',
        (tester) async {
      await open(tester);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      final player =
          MaterialPageRoute<void>(builder: (_) => const Text('Player'));
      navigator.push(player);
      cover.closeUnder(player);
      await _settle(tester);
      expect(find.text('Player'), findsOneWidget);
      expect(cover.cancelled, isFalse);
      navigator.pop();
      await _settle(tester);
      expect(find.text('Play'), findsOneWidget);
      expect(find.text('The Grinch'), findsNothing);
    });
  });

  group('playArchiveTitle', () {
    void play(BuildContext ctx) =>
        playArchiveTitle(ctx, source: _source, meta: _meta);

    testWidgets('Auto-play: the cover, and the list when nothing is found',
        (tester) async {
      final session = _session();
      await _app(tester, play, session: session, autoPlay: true);
      expect(find.text('Finding source…'), findsOneWidget);
      expect(find.byType(ArchiveStreamPicker), findsNothing);
      session.finish(_source.key, const []);
      await _settle(tester);
      expect(find.text('Finding source…'), findsNothing);
      expect(find.byType(ArchiveStreamPicker), findsOneWidget);
      expect(find.text('No playable stream for this title.'), findsOneWidget);
    });

    testWidgets('Auto-play: Back starts nothing', (tester) async {
      final session = _session();
      await _app(tester, play, session: session, autoPlay: true);
      await tester.binding.handlePopRoute();
      await _settle(tester);
      session.finish(_source.key, [_stream(1)]);
      await _settle(tester);
      expect(find.text('Play'), findsOneWidget);
      expect(find.byType(ArchiveStreamPicker), findsNothing);
    });

    testWidgets('without Auto-play the list opens as before', (tester) async {
      await _app(tester, play);
      expect(find.byType(ArchiveStreamPicker), findsOneWidget);
      expect(find.text('Finding source…'), findsNothing);
    });
  });
}
