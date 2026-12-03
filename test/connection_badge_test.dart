import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/connection_check.dart';
import 'package:nox_iptv/widgets/connection_badge.dart';
import 'package:nox_iptv/widgets/roll_down_menu.dart';

ConnectionAccount account(String id, {int? max, int active = 0}) =>
    ConnectionAccount(
        key: '$id.example|u',
        name: id,
        max: max,
        unlimited: max == null,
        status: () async => (max: max ?? 0, active: active));

void main() {
  final check = ConnectionCheck.instance;
  late Map<String, ConnectionAccount> accounts;

  setUp(() {
    check.reset();
    accounts = {
      'room': account('room', max: 5, active: 2),
      'full': account('full', max: 5, active: 5),
      'open': account('open', active: 3),
      'm3u': const ConnectionAccount(key: 'playlist:m3u', name: 'M3U'),
    };
    check.accountOf = (id) => accounts[id];
  });

  Future<void> pump(WidgetTester tester, String id) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: Center(child: ConnectionBadge(playlistId: id)))));
    await tester.pumpAndSettle();
  }

  Color colourOf(WidgetTester tester, String text) =>
      tester.widget<Text>(find.text(text)).style!.color!;

  testWidgets('room left: the count in green', (tester) async {
    await pump(tester, 'room');
    expect(colourOf(tester, '2/5'), ConnectionBadge.free);
    expect(find.bySemanticsLabel('2 of 5 connections in use'), findsOneWidget);
  });

  testWidgets('maxed out: the count in red', (tester) async {
    await pump(tester, 'full');
    expect(colourOf(tester, '5/5'), ConnectionBadge.full);
  });

  testWidgets('no limit: green, with ∞', (tester) async {
    await pump(tester, 'open');
    expect(colourOf(tester, '3/∞'), ConnectionBadge.free);
  });

  testWidgets('an M3U playlist (no counts): nothing', (tester) async {
    await pump(tester, 'm3u');
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('the playlist menu shows it at the end of the row',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showRollDownMenu<String>(context,
                  anchor: null,
                  title: 'Jump to playlist',
                  items: const [
                    RollDownMenuItem(
                        value: 'jump:full',
                        icon: Icons.playlist_play,
                        label: 'Full playlist',
                        trailing: ConnectionBadge(playlistId: 'full')),
                  ]),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Full playlist'), findsOneWidget);
    expect(colourOf(tester, '5/5'), ConnectionBadge.full);
    expect(tester.takeException(), isNull);
  });
}
