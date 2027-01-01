// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';

/// The topic chips' labels.
String newsTopicLabel(String id) => switch (id) {
      'top' => tr('Top stories'),
      'world' => tr('World'),
      'national' => tr('National'),
      'politics' => tr('Politics'),
      'economy' => tr('Economy'),
      'tech' => tr('Tech'),
      'science' => tr('Science'),
      'health' => tr('Health'),
      'climate' => tr('Climate'),
      'sports' => tr('Sports'),
      'entertainment' => tr('Entertainment'),
      'gaming' => tr('Gaming'),
      _ => id,
    };

/// "12 min ago", "3 h ago", or the date.
String newsAge(DateTime? at, {DateTime? now}) {
  if (at == null) return '';
  final d = (now ?? DateTime.now()).difference(at);
  if (d.inMinutes < 1) return tr('just now');
  if (d.inMinutes < 60) return tr('{n} min ago', {'n': d.inMinutes});
  if (d.inHours < 24) return tr('{n} h ago', {'n': d.inHours});
  final l = at.toLocal();
  return '${l.year}-${l.month.toString().padLeft(2, '0')}-'
      '${l.day.toString().padLeft(2, '0')}';
}

/// "La Presse · Québec · 12 min ago".
String newsByline(String outlet, String? region, DateTime? published) => [
      outlet,
      region ?? '',
      newsAge(published)
    ].where((s) => s.isNotEmpty).join(' · ');

class NewsBreakingTag extends StatelessWidget {
  const NewsBreakingTag({super.key});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
            color: const Color(0xFFD32F2F),
            borderRadius: BorderRadius.circular(4)),
        child: Text(tr('BREAKING'),
            style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w800)),
      );
}

bool isNewsOk(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.select ||
    key == LogicalKeyboardKey.enter ||
    key == LogicalKeyboardKey.numpadEnter ||
    key == LogicalKeyboardKey.gameButtonA;

/// OK on a story: a press opens it on release, held it hides its outlet.
/// Only a press that began here counts: the release of the OK that opened
/// the page, or that came down from a chip, would open a story by itself.
class NewsOkPress {
  static const hold = Duration(milliseconds: 650);

  Timer? _timer;
  bool _down = false;

  bool handle(KeyEvent event,
      {required VoidCallback onTap, required VoidCallback onHold}) {
    if (!isNewsOk(event.logicalKey)) return false;
    if (event is KeyDownEvent) {
      _timer?.cancel();
      _down = true;
      _timer = Timer(hold, () {
        _down = false;
        onHold();
      });
    } else if (event is KeyUpEvent) {
      _timer?.cancel();
      if (_down) onTap();
      _down = false;
    }
    return true;
  }

  void reset() {
    _timer?.cancel();
    _down = false;
  }
}
