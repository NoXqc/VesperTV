// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/music/music_catalog.dart';
import 'package:nox_iptv/services/music/music_downloads.dart';
import 'package:nox_iptv/services/music/music_engine.dart';
import 'package:nox_iptv/services/music/music_models.dart';
import 'package:nox_iptv/services/music/music_player.dart';
import 'package:nox_iptv/services/music/ytm_client.dart';
import 'package:nox_iptv/services/youtube_streams.dart';

MusicTrack song(String id, {String? art, int? seconds = 200}) => MusicTrack(
    videoId: id,
    title: 'Song $id',
    artists: const [MusicArtistRef('Artist', 'UCartist')],
    duration: seconds == null ? null : Duration(seconds: seconds),
    thumbnail: art);

String cover(String name) => 'https://lh3.example/$name=w226-h226-l90-rj';

/// The phone: a real folder, a network the test turns on and off.
class FakePhone implements MusicDownloadPort {
  FakePhone(this.dir);

  final Directory dir;
  MusicNetwork? net = (online: true, wifi: true);
  int room = 50 * 1000 * 1000 * 1000;
  int size = 4000;
  final saved = <String>[];
  final shown = <String>[];
  int hidden = 0, cancelled = 0;

  /// What the next saves answer, by song name; null = the song comes.
  final errors = <String, List<String?>>{};

  /// Set: a save waits here until the test lets it go (or it is cancelled).
  Completer<void>? gate;
  void Function(MusicNetwork now)? _onNetwork;
  void Function()? stop;

  void go(MusicNetwork now) {
    net = now;
    _onNetwork?.call(now);
  }

  @override
  void listen(
      {required void Function(MusicNetwork now) onNetwork,
      required void Function() onStop}) {
    _onNetwork = onNetwork;
    stop = onStop;
  }

  @override
  Future<String> folder() async {
    await Directory('${dir.path}/covers').create(recursive: true);
    return dir.path.replaceAll(r'\', '/');
  }

  @override
  Future<int> free() async => room;

  @override
  Future<MusicNetwork?> network() async => net;

  @override
  Future<int> save(
      {required String name, required Uri playlist, String? art}) async {
    saved.add(name);
    final before = cancelled;
    await gate?.future;
    if (cancelled != before) throw const MusicSaveFailed('cancelled');
    final list = errors[name];
    final error = list == null || list.isEmpty ? null : list.removeAt(0);
    if (error != null) throw MusicSaveFailed(error);
    await File('${dir.path}/$name.aac').writeAsBytes(List.filled(size, 1));
    await File('${dir.path}/$name.m3u8').writeAsString('#EXTM3U');
    if (art != null) {
      await File('${dir.path}/covers/${MusicSongFiles.coverName(art)}')
          .writeAsBytes(List.filled(100, 2));
    }
    return size;
  }

  @override
  Future<void> cancel() async {
    cancelled++;
    final waiting = gate;
    gate = null;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
  }

  @override
  Future<void> show(
          {required String title,
          required String text,
          required int done,
          required int total}) async =>
      shown.add('$text $done $total');

  @override
  Future<void> hide() async => hidden++;

  Set<String> get files => {
        for (final f in dir.listSync(recursive: true))
          if (f is File) f.path.replaceAll(r'\', '/').split('/').last
      };
}

void main() {
  late Directory dir;
  late FakePhone phone;
  late MusicDownloads downloads;
  var viewer = 'main';
  var now = DateTime(2026, 12, 25, 20);
  final notices = <String>[];
  final forgotten = <String>[];
  var refused = false;

  /// Songs the service has no sound for.
  final silent = <String>{};

  MusicDownloads make() => MusicDownloads(
        port: phone,
        resolve: (id) async => refused || silent.contains(id)
            ? null
            : MusicAudioStream(
                playlist: Uri.parse('https://a.example/$id.m3u8'),
                saverPlaylist: Uri.parse('https://a.example/$id-small.m3u8'),
                until: now.add(const Duration(hours: 6)),
                gainDb: -3,
                duration: const Duration(seconds: 215)),
        forget: forgotten.add,
        refused: () => refused,
        saver: () => false,
        viewer: () => viewer,
        now: () => now,
        rest: Duration.zero,
      );

  Future<void> settle() async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await downloads.debugSettled();
  }

  Future<MusicDownloads> restart() async {
    await settle();
    downloads.dispose();
    downloads = make();
    await downloads.load();
    return downloads;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vmusik_songs');
    phone = FakePhone(dir);
    viewer = 'main';
    now = DateTime(2026, 12, 25, 20);
    refused = false;
    silent.clear();
    notices.clear();
    forgotten.clear();
    MusicPlayer.notice = notices.add;
    downloads = make();
    await downloads.load();
  });

  tearDown(() async {
    await settle();
    downloads.dispose();
    MusicPlayer.notice = null;
    MusicPlayer.saved = null;
    MusicDownloads.instance = null;
    await dir.delete(recursive: true);
  });

  test('file names are the ones MusicDownloads.kt makes', () {
    expect(MusicSongFiles.songName('aB_-9'), '61425f2d39');
    expect(MusicSongFiles.songName('ab_-9'),
        isNot(MusicSongFiles.songName('aB_-9')));
    // The same address and answer are in MusicDownloadsTest.kt.
    const at = 'https://lh3.googleusercontent.com/abc-DEF';
    expect(MusicSongFiles.coverName('$at=w226-h226-l90-rj'),
        'e6046fceddbbc27bc1a522df38d342c4.jpg');
    expect(MusicSongFiles.coverName('$at=w544-h544-l90-rj'),
        MusicSongFiles.coverName('$at=w226-h226-l90-rj'));
  });

  test('songs come one at a time and play from the phone', () async {
    final asked = await downloads
        .keep([song('a', art: cover('x'), seconds: null), song('b')]);
    expect(asked, 2);
    expect(downloads.stateOf('b'), MusicKeepState.waiting);
    expect(await downloads.audio('a'), isNull);
    await settle();
    expect(phone.saved, [
      MusicSongFiles.songName('a'),
      MusicSongFiles.songName('b'),
    ]);
    expect(phone.shown, ['Song a · 1 / 2 0 2', 'Song b · 2 / 2 1 2']);
    expect(phone.hidden, 1);
    expect(notices, ['2 songs downloaded.']);
    expect(downloads.stateOf('a'), MusicKeepState.kept);
    expect(downloads.usedBytes, 8100);

    final audio = (await downloads.audio('a'))!;
    expect(audio.playlist.isScheme('file'), isTrue);
    expect(audio.playlist.path, endsWith('/61.m3u8'));
    expect(audio.gainDb, -3);
    expect(audio.playlistFor(saver: true), audio.playlist);
    // The length the list didn't say.
    expect(downloads.tracks.firstWhere((t) => t.videoId == 'a').duration,
        const Duration(seconds: 215));
    expect(downloads.coverOf('https://lh3.example/x=w60-h60-l90-rj'), isNotNull);
    expect(downloads.coverOf(cover('y')), isNull);

    // Asked again: nothing to do.
    expect(await downloads.keep([song('a')]), 0);
  });

  test('a restart keeps the songs and carries on with the rest', () async {
    await downloads.keep([song('a', art: cover('x'))]);
    await settle();
    phone.gate = Completer();
    await downloads.keep([song('b'), song('c')]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // The app is closed in the middle of b.
    downloads.dispose();
    await File('${dir.path}/62.part').writeAsString('half');
    phone.gate!.complete();
    phone.gate = null;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    downloads = make();
    await downloads.load();
    expect(downloads.has('a'), isTrue);
    await settle();
    expect(downloads.tracks.map((t) => t.videoId).toSet(), {'a', 'b', 'c'});
    expect(phone.files, isNot(contains('62.part')));
    expect(phone.files, contains('61.aac'));
  });

  test('a song whose file is gone is not offered', () async {
    await downloads.keep([song('a'), song('b')]);
    await settle();
    await File('${dir.path}/61.aac').delete();
    await restart();
    expect(downloads.has('a'), isFalse);
    expect(downloads.has('b'), isTrue);
    expect(phone.files, {'62.aac', '62.m3u8', 'index.json'});
  });

  test('the newest press first, an album in its own order', () async {
    await downloads.keep([for (final id in 'abc'.split('')) song(id)]);
    await settle();
    now = now.add(const Duration(minutes: 1));
    await downloads.keep([song('d'), song('e')]);
    await settle();
    List<String> order() => [for (final t in downloads.tracks) t.videoId];
    expect(order(), ['d', 'e', 'a', 'b', 'c']);
    await restart();
    expect(order(), ['d', 'e', 'a', 'b', 'c']);
  });

  group('waiting', () {
    test('for Wi-Fi, unless mobile data is allowed', () async {
      phone.net = (online: true, wifi: false);
      await downloads.keep([song('a')]);
      await settle();
      expect(downloads.wait, MusicKeepWait.wifi);
      expect(await downloads.whyNotNow(), MusicKeepWait.wifi);
      expect(phone.saved, isEmpty);
      expect(phone.shown, isEmpty);
      downloads.setWifiOnly(false);
      await settle();
      expect(downloads.has('a'), isTrue);
      await restart();
      expect(downloads.wifiOnly, isFalse);
    });

    test('off the Wi-Fi in the middle of a song: it comes again', () async {
      phone.gate = Completer();
      await downloads.keep([song('a')]);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(downloads.stateOf('a'), MusicKeepState.loading);
      phone.go((online: true, wifi: false));
      await settle();
      expect(downloads.wait, MusicKeepWait.wifi);
      expect(downloads.has('a'), isFalse);
      phone.go((online: true, wifi: true));
      await settle();
      expect(downloads.has('a'), isTrue);
      expect(phone.saved, ['61', '61']);
    });

    test('for the internet', () async {
      phone.net = (online: false, wifi: false);
      await downloads.keep([song('a')]);
      await settle();
      expect(downloads.wait, MusicKeepWait.offline);
      phone.go((online: true, wifi: true));
      await settle();
      expect(downloads.has('a'), isTrue);
    });

    test('a Wi-Fi without internet is no fault of the song', () async {
      phone.net = (online: false, wifi: true);
      phone.errors['61'] = ['network'];
      await downloads.keep([song('a')]);
      await settle();
      expect(downloads.wait, MusicKeepWait.offline);
      expect(phone.saved, ['61']);
      phone.go((online: false, wifi: true));
      await settle();
      expect(phone.saved, ['61']);
      phone.go((online: true, wifi: true));
      await settle();
      expect(downloads.has('a'), isTrue);
    });

    test('for room', () async {
      phone.size = 498 * 1000 * 1000 ~/ 1000;
      downloads.setLimitMb(500);
      phone.room = 100 * 1000 * 1000;
      await downloads.keep([song('a')]);
      await settle();
      expect(downloads.wait, MusicKeepWait.space);
      phone.room = 50 * 1000 * 1000 * 1000;
      // 9 hours of sound: more than the 500 MB.
      await downloads.removeAll();
      await downloads.keep([song('long', seconds: 9 * 3600)]);
      await settle();
      expect(downloads.wait, MusicKeepWait.full);
      downloads.setLimitMb(0);
      await settle();
      expect(downloads.has('long'), isTrue);
    });

    test('while the service refuses: later, nothing is lost', () async {
      refused = true;
      await downloads.keep([song('a'), song('b')]);
      await settle();
      expect(downloads.wait, MusicKeepWait.refused);
      expect(downloads.waiting, 2);
      expect(downloads.retryAt, now.add(const Duration(minutes: 10)));
      refused = false;
      phone.go((online: true, wifi: true));
      await settle();
      expect(downloads.waiting, 2);
      now = now.add(const Duration(minutes: 11));
      phone.go((online: true, wifi: true));
      await settle();
      expect(downloads.songs.length, 2);
    });
  });

  test('a failing song is tried twice, at the end; the others come', () async {
    phone.errors['61'] = ['http', 'http'];
    silent.add('c');
    await downloads.keep([song('a'), song('b'), song('c'), song('d')]);
    await settle();
    expect(phone.saved, ['61', '62', '64', '61']);
    expect(downloads.tracks.map((t) => t.videoId).toSet(), {'b', 'd'});
    expect(downloads.waiting, 0);
    expect(forgotten, ['a', 'c', 'a', 'c']);
    expect(notices,
        ["2 songs downloaded. 2 songs couldn't be downloaded."]);
  });

  test('three failures in a row: a break', () async {
    silent.addAll(['a', 'b', 'c', 'd']);
    await downloads
        .keep([for (final id in 'abcd'.split('')) song(id)]);
    await settle();
    expect(downloads.wait, MusicKeepWait.refused);
    expect(downloads.waiting, 4);
    expect(forgotten.length, 3);
  });

  test('a song that is no plain list is given up at once', () async {
    phone.errors['61'] = ['unsupported'];
    await downloads.keep([song('a')]);
    await settle();
    expect(phone.saved, ['61']);
    expect(downloads.waiting, 0);
    expect(notices, ["1 song couldn't be downloaded."]);
  });

  test('Stop waits for Resume, also over a restart', () async {
    phone.gate = Completer();
    await downloads.keep([song('a'), song('b')]);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    phone.stop!();
    await settle();
    expect(downloads.paused, isTrue);
    expect(downloads.wait, isNull);
    expect(downloads.waiting, 2);
    await restart();
    await settle();
    expect(downloads.paused, isTrue);
    expect(phone.saved, ['61']);
    downloads.resume();
    await settle();
    expect(downloads.songs.length, 2);
    expect(downloads.paused, isFalse);
  });

  group('albums and playlists', () {
    MusicKeptList list(String id, List<String> songs) => MusicKeptList(
        id: id,
        title: 'List $id',
        songs: songs,
        page: MusicCollection(
            id: id, kind: MusicCollectionKind.album, title: 'List $id'));

    test('an album goes with the songs nothing else keeps', () async {
      final a = song('a', art: cover('x')), b = song('b', art: cover('x'));
      final c = song('c', art: cover('z'));
      await downloads.keep([a, b, c], list: list('L1', ['a', 'b', 'c']));
      await downloads.keep([b], list: list('L2', ['b']));
      await downloads.keep([c]);
      await settle();
      expect(downloads.lists.map((l) => l.id), ['L2', 'L1']);
      expect(downloads.progressOf(['a', 'b', 'q']), (kept: 2, waiting: 0));
      await restart();
      final l1 = downloads.listOf('L1')!;
      expect(l1.page!.kind, MusicCollectionKind.album);
      expect(downloads.tracksOf(l1).map((t) => t.videoId), ['a', 'b', 'c']);

      await downloads.removeList('L1');
      await settle();
      // b is L2's too, c was picked by itself.
      expect(downloads.tracks.map((t) => t.videoId).toSet(), {'b', 'c'});
      expect(phone.files, isNot(contains('61.aac')));
      // Shared with b.
      expect(downloads.coverOf(cover('x')), isNotNull);
      await downloads.removeList('L2');
      expect(downloads.coverOf(cover('x')), isNull);
      expect(downloads.has('c'), isTrue);
    });

    test('Stop on an album leaves what is here and the other songs', () async {
      await downloads.keep([song('a')], list: list('L1', ['a', 'b']));
      await settle();
      downloads.setWifiOnly(true);
      phone.go((online: true, wifi: false));
      await downloads.keep([song('a'), song('b')], list: list('L1', ['a', 'b']));
      await downloads.keep([song('z')], list: list('L2', ['z']));
      downloads.stopList('L1');
      await settle();
      expect(downloads.waiting, 1);
      expect(downloads.has('a'), isTrue);
      downloads.stopList('L2');
      expect(downloads.waiting, 0);
      expect(downloads.listOf('L1'), isNotNull);
      expect(downloads.listOf('L2'), isNull);
    });

    test('removed while it comes: nothing stays', () async {
      phone.gate = Completer();
      await downloads.keep([song('a')], list: list('L1', ['a']));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await downloads.removeList('L1');
      await settle();
      expect(downloads.count, 0);
      expect(phone.files, {'index.json'});
    });
  });

  test('each profile has its own; a song two keep is there once', () async {
    await downloads.keep([song('a'), song('b')]);
    await settle();
    viewer = 'kid';
    expect(downloads.songs, isEmpty);
    expect(downloads.stateOf('a'), MusicKeepState.none);
    // Already on the phone: at once, nothing downloaded again.
    expect(await downloads.keep([song('a')]), 0);
    expect(downloads.stateOf('a'), MusicKeepState.kept);
    expect(phone.saved.length, 2);
    viewer = 'main';
    await downloads.removeSong('a');
    expect(downloads.stateOf('a'), MusicKeepState.none);
    expect(phone.files, contains('61.aac'));
    await downloads.removeViewer('kid');
    expect(phone.files, isNot(contains('61.aac')));
    expect(downloads.songs.length, 1);
    await downloads.removeAll();
    expect(phone.files.where((f) => f.endsWith('.aac')), isEmpty);
    expect(downloads.usedBytes, 0);
  });

  test("the car's Dart plays them and changes nothing", () async {
    await downloads.keep([song('a')]);
    phone.net = (online: true, wifi: false);
    await downloads.keep([song('b')]);
    await settle();
    final before = await File('${dir.path}/index.json').readAsString();
    phone.net = (online: true, wifi: true);
    final car = make();
    await car.load(readOnly: true);
    expect(await car.audio('a'), isNotNull);
    expect(await car.keep([song('c')]), 0);
    await car.removeAll();
    await car.debugSettled();
    expect(await File('${dir.path}/index.json').readAsString(), before);
    expect(phone.files, contains('61.aac'));
    expect(phone.saved, ['61']);
    car.dispose();
  });

  test('a damaged list starts over, one that cannot be read is left', () async {
    await downloads.keep([song('a')]);
    await settle();
    await File('${dir.path}/index.json').writeAsString('{"songs":[');
    await restart();
    expect(downloads.count, 0);
    expect(phone.files.where((f) => f.endsWith('.aac')), isEmpty);
    await downloads.keep([song('b')]);
    await settle();
    expect(downloads.count, 1);
  });

  test('a kept copy that does not play is streamed', () async {
    MusicDownloads.instance = downloads;
    await downloads.keep([song('a')]);
    await settle();
    expect((await resolveMusicAudio('a'))!.playlist.isScheme('file'), isTrue);
    forgetMusicAudio('a');
    expect(downloads.has('a'), isFalse);
    expect(await downloads.audio('a'), isNull);
    // Still the listener's.
    expect(downloads.stateOf('a'), MusicKeepState.kept);
  });

  test('nothing of it leaves the phone: no link to the sound is saved',
      () async {
    await downloads.keep([song('a', art: cover('x'))]);
    await settle();
    final saved = jsonDecode(await File('${dir.path}/index.json').readAsString());
    expect(jsonEncode(saved), isNot(contains('a.example')));
  });

  group('the player without internet', () {
    late _Engine engine;
    late MusicPlayer player;

    setUp(() async {
      await downloads.keep([song('k1'), song('k2'), song('k3')]);
      await settle();
      notices.clear();
      MusicPlayer.saved = downloads;
      engine = _Engine();
      player = MusicPlayer(
          engine: () => engine,
          ytm: _NoAnswer(),
          library: () => null,
          storage: () => null);
      player.autoplay = true;
    });

    Future<void> turn() => Future<void>.delayed(const Duration(milliseconds: 5));

    test('goes to the next kept song of the queue', () async {
      await player.playList(
          [song('s1'), song('s2'), song('k2'), song('s3')]);
      phone.net = (online: false, wifi: false);
      engine.emit('error', error: 'no network');
      await turn();
      expect(player.current!.videoId, 'k2');
      expect(engine.calls, contains('skipTo 2'));
      expect(engine.calls, isNot(contains('retry')));
      expect(notices, ['No internet: playing your downloaded songs.']);
    });

    test('then carries on with the others that are kept', () async {
      phone.net = (online: false, wifi: false);
      await player.playSong(song('s1'));
      await turn();
      engine.emit('error', error: 'no network');
      await turn();
      expect(player.queue.length, 4);
      expect(player.current!.videoId, startsWith('k'));
      // Said once.
      engine.emit('playing');
      expect(notices, ['No internet: playing your downloaded songs.']);
    });

    test('a failure named after a kept song that ends is the next one\'s',
        () async {
      await player.playList([song('k1'), song('s2'), song('k3')]);
      phone.net = (online: false, wifi: false);
      engine.emit('error',
          position: const Duration(seconds: 199), error: 'no network');
      await turn();
      expect(player.current!.videoId, 'k3');
      expect(downloads.has('k1'), isTrue);
    });

    test('three songs in a row that fail: the kept ones, not a pause',
        () async {
      // Android still says online (a tunnel).
      await player.playList([
        for (final id in ['s1', 's2', 's3', 's4', 'k1']) song(id)
      ]);
      for (var i = 0; i < 3; i++) {
        engine.emit('error', error: 'timeout');
        await turn();
        engine.emit('error', error: 'timeout');
        await turn();
      }
      expect(player.current!.videoId, 'k1');
      expect(engine.calls, isNot(contains('pause')));
    });

    test('with internet nothing changes', () async {
      await player.playList([song('s1'), song('k2')]);
      engine.emit('error', error: 'x');
      await turn();
      expect(engine.calls.last, 'retry');
      expect(notices, isEmpty);
    });
  });
}

class _NoAnswer extends YtmClient {
  @override
  Future<MusicRadio> radio(String videoId,
          {String? playlistId, String? params}) async =>
      throw const MusicUnavailable('offline');
}

class _Engine implements MusicEngine {
  final calls = <String>[];
  final _events = StreamController<MusicEngineEvent>.broadcast(sync: true);
  var songs = <MusicTrack>[];
  var index = -1;

  void emit(String kind, {Duration position = Duration.zero, String? error}) =>
      _events.add(MusicEngineEvent(
          kind: kind,
          index: index,
          id: songs[index].videoId,
          playing: error == null,
          playWhenReady: true,
          position: position,
          duration: const Duration(seconds: 200),
          error: error));

  @override
  Stream<MusicEngineEvent> get events => _events.stream;

  @override
  Future<void> setQueue(List<MusicTrack> s, int i,
      {Duration position = Duration.zero, bool play = true}) async {
    songs = List.of(s);
    index = i;
  }

  @override
  Future<void> insert(int i, List<MusicTrack> s) async {
    songs.insertAll(i, s);
    if (i <= index) index += s.length;
  }

  @override
  Future<void> skipTo(int i, {Duration position = Duration.zero}) async {
    index = i;
    calls.add('skipTo $i');
  }

  @override
  Future<void> retry() async => calls.add('retry');

  @override
  Future<void> pause() async => calls.add('pause');

  @override
  Future<void> setRepeat(MusicRepeat mode) async {}

  @override
  Future<void> setLevelling(bool on) async {}

  @override
  Future<void> setPauseAtEnd(bool on) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}
