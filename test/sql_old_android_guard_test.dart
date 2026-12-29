// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Android 7 and 8 bring SQLite 3.9.2 to 3.19, which can call the column of
/// `SELECT p.descr FROM (...) k JOIN programme p` "p.descr": `row['descr']`
/// is null there and only there (cillfog, 2018 Fire TV Stick 4K, LOG-7LABXE).
/// The tests' own SQLite is new and never shows it, so this reads the SQL.
void main() {
  /// The SELECT lists in [source], its pieces of text put together.
  Iterable<String> selectLists(String source) {
    final code = source
        .split('\n')
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n')
        .replaceAll(RegExp(r"""['"]\s*\n\s*['"]"""), '');
    return RegExp(r'SELECT\s+(.*?)\s+FROM\b', dotAll: true)
        .allMatches(code)
        .map((m) => m[1]!);
  }

  List<String> unnamed(String source) => [
        for (final list in selectLists(source))
          for (final column in list.split(','))
            if (RegExp(r'^\w+\.\w+$').hasMatch(column.trim())) column.trim()
      ];

  test('finds a joined column without a name', () {
    expect(unnamed("db.rawQuery('SELECT p.a, p.b AS b, c '\n    'FROM t p');"),
        ['p.a']);
  });

  test('every joined column of the databases has a name', () {
    final found = <String>[];
    for (final f in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart') && !f.path.contains('l10n'))) {
      final source = f.readAsStringSync().replaceAll('\r\n', '\n');
      if (!source.contains('SELECT')) continue;
      for (final c in unnamed(source)) {
        found.add('${f.path}: $c');
      }
    }
    expect(found, isEmpty, reason: 'write `p.x AS x`');
  });
}
