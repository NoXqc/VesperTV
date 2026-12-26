// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../../l10n/l10n.dart';

/// assets/pair/photos.html as this TV serves it, in the TV's language.
class FamilyVisitPage {
  FamilyVisitPage._();

  /// The page's words, as in its script (family_photos_visit_test.dart
  /// checks that these are all of them). `#few`: Polish and Ukrainian, see [trPlural].
  static const strings = [
    'Add photos to {tv}',
    'They go straight from this phone to the TV over your Wi-Fi and are saved nowhere else. Location and camera details are removed first.',
    'Your name',
    'Choose photos',
    'As many as you like at once',
    ...roomStrings,
    '{n} photo chosen',
    '{n} photos chosen',
    '{n} photos chosen#few',
    'Older photos stay where they are. You can make more room on the TV.',
    'Send {n} photo',
    'Send {n} photos',
    'Send {n} photos#few',
    'Send only the first one',
    'Send only the first {n}',
    '{i} of {n}',
    'Keep this page open until they are all there.',
    "The TV doesn't answer. Trying again…",
    '{n} photo is on the TV',
    '{n} photos are on the TV',
    '{n} photos are on the TV#few',
    "This browser can't read these:",
    'Photos saved as JPEG work.',
    "The TV couldn't save these:",
    "{n} photo didn't arrive:",
    "{n} photos didn't arrive:",
    "{n} photos didn't arrive:#few",
    'Check that this phone is on the same Wi-Fi as the TV.',
    'Try again',
    'This code has ended',
    'Scan the new code on the TV to go on.',
    'Choose more photos',
  ];

  /// Also on the TV's page.
  static const roomStrings = [
    'This TV is low on storage.',
    'Room for {n} more photo on this TV',
    'Room for {n} more photos on this TV',
    'Room for {n} more photos on this TV#few',
    'The album on this TV is full.',
  ];

  static String? _html;

  static Future<String> html() async {
    _html ??= await rootBundle.loadString('assets/pair/photos.html');
    return pageIn(_html!, tr, L10n.code);
  }

  @visibleForTesting
  static String pageIn(
      String html, String Function(String) translate, String lang) {
    final words = <String, String>{
      for (final en in strings)
        if (translate(en) case final local when local != en) en: local,
    };
    return html
        .replaceFirst('/*VTV_STRINGS*/{}', _script(words))
        .replaceFirst("/*VTV_LANG*/'en'", _script(lang));
  }

  static String _script(Object value) =>
      jsonEncode(value).replaceAll('<', r'\u003c');

  /// What a code that has ended opens.
  static String over() {
    String text(String en) => const HtmlEscape().convert(tr(en));
    return '<!doctype html><html lang="${L10n.code}"><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        '<title>VesperTV</title><style>body{margin:0;padding:48px 24px;'
        'background:#0b0b0d;color:#f4f1ea;text-align:center;'
        'font:17px/1.5 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}'
        'h1{font-size:24px;color:#e3b34c}</style>'
        '<h1>${text('This code has ended')}</h1>'
        '<p>${text('Scan the new code on the TV to go on.')}</p></html>';
  }
}
