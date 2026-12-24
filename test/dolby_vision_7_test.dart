import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/screens/settings/settings_catalog.dart';
import 'package:nox_iptv/services/app_preferences.dart';
import 'package:nox_iptv/services/storage_service.dart';
import 'package:nox_iptv/services/vod_buffering.dart';
import 'package:nox_iptv/services/vod_stall_log.dart';
import 'package:nox_iptv/utils/constants.dart';
import 'package:nox_iptv/utils/video_hdr_report.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Settings > Playback > Movies & TV Shows > Blu-ray films in Dolby Vision
/// (vendored DolbyVisionProfile7): the switch, what the player is told, what
/// the Send log and the Data pool say.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Channel channel(String rawId, {bool transient = false}) => Channel(
      id: 'p::$rawId',
      rawId: rawId,
      playlistId: 'p',
      name: 'Fixture',
      group: 'Movies',
      url: 'https://example.test/video.mkv',
      transientPlayback: transient);

  tearDown(() {
    VodBuffering.dolbyVision7 = false;
    debugDefaultTargetPlatformOverride = null;
  });

  group('the header', () {
    const headers = {'User-Agent': 'App/1'};
    const header = VodBuffering.dolbyVision7Header;

    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);

    test('switched off, the player is told nothing', () {
      expect(VodBuffering.withOnDemandHint(headers, channel('xt_vod_1')),
          {...headers, VodBuffering.onDemandHeader: '0'});
      expect(
          VodBuffering.withOnDemandHint(headers, channel('xt_vod_1'),
              startMs: null),
          same(headers));
    });

    test('switched on, only for movies and episodes on Android', () {
      VodBuffering.dolbyVision7 = true;
      for (final id in ['xt_vod_1', 'xt_ep_1', 'arc_vod_1', 'arc_ep_1']) {
        expect(VodBuffering.withOnDemandHint(headers, channel(id))[header], '1',
            reason: id);
      }
      // A resume point only known once the length is: no start hint, still a
      // film.
      expect(
          VodBuffering.withOnDemandHint(headers, channel('xt_vod_1'),
              startMs: null),
          {...headers, header: '1'});
      // Live, catch-up, trailers.
      expect(VodBuffering.withOnDemandHint(headers, channel('xt_live_1')),
          same(headers));
      expect(
          VodBuffering.withOnDemandHint(
              headers, channel('xt_vod_1', transient: true)),
          same(headers));
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      expect(VodBuffering.withOnDemandHint(headers, channel('xt_vod_1')),
          same(headers));
    });
  });

  group('the switch', () {
    test('off unless turned on, and this device\'s own', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      expect(storage.getDolbyVision7(), isFalse);
      await storage.setDolbyVision7(true);
      expect(storage.getDolbyVision7(), isTrue);
      expect(storage.exportForTransfer().keys,
          isNot(contains(AppConstants.keyDolbyVision7)));
      expect(storage.exportForSync().keys,
          isNot(contains(AppConstants.keyDolbyVision7)));
      // A backup goes back onto the same device.
      expect(storage.exportForBackup().keys,
          contains(AppConstants.keyDolbyVision7));
    });

    testWidgets('the row turns it on from the next film', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService();
      await storage.init();
      final prefs = AppPreferences(storage);
      await prefs.init();
      late SettingsToggle row;
      await tester.pumpWidget(MultiProvider(
          providers: [
            Provider.value(value: storage),
            ChangeNotifierProvider.value(value: prefs),
          ],
          child: MaterialApp(home: Builder(builder: (context) {
            row = SettingsCatalog(context, refresh: () {}).dolbyVision7();
            return const SizedBox();
          }))));
      expect(row.value, isFalse);
      row.onChanged(true);
      await tester.pump();
      expect(storage.getDolbyVision7(), isTrue);
      expect(VodBuffering.dolbyVision7, isTrue);
      row.onChanged(false);
      await tester.pump();
      expect(storage.getDolbyVision7(), isFalse);
      expect(VodBuffering.dolbyVision7, isFalse);
      prefs.dispose();
    });
  });

  group('the Send log', () {
    const film = Duration(minutes: 92);

    /// The DolbyVision lines of [polls], 5 s apart, for one player.
    List<String> lines(List<Map<String, Object?>> polls,
        {VodStallTracker? tracker, int player = 1}) {
      final t = tracker ?? VodStallTracker();
      return [
        for (final (i, m) in polls.indexed)
          ...t.add(player, {'nowMs': i * 5000, ...m}, duration: film)
      ].where((l) => l.startsWith('DolbyVision')).toList();
    }

    const converted = {
      'dvProfile': 8,
      'dolby7': 'converted',
      'dolby7Layer': 'FEL',
      'dolby7Frames': 120,
      'dolby7Repeated': 0,
      'videoDecoder': 'c2.dolby.decoder',
    };

    test('one line for a converted film, with its decoder', () {
      expect(lines([converted, converted, converted]), [
        'DolbyVision: profile 7 (FEL) played as 8.1, decoder c2.dolby.decoder'
      ]);
    });

    test('it waits for the decoder, not for ever', () {
      final starting = {...converted}..remove('videoDecoder');
      expect(lines([starting, starting]), isEmpty);
      expect(lines([starting, converted]).single, contains('c2.dolby.decoder'));
      expect(lines([starting, starting, starting]).single,
          'DolbyVision: profile 7 (FEL) played as 8.1, decoder ?');
    });

    test('the decoder refused it: a second line says so', () {
      final refused = {
        ...converted,
        'dvProfile': 7,
        'dolby7': 'left',
        'dolby7Why': 'the decoder showed no picture',
        'videoDecoder': 'c2.hevc.decoder',
      };
      expect(lines([converted, refused, refused]), [
        'DolbyVision: profile 7 (FEL) played as 8.1, decoder c2.dolby.decoder',
        'DolbyVision: profile 7 (FEL) left as it is (the decoder showed no '
            'picture), decoder c2.hevc.decoder',
      ]);
    });

    test('a profile 7 film with the switch off, or on another player', () {
      const film = {'dvProfile': 7, 'videoDecoder': 'c2.dolby.decoder'};
      expect(
          lines([film, film]).single,
          'DolbyVision: profile 7 left as it is (Blu-ray films in Dolby Vision '
          'is off), decoder c2.dolby.decoder');
      VodBuffering.dolbyVision7 = true;
      expect(lines([film]).single, contains('not for this player or stream'));
    });

    test('frames without readable data are counted once', () {
      final some = {...converted, 'dolby7Repeated': 3, 'dolby7Frames': 97};
      expect(lines([converted, some, some]).skip(1), [
        'DolbyVision: 3 of 100 frames without data it can read (the frame '
            'before\'s was used)'
      ]);
    });

    test('nothing for any other video; the next film has its own line', () {
      for (final profile in [null, 5, 8]) {
        expect(
            lines([
              for (var i = 0; i < 4; i++)
                {'dvProfile': profile, 'videoDecoder': 'x'}
            ]),
            isEmpty);
      }
      final t = VodStallTracker();
      expect(lines([converted], tracker: t), hasLength(1));
      expect(lines([converted], tracker: t, player: 2), hasLength(1));
    });
  });

  test('the Data pool says it is converted from profile 7', () {
    expect(
        VideoHdrReport.label({
          'hdr': 'dolby_vision',
          'hdrSource': 'stream',
          'dvProfile': 8,
          'dvBase': 'hdr10',
          'dolby7': 'converted',
        }),
        'Dolby Vision (profile 8.1, converted from profile 7) (stream)');
    expect(
        VideoHdrReport.label({
          'hdr': 'dolby_vision',
          'hdrSource': 'stream',
          'dvProfile': 7,
          'dvBase': 'hdr10',
          'dolby7': 'left',
        }),
        'Dolby Vision (profile 7, HDR10 compatible) (stream)');
  });
}
