import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit/src/player/native/utils/ignored_log.dart';
import 'package:nox_iptv/services/aether/player_engine.dart';
import 'package:nox_iptv/services/desktop_audio.dart';

/// mpv's previews as loud as AetherEngine's full screen on Dolby sound
/// (owner, Apple TV, ESPN 4K, 2026-12-31).
void main() {
  setUp(PlayerEngine.debugReset);
  tearDown(PlayerEngine.debugReset);

  test('only where AetherEngine can play full screen', () {
    String option(bool available, PlayerEngineChoice choice) =>
        DesktopAudio.dolbyLevelOption(
            aetherAvailable: available, choice: choice);
    expect(option(true, PlayerEngineChoice.automatic), 'target_level=-31');
    expect(option(true, PlayerEngineChoice.aether), 'target_level=-31');
    // mpv everywhere: nothing to match.
    expect(option(true, PlayerEngineChoice.mpv), '');
    // Computers, iPhone / Apple TV before 18.
    for (final choice in PlayerEngineChoice.values) {
      expect(option(false, choice), '');
    }
  });

  test('sent once per player, taken back when the choice changes', () async {
    final sent = <String>[];
    Future<void> set(String name, String value) async =>
        sent.add('$name=$value');
    final player = _FakePlayer();
    // A computer: mpv is never touched.
    await DesktopAudio.applyDolbyLevel(player, set);
    expect(sent, isEmpty);

    PlayerEngine.debugSet(available: true);
    await DesktopAudio.applyDolbyLevel(player, set);
    await DesktopAudio.applyDolbyLevel(player, set);
    expect(sent, ['ad-lavc-o=target_level=-31']);

    PlayerEngine.choice = PlayerEngineChoice.mpv;
    await DesktopAudio.applyDolbyLevel(player, set);
    expect(sent.last, 'ad-lavc-o=');
    expect(sent, hasLength(2));
  });

  test("a sound without that option isn't an error", () {
    // The real libmpv's line on AAC and MP2: catch-up took any error for a
    // failed .m3u8, live recovery for a stopped stream.
    expect(isIgnoredMpvLog('ad', "AVOption 'target_level' not found."), isTrue);
    expect(isIgnoredMpvLog('ad', 'Error decoding audio.'), isFalse);
    expect(isIgnoredMpvLog('ad', "AVOption 'other' not found."), isFalse);
    expect(isIgnoredMpvLog('cplayer', "'target_level' not found"), isFalse);
  });
}

class _FakePlayer extends Fake implements Player {}
