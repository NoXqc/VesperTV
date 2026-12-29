part of 'vesper_tools.dart';

// `my_groups`: the viewer's own live groups for an AI (owner, 2026-11-09:
// "create a sports group and add all the sports channels from my favorites
// in it"). The same groups as hold OK > Move to group… on the TV
// (`UserGroups` through PlaylistManager): a channel moved in leaves its
// provider group and shows only there; it stays a favourite. Also orders
// channels in any group, like hold OK > Move Up / Down.

/// The live channels behind [refs] (from favorites, search, groups), and
/// the refs that aren't one.
(List<Channel>, List<String>) _liveChannelsOf(VesperToolbox box, Object? refs) {
  if (refs is! List || refs.isEmpty) {
    throw VesperToolError('Give refs: channel refs from favorites, search or '
        'groups.');
  }
  final channels = <Channel>[];
  final unknown = <String>[];
  final seen = <String>{};
  for (final r in refs) {
    final c = box.lookup('$r');
    if (c is Channel && c.isLive && seen.add(c.id)) {
      channels.add(c);
    } else if (c is! Channel || !c.isLive) {
      unknown.add('$r');
    }
  }
  return (channels, unknown);
}

/// [shown]'s index for a move [to] top / bottom / up / down (by [steps]) /
/// a position (1 = first), from [from].
int _moveTarget(String to, int from, int length, int steps) {
  final index = switch (to.toLowerCase()) {
    'top' || 'first' => 0,
    'bottom' || 'last' => length - 1,
    'up' || 'higher' => from - steps,
    'down' || 'lower' => from + steps,
    final n => (int.tryParse(n) ??
            (throw VesperToolError(
                'to: top, bottom, up, down or a position number.'))) -
        1,
  };
  return index.clamp(0, length - 1);
}

/// Channels a `list` / `order` answer holds at most (more by offset).
const _groupPage = 1000;

final _myGroupsTool = VesperTool(
  name: 'my_groups',
  description:
      'The viewer\'s own live TV groups (top of the TV tab\'s groups, like '
      'hold OK > Edit > Move to group… on the TV, and the playlist editor\'s Move / '
      'Copy to group). list: each with its channels (1000 in all; with group '
      'and offset / limit: that group page by page, next_offset = more). '
      'create: a new empty '
      'group. add: channels (refs) into a group, made if new; they leave '
      'their provider group and show only in it (still favourites if they '
      'were). With playlist: into that playlist\'s own (provider) group '
      'instead, e.g. "put these channels in Sports of playlist B". With copy '
      'true: they stay where they are and also show in that group. '
      'from_group instead of refs: every channel of that live group as the TV '
      'shows it, e.g. "copy the Documentary channels into Entertainment" = '
      'add from_group "DOCUMENTARY" group "ENTERTAINMENT" playlist <its '
      'playlist> copy true (from_playlist narrows the source). remove: '
      'channels back to their own group, copies removed (with group: only '
      'their copy in that group). delete: a group (its channels go back). '
      'order: a group\'s channels, refs first in that order, the rest after. '
      'move: a group (no ref), or a channel (ref) inside the group it is in '
      '(own or provider; group names the group for a copy), to top, bottom, '
      'up / down (steps) or a position. rename: a group (group = its name '
      'now, name = the new one): an own group, else a playlist\'s live group '
      'as the TV shows it (playlist narrows it; a name that group\'s playlist '
      'already has merges the two, like the playlist editor). '
      'TAB movies / series: the viewer\'s own Movies / TV Shows groups '
      'instead (read vesper_help topic "vod_groups" first). A title is '
      'copied in (it stays in its category, can be in several groups). '
      'categories: the tab\'s categories with counts. titles: a page (up to '
      '500) of a category\'s titles, or the whole section\'s: ref, title, '
      'year, TMDB id. list / create / add (refs, up to 500 a call) / remove '
      '/ rename / delete / order / move / reorder. Own VOD groups and '
      'provider categories share one unified tab order: move accepts any own '
      'group or provider category (group or groups, to top / bottom / up / '
      'down / before / after target / position), and reorder places a list '
      'of own groups and/or provider categories first (order), moves all own '
      'groups above or below provider categories (own_position: top / '
      'bottom), or resets (reset: true). icon: a group\'s small icon '
      '(icon). streaming: where up to 100 '
      'titles stream in the viewer\'s country (TMDB watch providers, data by '
      'JustWatch; needs the viewer\'s TMDB key). sort_by_service: the app '
      'sorts a category, several or the whole section into one group per '
      'subscription service (services: every one by default, or a list), '
      'with "Other services" and "Not on a streaming service"; first an '
      'estimate, nothing starts until confirm true. Tell the viewer "This '
      'may take several minutes or hours depending on your list size" with '
      'the estimate first. job_status / job_stop follow it. hide_categories '
      '/ show_categories: the tab shows only the own groups (ask first).',
  schema: {
    'type': 'object',
    'properties': {
      'action': {
        'type': 'string',
        'enum': [
          'list',
          'create',
          'add',
          'remove',
          'delete',
          'order',
          'move',
          'reorder',
          'rename',
          'icon',
          'categories',
          'titles',
          'streaming',
          'sort_by_service',
          'job_status',
          'job_stop',
          'hide_categories',
          'show_categories',
        ],
      },
      'tab': {
        'type': 'string',
        'enum': ['tv', 'movies', 'series'],
        'description': 'tv (default): live groups. movies / series: the own '
            'Movies / TV Shows groups and the actions categories, titles, '
            'reorder, streaming, sort_by_service, job_status, job_stop, '
            'hide_categories, show_categories.',
      },
      'groups': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'tab movies / series, move: several own groups and/or '
            'provider categories to move together in order.',
      },
      'target': {
        'type': 'string',
        'description': 'tab movies / series, move before / after: the own '
            'group or provider category to put them before or after.',
      },
      'order': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'tab movies / series, reorder: own groups and/or '
            'provider categories to place first, in that exact order (the rest '
            'follow in their current order).',
      },
      'own_position': {
        'type': 'string',
        'enum': ['top', 'bottom'],
        'description': 'tab movies / series, reorder: put all own groups '
            'above (top) or below (bottom) the provider categories.',
      },
      'reset': {
        'type': 'boolean',
        'description': 'tab movies / series, reorder: true resets to the '
            'default order (own groups first, then provider categories).',
      },
      'icon': {
        'type': 'string',
        'description': 'tab movies / series, icon: automatic (the service\'s '
            'logo when the group is one), a streaming service\'s name (its '
            'logo), a picture link (https://...) or a symbol: '
            '${GroupIcon.symbols.keys.join(', ')}.',
      },
      'category': {
        'type': 'string',
        'description': 'tab movies / series, titles or sort_by_service: one '
            'category (as categories lists it). Omit for the whole section.',
      },
      'categories': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'sort_by_service: several categories.',
      },
      'offset': {
        'type': 'integer',
        'description': 'tab tv, list with a group, or order: how many '
            'channels of the answer to skip (next_offset of the one before).',
      },
      'limit': {
        'type': 'integer',
        'description': 'With offset: how many channels (default and at most '
            '1000).',
      },
      'page': {
        'type': 'integer',
        'description': 'titles, or list with a group: the page (1 = first).',
      },
      'per_page': {
        'type': 'integer',
        'description': 'titles per page (default 200, at most 500).',
      },
      'services': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'sort_by_service: the services to sort into, each '
            '"Netflix" or "Disney Plus=Disney+" (service=group name). Omit '
            'for every subscription service found.',
      },
      'min_titles': {
        'type': 'integer',
        'description': 'sort_by_service with every service: a service with '
            'fewer titles goes into "Other services" (default 10).',
      },
      'leftovers': {
        'type': 'boolean',
        'description': 'sort_by_service: titles on no service or without a '
            'TMDB id into "Not on a streaming service" (default true with '
            'every service, false with a list).',
      },
      'include_free': {
        'type': 'boolean',
        'description': 'sort_by_service: free and with-ads services count '
            'too (default false: subscriptions only).',
      },
      'hide_categories': {
        'type': 'boolean',
        'description': 'sort_by_service: when it ends, hide the provider\'s '
            'categories so the tab shows the service groups. Ask the viewer '
            'first.',
      },
      'confirm': {
        'type': 'boolean',
        'description': 'sort_by_service: true starts it (after the viewer '
            'agreed to the estimate).',
      },
      'offers': {
        'type': 'array',
        'items': {
          'type': 'string',
          'enum': ['free', 'rent', 'buy']
        },
        'description': 'streaming: also these offers (subscriptions always).',
      },
      'country': {
        'type': 'string',
        'description': 'streaming / sort_by_service: a 2-letter country '
            '(default the TV\'s).',
      },
      'group': {
        'type': 'string',
        'description': 'The own group\'s name (for create: the new name); '
            'with playlist, that playlist\'s group.',
      },
      'playlist': {
        'type': 'string',
        'description': 'For add: put the channels in a group of this '
            'playlist (name or id) instead of an own group. For rename: only '
            'that playlist\'s group.',
      },
      'name': {
        'type': 'string',
        'description': 'For rename: the group\'s new name.',
      },
      'copy': {
        'type': 'boolean',
        'description': 'For add: copy (the channels also stay in their '
            'group) instead of move.',
      },
      'refs': {
        'type': 'array',
        'items': {'type': 'string'},
        'description': 'For add / remove / order: live channel refs (tab '
            'movies / series: title refs from titles or search; streaming: '
            'up to 100).',
      },
      'from_group': {
        'type': 'string',
        'description': 'For add, instead of refs: every channel of this live '
            'group (as the TV shows it, an own group too).',
      },
      'from_playlist': {
        'type': 'string',
        'description': 'For add with from_group: only that playlist\'s group '
            '(name or id).',
      },
      'ref': {
        'type': 'string',
        'description': 'For move: a channel ref (else the group moves).',
      },
      'to': {
        'type': 'string',
        'description': 'For move: top, bottom, up, down or a position '
            '(1 = first).',
      },
      'steps': {
        'type': 'integer',
        'description': 'For move up / down: how many places (default 1).',
      },
    },
    'required': ['action'],
  },
  run: (box, args, caller) async {
    final vodKind = _vodKindOf(_str(args, 'tab'));
    if (vodKind != null) return _runVodGroups(box, args, caller, vodKind);
    final action = _str(args, 'action');
    final playlist = box.playlist;
    await playlist.ensureLiveChannelsLoaded();
    List<Channel> channelsOf(String title) =>
        playlist.visibleChannels(groupTitle: title, category: 'tv');
    final offset = _int(args, 'offset', 0, min: 0, max: 1000000);
    final limit =
        _int(args, 'limit', _groupPage, min: 1, max: _groupPage);
    if (action == 'list') {
      final wanted = _str(args, 'group');
      final groups = [
        for (final g in playlist.userGroups)
          if (wanted.isEmpty ||
              g == wanted ||
              TitleSearch.fold(g) == TitleSearch.fold(wanted))
            g
      ];
      if (wanted.isNotEmpty && groups.isEmpty) {
        throw VesperToolError('"$wanted" is not one of the viewer\'s own '
            'groups (list without group shows them).');
      }
      // Every group whole, up to one page of channels in all: then what is
      // left of a group comes with its next_offset.
      var room = wanted.isEmpty ? _groupPage : limit;
      final skip = wanted.isEmpty ? 0 : offset;
      final listed = <Map<String, Object?>>[];
      for (final g in groups) {
        final all = channelsOf(g);
        final page = all.skip(skip).take(room).toList();
        room -= page.length;
        final next = skip + page.length;
        listed.add({
          'name': g,
          'total': all.length,
          if (skip > 0) 'offset': skip,
          if (next < all.length) 'next_offset': next,
          'channels': [
            for (final c in page) {'ref': box.refFor(c), 'title': c.name}
          ],
        });
      }
      return {
        'groups': listed,
        if (listed.any((g) => g.containsKey('next_offset')))
          'note': 'A group with next_offset has more: list again with that '
              'group and offset.',
        if (playlist.userGroups.isEmpty)
          'note': 'No own groups yet: create or add makes one.',
      };
    }
    if (box.restrictedViewer) {
      throw VesperToolError('This profile cannot change groups.');
    }
    final name = _str(args, 'group');
    String ownGroup() {
      if (name.isEmpty) throw VesperToolError('Which group? Give group.');
      for (final g in playlist.userGroups) {
        if (g == name || TitleSearch.fold(g) == TitleSearch.fold(name)) {
          return g;
        }
      }
      throw VesperToolError('"$name" is not one of the viewer\'s own groups '
          '(list shows them).');
    }

    switch (action) {
      case 'create':
        if (name.isEmpty) throw VesperToolError('Give the group a name.');
        if (playlist.isUserGroup(name)) {
          return {'group': name, 'note': 'That group is already there.'};
        }
        return {'created': await playlist.createUserGroup(name)};
      case 'add':
        final fromGroup = _str(args, 'from_group');
        final (channels, unknown) = fromGroup.isEmpty
            ? _liveChannelsOf(box, args['refs'])
            : (
                _channelsOfGroup(box, fromGroup, _str(args, 'from_playlist')),
                const <String>[],
              );
        if (name.isEmpty) throw VesperToolError('Which group? Give group.');
        if (channels.isEmpty) {
          throw VesperToolError('None of these refs is a live channel.');
        }
        final copy = _bool(args, 'copy') ?? false;
        final GroupRef dest;
        final playlistName = _str(args, 'playlist');
        if (playlistName.isNotEmpty) {
          // A provider group of any enabled playlist (the editor's Move /
          // Copy to group), by the title the TV shows.
          final s = _editorSessions(box, playlistName, allowAll: false).single;
          if (!playlist.isPlaylistEnabled(s.profile.id)) {
            throw VesperToolError('${s.profile.name} is turned off.');
          }
          await s.ensureLiveChannelsLoaded();
          final titles = [for (final g in s.tvGroups) g.title];
          final title = titles.contains(name)
              ? name
              : titles.firstWhere(
                  (g) => TitleSearch.fold(g) == TitleSearch.fold(name),
                  orElse: () => throw VesperToolError(
                      '${s.profile.name} has no group "$name" (the groups '
                      'tool lists them).'));
          dest = GroupRef.provider(s.profile.id, title);
        } else {
          var title = playlist.userGroups.firstWhere(
              (g) => TitleSearch.fold(g) == TitleSearch.fold(name),
              orElse: () => '');
          // New: made unique against the provider groups (groups are
          // picked by title).
          if (title.isEmpty) title = await playlist.createUserGroup(name);
          dest = GroupRef.own(title);
        }
        final done = await playlist.placeChannels(channels, dest, copy: copy);
        return {
          'group': dest.isOwn ? dest.title : playlist.placementLabel(dest),
          copy ? 'copied' : 'moved': [for (final c in channels) c.name],
          if (done.skipped > 0) 'already_there': done.skipped,
          if (unknown.isNotEmpty) 'not_live_channels': unknown,
        };
      case 'remove':
        final (channels, unknown) = _liveChannelsOf(box, args['refs']);
        if (name.isNotEmpty) {
          // Only the copy in that group; the channel stays where it is.
          final copies = [
            for (final c in channels)
              if (playlist.isCopyIn(c, name)) c
          ];
          for (final c in copies) {
            await playlist.removeCopyFrom(c, name);
          }
          return {
            'copies_removed_from': name,
            'channels': [for (final c in copies) c.name],
            if (copies.length < channels.length)
              'note': 'The others have no copy in "$name".',
            if (unknown.isNotEmpty) 'not_live_channels': unknown,
          };
        }
        final back = [
          for (final c in channels)
            if (playlist.placementOf(c) != null) c
        ];
        await playlist.unplaceChannels(back);
        return {
          'back_to_their_groups': [
            // The group's name on the TV (renamed in the editor or not).
            for (final c in back) '${c.name} (${playlist.liveGroupOf(c)})'
          ],
          if (unknown.isNotEmpty) 'not_live_channels': unknown,
        };
      case 'delete':
        final title = ownGroup();
        await _confirmRemote(box, caller,
            'An AI app wants to delete your group {group}.', {'group': title});
        await playlist.deleteUserGroup(title);
        return {'deleted': title};
      case 'order':
        final title = ownGroup();
        final (channels, unknown) = _liveChannelsOf(box, args['refs']);
        final now = await playlist
            .orderUserGroupChannels(title, [for (final c in channels) c.id]);
        return {
          'group': title,
          'total': now.length,
          if (offset > 0) 'offset': offset,
          if (offset + limit < now.length) 'next_offset': offset + limit,
          'order': [
            for (final (i, c) in now.skip(offset).take(limit).indexed)
              '${offset + i + 1}. ${c.name}'
          ],
          if (unknown.isNotEmpty) 'not_live_channels': unknown,
        };
      case 'move':
        final steps = _int(args, 'steps', 1, min: 1, max: 10000);
        final to = _str(args, 'to');
        if (to.isEmpty) throw VesperToolError('Give to.');
        final ref = _str(args, 'ref');
        if (ref.isEmpty) {
          final title = ownGroup();
          final groups = playlist.userGroups;
          final from = groups.indexOf(title);
          final index = _moveTarget(to, from, groups.length, steps);
          final placed = await playlist.moveUserGroup(title, index - from);
          return {
            'group': title,
            'position': (placed ?? from) + 1,
            'of': groups.length,
          };
        }
        final c = box.lookup(ref);
        if (c is! Channel || !c.isLive) {
          throw VesperToolError('Give a live channel ref.');
        }
        // A copy is listed in a group that isn't its own: group names it.
        final group = name.isNotEmpty && playlist.isCopyIn(c, name)
            ? name
            : playlist.liveGroupOf(c);
        // An own group spans every playlist; a provider group's order is
        // its playlist's (PlaylistSession.moveChannel).
        var shown = playlist.isUserGroup(group)
            ? channelsOf(group)
            : playlist.visibleChannels(
                playlistId: c.playlistId, groupTitle: group, category: 'tv');
        // Moved or copied into another playlist's group: that one's list.
        for (final p in playlist.profiles) {
          if (shown.any((x) => x.id == c.id)) break;
          if (!playlist.isPlaylistEnabled(p.id) || p.id == c.playlistId) {
            continue;
          }
          shown = playlist.visibleChannels(
              playlistId: p.id, groupTitle: group, category: 'tv');
        }
        final from = shown.indexWhere((x) => x.id == c.id);
        if (from < 0) throw VesperToolError('${c.name} is not listed now.');
        final index = _moveTarget(to, from, shown.length, steps);
        final placed = index == from
            ? from
            : await playlist.moveChannel(c, index - from, inGroup: group);
        return {
          'moved': c.name,
          'group': group,
          'position': (placed ?? from) + 1,
          'of': shown.length,
        };
      case 'rename':
        return _renameGroup(
            box, caller, name, _str(args, 'name'), _str(args, 'playlist'));
    }
    throw VesperToolError('Unknown my_groups action $action.');
  },
);

/// Every channel the TV lists in live group [group] (own or provider, by
/// the title it shows; [playlistName] narrows it to one playlist).
List<Channel> _channelsOfGroup(
    VesperToolbox box, String group, String playlistName) {
  final playlist = box.playlist;
  bool same(String a, String b) =>
      a == b || TitleSearch.fold(a) == TitleSearch.fold(b);
  if (playlistName.isEmpty) {
    for (final g in playlist.userGroups) {
      if (same(g, group)) {
        return playlist.visibleChannels(groupTitle: g, category: 'tv');
      }
    }
  }
  final sessions = playlistName.isEmpty
      ? [
          for (final p in playlist.profiles)
            if (playlist.isPlaylistEnabled(p.id))
              if (playlist.editorSession(p.id) case final s?) s
        ]
      : _editorSessions(box, playlistName, allowAll: false);
  final out = <Channel>[];
  for (final s in sessions) {
    for (final g in s.tvGroups) {
      if (!same(g.title, group)) continue;
      out.addAll(playlist.visibleChannels(
          playlistId: s.profile.id, groupTitle: g.title, category: 'tv'));
    }
  }
  if (out.isEmpty) {
    throw VesperToolError('No live group "$group" with channels (the groups '
        'tool lists them).');
  }
  return out;
}

/// `my_groups` rename, and Vesper's built-in "rename the group X to Y"
/// (owner, 2026-11-23): what hold OK on a group > Rename… does on the TV.
Future<Map<String, Object?>> _renameGroup(VesperToolbox box,
    VesperCaller caller, String group, String name, String playlistName) async {
  final playlist = box.playlist;
  final to = name.trim();
  if (group.isEmpty || to.isEmpty) {
    throw VesperToolError('Give group (its name now) and name (the new one).');
  }
  bool same(String a, String b) =>
      a == b || TitleSearch.fold(a) == TitleSearch.fold(b);
  if (playlistName.isEmpty) {
    for (final g in playlist.userGroups) {
      if (!same(g, group)) continue;
      await _confirmRemote(
          box,
          caller,
          'An AI app wants to rename your group {group} to {name}.',
          {'group': g, 'name': to});
      final done = await playlist.renameUserGroup(g, to);
      if (done == null) {
        throw VesperToolError('"$to" is already the name of a group.');
      }
      return {'renamed': g, 'to': done, 'kind': 'own group'};
    }
  }
  if (playlist.isUserGroup(to)) {
    throw VesperToolError('"$to" is one of the viewer\'s own groups: pick '
        'another name.');
  }
  final sessions = _editorSessions(box, playlistName);
  // Exact names first ("Sports" over "SPORTS" in another playlist).
  final found = <(PlaylistSession, String)>[];
  for (final exact in [true, false]) {
    for (final s in sessions) {
      await s.ensureLiveChannelsLoaded();
      for (final g in s.tvGroups) {
        if (exact ? g.title == group : same(g.title, group)) {
          found.add((s, g.title));
          break;
        }
      }
    }
    if (found.isNotEmpty) break;
  }
  if (found.isEmpty) {
    throw VesperToolError('No group named "$group" (the groups tool lists '
        'them).');
  }
  await _confirmRemote(
      box,
      caller,
      'An AI app wants to rename your group {group} to {name}.',
      {'group': found.first.$2, 'name': to});
  final playlists = <String>[];
  for (final (s, title) in found) {
    final done = await playlist.renameLiveGroup(s.profile.id, title, to);
    if (done != null) playlists.add(s.profile.name);
  }
  return {
    'renamed': found.first.$2,
    'to': to,
    'playlists': playlists,
  };
}
