// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'package:flutter_test/flutter_test.dart';
import 'package:nox_iptv/utils/programme_search.dart';

/// Search for this show (Etherune, Discord, 2026-12-29): what a guide title
/// becomes in Search.
void main() {
  void finds(String title, String query, [String? shorter]) =>
      expect(programmeSearch(title), (query: query, shorter: shorter),
          reason: title);

  test('the guide\'s tags, the year and the episode come off', () {
    finds('The Matrix', 'The Matrix');
    finds('The Matrix (1999)', 'The Matrix');
    finds('Movie: The Matrix (1999) [HD]', 'The Matrix');
    finds('Film: Le Dîner de cons', 'Le Dîner de cons');
    finds('New: Chicago Fire', 'Chicago Fire');
    finds('Chicago Fire ᴺᵉʷ', 'Chicago Fire');
    finds('Chicago Fire (New)', 'Chicago Fire');
    finds('Chicago Fire S12E05', 'Chicago Fire');
    finds('Chicago Fire S12 Ep 5', 'Chicago Fire');
    finds('Friends Season 2 Episode 4', 'Friends');
    finds('Blade Runner 2049', 'Blade Runner 2049');
    finds('9-1-1', '9-1-1');
    finds('Στο Παρά 5', 'Στο Παρά 5');
  });

  test('a colon or a dash may be the title or an episode: both are kept', () {
    finds('The Rookie: Burn Rate', 'The Rookie: Burn Rate', 'The Rookie');
    finds('Mission: Impossible - Fallout', 'Mission: Impossible - Fallout',
        'Mission: Impossible');
    finds('Forensic Files - The Magic Bullet',
        'Forensic Files - The Magic Bullet', 'Forensic Files');
    finds('Mama June: From Not to Hot S06E03', 'Mama June: From Not to Hot',
        'Mama June');
  });

  test('nothing to look for', () {
    for (final t in ['', '  ', 'No information', 'To be announced', '???']) {
      expect(programmeSearch(t), isNull, reason: t);
    }
  });
}
