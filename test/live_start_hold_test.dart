// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

// ignore: depend_on_referenced_packages (flutter_test brings it)
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/services/live_start_hold.dart';
import 'package:nox_iptv/services/xmltv_parser.dart';

void main() {
  tearDown(LiveStartHold.reset);

  void withClock(void Function(FakeAsync async) body) => fakeAsync((async) {
        final start = DateTime(2026, 12, 22);
        LiveStartHold.now = () => start.add(async.elapsed);
        body(async);
      });

  test(
      'nothing waits when no channel starts',
      () => withClock((async) {
            var done = false;
            LiveStartHold.clear('x').then((_) => done = true);
            async.flushMicrotasks();
            expect(done, isTrue);
            expect(async.pendingTimers, isEmpty);
          }));

  test(
      'work waits 12 s after a start, and a start alone leaves no timer',
      () => withClock((async) {
            LiveStartHold.begin();
            expect(async.pendingTimers, isEmpty);
            var done = false;
            LiveStartHold.clear('x').then((_) => done = true);
            async.elapse(const Duration(seconds: 11));
            expect(done, isFalse);
            async.elapse(const Duration(seconds: 1));
            expect(done, isTrue);
          }));

  test(
      'another channel meanwhile makes it wait on',
      () => withClock((async) {
            LiveStartHold.begin();
            var done = false;
            LiveStartHold.clear('x').then((_) => done = true);
            async.elapse(const Duration(seconds: 10));
            LiveStartHold.begin();
            async.elapse(const Duration(seconds: 11));
            expect(done, isFalse);
            async.elapse(const Duration(seconds: 1));
            expect(done, isTrue);
          }));

  test(
      'zapping for minutes: 40 s at most, then a minute without a hold',
      () => withClock((async) {
            LiveStartHold.begin();
            var doneAt = -1;
            LiveStartHold.clear('x')
                .then((_) => doneAt = async.elapsed.inSeconds);
            for (var i = 0; i < 18; i++) {
              async.elapse(const Duration(seconds: 5));
              LiveStartHold.begin();
              if (i >= 8) expect(LiveStartHold.active, isFalse);
            }
            expect(doneAt, 40);
            async.elapse(const Duration(seconds: 11));
            LiveStartHold.begin();
            expect(LiveStartHold.active, isTrue);
          }));

  test('the guide reader waits, then reads the whole guide', () async {
    final from = DateTime.now();
    // 11.6 s of the hold are over: the real clock waits the last 0.4 s.
    LiveStartHold.now =
        () => from.subtract(const Duration(milliseconds: 11600));
    LiveStartHold.begin();
    LiveStartHold.now = DateTime.now;
    String t(DateTime d) =>
        '${d.toUtc().toIso8601String().replaceAll(RegExp(r'[-:T]'), '').substring(0, 14)} +0000';
    final xml = StringBuffer(
        '<tv><channel id="a"><display-name>A</display-name></channel>');
    for (var i = 0; i < 20; i++) {
      final at = from.add(Duration(minutes: 30 * i));
      xml.write(
          '<programme start="${t(at)}" stop="${t(at.add(const Duration(minutes: 30)))}" channel="a"><title>P$i</title></programme>');
    }
    xml.write('</tv>');
    final bytes = utf8.encode(xml.toString());
    var rows = 0;
    final result = await parseXmltvInIsolate(
        Stream.fromIterable([
          bytes.sublist(0, 200),
          bytes.sublist(200),
        ]),
        XmltvParseSetup(
            sourceUrl: 'http://guide.test/x.xml', now: from, noTitle: '-'),
        onRows: (r) async => rows += r.length);
    expect(DateTime.now().difference(from).inMilliseconds,
        greaterThanOrEqualTo(390));
    expect(result.stored, rows);
    expect(rows, 20);
  });
}
