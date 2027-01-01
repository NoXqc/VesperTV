// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/models/channel.dart';
import 'package:nox_iptv/services/usb_videos.dart';
import 'package:nox_iptv/widgets/player_controls.dart';

/// Films on a USB drive or SD card (Reddit, 2026-12-31: "Can I use Vesper to
/// view movies from an external hard drive?"; owner: "Add it").
const _root = '/storage/ABCD-1234';

UsbVideo video(String path, {int size = 1000, int at = 0}) => UsbVideo(
    path: '$_root/$path',
    root: _root,
    drive: 'ABCD-1234',
    size: size,
    modified: DateTime.fromMillisecondsSinceEpoch(at));

void main() {
  group('a name from the file', () {
    void film(String file, String title, {int? year, String? quality}) {
      test(file, () {
        final n = VideoName.of(file);
        expect(n.title, title);
        expect(n.year, year);
        expect(n.quality, quality);
        expect(n.isEpisode, isFalse);
      });
    }

    film('The.Batman.2022.2160p.BluRay.x265.mkv', 'The Batman',
        year: 2022, quality: '4K');
    film('Blade.Runner.2049.2017.1080p.mkv', 'Blade Runner 2049',
        year: 2017, quality: '1080p');
    film('Blade Runner 2049.mkv', 'Blade Runner 2049');
    film('1917.mp4', '1917');
    film('1917 (2019).mkv', '1917', year: 2019);
    film('2001 A Space Odyssey [1968] 4K HDR.mkv', '2001 A Space Odyssey',
        year: 1968, quality: '4K');
    film("Charlotte's Web.avi", "Charlotte's Web");
    film('Home_Video.mp4', 'Home Video');
    film('1080p.mkv', '1080p', quality: '1080p');
    film('Vacation - 2024-07-12.mov', 'Vacation - 2024-07-12');

    void episode(String file, String show, String title,
        {List<String> folders = const []}) {
      test([...folders, file].join('/'), () {
        final n = VideoName.of(file, folders: folders);
        expect(n.show, show);
        expect(n.title, title);
      });
    }

    episode('Severance.S01E02.Half.Loop.1080p.WEB-DL.mkv', 'Severance',
        'S1 E2 · Half Loop');
    episode('The Office - 3x07.avi', 'The Office', 'S3 E7');
    episode('S02E11.mkv', 'Severance', 'S2 E11',
        folders: ['Shows', 'Severance', 'Season 2']);
    episode('s1 e3 - Pilot.mkv', 'Dark', 'S1 E3 · Pilot',
        folders: ['Dark', 'S1']);
  });

  test('names sort as people read them', () {
    final names = ['Film 10', 'film 2', 'Alien', 'Film 1'];
    expect(names..sort(compareNames), ['Alien', 'Film 1', 'film 2', 'Film 10']);
    final shows = [
      video('b/Show.S02E01.mkv'),
      video('b/Show.S01E10.mkv'),
      video('b/Show.S01E02.mkv'),
    ]..sort(compareUsbVideos);
    expect(shows.map((v) => v.title), ['S1 E2', 'S1 E10', 'S2 E1']);
  });

  group('folders', () {
    final all = [
      video('Movies/Alien.mkv'),
      video('Movies/The Batman (2022)/The.Batman.2022.1080p.mkv'),
      video('Shows/Dark/S1/S01E01.mkv'),
      video('Shows/Dark/S1/S01E02.mkv'),
      video('Shows/Dark/S2/S02E01.mkv'),
      video('Top.mp4'),
    ];

    test('counts what is below; one video in a folder is that video', () {
      final top = UsbFolder.of(all, const []);
      expect(top.folders, [('Movies', 2), ('Shows', 3)]);
      expect(top.videos.map((v) => v.title), ['Top']);
      final movies = UsbFolder.of(all, const ['Movies']);
      expect(movies.folders, isEmpty);
      expect(movies.videos.map((v) => v.title), ['Alien', 'The Batman']);
      final dark = UsbFolder.of(all, const ['Shows', 'Dark']);
      expect(dark.folders, [('S1', 2)]);
      expect(dark.videos.map((v) => v.title), ['S2 E1']);
      expect(UsbFolder.of(all, const ['Gone']).isEmpty, isTrue);
    });

    test('opens below folders that only hold one other', () {
      expect(UsbFolder.startOf(all), isEmpty);
      expect(
          UsbFolder.startOf([
            video('Media/Films/A.mkv'),
            video('Media/Films/B.mkv'),
          ]),
          ['Media', 'Films']);
      expect(UsbFolder.startOf(const []), isEmpty);
    });
  });

  test('reads what Android lists; plays like a recording, by its path', () {
    final list = UsbVideos.parse(jsonEncode([
      {
        'path': '$_root/Movies/Record #1 100% ok.ts',
        'size': 5,
        'modified': 7000,
        'durationMs': 60000,
        'drive': 'ABCD-1234'
      },
      {'size': 3},
      'nonsense',
    ]));
    final v = list.single;
    expect(v.fileName, 'Record #1 100% ok.ts');
    expect(v.folders, ['Movies']);
    expect(v.duration, const Duration(minutes: 1));
    expect(v.channel.url, '$_root/Movies/Record #1 100% ok.ts');
    expect(Channel.isRecordingId(v.channel.rawId), isTrue);
    expect(v.channel.isLive, isFalse);
    expect(video('a.mkv').channel.id, video('a.mkv').channel.id);
    expect(video('a.mkv').channel.id, isNot(video('b.mkv').channel.id));
    expect(UsbVideos.parse('not json'), isEmpty);
  });

  // Continue Watching keeps a film of a drive pulled out since.
  test('the drive is out: plain words, not an error code', () {
    final text = friendlyPlaybackError('PlatformException(VideoError, Video '
        'player had error d80: Source error [ERROR_CODE_IO_FILE_NOT_FOUND] '
        'cause: android.system.ErrnoException: open failed: ENOENT (No such '
        'file or directory), null, null)');
    expect(text, contains('plug the drive in'));
    expect(text, isNot(contains('ERROR_CODE')));
  });
}
