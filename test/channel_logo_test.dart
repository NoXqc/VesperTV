import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/logo_files.dart';
import 'package:nox_iptv/widgets/channel_logo.dart';

/// A channel's logo already on the device comes straight from its file.
void main() {
  late Directory dir;
  late File png;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('logos');
    png = File('${dir.path}/a.png')
      ..writeAsBytesSync(base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));
  });
  tearDown(() {
    LogoFiles.debugSet(null);
    dir.deleteSync(recursive: true);
  });

  Widget logo(String url) => MaterialApp(
      home: Center(
          child: SizedBox(
              width: 40,
              height: 40,
              child: ChannelLogo(
                  url: url, width: 40, error: (_) => const Icon(Icons.tv)))));

  testWidgets('a known logo skips the picture cache', (tester) async {
    LogoFiles.debugSet({'http://h/a.png': png.path});
    await tester.runAsync(() async {
      await tester.pumpWidget(logo('http://h/a.png'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    expect(find.byType(CachedNetworkImage), findsNothing);
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    LogoFiles.debugSet(null);
  });

  testWidgets('its file is gone: the picture cache again', (tester) async {
    LogoFiles.debugSet({'http://h/b.png': '${dir.path}/gone.png'});
    await tester.runAsync(() async {
      await tester.pumpWidget(logo('http://h/b.png'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    expect(find.byType(CachedNetworkImage), findsOneWidget);
    expect(LogoFiles.of('http://h/b.png'), isNull);
    LogoFiles.debugSet(null);
  });

  testWidgets('an unknown one, and before the index is read: as before',
      (tester) async {
    await tester.pumpWidget(logo('http://h/c.png'));
    expect(find.byType(CachedNetworkImage), findsOneWidget);
    LogoFiles.debugSet({});
    await tester.pumpWidget(logo('http://h/d.png'));
    expect(find.byType(CachedNetworkImage), findsOneWidget);
  });
}
