// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/phone_layout.dart';

/// Settings > Appearance > Size, language & clock > Layout > Phone: a tall screen of any width
/// (a car's, a tablet upright) gets the phone layout; a wide one never does.
void main() {
  tearDown(() => PhoneLayout.follow('auto'));

  const phone = Size(390, 844);
  const carScreen = Size(800, 1280);
  const tvBox = Size(960, 540);
  const tabletWide = Size(1280, 800);

  test('Auto: a phone held upright, never a bigger or a wide screen', () {
    expect(PhoneLayout.portrait(phone), isTrue);
    expect(PhoneLayout.portrait(carScreen), isFalse);
    expect(PhoneLayout.portrait(tvBox), isFalse);
    expect(PhoneLayout.narrow(carScreen), isFalse);
  });

  test('Phone: a tall screen of any width, never a wide one', () {
    PhoneLayout.follow(PhoneLayout.mode);
    expect(PhoneLayout.portrait(phone), isTrue);
    expect(PhoneLayout.portrait(carScreen), isTrue);
    expect(PhoneLayout.narrow(carScreen), isTrue);
    expect(PhoneLayout.portrait(tvBox), isFalse);
    expect(PhoneLayout.portrait(tabletWide), isFalse);
    expect(PhoneLayout.narrow(tabletWide), isFalse);
  });

  // An open iPhone Duo, closed, and half of it in split screen (points).
  const duoUpright = Size(626, 890);
  const duoSideways = Size(890, 626);
  const duoClosed = Size(466, 678);
  const duoClosedSideways = Size(678, 466);
  const duoSplit = Size(440, 626);
  const smallTablet = Size(600, 960);
  // Galaxy Z Fold 7, Pixel 10 Pro Fold and iPad mini: room for the TV layout.
  const biggerOpen = [Size(750, 832), Size(791, 820), Size(744, 1133)];

  test('an open iPhone Duo upright, a 7-inch tablet upright: a phone', () {
    for (final s in [duoUpright, duoClosed, duoSplit, smallTablet]) {
      expect(PhoneLayout.portrait(s), isTrue, reason: '$s');
      expect(PhoneLayout.narrow(s), isTrue, reason: '$s');
      expect(PhoneLayout.slim(s), isTrue, reason: '$s');
    }
    for (final s in [duoSideways, duoClosedSideways, ...biggerOpen]) {
      expect(PhoneLayout.portrait(s), isFalse, reason: '$s');
      expect(PhoneLayout.narrow(s), isFalse, reason: '$s');
      expect(PhoneLayout.slim(s), isFalse, reason: '$s');
    }
  });

  test('Layout > TV: the TV layout from 600 up, a phone stays one', () {
    PhoneLayout.follow('tv');
    expect(PhoneLayout.portrait(duoUpright), isFalse);
    expect(PhoneLayout.slim(duoUpright), isFalse);
    expect(PhoneLayout.portrait(smallTablet), isFalse);
    expect(PhoneLayout.portrait(phone), isTrue);
  });

  test("Layout > Phone: a car's screen keeps the pages it has room for", () {
    PhoneLayout.follow(PhoneLayout.mode);
    expect(PhoneLayout.slim(carScreen), isFalse);
    expect(PhoneLayout.slim(duoUpright), isTrue);
  });
}
