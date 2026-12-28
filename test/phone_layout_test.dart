// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/phone_layout.dart';

/// Settings > Appearance > Size, language & clock > Layout > Phone: a tall screen of any width
/// (a car's, a tablet upright) gets the phone layout; a wide one never does.
void main() {
  tearDown(() => PhoneLayout.forced = false);

  const phone = Size(390, 844);
  const carScreen = Size(800, 1280);
  const tvBox = Size(960, 540);
  const tabletWide = Size(1280, 800);

  test('Auto: only a phone under 600 wide, held upright', () {
    expect(PhoneLayout.portrait(phone), isTrue);
    expect(PhoneLayout.portrait(carScreen), isFalse);
    expect(PhoneLayout.portrait(tvBox), isFalse);
    expect(PhoneLayout.narrow(carScreen), isFalse);
  });

  test('Phone: a tall screen of any width, never a wide one', () {
    PhoneLayout.forced = true;
    expect(PhoneLayout.portrait(phone), isTrue);
    expect(PhoneLayout.portrait(carScreen), isTrue);
    expect(PhoneLayout.narrow(carScreen), isTrue);
    expect(PhoneLayout.portrait(tvBox), isFalse);
    expect(PhoneLayout.portrait(tabletWide), isFalse);
    expect(PhoneLayout.narrow(tabletWide), isFalse);
  });
}
