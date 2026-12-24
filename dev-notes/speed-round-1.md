# Speed round 1: same result, less work (2026-12-23, `claude/speed-round-1`)

Owner, on the interface speed audit's list: "Yes" to its safe group, with "The most important part is *No regressions* each
actions shouldn't have a causal effect". Every entry gives the answer it gave before; one commit each, each with a test that
compares old and new where that could be done. Ids are the audit's (worktree `VesperTV-claude-speedaudit`,
dev-notes/interface-speed-audit/).

## Done

| Where | Before | Now | Id |
|---|---|---|---|
| Saving a big live list | turned into bytes on the main thread (up to 0.9 s on the Homatics) | written by a helper thread (`StorageService._writeBig`), same bytes, same write-then-rename | DATA-2-2 |
| Movie / show counts | whole tables counted while holding the catalog's only connection (4.8 s) | one playlist per query, others can go in between; nothing is remembered | DATA-2-3 |
| Live group counts | one text key per channel | counted by raw group, one key per group | DATA-1-7 |
| Guide rows | all kept rows dropped each time there were 200 | only the oldest go | TV-C-4 |
| Home, profiles strip opening / closing | every row built again on each frame of 220 ms | rows made once, outside the part that resizes; no rebuild when the wallpaper is the same picture | HOME-9, HOME-5 (a) |
| Sorting a game's channels | quality worked out in every comparison | once per channel (208 -> 46 ms for 6,000 lists on the PC) | SPORTS-2 |
| TV screen, each build | the shown group asked six times, a new theme, a hidden background under the full-video guide, every channel copied to ask "none?" while an error shows | once, kept, skipped, `PlaylistManager.noLiveChannels` | TV-A-7, SHELL-8, TV-B-8, TV-B-6 |
| Back from the player | all channels scanned for a log line | "not checked" | TV-A-6 |
| Move Up / Down | the whole playlist scanned per step | the group's own index | DATA-1-15 |
| Sports Trak | Guide layout: sections worked out three times per step; the poll wrote the old matches out again; one ESPN failure line per league, day and 30 s | once per press; kept with the very map it was made from; one line per pause | SPORTS-10, -6, -13 |
| Search | a word typed over still read the shows; two settings read per card; each name looked up twice | stops there; once per row; once | SETTINGS-SEARCH-4 (a), -1, -6 |
| Picking a stream | labels read inside the sort, up to three rankings per pick | once per stream, one ranking | HUB-2-10 |
| "More like this" | an arrow worked out all of Media Hub's rows | counts the cards on screen | HUB-2-1 (1) |
| V-Musik song rows | built again at every player change | only when the row's song starts or stops being the one playing | OTHER-TABS-5 |
| Multiview > Search and add | names lower-cased for every search text | kept while the page is open | OTHER-TABS-9 |
| News | saved choices decoded dozens of times per step | once per saved text (compared by content) | OTHER-TABS-2, settings part |
| Launcher search index | every logo and name looked at on the main thread | by the helper thread that writes the lines | DATA-2-6 |
| A movie's length, the launcher rows' state | saved again every time | only when different (positions still every time) | DATA-2-8 (a), -9 |
| A picture the server refuses | its connection stayed open | the answer is read away and the connection used again | SHELL-1 (1) |
| Vesper AI listening | the whole panel built for each voice level | the orb alone | OTHER-TABS-7 (a) |

Also in it: **Page opening** (Settings > Appearance > Look, Android; SHELL-2; dev-notes/features.md), so the owner can compare
Standard, Slide (1420: a 120 ms fade) and Instant on one build; the player's touch top bar is timed in `Frames: ... parts(top=...)`
(PLAYER-5); the EPG matching page reads one guide name instead of copying the directory per row (SETTINGS-SEARCH-10).

Two older bugs found on the way, fixed: a logo link with broken escapes (`?a=%FF`) made `LauncherChannels.safeImage` throw
and stopped the whole launcher update; Sports Trak scrolled to a chip of a page already closed (debug builds only).

## Left out on purpose

- **DATA-1-8** (group colours and channel order "changed" after a settings read-back): the playlist edits beside them still
  change identity each time, so the TV screen would be built again anyway. Risk without a gain.
- **DATA-2-3 as the audit wrote it** (keep the count until the catalog changes): a count taken while an update writes would
  have stayed.
- **DATA-2-4** (sync: skip an unchanged save): that code has a history of lost lists; the gain is small.
- **News' outlet list**: saving the settings empties two tables only a full rebuild of that list fills again (place names).
- **SPORTS-6, RedZone channels once per list**: needs a sign that the list changed; not a pure step.

## Rules it leaves behind

- A value kept from a saved setting is compared with `==`, never `identical` (CLAUDE.md §10). A value kept from a list or a
  map in memory may use `identical` only when that list is always replaced, never changed.
- Something handed out as a fresh copy until now and kept from today: check that no reader edits it in place first
  (News' choices, Sports Trak's matches: none does).

## Measured for Round 2: the Trakt start-up job (audit DATA-2-5), 2026-12-24

Owner's Homatics, build 1429, a 78 Mbit/s film playing, ~2.5 min after the start. `vodTmdbIds` held the catalog's connection
for about 140 s (everything else that asks the catalog waits behind it; the film was reading from the network at the same
time), then its 91,946 titles were walked. Android's queue stood ~5 s behind around then: a reading due every 10 s came 15 s
after the last one, with the film's position right again at the next. `MainStall` said nothing: the work goes in short pieces,
and Android gets one turn per piece. The film didn't slow; a press on the remote in those seconds would have waited (not
tried). Not caused by the film or by Dolby Vision. The audit's fix (read in pages, feed each page on) stands.
