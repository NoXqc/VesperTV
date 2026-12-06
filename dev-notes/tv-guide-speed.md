# TV guide speed (2026-11-18, +838..+847, `claude/dispatcharr`)

Owner on +837 (Homatics, two Xtream playlists of ~27k live channels, ~500k movies, ~70k shows): "The live view
does look and feel a little slow", "groups and channels all three feel slow and a little glitchy". Measured by
driving the box over adb, one kind of move per 10 s `Frames:` window, with per-part timers added for it.

## What cost the time
1. **Every PlaylistManager notify rebuilt the whole TV screen** (`context.watch`). The Movies / TV Shows warm-up
   notifies every few hundred ms for minutes: 5-10 rebuilds per 10 s while just moving in the tabs, 300-850 ms each.
2. **Group counts recounted ~53k channels on every rebuild** (`notifyListeners` drops `_liveCounts`): 330-610 ms.
3. **A group change scanned every live channel of each playlist** (`liveGroupOf` per channel): ~120 ms per new group.
4. **Favourites** did the same scan for starred channels and favourited groups: ~145 ms.

## Fixes
- `TvHomeScreen` listens to PlaylistManager (`_onPlaylistChanged`) and, on the TV tab, rebuilds only when
  `PlaylistManager.liveViewSignature()` changes (computed once per notify). `_TvTopBar` reads `isLoading` itself.
  Browse tabs: every change, as before. `LiveView: changed [liveLists, edits, groups]` = what moved.
- `liveGroupCountShown`: the last counts until `_liveCountsSignature` changes, then a recount after 1.5 s quiet;
  `liveCountsShown` (ValueNotifier) repaints only the groups column. `liveGroupCount` stays exact (editor, tests).
- `PlaylistSession._liveChannelsOfGroup`: index of live channels by group, keyed by the live list, edits and the
  manager's `_liveCountsSignature` (`liveGroupsToken`). Xtream lists; M3U keeps its own path.
- `_favoritesOf`: starred channels via the cheap flag first, favourited groups from the index, playlist order kept.

## Measured on the Homatics (same moves)
| | +837 | +847 |
|---|---|---|
| Tabs moves during warm-up | 5-10 rebuilds / 10 s, 300-850 ms | 0 rebuilds |
| Stopping on a new group | 350-430 ms frames | <= 156 ms, list ready in ~8 ms |
| Favourites list | 145 ms | 8 ms |
| Channel moves | 0 rebuilds | 0 rebuilds |

Left: drawing ~24-28 ms per frame with a 59 fps channel behind the full-video guide (GPU); a legitimate
rebuild when the event-channel refresh renames ~27k channels after start (`LiveRefresh`).

## Diagnostics kept
`Frames: ... parts(max/total ms): groups=.. tabs=.. list=.. row=.. listMake=.. visible=.. favourites=.. counts=..`
(`TimedSubtree` = a subtree's build; `*Make` = the eager part of a column's build; parts inside LayoutBuilders
are their own timers). Only printed when a 10 s window had jank.

## Driving the box for measurements
Leave focus where the owner put it and check a screenshot before each step: Right in the channel list opens
full screen (`_goFullscreenIfPlaying`) and Up / Down there then zap (+847 run: wrong numbers, owner had to
bring the box back).

## Lighter guide updates + a read connection (2026-12-04, Claude, `claude/hub-wide-ready`)
Owner (Homatics, 2 playlists, 5 guides): "it feels like the app has slow down on launch", then "You can make the EPG
lighter". His logcat: a due guide update ~1 min after launch ran 507 s (blcktv 174,597 programmes in 216 s, Tuliprox
36,615 in 101 s), ~66 `SlowDb: epg insert n=1000` at 0.5-2 s, "database has been locked for 0:00:10", `MainStall ...
dbWait epg=15425ms`, `SlowDb: epg soon 17659ms`. The guide's reads waited behind the writes. Interval: "Every 3
hours" on both devices (it syncs; the last update time and the guide itself don't: each device downloads its own).
- **Every update rewrote every row** (`INSERT OR REPLACE` with a new `gen`, then `deleteStaleFromSource` deleted the
  older gens): each row's delete + insert moved its entries in both indexes, on flash.
- **Now** (`EpgDatabase.startSync` / `syncBatch` / `finishSync`, schema 4: column `h` = `rowHash` = FNV-1a 64 of
  stop + title + description, added by `ALTER TABLE`, nothing rewritten): a channel met for the first time in the
  update gets its stored rows of this guide read once (`channel_id IN (...) AND +source_url = ?`: the `+` keeps SQLite
  on the table's own key instead of the guide index), each new row is compared; same value + same guide = nothing
  written; new / changed / another guide's = `INSERT OR REPLACE` with `h`. After the whole guide was read, the rows it
  didn't send again are deleted, and its channels it no longer fills; rows that ended before the reader's window
  (`keepFrom` = `XmltvParseSetup.minStopMsFor`, catch-up days included) are left to the trim (`deleteEndedBefore`, one
  sweep) instead of one delete each. Works whatever order the guide lists programmes in (a channel's rows are read
  once, kept until the end; only what's not sent again stays in memory). A failed guide skips `finishSync` (old rows
  stay), as before. The first update after installing writes every row once (old rows have no `h`).
- **Read connection (Android only):** `EpgDatabase._readDb`: a second, read-only sqflite connection
  (`singleInstance: false`) for the guide's reads (`programmesFor`, `programmesBetween`, the sports slices, counts,
  stats); with WAL it reads the last saved state while a write runs, and sqflite gives it its own worker (main.dart:
  4 threads; one connection's calls run one after another). Fails to open or a read fails = the main connection for
  the rest of the run (`EpgDatabase: read connection ...` in Send log). Computers, iPhone and Apple TV keep one
  connection.
- Send log per guide: `EpgService: guide <host>: N programmes for ... in X s (W written, U unchanged, R removed)`.
- PC benchmark (`test/benchmarks/epg_sync_benchmark.dart`, 208,000 rows, WAL file DB on an SSD, writes cheap there):
  first update old 2.0 s / new 2.3 s (all written + the reads); same guide again 2.2 s / 0.55 s; window moved 3 h
  (8 % new) 2.6 s / 1.2 s. On the box the writes were the cost: expect more than that. Not measured on a box yet.
- Tests: test/epg_light_update_test.dart (9) + the existing guide tests (priority, filters, catch-up, hourly, free
  guides, M3U header guides, launch slice).

