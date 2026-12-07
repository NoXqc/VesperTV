// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/desktop_stream_setup.dart';
import 'package:nox_iptv/services/playback_speed.dart';

/// Playback speed on computers, iPhone and Apple TV (mpv / AetherEngine):
/// what each open asks the engine for (`openDesktopStream`). mpv keeps its
/// `speed` from one file to the next, so every open sets one.
Channel _channel(String raw) => Channel(
    id: 'p::$raw',
    rawId: raw,
    playlistId: 'p',
    name: raw,
    group: 'G',
    url: 'http://host/$raw');

void main() {
  final speed = PlaybackSpeed.instance;
  setUp(speed.reset);

  final movie = _channel('xt_vod_1');
  final other = _channel('xt_vod_2');
  final live = _channel('espn');

  test('the full screen reopens a title at its picked speed', () {
    expect(desktopOpenSpeed(movie, follows: true, live: false), 1.0);
    speed.pick(movie, 2.0);
    // A reconnect / a source switch of the same title.
    expect(desktopOpenSpeed(movie, follows: true, live: false), 2.0);
    // Another title starts at 1x.
    expect(desktopOpenSpeed(other, follows: true, live: false), 1.0);
    expect(speed.speedFor(movie), 1.0);
  });

  test('a picked speed never reaches live, and live ends it', () {
    speed.pick(movie, 2.0);
    expect(desktopOpenSpeed(live, follows: true, live: true), 1.0);
    // The live channel took over: back on the film it starts at 1x.
    expect(desktopOpenSpeed(movie, follows: true, live: false), 1.0);
  });

  test('Multiview, the preview and trailers always play at 1x', () {
    speed.pick(movie, 1.5);
    expect(desktopOpenSpeed(movie, follows: false, live: false), 1.0);
    // ... and leave the full screen's speed alone.
    expect(speed.speedFor(movie), 1.5);
  });

  test('catch-up skips and a show\'s next episode keep the speed', () {
    final at9 = _channel('${Channel.catchupPrefix}espn_1765000000');
    final at10 = _channel('${Channel.catchupPrefix}espn_1765003600');
    speed.pick(at9, 2.0);
    expect(desktopOpenSpeed(at10, follows: true, live: false), 2.0);

    final e1 = _channel('xt_ep_11');
    final e2 = _channel('xt_ep_12');
    speed.pick(e1, 1.25);
    expect(desktopOpenSpeed(e2, follows: true, live: false, queue: [e1, e2]),
        1.25);
  });
}
