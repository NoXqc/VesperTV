import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'xtream_bulk_list.dart';

/// Delta updates of the whole Xtream lists (Tuliprox 3.4.10+, its
/// docs/src/player-api-delta.md; dev-notes/tuliprox-delta-updates.md): the list is
/// asked with the tag of the last one, and the server answers "nothing
/// changed" (304), only the changes (226), or the whole list (200) when a
/// delta makes no sense.

/// Only a server that says it can is asked for changes: the sign-in answer
/// of a Tuliprox that knows them lists their header for browsers. Every
/// other provider gets the requests it always got.
bool offersListChanges(Map<String, String> signInHeaders) =>
    (signInHeaders['access-control-expose-headers'] ?? '')
        .toLowerCase()
        .split(',')
        .any((h) => h.trim() == 'delta-base');

/// The answer to one list request.
class XtreamListAnswer {
  /// The whole list. [tag] null = the server can't offer changes for it.
  const XtreamListAnswer.whole(XtreamBulkList this.list, this.tag)
      : changes = null,
        same = false;

  /// Nothing changed since [tag].
  const XtreamListAnswer.same(String this.tag)
      : list = null,
        changes = null,
        same = true;

  /// [changes] since the tag that was sent; the list is at [tag] now.
  const XtreamListAnswer.changed(XtreamListChanges this.changes, this.tag)
      : list = null,
        same = false;

  final XtreamBulkList? list;
  final XtreamListChanges? changes;
  final String? tag;
  final bool same;

  Future<void> dispose() async {
    await list?.dispose();
    await changes?.changed.dispose();
  }
}

/// The body of a 226.
class XtreamListChanges {
  const XtreamListChanges(
      {required this.changed, required this.removed, required this.order});

  /// Added and changed entries, whole, as the full list has them.
  final XtreamBulkList changed;
  final Uint32List removed;

  /// Every id of the list in list order; null = every entry keeps its place.
  final Uint32List? order;
}

/// Changes that can't be used (another base, not in the documented form):
/// the whole list is asked instead.
class XtreamChangesUnusable implements Exception {
  const XtreamChangesUnusable(this.reason);
  final String reason;

  @override
  String toString() => 'changes unusable ($reason)';
}

/// What a category was saved from: the list's [tag] (with the account's own
/// mark in front, `PlaylistSession`), the category's id on the server and
/// its titles' ids in list order.
class CategoryListMark {
  const CategoryListMark(
      {required this.tag, required this.categoryId, required this.ids});

  final String tag;
  final String categoryId;
  final Uint32List ids;

  /// Bigger than this isn't kept (one row of the database can't hold much
  /// over 1 MB on Android): the list is then read whole, as before.
  static const maxIds = 250000;

  /// [ids] as stored, 4 bytes each.
  Uint8List get blob =>
      Uint8List.fromList(ids.buffer.asUint8List(ids.offsetInBytes, ids.length * 4));

  static Uint32List idsOfBlob(Uint8List blob) =>
      // Copied: a blob from the database may start anywhere in memory.
      Uint8List.fromList(blob).buffer.asUint32List(0, blob.length ~/ 4);

  /// [ids] as they are stored, or null when one doesn't fit.
  static Uint32List? fromInts(List<int> ids) {
    if (ids.length > maxIds) return null;
    for (final id in ids) {
      if (id < 0 || id > 0xFFFFFFFF) return null;
    }
    return Uint32List.fromList(ids);
  }
}

/// The parts of a 226's body, by where they are in the file.
class ListChangesScan {
  const ListChangesScan(
      {required this.changed, required this.removed, required this.order});
  final ListScan changed;
  final Uint32List removed;
  final Uint32List? order;
}

/// Reads a 226's body ([path]). Runs on a background isolate. Null = not in
/// the documented form.
ListChangesScan? scanListChanges((String, String) args) {
  final (path, idKey) = args;
  final bytes = File(path).readAsBytesSync();
  final parts = _topLevelArrays(bytes);
  if (parts == null) return null;
  final changedAt = parts['changed'];
  final removedAt = parts['removed'];
  if (changedAt == null || removedAt == null) return null;
  final changed = XtreamBulkList.indexAt(path, idKey, start: changedAt.$1);
  if (!changed.isList || changed.ids == null) return null;
  final removed = _ints(bytes, removedAt.$1, removedAt.$2);
  if (removed == null) return null;
  Uint32List? order;
  if (parts['order'] case final at?) {
    order = _firstOfPairs(bytes, at.$1, at.$2);
    // Empty would mean every title is gone: the whole list says that.
    if (order == null || order.isEmpty) return null;
  }
  return ListChangesScan(changed: changed, removed: removed, order: order);
}

/// Where each array of a JSON object's own keys starts and ends.
Map<String, (int, int)>? _topLevelArrays(Uint8List b) {
  final out = <String, (int, int)>{};
  var i = 0;
  if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) i = 3;
  while (i < b.length && _space(b[i])) {
    i++;
  }
  if (i >= b.length || b[i] != 0x7B) return null;
  var depth = 0;
  String? key;
  var valueNext = false;
  var arrayStart = -1;
  for (; i < b.length; i++) {
    switch (b[i]) {
      case 0x22: // "
        final start = i + 1;
        i++;
        while (i < b.length && b[i] != 0x22) {
          if (b[i] == 0x5C) i++;
          i++;
        }
        if (i >= b.length) return null;
        if (depth == 1 && !valueNext) {
          key = latin1.decode(Uint8List.sublistView(b, start, i));
        }
      case 0x3A: // :
        if (depth == 1) valueNext = true;
      case 0x2C: // ,
        if (depth == 1) valueNext = false;
      case 0x7B: // {
        depth++;
      case 0x5B: // [
        if (depth == 1 && valueNext) arrayStart = i;
        depth++;
      case 0x7D: // }
        depth--;
        if (depth == 0) return out;
      case 0x5D: // ]
        depth--;
        if (depth == 1 && arrayStart >= 0 && key != null) {
          out[key] = (arrayStart, i + 1);
          arrayStart = -1;
        }
    }
  }
  // Cut short.
  return null;
}

bool _space(int b) => b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09;

/// `[21, 35]` -> its numbers; anything else in it = null.
Uint32List? _ints(Uint8List b, int start, int end) {
  final out = <int>[];
  var value = -1;
  for (var i = start + 1; i < end; i++) {
    final c = b[i];
    if (c >= 0x30 && c <= 0x39) {
      value = (value < 0 ? 0 : value * 10) + c - 0x30;
      if (value > 0xFFFFFFFF) return null;
    } else if (c == 0x2C || c == 0x5D || _space(c)) {
      if (value >= 0) out.add(value);
      value = -1;
    } else {
      return null;
    }
  }
  return Uint32List.fromList(out);
}

/// `[[35, 1], [17, 2]]` -> 35, 17: read byte by byte, a list of 188,000
/// titles decoded as JSON makes as many small lists.
Uint32List? _firstOfPairs(Uint8List b, int start, int end) {
  final out = <int>[];
  var depth = 0;
  var value = -1;
  var taken = false;
  for (var i = start; i < end; i++) {
    final c = b[i];
    if (c == 0x5B) {
      depth++;
      if (depth > 2) return null;
      taken = false;
      value = -1;
    } else if (c >= 0x30 && c <= 0x39) {
      if (depth != 2) return null;
      if (!taken) {
        value = (value < 0 ? 0 : value * 10) + c - 0x30;
        if (value > 0xFFFFFFFF) return null;
      }
    } else if (c == 0x2C || c == 0x5D || _space(c)) {
      if (depth == 2 && value >= 0 && !taken && !_space(c)) {
        out.add(value);
        taken = true;
      }
      if (c == 0x5D) {
        if (depth == 2 && !taken) return null;
        depth--;
      }
    } else if (!(depth == 2 && taken)) {
      // The number may be anything (`null`, `1.5`); the id may not.
      return null;
    }
  }
  return Uint32List.fromList(out);
}

/// [planListChanges]'s input: ids by category id.
class ListChangesPlanArgs {
  const ListChangesPlanArgs(
      {required this.saved,
      required this.changed,
      required this.removed,
      required this.order});

  /// The categories saved from the list the changes start from.
  final Map<String, Uint32List> saved;

  /// `changed`'s entries.
  final Map<String, Uint32List> changed;
  final Uint32List removed;
  final Uint32List? order;
}

class ListChangesPlan {
  const ListChangesPlan({required this.touched, required this.unsure});

  /// Categories whose rows change, with their titles' new ids in order. All
  /// other saved ones stay as they are.
  final Map<String, Uint32List> touched;

  /// Categories the changes don't place a new title in: asked on their own.
  final Set<String> unsure;
}

/// Which saved categories the changes touch. Runs on a background isolate.
/// The documented rules: changed entries go in by id, `removed` goes out,
/// then `order` is every entry of the list in its place (one that isn't in
/// it is gone); ids nobody knows are ignored (hidden categories aren't
/// saved).
ListChangesPlan planListChanges(ListChangesPlanArgs a) {
  final removed = HashSet<int>()..addAll(a.removed);
  final nowIn = HashMap<int, String>();
  for (final e in a.changed.entries) {
    for (final id in e.value) {
      nowIn[id] = e.key;
    }
  }
  HashMap<int, int>? place;
  if (a.order case final order?) {
    place = HashMap<int, int>();
    for (var i = 0; i < order.length; i++) {
      place[order[i]] = i;
    }
  }
  final touched = <String, Uint32List>{};
  final unsure = <String>{};
  for (final MapEntry(key: category, value: ids) in a.saved.entries) {
    final changedHere = a.changed[category];
    final next = <int>[];
    var differs = changedHere != null && changedHere.isNotEmpty;
    var ordered = true;
    var last = -1;
    void add(int id) {
      next.add(id);
      if (place == null) return;
      final at = place[id]!;
      if (at < last) ordered = false;
      last = at;
    }

    for (final id in ids) {
      if (removed.contains(id) ||
          (nowIn[id] ?? category) != category ||
          (place != null && !place.containsKey(id))) {
        differs = true;
        continue;
      }
      add(id);
    }
    if (changedHere != null && changedHere.isNotEmpty) {
      final had = HashSet<int>()..addAll(ids);
      var lost = false;
      for (final id in changedHere) {
        if (had.contains(id) || removed.contains(id)) continue;
        if (place == null || !place.containsKey(id)) {
          lost = true;
          break;
        }
        add(id);
      }
      if (lost) {
        unsure.add(category);
        continue;
      }
    }
    if (!ordered) {
      next.sort((x, y) => place![x]!.compareTo(place[y]!));
      differs = true;
    }
    if (differs) touched[category] = Uint32List.fromList(next);
  }
  return ListChangesPlan(touched: touched, unsure: unsure);
}
