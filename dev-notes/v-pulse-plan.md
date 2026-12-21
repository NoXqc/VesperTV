# V-Pulse: every live game, one arrow away

**Approved by the owner 2026-12-21; tasks in section 8. Nothing built yet.**

Idea: sean_cap (Discord, 2026-12-21). Shape: the owner, same day: "NFL RedZone style ... a mode similar to swap mode in
Multiview", small see-through floating game windows at the bottom (score, time, logos, team colours), Left / Right = next game
with a slight delay so 2-3 games can be skipped, hold Up = leave, hold Down = a small menu (Multiview, stats / highlights).

## 1. What the viewer gets
Full-screen live TV with a strip of game cards at the bottom. One card is the game on screen.

| Press | What it does |
|---|---|
| Left / Right | Moves to the next game's card. The channel changes when you rest on it (about 0.7 s) |
| OK | On a card you are still moving to: go now. On the game on screen: show / hide the strip |
| Hold OK | Back to your home game (the one you started from, or pinned) |
| Up / Down (tap) | Nothing in version 1 but bringing the strip up: a tap must never zap out of the mode by accident |
| Hold Up | Leave V-Pulse, stay on this game |
| Hold Down | The small menu |
| Back | Strip showing: hide it. Hidden: leave V-Pulse, stay on this game |

Hold Down menu: Add to Multiview (this game + the ones you tick) / Quick stats / Highlights / Pin as home game / Which games
(all my leagues, one league, My Teams first) / Hide this game / Auto Pulse on-off (phase 2).

Ways in: a V-Pulse tile in the player's options row beside Recent; a V-Pulse button in Sports Trak's tools row beside
RedZone; assignable to any remote button or player arrow (`opt:vpulse`).

## 2. The card
Logos, short names, score, clock / period, a thin edge in each team's colour, dark see-through fill. Badges, one at a time, most
urgent first: see section 3b. Card on screen = brighter with the gold edge; the card you move to =
outline + a thin line filling during the delay. A score change pulses that card once in the team's colour.
- 5 cards at most in view, the rest scroll.
- **The strip hides itself after ~5 s.** Broadcasters draw their own score bar at the bottom: a permanent strip covers it (and
  is a burn-in risk on OLED). It comes back on any arrow, and briefly for a score or a badge in another game. Setting: Always show.
- Hide scores (Sports Trak) is respected: no score, clock or badge that gives the game away.

## 3. Rules that make it feel good
1. **The order never changes under the thumb.** Sorted once on entry (home game, My Teams, then closest games); new games join
   at the end, finished ones say FINAL and go after ~3 minutes, never while the strip has the remote.
2. **One stream at a time.** Many accounts allow 1 connection, so no pre-loading of the next game. Skipped cards never open a
   stream. The old picture stays until the new one is ready, if the player allows it.
3. **A channel that fails:** try that game's next channel once, then mark the card "No signal" and stay on the game that worked.
4. **Recent isn't flooded:** a game counts as watched after ~30 s.
5. Games without a channel in the viewer's playlists are left out. One live game only: add cards "Starts 20:00". None: say when
   the next one starts.
6. Goal alerts for games in the strip pulse their card instead of also opening a pop-up.

## 3b. Badges per sport (soccer first: it is the most popular sport, owner)
`PulseBadge` in `lib/models/v_pulse.dart` is in order of urgency; a card shows only the first that applies.

| Badge | Soccer | Football (NFL / college) | Hockey | Basketball |
|---|---|---|---|---|
| penalties | PENALTIES, shootout on | - | SHOOTOUT | - |
| scored | GOAL, 3 min after the score went up | 3 min, touchdown / field goal | GOAL, 3 min | never (too many) |
| overtime | EXTRA TIME | OT | OT | OT |
| finalMinutes | 80' or later, level or one goal apart | 4th, 5:00 or less, 8 points or fewer | 3rd, 5:00 or less, one goal | 4th, 3:00 or less, 6 points or fewer |
| redZone | - | `situation.redZone` | - | - |
| redCard | 5 min after a red card | - | - | - |
| close | 60' or later, level or one goal apart | 4th, 8 or fewer | 3rd, one goal | 4th, 8 or fewer |
| halftime | HALF-TIME | HALFTIME | INTERMISSION | HALFTIME |

- College basketball: 2nd half instead of 4th. Any other sport: only `scored`, `halftime` if the feed says so, `ended`. No guessing.
- Soccer reads home team first: use `SportsGame.first` / `second`, never away / home by hand. Clock = the minute ("73'", "90'+4'").
- Say "Soccer" in English and each language's own word (Football, Futbol, Calcio...). "Football" alone means NFL / college in English.
- A Saturday 15:00 has 10+ matches at once: league filter, My Teams first, then closest score and latest minute.
- A disallowed goal (score goes down) takes the badge away at once and never pulses.
- Auto Pulse (phase 2), soccer: shootouts, extra time, 80' or later with one goal or less. Not for a goal: it is over when you get there.

The feed (checked 2026-12-21): `status.period`, `status.displayClock`, `competitions[0].details[]` with `type.text`,
`clock.displayValue`, `redCard`, `scoringPlay`, `shootout`. Real finished games: `test/fixtures/v_pulse/` (red card, penalty goal, NFL and
NHL overtime). **Not seen yet, so must not crash and must be checked live:** half-time, extra time, shootout, a game in progress.

## 4. Honest limits
- Scores come from the feed every 30-50 s; the stream is often further behind, so a score can show BEFORE the play is on screen.
  Hide scores solves it; a "score delay" setting is a possible later extra.
- Flipping speed = how fast the provider opens a channel. V-Pulse removes the menus, not that wait.
- Commercials can't be detected.
- "Highlights" today exist only for finished games (`GameHighlights`). For a live game: scoring plays + stats. Whether ESPN's
  summary has clips during a game must be checked before promising them.
- RED ZONE exists for American football only (`SportsSituation.redZone`).

## 5. What exists already
- Live games with their channels, best first: `MultiviewSports.liveGames`. Which game a channel shows: `PlayingGame`.
- The rest-then-switch delay: `PlayerSidePanel._scheduleZap` (700 ms, already used with a remote).
- Stats window over the stream (`_openStats`), logos + team colours (Sports Trak), reminders, goal alerts.
- Multiview takes a list (`initialChannels`) and the playing stream (`handover`): both together must be checked.
- Holds: `_startArrowHold`, `HeldKeySwallow`, and `MusicHoldKeys` (some Fire TV remotes send a held arrow as many presses:
  hold Up / Down must go through that, or holds won't work there).

## 6. Must not break
- No live blur over video (CLAUDE.md section 10, frame cost): tinted, pre-drawn cards. Only a card whose data changed redraws.
- Match channels in the background: the first match on a big playlist takes seconds. Show cards from the feed at once and mark
  them ready as channels are found.
- V-Pulse owns the arrows only while it is on; the viewer's own arrow settings come back on leaving. Never on for catch-up,
  recordings or movies. Parental PIN, kids profiles and hidden channels / groups as everywhere else.
- The remote never ends up on nothing: the card that goes away hands the focus on.

## 7. Phases
1. **The mode** (what the owner described): strip, Left / Right with the delay, hold Up, hold Down with Multiview + stats + pin,
   the three ways in, settings (always show, which games). Android first behind one switch, then the media_kit player (Apple TV,
   iPhone, computers) in the same round: the strip and the logic are shared, only the player hook is written twice.
2. **Auto Pulse** (the RedZone part, off by default): goes to the hottest game by itself. "Going to Chiefs - Bills in 5 s": any
   key = stay. Never leaves a game in its own final minutes, at most one jump every 2 minutes, never away from a pinned game.
   Football first (red zone, final 2 minutes, overtime), then hockey and basketball.
3. **Extras:** "close game" alerts outside V-Pulse, highlights inside a live game if the feed has them, score delay, phone swipes.

## 8. Tasks
Both Geminis can work at the same time: no file belongs to two tasks. `lib/models/v_pulse.dart` is the contract between them:
the same file is already in both folders. **Commit it as it is; never change it.** Something missing in it = tell the owner, Claude changes it.

### Task 1: the games (GemBridge)
Folder `C:\Users\aarse\VesperTV-gemini`, branch `gemini/desktop-vpulse` (made, from main).
Files: `lib/services/v_pulse_games.dart` (new), `lib/models/sports.dart`, `lib/services/sports_service.dart`, `test/v_pulse_games_test.dart`,
`test/fixtures/v_pulse/` (there already).
1. `SportsGame` learns what the feed says and VesperTV drops today: period, clock as sent, red cards (team id + minute), shootout on.
   Optional fields with defaults; every place that copies a `SportsGame` must keep them (search `SportsGame(`); nothing else changes.
2. `VPulseGames`: from `List<LiveGameChannel>` + the previous list to `List<PulseGame>`: badges (3b), stable order (rule 1 in section 3), new games at the
   end, ended games stay 3 minutes, hidden games out, pinned game, league filter. The time comes in as a parameter: no `DateTime.now()` inside.
   No network, no storage, no widgets.
3. Tests for every cell of the table in 3b, the exact limits (79' / 80', 5:00 / 5:01, 8 / 9 points), "90'+4'", a disallowed goal, an unknown status
   text, order while games start and end, and the four fixtures through the real parser.

### Task 2: the strip and the menu (Antigravity)
Folder `C:\Users\aarse\VesperTV-vpulse`, branch `gemini/v-pulse-ui` (made, from main; run `flutter pub get` first). New files only, plus `lib/l10n/`.
Files: `lib/widgets/v_pulse/pulse_strip.dart`, `pulse_card.dart`, `pulse_menu.dart`, `test/v_pulse_strip_test.dart`, the 8 files in `lib/l10n/`.
1. Card: section 2 + the badges in 3b with their words. Works for "Man United" and for "DET", for 0 and for 124, with a missing logo, and for
   two teams with the same colour (see `TeamCardColors`).
2. Strip: at most 5 cards in view, follows `targetId` with `jumpTo`, thin line from `rest`, hides / shows with `stripVisible`. It draws only: it
   catches no keys (the player does).
3. Menu: section 1's list, one press per choice, focus always somewhere, Back closes it. Leave Auto Pulse out (phase 2). Highlights only for `ended`.
4. No live blur, no animation that runs for ever, one layer per card: only the card whose data changed is drawn again (CLAUDE.md section 10).
5. Tests with a fake `PulseController`. A small demo page is fine for trying it on the box, but don't commit it.

### Task 3: into the player (Claude, after 1 and 2 are committed)
Branch `claude/v-pulse`: merges both, then the controller (keys with holds that survive Fire TV remotes, the 0.7 s rest, failed channel = next channel,
Recent after 30 s), Android player, media_kit player, Multiview with several games, the ways in (options row, Sports Trak, `opt:vpulse`), settings
(Always show the strip: off by default; which games), docs, full test suite.

### Task 4: the box (Antigravity builds, the owner tests)
Section 9, and one evening of live soccer to check half-time, extra time and shootouts against 3b.

### Task 5: see-through cards in team colours (Antigravity)
Owner on box build 1375 (photo): "The card is blend and not a transparent pill style with teams colors as I was hoping."
Folder `C:\Users\aarse\VesperTV-vpulse`: `git switch -c gemini/v-pulse-card claude/v-pulse`, then `flutter pub get`.
Files: `lib/widgets/v_pulse/pulse_card.dart` and `test/v_pulse_card_look_test.dart` (new). Nothing else.
1. Why it looks plain: the fill is almost solid black (`0xE3` / `0xD6` / `0xBD`) and the team colours are an 18-26 % wash that is gone by the middle.
2. Wanted: a see-through pill. The match shows through; each team's own colour is clearly there (`TeamCardColors`, `tone`), rounder corners. Text stays
   readable over bright grass, snow, ice and a dark picture: darken softly behind the text only, not the whole card.
3. Keep: size, texts, badges, the pin, the "No signal" state, gold edge = playing, pale edge = target, the flash on a goal, the rest line.
4. No `BackdropFilter`, no `ImageFiltered`, no repeating animation; soft parts are drawn once into a small picture and reused
   (`TeamMatchBackground` in `team_match_card.dart` shows how; use it for ideas, don't change it).
5. Show the owner pictures of 2-3 versions over a real bright and a real dark game picture (playing, target, plain; App State - MTSU, two teams with
   the same colour, a missing logo) and **wait for the owner's choice** before you finish. Flutter can't blur the video behind the card: don't promise frosted glass.
6. Don't touch `pulse_strip.dart`, `pulse_screen_light.dart`, the session or the player: Claude is in them.

### Task 6: the help texts (GemBridge)
Folder `C:\Users\aarse\VesperTV-gemini`: `git switch -c gemini/desktop-vpulse-help claude/v-pulse`.
Files: `docs/remote.html`, `dev-notes/features.md`. Nothing else (`guide.json` is made by a script: Antigravity or Claude runs it).
1. `remote.html`: rows for V-Pulse in the same form as the rows around them: what it is, the two ways in (player options, Sports Trak's V-Pulse button),
   every button, and Settings > Always show. Take each key from the code (`VPulseKeys` in `lib/services/v_pulse_session.dart`), not from this plan.
2. `features.md`: one section "V-Pulse": what the viewer gets, the rules (one stream, 0.7 s rest, a dead channel, Recent after 30 s, when a badge shows), the files.
3. Say plainly: Android TV with a remote only for now; one provider connection is enough; only games with a matched channel show.
4. Something in the code that looks wrong or differs from this plan: tell the owner, don't fix it.

### Task 7: choose the channel of a game (GemBridge)
Owner: "I'm sure users would like a way to select a source for each matches if needed."
Folder `C:\Users\aarse\VesperTV-gemini`: `git switch -c gemini/v-pulse-channel claude/v-pulse`.
Files: `lib/widgets/v_pulse/pulse_menu.dart`, `test/v_pulse_menu_channel_test.dart` (new), `docs/remote.html` and `dev-notes/features.md` (V-Pulse parts).
Nothing else: the engine is ready, no change in the session, the player, the strip or `lib/models/v_pulse.dart`.
1. The Hold Down pill gets one more button after Game stats: `tr('Change channel')` (the string exists in all 8 languages: add none), only when the
   game has 2 or more channels (`_game.live.matches`). Its `detail` = the name of the channel it plays on.
2. OK opens a new page of the pill (`_MenuPage.channel`), built like the "Which games" page: one button per match, best first, each channel once
   (by `channel.id`). If `controller.channelOf(id)` is not among them (picked elsewhere), it comes first. The current one is marked (`on:`), and
   the remote starts on it.
3. Picking one: `widget.onClose()` first, then `widget.controller.chooseChannel(_game.id, channel)`. That plays it and remembers it for this game.
   Picking the current one only closes the menu.
4. Back goes from the page to the button it came from. The page counts as `PulseMenu.idlePicking` (it does by itself through `_openPage`).
   The list can change while the page is open (`_onControllerChanged`): the remote must never be left on a button that is gone.
5. Tests: the button is hidden with one channel; the list, its order and the marked one; picking calls `chooseChannel` once and closes; Back;
   the focused channel disappearing. The fake controller in `test/v_pulse_strip_test.dart` shows how (copy what you need, don't edit that file).
6. `remote.html` + `features.md`: one sentence each where the Hold Down menu is described. `features.md` also: the menu goes by itself after 6 s.
7. Not in this task: a list of all channels, and changing a team's channel for good.

### Task 8: Apple TV (Claude, 2026-12-21, done)
`DesktopPlayerScreen` with the same mixin + `PulsePictureWatch`; see dev-notes/features.md "V-Pulse". Left: iPhone (touch), computers (mouse).

## 9. Box test before anyone else gets it
An evening with 5+ live games: skip 3 cards = exactly one channel opens; 20 flips in a row; a dead channel; a game ending while its
card is focused; 1-connection account; holds on the Homatics and on a Fire TV remote; Hide scores on; frames while a 4K60 game plays.

## 10. Decided by the owner (2026-12-21)
1. The strip hides itself after ~5 s; a setting **Always show** keeps it.
2. A tap on Up / Down only shows the strip.
3. Auto Pulse is phase 2 and off by default.
4. Soccer is in from the start.
