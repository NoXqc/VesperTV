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


## Search's programmes: asked as you type, on an index (2026-12-08, `claude/programme-search-fast`)
Programme search (`claude/programme-search`, 2026-12-06) read every title of the next 7 days when Search opened
(`EpgService.warmProgrammeSearch` -> `SELECT DISTINCT title`) and matched them in Dart. Measured: Homatics 4.6 s per
Search open (LOG-R9AZZH); Fire Stick, 715k-programme guide during a guide update: "50128 programme titles for search in
241157 ms" plus 78 "database has been locked" (LOG-JREGT4).
- **Nothing when Search opens.** The Programmes row asks from 3 letters on (`programmeSearchMinLetters`), 400 ms after
  typing pauses (as before). test/search_lists_test.dart "opening Search asks the guide nothing; 3 letters do".
- **A LIKE sieve in SQL, ranked in Dart.** `programmeSievePatterns` (programme_search.dart): the query's first word as
  "starts with" (up to 500 titles, the best rank first) + its longest word as "contains" (up to 1000), accentable
  letters (aeiouycnsz + Greek vowels) as `_`, non-ASCII words also UPPER / Capitalized (SQLite's LIKE folds ASCII case
  only). `EpgDatabase.titlesMatching` (DISTINCT ... LIMIT, read connection), then `rankProgrammeTitles` on those few, then
  `programmesTitled` picks the airings' keys inside the index and reads only those rows (one query read every row of
  the window for `descr` first: ~330 ms at 154k).
- **Index `idx_programme_stop_start_title` = (stop, start, channel_id, title)** replaces (stop, start): every query that
  used it keeps its plan (channel_id before title keeps the launch slice's `ORDER BY stop, start, channel_id` sort-free:
  test/epg_launch_slice_test.dart); title inside makes the sieve a covering scan. New guides get it in `createSchema`; a
  guide from before builds it once (`EpgDatabase.buildSearchIndex`: CREATE, then DROP the old one) 3 min after launch,
  after a running guide update, or on the first programme search, whichever comes first. Log `EpgDatabase: search index
  built in N ms`.
- **During a guide update** (`EpgService.isLoading`): Android asks on the read connection (WAL: the writer isn't
  held up) and waits 3 s (`updateSearchWait`), one search at a time, never building the index then. Too slow, or no
  separate connection (Apple, computers) = the last answer for the same words, else none.
- Window stays now -> +7 days (cheap with the index).
- **GLOB where LIKE can't** (review, same day): a word with fewer than 2 letters left after the `_` (ecole, ete,
  idee, genies) was asked as typed and found nothing accented; such words, and ones with oe / ae, get a GLOB of each
  letter's forms (+ œ / æ). GLOB is 2-6x slower on a no-hit scan (715k, PC: 26-85 ms against 11-15), so LIKE stays
  the rule. Nothing found for a word of 6+ letters = asked again with its first 4 ("spiderman" -> "Spider-Man").
- **Index build on a Fire Stick:** 0.75 s for 710k rows on the PC; that box looks 10-30x slower: about 8-25 s once
  (estimate). Guide reads go on (Android's read connection); writes wait.
- Known differences from the in-memory match: a word written apart in the guide is found only when nothing else
  matches; ł and other accented consonants in an unaccented search; titles with combining accents; and with more matching titles than the sieve holds (500 starting with the word,
  1000 containing it), it keeps the soonest-ending ones where the old code kept the shortest names.

PC benchmark (`test/benchmarks/programme_search_benchmark.dart`, synthetic: 615,485 programmes, 2800 channels, 8 days,
WAL on disk; a quiet run):

| | old: read at each Search open | each keystroke, no index | each keystroke, with the index |
|---|---|---|---|
| now -> +24 h | 44,374 titles, 1832 ms | ~1.9 s (3.5 s no hit) | 30-43 ms |
| now -> +7 days | 227,546 titles, 2852 ms | ~2.0 s (3.4 s no hit) | 55-68 ms |

Building the index on that guide: 398 ms (PC). A guide update on its own isolate + connection (Android's writer vs its
read connection), 40 batches of 1000 rows: median 6 ms / max 13 ms with the old index, 8 / 12 ms with the new one, and
8 / 12 ms while a search runs every 300 ms (searches 4 ms meanwhile): typing doesn't hold an update up. Box numbers: not
measured yet (Send log `EpgService: programme search N titles sieved, K kept, A airings in X ms`).
