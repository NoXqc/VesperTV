// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

import '../models/channel.dart';

/// [channels]' names in lower case for a search by letters over all of them,
/// made at the first search and kept with the name each came from (the
/// playlist editor renames a channel in place). Names with letters like ᴴᴰ
/// cost several times the search itself. For a list that stays the same:
/// keep it with the page, it goes with it.
class LowerCaseNames {
  LowerCaseNames(this.channels);

  final List<Channel> channels;

  late final _from = List<String?>.filled(channels.length, null);
  late final _lower = List<String>.filled(channels.length, '');

  /// The channels whose name holds [query] (any case), of those [only] lets
  /// through, in the list's order. An empty [query] = every one of them.
  List<Channel> search(String query, {bool Function(Channel)? only}) {
    final q = query.toLowerCase();
    return [
      for (var i = 0; i < channels.length; i++)
        if (only == null || only(channels[i]))
          if (q.isEmpty || _lowerAt(i).contains(q)) channels[i],
    ];
  }

  String _lowerAt(int i) {
    final name = channels[i].name;
    if (identical(_from[i], name)) return _lower[i];
    _from[i] = name;
    return _lower[i] = name.toLowerCase();
  }
}
