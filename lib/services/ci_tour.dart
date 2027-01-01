import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' show MaterialPageRoute;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/channel.dart';
import '../models/playlist_profile.dart';
import '../screens/desktop_multiview_screen.dart';
import '../screens/desktop_player_screen.dart';
import '../screens/movie_detail_screen.dart';
import '../screens/settings/add_playlist_screen.dart';
import '../utils/desktop_platform.dart';
import '../widgets/player_controls.dart';
import 'epg_service.dart';
import 'home_categories.dart';
import 'playlist_manager.dart';
import 'storage_service.dart';
import 'vesper_ai/vesper_ai.dart';

/// Apple TV UI tour, for the tvOS workflow only (built with
/// `--dart-define=VESPER_CI_TOUR=true`; [enabled] is a constant, so the
/// app itself never contains it). There is no Apple TV to test on: the
/// tour walks the real app on the simulator and logs `VesperTour: shot
/// <name>` at each stop, and `tools/tvos/sim_tour.sh` takes a screenshot
/// for each (owner, 2026-11-19: "We could skip and check the UI").
///
/// Sections open through Vesper's own `open` command (the same openers as
/// the remote); inside a screen the tour presses the remote's keys the way
/// the Siri Remote reaches Flutter (arrows, Enter = click, Menu = Back).
class CiTour {
  CiTour._();

  static const enabled = bool.fromEnvironment('VESPER_CI_TOUR');

  /// The App Store pictures instead of the UI check (store-shots.yml,
  /// owner, 2026-12-28: "I don't have an iPad"): only the demo playlist of
  /// vespertv.app/demo (open films, our own channel logos), Sports Trak
  /// hidden (team logos), and the screens a store page shows.
  static const store = bool.fromEnvironment('VESPER_STORE_SHOTS');

  /// The iPhone Duo's two screens instead (duo-shots.yml, tools/apple/duo;
  /// owner, 2026-12-30: "Can you check about iOS iPhone Duo"): the same
  /// demo playlist, each page closed, open and turned.
  static const duo = bool.fromEnvironment('VESPER_DUO_SHOTS');

  /// Only Multiview while the Duo is turned and folded (`build/duo-multiview`).
  static const duoMultiview = bool.fromEnvironment('VESPER_DUO_MULTIVIEW');

  /// A public free-to-air list (iptv-org), so the screens have channels
  /// and logos. Only on an empty install; updated without asking.
  static Future<void> seed(StorageService storage) async {
    if (!enabled || storage.getPlaylists().isNotEmpty) return;
    if (store || duo) return _seedStore(storage);
    await storage.setPlaylists([
      PlaylistProfile(
        id: 'ci-tour',
        name: 'iptv-org UK',
        mode: 'm3u',
        m3uUrl: 'https://iptv-org.github.io/iptv/countries/uk.m3u',
        sortOrder: 0,
        autoSync: true,
        createdAt: DateTime.now(),
      ),
    ]);
    _log('seeded the iptv-org UK playlist');
  }

  static const _demoId = 'vesper-demo';

  static Future<void> _seedStore(StorageService storage) async {
    await storage.setHideSportsTrak(!duo);
    // As the status bar writes it on an English iPhone / iPad.
    await storage.setTime24h(false);
    await storage.setMultiviewHideTips(true);
    await storage.setMultiviewQuad(true);
    // Movies / TV Shows open on the posters (the demo has no "new" dates).
    await storage.setHideWhatsNew(true);
    // Home: the demo's own rows. Today's games shows team logos even with
    // Sports Trak hidden, and Media Hub has nothing here.
    await storage.setHomeRows([
      '-games',
      'continue',
      'iptv_rows',
      'favourites',
      '-hub_continue',
      '-recent',
      '-new_movies',
      '-new_shows',
      '-collections',
      '-hub_rows',
    ]);
    await storage.setHomeCategories([
      for (final title in const [
        'Movies | Open Movies',
        'Movies | Silent Classics',
      ])
        HomeCategory(_demoId, 'vod', title).encoded,
    ]);
    await storage.setPlaylists([
      PlaylistProfile(
        id: _demoId,
        name: 'Vesper Demo',
        mode: 'm3u',
        m3uUrl: 'https://vespertv.app/demo/vesper-demo.m3u',
        epgUrl: 'https://vespertv.app/demo/guide.xml',
        sortOrder: 0,
        autoSync: true,
        createdAt: DateTime.now(),
      ),
    ]);
    _log('seeded the demo playlist');
  }

  static Future<void> run() async {
    if (!enabled) return;
    _log('waiting for the app');
    final deadline = DateTime.now().add(const Duration(minutes: 4));
    while (!await _open('tv')) {
      if (DateTime.now().isAfter(deadline)) {
        await _shot('never-ready');
        _log('done (the app never came up)');
        return;
      }
      await _wait(2);
    }
    if (store) return _runStore();
    if (duo) return _runDuo();
    await _wait(5);
    await _shot('tv');

    await _open('group', query: 'News');
    await _wait(4);
    await _shot('news-group');
    await _key('down');
    await _key('down');
    await _wait(1);
    await _shot('news-down');
    await _key('enter');
    await _wait(10);
    await _shot('preview');
    await _key('enter');
    await _wait(8);
    await _shot('full-screen');
    // The Android TV player's flow: a zap shows the live info bar alone,
    // OK the bar with star / Play-Pause / Channel schedule (Play / Pause
    // focused), Down the options row; Multiview is one of its tiles.
    await _key('down');
    await _wait(1);
    await _shot('zap-info-bar');
    await _key('up');
    await _wait(6);
    await _key('enter');
    await _wait(2);
    await _shot('full-screen-bar');
    await _key('down');
    await _wait(1);
    await _shot('options-row');
    for (var i = 0; i < 16 && _focusedLabel() != tr('Open in Multiview'); i++) {
      await _key('right');
    }
    await _wait(1);
    await _shot('options-multiview');
    // Android's Multiview: the "Before you start" tips first (OK closes
    // them), this channel on screen 1; Up from it = the header, Right to
    // Add screen, OK = screen 2 with the live guide open on the left.
    await _key('enter');
    await _wait(8);
    await _shot('multiview-tips');
    await _key('enter');
    await _wait(3);
    await _shot('multiview');
    await _key('up');
    await _wait(1);
    await _shot('multiview-header');
    for (var i = 0; i < 4 && _focusedText() != tr('Add screen'); i++) {
      await _key('right');
    }
    await _key('enter');
    await _wait(3);
    await _shot('multiview-picker');
    // Back: the guide closes (screen 2 goes again), then leaving Multiview
    // plays screen 1's channel in full screen again.
    await _back();
    await _wait(1);
    await _back();
    await _wait(1);
    await _back();
    await _wait(6);
    await _shot('back-from-multiview');
    await _back();
    await _wait(3);
    await _shot('back-to-guide');
    await _key('left');
    await _wait(2);
    await _shot('groups');

    await _open('movies');
    await _wait(4);
    await _shot('movies');

    await _open('sports');
    await _wait(12);
    await _shot('sports');
    await _key('down');
    await _wait(2);
    await _shot('sports-down');
    await _back();
    await _wait(3);

    await _open('settings');
    await _wait(4);
    await _shot('settings');
    await _key('down');
    await _key('enter');
    await _wait(3);
    await _shot('settings-page');
    await _key('enter');
    await _wait(2);
    await _shot('settings-choice');
    await _back();
    await _back();
    await _back();
    await _wait(3);

    await _open('search', query: 'news');
    await _wait(6);
    await _shot('search');
    await _back();
    await _wait(2);
    await _shot('end');
    _log('done');
  }

  /// The store pictures. Films come from archive.org and start slowly, so a
  /// playing screen is taken several times and the best one is picked.
  static Future<void> _runStore() async {
    final nav = _navigator();
    if (nav == null) {
      _log('done (no navigator)');
      return;
    }
    final playlist = nav.context.read<PlaylistManager>();
    // The guide loads after the lists.
    await _wait(45);
    final live = playlist.visibleChannels(category: 'tv');
    _log('${live.length} channels: ${live.map((c) => c.name).join(', ')}');
    // Favourites first: Home's row, and the TV tab opens on them.
    for (final c in live) {
      await playlist.toggleFavorite(c);
    }
    if (!nav.mounted) return;
    final epg = nav.context.read<EpgService>();
    await _open('group', query: 'Vesper Demo');
    await _wait(6);
    // On a programme whose description suits a 4+ page (the demo guide's
    // hours rotate through the films).
    for (final c in live.take(4)) {
      final title = epg.getCurrentProgram(c.epgId)?.title ?? '';
      _log('on now: ${c.name}: $title');
      if (!_notOnAStorePage.any(title.startsWith)) break;
      await _key('down');
      await _wait(1);
    }
    await _wait(2);
    await _shot('guide');
    // OK plays it in the preview box.
    await _key('enter');
    for (final at in const ['a', 'b']) {
      await _wait(14);
      await _shot('guide-playing-$at');
    }

    if (!nav.mounted) return;
    final screen = MediaQuery.sizeOf(nav.context);
    final phone = !isAppleTv && screen.shortestSide < 600;
    for (final (tab, name) in const [
      ('movies', 'movies'),
      ('series', 'shows'),
    ]) {
      await _open(tab);
      await _wait(4);
      if (phone) {
        // A phone opens on the categories.
        await _tapText('All');
      }
      await _wait(8);
      await _shot(name);
      if (phone) continue;
      // Into the posters: the focused one shows its artwork on top.
      for (var i = 0; i < 5; i++) {
        await _key('right');
        await _wait(1);
        final on = FocusManager.instance.primaryFocus?.debugLabel ?? '';
        if (on.startsWith('row-')) break;
      }
      await _wait(5);
      await _shot('$name-poster');
    }

    // Movies live in the catalog database, not in the channel lists.
    // The bright one: other demo films show weapons (a 4+ page).
    for (final (title, name) in const [('Big Buck Bunny', 'bunny')]) {
      final film =
          (await playlist.searchVisibleVod(title, const [_demoId])).firstOrNull;
      _log('film "$title": ${film?.name}');
      if (film == null) continue;
      unawaited(nav.push(MaterialPageRoute<void>(
          builder: (_) => MovieDetailScreen(channel: film))));
      await _wait(10);
      await _shot('film-$name');
      nav.pop();
      await _wait(2);
      unawaited(nav.push(MaterialPageRoute<void>(
          builder: (_) => DesktopPlayerScreen(channel: film))));
      await _wait(20);
      for (final at in const ['a', 'b', 'c']) {
        await _wait(14);
        await _shot('player-$name-$at');
        await _showBars();
        await _wait(1);
        await _shot('player-$name-$at-bar');
      }
      nav.pop();
      await _wait(3);
    }

    // Not Vesper Kids: its HLS test stream doesn't open in a simulator.
    final four = [
      for (final name in const [
        'Vesper One',
        'Vesper Cinema',
        'Vesper Dreams',
        'Vesper Shorts',
      ])
        if (_named(live, name) case final c?) c,
    ];
    if (four.length > 1) {
      // Four screens side by side: a phone lies on its side for them.
      if (phone) {
        await SystemChrome.setPreferredOrientations(
            const [DeviceOrientation.landscapeRight]);
        await _wait(3);
      }
      unawaited(nav.push(MaterialPageRoute<void>(
          builder: (_) => DesktopMultiviewScreen(initialChannels: four))));
      for (final at in const ['a', 'b', 'c']) {
        await _wait(20);
        await _shot('multiview-$at');
      }
      nav.pop();
      await _wait(3);
    }

    if (phone) {
      await SystemChrome.setPreferredOrientations(
          const [DeviceOrientation.portraitUp]);
      await _wait(3);
    }

    // Last: the films just played are in Continue Watching.
    await _open('home');
    await _wait(12);
    await _shot('home');
    if (!phone) {
      await _key('down');
      await _wait(5);
      await _shot('home-card');
    }
    _log('done');
  }

  static Future<void> _runDuo() async {
    final nav = _navigator();
    if (nav == null) {
      _log('done (no navigator)');
      return;
    }
    final playlist = nav.context.read<PlaylistManager>();
    await _wait(30);
    final live = playlist.visibleChannels(category: 'tv');
    for (final c in live) {
      await playlist.toggleFavorite(c);
    }
    final film =
        (await playlist.searchVisibleVod('Big Buck Bunny', const [_demoId]))
            .firstOrNull;
    _log('${live.length} channels, film: ${film?.name}');

    if (duoMultiview) {
      await _duoMultiview(nav, live.take(4).toList());
      _log('done');
      return;
    }
    for (final (pose, name) in const [
      ('open portrait', 'open'),
      ('open landscape', 'turned'),
    ]) {
      await _pose(pose);
      await _duoPages(nav, name, live, film);
    }

    // The same page while it opens and closes: the guide, then a film.
    await _pose('closed portrait');
    await _open('group', query: 'Vesper Demo');
    await _wait(4);
    for (final (pose, name) in const [
      ('closed portrait', '1-closed'),
      ('open portrait', '2-open'),
      ('half portrait', '3-half'),
      ('closed portrait', '4-closed'),
    ]) {
      await _pose(pose);
      await _shot('guide-$name');
    }
    if (film != null) {
      unawaited(nav.push(MaterialPageRoute<void>(
          builder: (_) => DesktopPlayerScreen(channel: film))));
      await _wait(25);
      for (final (pose, name) in const [
        ('closed', '1-closed'),
        ('open', '2-open'),
        ('half', '3-half'),
        ('open portrait', '4-open-upright'),
        ('open landscape', '5-open-turned'),
        ('closed portrait', '6-closed'),
      ]) {
        await _pose(pose);
        await _shot('film-$name');
        await _showBars();
        await _wait(1);
        await _shot('film-$name-bars');
        // The bars go by themselves.
        await _wait(6);
      }
      nav.pop();
      await _wait(3);
    }
    await _duoPages(nav, 'closed', live, film);
    await _shot('end');
    _log('done');
  }

  static Future<void> _duoPages(NavigatorState nav, String pose,
      List<Channel> live, Channel? film) async {
    await _open('group', query: 'Vesper Demo');
    await _wait(5);
    if (live.isNotEmpty) await _tapText(live.first.name);
    await _wait(12);
    await _shot('$pose-guide');
    await _open('home');
    await _wait(6);
    await _shot('$pose-home');
    await _open('movies');
    await _wait(4);
    await _shot('$pose-movies');
    if (await _tapText('All')) {
      await _wait(6);
      await _shot('$pose-movies-all');
    }
    if (film != null) {
      unawaited(nav.push(MaterialPageRoute<void>(
          builder: (_) => MovieDetailScreen(channel: film))));
      await _wait(7);
      await _shot('$pose-film-page');
      nav.pop();
      await _wait(2);
    }
    for (final (section, wait) in const [
      ('hub', 5),
      ('sports', 12),
      ('settings', 5),
    ]) {
      await _open(section);
      await _wait(wait);
      await _shot('$pose-$section');
      await _back();
      await _wait(2);
    }
    unawaited(nav.push(
        MaterialPageRoute<void>(builder: (_) => const AddPlaylistScreen())));
    await _wait(4);
    await _shot('$pose-add-playlist');
    nav.pop();
    await _wait(2);
    if (live.length > 1) {
      unawaited(nav.push(MaterialPageRoute<void>(
          builder: (_) =>
              DesktopMultiviewScreen(initialChannels: live.take(4).toList()))));
      await _wait(20);
      await _shot('$pose-multiview');
      nav.pop();
      await _wait(3);
    }
  }

  /// Four channels in Multiview: two in sight while the phone is upright,
  /// the others open or play on when it is turned.
  static Future<void> _duoMultiview(
      NavigatorState nav, List<Channel> four) async {
    await _pose('open landscape');
    unawaited(nav.push(MaterialPageRoute<void>(
        builder: (_) => DesktopMultiviewScreen(initialChannels: four))));
    await _wait(20);
    await _shot('multiview-1-upright');
    for (final (pose, name) in const [
      ('open portrait', '2-wide'),
      ('open landscape', '3-upright'),
      ('open portrait', '4-wide'),
      ('closed portrait', '5-closed'),
      ('closed landscape', '6-closed-turned'),
    ]) {
      await _pose(pose);
      await _wait(12);
      await _shot('multiview-$name');
    }
    nav.pop();
    await _wait(3);
  }

  /// Asks duo_pose.m (tools/apple/duo) to open, close or turn the
  /// simulated Duo, waits until it has, and writes the sizes Flutter gets.
  static Future<void> _pose(String pose) async {
    const dir = '/tmp/vesper-duo';
    try {
      final ask = File('$dir/pose');
      await (await File('$dir/pose.new').writeAsString(pose, flush: true))
          .rename(ask.path);
      for (var i = 0; i < 80 && await ask.exists(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      if (await ask.exists()) {
        await ask.delete();
        _log('pose $pose: nobody did it');
      }
    } catch (e) {
      _log('pose $pose: $e');
    }
    await _wait(3);
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    // A turn reaches the app a few seconds after the fold (up to 10 more).
    var size = view.physicalSize;
    for (var same = 0, i = 0; same < 3 && i < 10; i++) {
      await _wait(1);
      same = view.physicalSize == size ? same + 1 : 0;
      size = view.physicalSize;
    }
    final media = MediaQueryData.fromView(view);
    final p = media.padding;
    _log('size $pose: ${media.size.width.toStringAsFixed(1)} x '
        '${media.size.height.toStringAsFixed(1)} at ${view.devicePixelRatio}, '
        'safe area left ${p.left} top ${p.top} right ${p.right} '
        'bottom ${p.bottom}, features ${media.displayFeatures.length}');
  }

  /// Demo programmes left out of the pictures: their descriptions mention
  /// suicide or murder, and the app is rated 4+.
  static const _notOnAStorePage = [
    'Cosmos Laundromat',
    'The Cabinet',
    'Nosferatu',
  ];

  static Channel? _named(List<Channel> list, String name) =>
      list.where((c) => c.name.startsWith(name)).firstOrNull;

  /// The app's own navigator (the first one with the services above it).
  static NavigatorState? _navigator() {
    NavigatorState? found;
    void visit(Element e) {
      if (found != null) return;
      if (e is StatefulElement && e.state is NavigatorState) {
        found = e.state as NavigatorState;
        return;
      }
      e.visitChildren(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(visit);
    return found;
  }

  /// The player's controls: OK on Apple TV, a tap on a touch screen.
  static Future<void> _showBars() async {
    if (isAppleTv) return _key('enter');
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final size = view.physicalSize / view.devicePixelRatio;
    final at = Offset(size.width / 2, size.height * 0.3);
    await _tapAt(at);
    // A single tap waits for a second one (double tap) before it counts.
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }

  static Future<bool> _open(String section, {String? query}) async {
    final box = VesperAi.instance.toolbox;
    if (box == null) return false;
    final r = await box.call('open', {
      'section': section,
      if (query != null) 'query': query,
    });
    _log('open $section${query == null ? '' : ' "$query"'}: $r');
    return r['error'] == null;
  }

  static Future<void> _shot(String name) async {
    _log('shot $name');
    if (store || duo) return _handOver(name);
    // sim_tour.sh takes the screenshot when it reads that line.
    await _wait(2);
  }

  /// store_shots.sh takes the picture and removes the file: the tour waits
  /// for that (two simulators on one Mac were a screen or two late). The
  /// script reads where it is from the log: a simulator's folders are the
  /// Mac's own, and Dart has no environment variables on iOS / tvOS.
  static Future<void> _handOver(String name) async {
    final want = File('${Directory.systemTemp.path}/vesper-want');
    try {
      await want.writeAsString(name, flush: true);
      _log('hand-over ${want.absolute.path}');
      for (var i = 0; i < (duo ? 960 : 240) && await want.exists(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } catch (e) {
      _log('no hand-over: $e');
      await _wait(8);
    }
  }

  /// A tap on the first shown text [label] (a phone's category list).
  static Future<bool> _tapText(String label) async {
    RenderBox? box;
    void visit(Element e) {
      if (box != null) return;
      final widget = e.widget;
      if (widget is Offstage && widget.offstage) return;
      if (widget is Text && widget.data == label) {
        final found = e.findRenderObject();
        if (found is RenderBox && found.hasSize) box = found;
        return;
      }
      e.visitChildren(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(visit);
    final target = box;
    _log('tap "$label": ${target == null ? 'not shown' : 'ok'}');
    if (target == null) return false;
    await _tapAt(target.localToGlobal(target.size.center(Offset.zero)));
    return true;
  }

  static Future<void> _tapAt(Offset at) async {
    final binding = GestureBinding.instance;
    binding.handlePointerEvent(PointerDownEvent(pointer: 900, position: at));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    binding.handlePointerEvent(PointerUpEvent(pointer: 900, position: at));
  }

  /// HID usages the Apple TV keyboard path sends (iOS raw key messages).
  static const _keys = {
    'up': 0x52,
    'down': 0x51,
    'left': 0x50,
    'right': 0x4f,
    'enter': 0x28,
  };

  static Future<void> _key(String name) async {
    for (final type in const ['keydown', 'keyup']) {
      final data = SystemChannels.keyEvent.codec.encodeMessage({
        'type': type,
        'keymap': 'ios',
        'keyCode': _keys[name],
        'characters': '',
        'charactersIgnoringModifiers': '',
        'modifiers': 0,
      });
      final handled = Completer<void>();
      ui.channelBuffers.push(SystemChannels.keyEvent.name, data, (_) {
        if (!handled.isCompleted) handled.complete();
      });
      await handled.future
          .timeout(const Duration(seconds: 2), onTimeout: () {});
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    await WidgetsBinding.instance.endOfFrame;
    final focus = FocusManager.instance.primaryFocus;
    _log('key $name -> '
        '${_focusedLabel() ?? focus?.debugLabel ?? focus?.context?.widget}');
  }

  /// The text of the focused button (a header's TextButton.icon), if any.
  static String? _focusedText() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return null;
    String? text;
    void visit(Element e) {
      if (text != null) return;
      final w = e.widget;
      if (w is Text) {
        text = w.data;
        return;
      }
      e.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    return text;
  }

  /// The options row tile that has focus (its label), if one has.
  static String? _focusedLabel() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<LabeledIconButton>()
      ?.label;

  /// The Siri Remote's Menu: the engine's popRoute.
  static Future<void> _back() async {
    final data =
        const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute'));
    final done = Completer<void>();
    ui.channelBuffers.push(SystemChannels.navigation.name, data, (_) {
      if (!done.isCompleted) done.complete();
    });
    await done.future.timeout(const Duration(seconds: 2), onTimeout: () {});
    _log('back');
  }

  static Future<void> _wait(int seconds) =>
      Future<void>.delayed(Duration(seconds: seconds));

  static void _log(String message) => debugPrint('VesperTour: $message');
}
