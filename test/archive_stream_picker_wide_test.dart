import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/archive_models.dart';
import 'package:nox_iptv/screens/archive_playback.dart';
import 'package:nox_iptv/services/archive_playback_sources.dart';
import 'package:nox_iptv/services/archive_service.dart';
import 'package:nox_iptv/services/archive_stream_session.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/widgets/archive_source_panel.dart';
import 'package:nox_iptv/widgets/glass_filter_chip.dart';
import 'package:nox_iptv/widgets/tv_menu_tile.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The Media Hub stream list on a wide screen: streams left, sources and how
/// many of each quality right.

const _aio = ArchiveSource(
    manifestUrl: 'https://aio.example/manifest.json', name: 'AIOStreams');
const _iptv = ArchiveSource(
    manifestUrl: 'https://iptv.example/manifest.json', name: 'IPTV');
const _comet = ArchiveSource(
    manifestUrl: 'https://comet.example/manifest.json', name: 'Comet');

const _grinch = ArchiveMeta(
    id: 'tt2709692',
    name: 'The Grinch',
    type: ArchiveType.movie,
    year: '2018',
    genres: ['Animation', 'Family', 'Comedy']);

ArchiveStreamOption _stream(ArchiveSource source, int n, String name,
        {String? title, String? file}) =>
    ArchiveStreamOption(
        source: source,
        stream: ArchiveStream(
            url: 'https://media.example/${source.name}/$n.mkv',
            name: name,
            title: title,
            fileName: file,
            sizeBytes: 20000000000 + n));

List<ArchiveStreamOption> _aioStreams() => [
      _stream(_aio, 0, '4K · UHD Blu-ray · Dolby Vision',
          title: 'The Grinch 2018 HEVC HDR10 87.39 GB'),
      _stream(_aio, 1, '4K · WEB-DL', title: 'The Grinch 2018 HEVC HDR'),
      for (var i = 2; i < 12; i++)
        _stream(_aio, i, '1080p · Blu-ray $i', title: 'The Grinch 2018 H.264'),
    ];

Future<void> _open(WidgetTester tester, ArchiveStreamSession session,
    {Size size = const Size(960, 540),
    double ratio = 2,
    ArchiveMeta? meta = _grinch,
    ArchiveVideo? episode,
    void Function(ArchiveStreamOption?)? picked,
    Map<String, Object> saved = const {},
    Future<ArchiveStreamOption?> Function(List<ArchiveStreamOption>)?
        autoSelect}) async {
  tester.view.physicalSize = size * ratio;
  tester.view.devicePixelRatio = ratio;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues(saved);
  final storage = StorageService();
  await storage.init();
  final hub = ArchiveService(storage);
  addTearDown(hub.dispose);
  addTearDown(session.dispose);
  await tester.pumpWidget(RepaintBoundary(
      key: const ValueKey('preview'),
      child: MultiProvider(
          providers: [
            Provider.value(value: storage),
            ChangeNotifierProvider.value(value: hub)
          ],
          child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                  brightness: Brightness.dark,
                  colorScheme: ColorScheme.fromSeed(
                      seedColor: const Color(0xFFE6B84A),
                      primary: const Color(0xFFE6B84A),
                      tertiary: const Color(0xFFE6B84A),
                      brightness: Brightness.dark)),
              home: Builder(
                  builder: (ctx) => Scaffold(
                      body: TextButton(
                          onPressed: () async {
                            final o = await pickArchiveStream(
                                ctx, session.options,
                                session: session,
                                meta: meta,
                                episode: episode,
                                autoSelect: autoSelect);
                            picked?.call(o);
                          },
                          child: const Text('Open'))))))));
  await tester.tap(find.text('Open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (Platform.environment['MEDIAHUB_EXPERIENCE_PREVIEW'] != '1') return;
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('preview')));
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('build/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pump();
  await tester.pump();
}

/// While a source is still asked its bar never settles.
Future<void> _wait(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

BuildContext? get _focus => FocusManager.instance.primaryFocus?.context;

/// The stream the remote is on.
String? _stream_() => _focus?.findAncestorWidgetOfExactType<TvMenuTile>()?.title;

/// The chip over the list the remote is on.
String? _chip() =>
    _focus?.findAncestorWidgetOfExactType<GlassFilterChip>()?.label;

/// The streams on screen, top to bottom.
List<String> _listedNames(WidgetTester tester) => [
      for (final t in tester.widgetList<TvMenuTile>(find.byType(TvMenuTile)))
        t.title
    ];

/// Six files as add-ons label them, with their languages and sizes.
List<ArchiveStreamOption> _languageStreams(ArchiveSource source,
        [String tag = '']) =>
    [
      for (final (i, (name, languages, gb)) in [
        ('1080p English$tag', '🌎 English📝 English | German', 30),
        ('4K Russian$tag', '🌎 Russian', 80),
        ('1080p German$tag', '🌎 German', 10),
        ('4K untagged$tag', '', 60),
        ('4K German$tag', '🌎 English | German', 50),
        ('4K Multi$tag', '🌎 Multi', 70),
      ].indexed)
        ArchiveStreamOption(
            source: source,
            stream: ArchiveStream(
                url: 'https://media.example/${source.name}/$i.mkv',
                name: name,
                title: '$languages\n📁 movie.mkv',
                sizeBytes: gb * 1000000000)),
    ];

/// The source row the remote is on ('' = All sources), null elsewhere.
String? _source() {
  String? key;
  _focus?.visitAncestorElements((e) {
    final k = e.widget.key;
    if (k is ValueKey<String> && k.value.startsWith('archive-source-')) {
      key = k.value.substring('archive-source-'.length);
      return false;
    }
    return true;
  });
  return key;
}

/// The number beside [label] in the panel.
String _count(WidgetTester tester, String label) {
  final row = find
      .ancestor(
          of: find.descendant(
              of: find.byType(ArchiveSourcePanel), matching: find.text(label)),
          matching: find.byType(Row))
      .first;
  return tester
      .widgetList<Text>(find.descendant(of: row, matching: find.byType(Text)))
      .last
      .data!;
}

ArchiveStreamSession _session(List<ArchiveSource> sources) {
  final session = ArchiveStreamSession(isCurrent: () => true);
  for (final s in sources) {
    session.addSource(s.key, s.name);
  }
  return session;
}

void main() {
  setUpAll(() async {
    for (final entry in {
      'Roboto': Platform.environment['MEDIAHUB_PREVIEW_FONT'],
      'MaterialIcons': Platform.environment['MEDIAHUB_PREVIEW_ICONS']
    }.entries) {
      if (entry.value == null) continue;
      final loader = FontLoader(entry.key)
        ..addFont(Future.value(
            ByteData.sublistView(await File(entry.value!).readAsBytes())));
      await loader.load();
    }
  });

  test('a stream\'s quality: the add-on\'s words, else the file\'s name', () {
    String? of(String name, {String? file}) =>
        archiveStreamResolution(_stream(_aio, 0, name, file: file));
    expect(of('4K · WEB-DL'), '4K');
    expect(of('The.Grinch.2160p.mkv'), '4K');
    expect(of('1080p · Blu-ray'), '1080p');
    expect(of('HD 720p'), '720p');
    expect(of('⁴ᴷ fancy'), isNull);
    expect(of('⁴ᴷ fancy', file: 'The_Grinch_2018_2160p_HEVC.mkv'), '4K');
    expect(of('IPTV copy'), isNull);
  });

  testWidgets('the counts follow the sources as they answer', (tester) async {
    final session = _session([_aio, _iptv]);
    await _open(tester, session);
    expect(find.textContaining('The Grinch   2018 · Animation, Family, Comedy',
        findRichText: true), findsOneWidget);
    expect(find.text('Looking for streams…'), findsOneWidget);
    expect(_count(tester, 'AIOStreams'), '…');
    expect(find.textContaining('0 found  ·  0 of 2 sources checked'),
        findsOneWidget);

    session.finish(_aio.key, _aioStreams());
    await tester.pump();
    await tester.pump();
    expect(_stream_(), '4K · UHD Blu-ray · Dolby Vision',
        reason: 'the first stream takes the remote');
    expect(_count(tester, 'AIOStreams'), '12');
    expect(_count(tester, 'IPTV'), '…');
    expect(_count(tester, 'Total found'), '12');
    expect(find.textContaining('12 found  ·  1 of 2 sources checked'),
        findsOneWidget);

    session.finish(_iptv.key, [_stream(_iptv, 0, 'The Grinch')]);
    await tester.pumpAndSettle();
    expect(_stream_(), '4K · UHD Blu-ray · Dolby Vision',
        reason: 'late streams do not move the remote');
    expect(_count(tester, 'All sources'), '13');
    expect(_count(tester, 'IPTV'), '1');
    expect(_count(tester, '4K'), '2');
    expect(_count(tester, '1080p'), '10');
    expect(_count(tester, 'Other'), '1');
    expect(find.text('720p'), findsNothing);
    expect(find.textContaining('13 found  ·  2 of 2 sources checked'),
        findsOneWidget);
    await _capture(tester, 'media-hub-stream-panel');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Right to the sources, OK filters, Left back to the streams',
      (tester) async {
    final session = _session([_aio, _iptv]);
    session.finish(_aio.key, _aioStreams());
    session.finish(_iptv.key, [_stream(_iptv, 0, 'The Grinch')]);
    ArchiveStreamOption? picked;
    await _open(tester, session, picked: (o) => picked = o);
    await tester.pumpAndSettle();

    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_stream_(), '1080p · Blu-ray 2');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_source(), '', reason: 'the source being shown: All sources');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_source(), '', reason: 'nothing further right');
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_stream_(), '1080p · Blu-ray 2', reason: 'back where it was');

    await _press(tester, LogicalKeyboardKey.arrowRight);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_source(), _iptv.key);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_source(), _iptv.key, reason: 'the last source stays');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(TvMenuTile), findsOneWidget);
    expect(_count(tester, 'All sources'), '13', reason: 'still every stream');
    expect(_count(tester, 'Total found'), '1', reason: 'the source\'s own');
    expect(_source(), _iptv.key, reason: 'the remote stays on it');

    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_stream_(), 'The Grinch');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_source(), _iptv.key);
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(picked?.source.name, 'IPTV');
  });

  testWidgets('Down through every stream, and Up to the chips over it',
      (tester) async {
    final session = _session([_aio]);
    session.finish(_aio.key, _aioStreams());
    await _open(tester, session);
    await tester.pumpAndSettle();
    final list = find.byType(ListView);
    for (var i = 2; i < 12; i++) {
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      if (i == 2) continue;
      expect(_stream_(), '1080p · Blu-ray ${i - 1}');
      final row = tester.getRect(find.ancestor(
          of: find.text(_stream_()!), matching: find.byType(TvMenuTile)));
      final view = tester.getRect(list);
      expect(row.top, greaterThanOrEqualTo(view.top - 0.5));
      expect(row.bottom, lessThanOrEqualTo(view.bottom + 0.5));
    }
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_stream_(), '1080p · Blu-ray 11');
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_stream_(), '1080p · Blu-ray 11', reason: 'the last one stays');
    for (var i = 0; i < 12; i++) {
      await _press(tester, LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
    }
    bool prefs() =>
        _focus?.findAncestorWidgetOfExactType<IconButton>() != null;
    expect(_chip(), 'Language');
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_chip(), 'Language', reason: 'nothing further left');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_chip(), 'Sort');
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_stream_(), '4K · UHD Blu-ray · Dolby Vision');
    await _press(tester, LogicalKeyboardKey.arrowUp);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(prefs(), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_stream_(), '4K · UHD Blu-ray · Dolby Vision');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(prefs(), isTrue);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_source(), '', reason: 'back into the panel it came from');
  });

  testWidgets('a source that failed: OK asks it again', (tester) async {
    final session = _session([_aio, _comet]);
    final asked = <String>[];
    session.retrySource = (key) async {
      asked.add(key);
      session.startRetry(key);
    };
    session.finish(_aio.key, _aioStreams());
    session.finish(_comet.key, const [], failed: true);
    await _open(tester, session);
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(asked, [_comet.key]);
    expect(_source(), _comet.key);
    expect(_count(tester, 'Comet'), '…');
    expect(find.byType(TvMenuTile), findsWidgets,
        reason: 'the other source\'s streams stay listed');
    session.finish(_comet.key, [_stream(_comet, 0, '4K · Comet')]);
    await tester.pumpAndSettle();
    expect(_count(tester, 'Comet'), '1');
    expect(_source(), _comet.key);
  });

  testWidgets('nothing found: Search again has the remote, Right the sources',
      (tester) async {
    final session = _session([_aio, _comet]);
    session.retrySource = (_) async {};
    session.finish(_aio.key, const []);
    session.finish(_comet.key, const [], failed: true);
    await _open(tester, session);
    await tester.pumpAndSettle();
    expect(_stream_(), 'Search again');
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(_source(), '');
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(_stream_(), 'Search again');
  });

  testWidgets('an episode names itself; a phone keeps the chips',
      (tester) async {
    const episode = ArchiveVideo(
        id: 'tt1:1:2', title: 'The Heist', season: 1, episode: 2);
    final session = _session([_aio]);
    session.finish(_aio.key, _aioStreams());
    await _open(tester, session, episode: episode);
    await tester.pumpAndSettle();
    expect(find.textContaining('S1 E2 · The Heist', findRichText: true),
        findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    final phone = _session([_aio]);
    phone.finish(_aio.key, _aioStreams());
    await _open(tester, phone, size: const Size(400, 860));
    await tester.pumpAndSettle();
    expect(find.byType(ArchiveSourcePanel), findsNothing);
    expect(find.text('AIOStreams · Ready'), findsOneWidget);
    expect(find.text('Choose a stream'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a phone held sideways: the counts are one line', (tester) async {
    final session = _session([_aio, _iptv]);
    session.finish(_aio.key, _aioStreams());
    session.finish(_iptv.key, [_stream(_iptv, 0, 'The Grinch')]);
    await _open(tester, session, size: const Size(915, 412));
    await tester.pumpAndSettle();
    expect(find.text('4K 2  ·  1080p 10  ·  Other 1'), findsOneWidget);
    expect(find.text('Total found'), findsNothing);
    await _capture(tester, 'media-hub-stream-panel-phone');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Language: only the German ones, kept for the next title',
      (tester) async {
    final session = _session([_aio]);
    session.finish(_aio.key, _languageStreams(_aio));
    await _open(tester, session);
    await tester.pumpAndSettle();
    expect(_count(tester, 'Total found'), '6');
    await _press(tester, LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    // Each language with its number; the subtitles' German isn't counted.
    for (final (label, n) in [
      ('Any language', '6'),
      ('English', '3'),
      ('Deutsch', '2'),
      ('Русский', '1'),
      ('Several languages', '1')
    ]) {
      final row =
          find.ancestor(of: find.text(label), matching: find.byType(Row)).first;
      expect(find.descendant(of: row, matching: find.text(n)), findsOneWidget,
          reason: label);
    }
    await _capture(tester, 'media-hub-stream-language-menu');
    await tester.tap(find.text('Deutsch'));
    await tester.pumpAndSettle();
    expect(_listedNames(tester), ['1080p German', '4K German']);
    expect(_chip(), 'Deutsch  ·  2');
    expect(_count(tester, 'Total found'), '2');
    await _capture(tester, 'media-hub-stream-language');
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_stream_(), '1080p German');

    // The next title opens on German; one without any shows them all.
    final storage = StorageService();
    await storage.init();
    final saved = {
      'vesper_archive_stream_list':
          storage.getArchiveOptionsJson('stream_list')!
    };
    await tester.pumpWidget(const SizedBox());
    final next = _session([_aio]);
    next.finish(_aio.key, _languageStreams(_aio));
    await _open(tester, next, saved: saved);
    await tester.pumpAndSettle();
    expect(_stream_(), '1080p German');
    expect(_listedNames(tester), ['1080p German', '4K German']);
    await tester.pumpWidget(const SizedBox());
    final none = _session([_aio]);
    none.finish(_aio.key, _aioStreams());
    await _open(tester, none, saved: saved);
    await tester.pumpAndSettle();
    expect(_stream_(), '4K · UHD Blu-ray · Dolby Vision');
    expect(find.text('Language'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Sort: largest, smallest and best quality first',
      (tester) async {
    final session = _session([_aio]);
    session.finish(_aio.key, _languageStreams(_aio));
    await _open(tester, session, size: const Size(960, 900));
    await tester.pumpAndSettle();
    Future<void> sort(String label) async {
      await tester.tap(find.byKey(const ValueKey('archive-stream-sort')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await sort('Largest first');
    expect(_listedNames(tester), [
      '4K Russian', '4K Multi', '4K untagged', '4K German', //
      '1080p English', '1080p German'
    ]);
    await sort('Smallest first');
    expect(_listedNames(tester).first, '1080p German');
    await sort('Best quality first');
    expect(_listedNames(tester), [
      '4K Russian', '4K untagged', '4K German', '4K Multi', //
      '1080p English', '1080p German'
    ]);
    await sort('Default');
    expect(_listedNames(tester).first, '1080p English');
  });

  testWidgets('the playback language opens the list on it', (tester) async {
    final session = _session([_aio, _comet]);
    const saved = {'vesper_archive_playback': '{"language":"de"}'};
    await _open(tester, session, saved: saved);
    session.finish(_comet.key, [_stream(_comet, 0, '4K · Comet')]);
    await _wait(tester);
    expect(_stream_(), '4K · Comet', reason: 'no German yet: what there is');
    session.finish(_aio.key, _languageStreams(_aio));
    await _wait(tester);
    expect(_listedNames(tester), ['1080p German', '4K German']);
    expect(_stream_(), '1080p German', reason: 'the remote had not moved');

    // Once it has, the list doesn't change under it.
    await tester.pumpWidget(const SizedBox());
    final late = _session([_aio, _comet]);
    await _open(tester, late, saved: saved);
    late.finish(_comet.key,
        [for (var i = 0; i < 4; i++) _stream(_comet, i, '4K · Comet $i')]);
    await _wait(tester);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    late.finish(_aio.key, _languageStreams(_aio));
    await _wait(tester);
    expect(_stream_(), '4K · Comet 1');
    expect(find.text('Language'), findsOneWidget);
  });

  testWidgets('streams coming in between the others: the remote stays on its',
      (tester) async {
    final session = _session([_aio, _comet, _iptv]);
    await _open(tester, session,
        saved: {'vesper_archive_stream_list': '{"sort":"largest"}'});
    session.finish(_aio.key, _languageStreams(_aio));
    await _wait(tester);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_stream_(), '4K untagged');
    // Fifty bigger ones land over it.
    session.finish(_comet.key, [
      for (var i = 0; i < 50; i++)
        ArchiveStreamOption(
            source: _comet,
            stream: ArchiveStream(
                url: 'https://media.example/c/$i.mkv',
                name: '4K · Comet $i',
                sizeBytes: 90000000000 + i)),
    ]);
    await _wait(tester);
    expect(_stream_(), '4K untagged');
    final row = tester.getRect(find.ancestor(
        of: find.text('4K untagged'), matching: find.byType(TvMenuTile)));
    final view = tester.getRect(find.byType(ListView));
    expect(row.top, greaterThanOrEqualTo(view.top));
    expect(row.bottom, lessThanOrEqualTo(view.bottom));
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_stream_(), '4K Multi');
  });

  testWidgets('walking the list keeps a stream from starting by itself',
      (tester) async {
    final session = _session([_aio, _comet]);
    ArchiveStreamOption? picked;
    await _open(tester, session,
        picked: (o) => picked = o, autoSelect: (options) async => options.last);
    session.finish(_aio.key, _languageStreams(_aio));
    await _wait(tester);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    session.finish(_comet.key, [_stream(_comet, 0, '4K · Comet')]);
    await _wait(tester);
    expect(picked, isNull);
    expect(_stream_(), '4K Russian');
  });

  testWidgets('opening a menu keeps a stream from starting by itself',
      (tester) async {
    final session = _session([_aio, _comet]);
    ArchiveStreamOption? picked;
    var asked = 0;
    await _open(tester, session, picked: (o) => picked = o,
        autoSelect: (options) async {
      asked++;
      return options.first;
    });
    session.finish(_aio.key, _languageStreams(_aio));
    await _wait(tester);
    await tester.tap(find.byKey(const ValueKey('archive-stream-language')));
    await _wait(tester);
    session.finish(_comet.key, [_stream(_comet, 0, '4K · Comet')]);
    await _wait(tester);
    expect(asked, 0);
    expect(picked, isNull);
    expect(find.text('Any language'), findsOneWidget);
  });

  testWidgets('a phone: Language and Sort over the sources', (tester) async {
    final session = _session([_aio]);
    session.finish(_aio.key, _languageStreams(_aio));
    await _open(tester, session, size: const Size(360, 780));
    await tester.pumpAndSettle();
    await _capture(tester, 'media-hub-stream-phone');
    await tester.tap(find.byKey(const ValueKey('archive-stream-language')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deutsch'));
    await tester.pumpAndSettle();
    expect(_listedNames(tester), ['1080p German', '4K German']);
    expect(find.text('AIOStreams · Ready'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
