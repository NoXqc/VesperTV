# Features worth knowing (behaviour that is easy to break)

Read before changing guide/Multiview/profiles/palettes/backup-server logic.

## 12. Features worth knowing
- **Group Management search (2026-10-21):** TV/Movies/TV Shows have independent, session-only
  prefix searches (`group_management_screen.dart`). Case-insensitive, narrows on each character;
  whitespace around the query and leading whitespace in group titles are ignored. Keeps provider
  order and includes hidden groups. Search resets list scroll to the top; Clear restores all groups.
  While filtered, Show results / Hide results applies only to matching titles; unfiltered buttons
  retain Show All / Hide All. Search fields use TvTextFieldGate; submit focuses Show results or
  Clear search for no matches. Number-key tab shortcuts are inactive while search has focus, so
  numeric group prefixes can be entered. Existing deferred initial-download behavior is preserved.
- **Search: one result per movie / show + "Choose a source" (2026-11-28, `claude/search-sources`,
  Discord request):** a provider's copies of one title ("4K: X (2026)", "4KDV: X (2026)", "X (2026)")
  are one result in Search's Movies / TV Shows rows (`SearchScreen._buildTitleRow` / `_buildSeriesRow`).
  `services/search_title_groups.dart`: `groupSearchTitles` groups by `searchTitleKey` (`searchTitleParts`
  = `cleanDisplayTitle` + a " - 2026" year, folded by `TitleSearch.key`: case / accents / punctuation)
  and year ("(2026)" / "[2026]" / " - 2026", else the catalog's release year); different years stay
  apart, and so does a copy without a year when the others have different years. Language-tagged
  copies ("EN - X", "FR - X") group too (the row shows the full name). `titleQualityOf` = the tag:
  4K DV > 4K HDR > 4K > HDR > FHD > HD > SD > none (DV / DoVi / Dolby Vision, 4K / UHD / 2160p,
  HDR / HDR10(+), FHD / 1080p / Full HD, HD / 720p, SD / 480p / 576p; HD / SD / DV in capitals only).
  `cleanDisplayTitle` also drops "HD:", "SD:", "1080p:", "H265:", "DOLBY VISION:" prefixes and a
  trailing "Dolby Vision" now (title pages show the same clean title). Card with 2+ copies: clean title
  + year, "N sources", best tag; OK / tap = `showSearchSourceMenu` (`widgets/search_source_menu.dart`,
  `showGlassMenu` + `TvDialogOption`, first row focused): gold tag, playlist name (only when the
  copies span playlists, else "IPTV"), the provider's full name; the copy in `PlaybackService
  .recentlyPlayed` (episodes by `seriesId`) first, then best picture. One copy = the card and OK as
  before. Grouping runs only on the shown results (DB search max 200 per row), cached per result
  list (`_grouped`); Live TV and Media Hub results are never grouped. Tests: search_title_groups_test,
  search_source_menu_test.
- **Timeline guide** (Settings > Theme > Live TV guide = `guideViewMode` 'live'|'timeline'):
  `_TimelineGuide*` in tv_home_screen.dart. Left/Right step 30-minute slots (`moveHorizontal`),
  Up/Down keep the time column (live "now" for a currently-airing block), entering from groups and
  returning from fullscreen restore focus at the current time, long blocks keep a sticky label, rows
  with no EPG show a placeholder, hold-Select opens a favourite/hide menu. "Live" = compact
  now/next list with details below.
- **Select = preview, Select again = fullscreen (1.0.9+246):** on the Timeline guide and the plain
  Live list (remote, touch, mouse alike) `TvHomeScreen._previewOrOpenChannel` plays the channel
  in the corner preview box; pressing the *now-playing* channel again goes fullscreen. Owner's
  request (changing channel meant fullscreen + back). Deliberately **not** a timed double-press
  (would delay every press ~300 ms, remotes misread timing); a quick double press still works
  as two presses. `_previewChannelId/_previewFuture` make a fast second press await the first
  `play()` (black-screen race). The plain list hands the playing row `_currentChannelFocusNode`,
  so focus is re-requested after the swap. Windows: `DesktopMiniPlayer.play()` starts the stream
  in the holder (reuses its `Player`, own completed→reopen), fullscreen = `take()` + push
  `DesktopPlayerScreen(existingPlayer:)` — no restart. History dialog / Continue Watching still
  go straight to fullscreen (`_selectChannel`).
- **Full-screen video behind the guide (1.0.10, Android only):** Settings > Theme, shown when
  the guide is Timeline (`guideFullVideo`, key `vesper_guide_full_video`, off by default).
  `TvHomeScreen._fullVideo` (TV tab, landscape, not Windows — playing or not): the video is one
  `Positioned.fill` layer behind the whole screen and the corner box is left **empty** (never two
  views of the same controller — the filter bar skips its box too). Guide = 3 rows at the bottom
  (SafeArea bottom 4), `_fullVideoScrim` (same wrapper always, only the colour changes, so columns
  never remount), lighter "now" blocks (`translucent`), tabs/groups columns hidden completely at
  depth > their own (`_collapsible` width 0, child laid out at >= 56 px and clipped), description =
  small card pinned top-right (`_buildFullVideoNowCard`, pending-resume channel when idle).
- **Fullscreen side panel (1.0.10, Android):** Left in `PlayerScreen` (live, no bar focused) opens
  `PlayerSidePanel` — Last channels / My Teams (today's games of followed teams) / Live now (live
  games of active leagues). Left no longer exits: **Back only** (PopScope closes the panel first).
  Explicit key dispatch from one Focus (Left/Right tabs, Up/Down rows, OK plays the channel or the
  game's best match). `savedSportsLeagues()` is shared with the Sports tab; one static
  `SportsChannelMatcher` per session.
- **Movies/TV Shows tab stops a background live channel (1.0.10, Android):**
  `_parkLiveChannel` stops it and makes it the pending-resume channel, so the pill + hold-Right
  restart it. Windows not done (its pill only resumes a running session).
- **Player controls:** a primary row plus a secondary row revealed by pressing Down again (a chevron
  hints it exists); every icon button has a text label; top row shows quality (HD/FHD/4K), FPS and
  audio-channel (e.g. 5.1) badges. "Multiview" button opens Multiview with this channel preloaded.
- **Multiview:** 2 stacked screens or 4 (2x2), toggled by the "2 screens / 4 screens" button in
  the top bar (Up from the top row; remembered in `vesper_multiview_quad`). On entry a popup
  explains one-connection-per-screen, with "Don't show this again" (`vesper_multiview_hide_tips`).
  Select = move audio (volume only), hold Select = Full screen / Reload / Change channel / Remove.
  Keeps the screen awake. Channel picker: group list + search + the current programme under each
  channel; Right from a group lands on the first channel (not the search field — Fire OS keyboard).
  **Presets (2026-11-28, owner: "save preset for multiview on all platform - up to 5 presets"):**
  header **Presets** (Android `MultiviewScreen`, computers / iPhone / Apple TV `DesktopMultiviewScreen`,
  same menu: `widgets/multiview_presets_menu.dart` `showMultiviewPresets`). A preset
  (`services/multiview_presets.dart`, `MultiviewPreset`) = channel ids + names (live only), equal screens
  (closed up) or 1 + 3 (the four places, null = empty), the screen with the sound. OK opens one: channels
  already playing keep their player (moved, no reconnect), the others close before the new ones open one at
  a time; ids missing = found by name, else left out ("N of this preset's channels weren't found"). Hold
  (`HoldToActivate`: remote repeats, mouse hold, touch long-press) = Rename… / Replace with these screens /
  Delete. 5 max: Save asks which one to replace. Opening Multiview empty (no channel, no handover) with
  presets shows the menu first. Stored per viewer in `vesper_multiview_presets` (JSON object
  `{"presets": [...]}`), live-sync key, ids remapped by sync (`_SyncPlaylistRemap._json`). Portrait phone:
  first 2 channels, equal screens. Log `MultiviewPresets:`. test/multiview_presets_test.dart.
  **Picture-in-picture (2026-11-30, .r.o.m.a.n. on Discord: "a PiP mode with up to 3 PiP's on the right overlaying
  a full screen"):** third layout after Equal / 1 + 3 (header button cycles them; computers: the Layout menu),
  remembered in `vesper_multiview_pip` (device key, like `vesper_multiview_main`), saved in presets (`pip`, left out
  of the JSON when false so older apps read equal / 1 + 3). Geometry `multiviewSlotRects(pip: [...])` (shared):
  cell 0 = the whole area, the listed small cells (1-3, those with a channel or being picked) on the right edge,
  ~24 % wide, 16:9, bottom first; no empty boxes over the picture, so **Add screen** (header / screen menu,
  `_addPipScreen`) shows the place only while the picker is open. Same 4 places as 1 + 3 (`_bigLayout`): Swap mode,
  Move to the big screen, hold OK = swap / full screen; removing the big one moves the first small one up. The
  D-pad finds small screens by no direction (they sit inside the big one's rect): `_pipKey` (both screens) =
  Right / Down from the big one -> the bottom small one, Up / Down among them, Left -> the big one, Up past the
  top -> header. Paint order: cell 0 first. Android native tiles: SurfaceViews have no order among themselves,
  so a small screen's hole reports `overlay` and `MultiviewTiles.restack` puts its SurfaceView in the media
  overlay layer (`setZOrderMediaOverlay`; the surface is made again: INVISIBLE 32 ms -> VISIBLE, ExoPlayer
  re-attaches on surfaceCreated). A swap restacks the two players that changed role (a short blink). Logs
  `Multiview: layout ...`, `DesktopMultiview: layout ...`, native `tile N over the other tiles`. Tests:
  multiview_layout_test, multiview_presets_test, desktop_multiview_test, desktop_multiview_remote_test.
  **Full-screen bar (2026-11-29):** a screen in full screen, Down = its bar (Pause / Play, skip by the Skip step,
  Audio track, Subtitles, Stream sources, Reload, Exit full screen; `widgets/multiview_bar_button.dart`). Android
  `MultiviewScreen` also arms Live pause & rewind on a live screen (`LiveTimeshift.arm(tile: true)`); computers /
  iPhone / Apple TV (`DesktopMultiviewScreen`) skip files only (mpv has no live copy). Computers / iPhone get full
  screen from the screen's hover bar (button next to Reload): mouse move / tap = the bar, double-click / Esc = back.
- **Settings > General** (`general_settings_screen.dart`): Android-only "Resume last channel at
  startup" (default on, `vesper_resume_last_channel_at_startup`) and "Show the Multiview tip"; on
  every platform a **History** section: "Clear search & channel history" (recent searches + live
  channels in History) and "Clear Movies & TV Shows history" (VOD/episode entries in the recently-
  played file + the active viewer's saved positions/durations). Active viewer only. Home
  for future small switches (candidates: start-on tab, picture fit, audio language, 12/24 h, confirm
  on exit). Channel up/down in the player is deliberately not done yet — owner wants a better
  scheme adapted to this app first.
- **Welcome prompt:** brand-new users (no playlists) get "Hey beautiful Human, Welcome to
  VesperTV" with Add Playlist / Skip for now.
- **Hide individual live channels** (per playlist, `hiddenChannels`), unhide in
  Settings > Playlist Manager > Hidden Channels. Group hiding is separate. Hold Select on a movie/
  TV group offers **Expand catalog** (full-screen poster grid), Favourite, Hide.
- **Movies/TV Shows:** hero + poster rows; hero description fetched after a 400 ms dwell and cached
  in `PlaylistManager` (shared with the detail screens).
- **Backup servers:** connect tries last-working → main → backups (one pass); live stream *open*
  failures retry other servers. Mid-stream drops do not fail over. Sticks to last-working server.
- **Palettes:** duo-tone `primary`/`secondary`; optional `highlight` is wordmark/swatch decoration
  only. `isMinimal` (Platinum) = flat black with translucent-white glass focus;
  `trueBlack` (Dark / Gold) = hand-built scheme; `vivid` (Neon Green, Aqua, Red, Blue)
  keeps the raw accent as `primary` with black text on solid accent fills rather
  than seeding it into a pastel. Red uses vermilion F45145 / crimson C52C42;
  Blue uses royal blue 4C8DFF / cobalt 2563EB. Blue replaces Habs; old `habs`
  and `green_orange` ids resolve to `blue` when read, leaving viewer storage and
  imported backups untouched. Red is separate from the existing Rosé palette.
- **Viewer profiles** (`ViewerProfile`, `ViewerProfileService`): several viewers sharing one
- **Profile cards/photos and copying Main:** see `dev-notes/profile-cards-photos.md` for
  the new create/edit flow, LAN-only avatar upload, storage/backup and copy-key table.
  device's playlists, each with their own favorites/hidden-groups/watch-history. Main's data lives
  under every *existing* unsuffixed storage key, completely unchanged — never add a step that
  rewrites Main's keys on upgrade; a second-or-later viewer's keys get `__vp_<id>` appended by
  `StorageService._vk`/`_vkp` instead (position/duration keys keep the suffix at the very end, not
  after the prefix, so `clearCache()`'s `startsWith` sweep still catches every viewer's). A
  restricted ("kid") viewer uses a *shown-groups allowlist* (`keyShownGroups`), not the blocklist
  every other viewer uses — see `PlaylistSession._loadViewerScopedState`'s doc comment for why a
  new category must default to hidden for them, not visible. Since 2026-11-23 that set is
  `_KidsHiddenGroups` (playlist_session.dart): hidden = not on the allowlist, *whether or not the
  playlist lists the group*. The old "listed groups minus allowed" let a kid's global search find
  movies left in the catalog under a renamed / dropped category, Uncategorized channels, editor
  renames and every group before the list loaded (Discord report; `test/kids_search_test.dart`).
  Allowed = an allowlist title or its editor name; own groups / NUL move titles pass (the manager
  only gives them for a channel from an allowed group). **Adult-named groups (2026-11-24, LOG-GT8TZG):**
  `utils/adult_groups.dart` `isAdultGroupName` (XXX, ADULT, PORN, 18+, +18, any case; the same words
  What's New skips in SQL) = always hidden on a kids profile, even on its allowlist (Show All, an
  allowlist from before, Vesper AI `allow_groups`, the editor name of such a group). A parent had
  pressed Show All and hidden only the TV tab's adult group; the adult movies sat in their own Movies /
  TV Shows groups. Showing one never saves it (`_applyGroupHiddenChange`), the allowed count leaves
  them out, the Groups page shows a padlock + "Always hidden on a Kids profile" (tap = why). Regular
  profiles are unchanged. Media Hub on a kids profile: every source
  is off until turned on for that profile (`ArchiveService.isKidsProfile`: no saved per-profile
  Enabled = off; a source added while it is in use is turned on for it), and the Media Hub's own
  Sources / Servers buttons ask the PIN (`ArchiveScreen._openWithPin`).
  **Which profiles get a Media Hub source (owner, 2026-11-24, `claude/source-profiles`):** people sharing
  a box want their own add-ons / Stremio account. The sources list stays shared (`vesper_archive_sources`);
  each profile's Enabled lives in its `vesper_archive_source_prefs` (per viewer). `widgets/source_profiles.dart`:
  a **Profiles** row (only with 2+ profiles) on Add a source (link field) and Import from Stremio (the
  "For" choice, default = every regular profile + the kids profile in use) and in a source's options (its
  current profiles, `ArchiveService.profilesWith`). The picker: Only this profile / Every profile / one tick per
  profile; ticking a kids profile asks the PIN unless a kids profile is in use. `setSourceProfiles` /
  `_forProfiles` write EVERY profile's Enabled (`StorageService.get/setArchiveSourcePrefsJson(viewerId:)`)
  and set the shared `enabled` to "every regular profile has it", so a profile made later gets only those.
  Prefs are written before a new source is saved (no profile sees it come and go); the kids "added here = on
  here" rule no longer overrides an explicit choice (`putIfAbsent`). An add-on already added by another
  profile is turned on for the chosen profiles (or the one in use) instead of "Already added"
  (`addSourceProfiles`, `AddonImportResult.nowOn`; Stremio's list ticks the ones off for this profile:
  `hasSourceOn`). Media servers / Trakt / Simkl: options > Profiles after connecting. Remove is still for
  everyone. Tests: source_profiles_test, source_profiles_picker_test.
  **Playlists per profile (owner, 2026-12-01, `claude/playlist-profiles`):** "I enabled two playlist on my main
  profile and they got enabled on my wife's profile": Settings > Playlists > Playlist enabled was the household
  `PlaylistProfile.enabled`. Now each viewer has an OFF list (`vesper_playlists_off` + `_vk`,
  `StorageService.get/setPlaylistsOff(viewerId:)`, synced, ids remapped in `matchSyncPlaylists`, applied live via
  `applyActiveViewer`). Shown for a viewer = `enabled` AND not on their list (`PlaylistManager._shown`,
  `isPlaylistEnabled`, `shownProfiles`); `enabled` stays "some profile uses it" = loaded, updated, guides read /
  paired, Update Content (`_loadedSessionsSorted`, `isPlaylistLoaded`). The switch = `setPlaylistShown` (the profile
  in use; on for a playlist off for everyone = on for this profile only, the others get it on their list; off on the
  last profile = `enabled` false and every list cleared, as the one switch did) + a **Profiles** row under it
  (`SourceProfilesRow`, 2+ profiles: `playlistViewers` / `setPlaylistProfiles`). Hidden for the viewer: TV tab +
  guide (in `liveViewSignature`), Movies / TV Shows, Search, Favourites, catch-up, name events, Media Hub IPTV
  copies, cast panel, expiry notice, Sports Trak preferred playlist, Vesper tools; playing one of its channels is
  refused (`PlaybackService.play`, "This playlist is off for this profile ..."; mpv: `openDesktopStream` refuses a
  playlist on the viewer's own list via `desktopPlaylistOff` = `isPlaylistOffForViewer`, set in main.dart: Top Shelf,
  Recall, anything holding a Channel). Recall leaves them out (`PlaybackService.recentLiveChannels`; mpv's run list
  `_DesktopLiveHistory` starts again on a profile switch: it was one list for the whole run). A new profile's list = every regular profile's list together
  (`copyMainToViewer`: a playlist kept for one person stays theirs). Kids allowlist unchanged on top. Household:
  Playlist Priority, channel linking, playlist editor, EPG settings. Tests: playlist_profiles_test (9).
  **Tabs + Minimalist per profile (owner, 2026-11-25, `claude/profile-tabs`):** his wife's profile turned
  Minimalist on, hid Movies / TV Shows and showed the Media Hub, and his profile had it all too: Settings >
  Interface > Tabs (Home, Live TV, Movies, TV Shows, What's New, Sports Trak, Media Hub, Recordings, Multiview)
  and Minimalist (+ its "before" snapshot) were bare device keys. Now `_vk` like the palette;
  `reloadPaletteForViewer` reloads them on a switch. `_migrateViewerTabs` copies the old device value once to
  every existing profile (marker `vesper_viewer_tabs_migrated`), so nobody's tabs change with the update; a
  profile made later starts with every tab. With 2+ profiles Minimalist leaves the device's own settings alone
  (Launch with profiles selector, Open on, Keep groups open): its hidden tabs already send that viewer's start to
  TV (`effectiveStartSection`). Still device-wide: Sports Trak off, Hide the catch-up group.
  test/profile_tabs_test.dart. `CatalogDatabase`'s own `is_favorite`
  column stopped being the favorite source of truth — `PlaylistManager` injects a live callback
  (`isVodFavorite`/`isSeriesFavorite`) instead; only write that column while Main is active.
  `ViewerProfileService.requireUnlock` is the single PIN choke point for *opening Settings at all*
  from a restricted profile; any direct, non-Settings control that can un-hide something (the TV
  live-channel long-press menu's "Unhide") needs its own `requireUnlock` check. A profile switch
  (`switchTo`) stops playback *before* flipping the active viewer id, then calls
  `PlaylistManager.applyActiveViewer`/`PlaybackService.reloadForViewer`; it only shows because
  `main.dart` wraps the home screen in `Consumer<ViewerProfileService>` keyed by the active viewer's
  id, which remounts the home screen from scratch.

- **Add Playlist > "From phone"** (test build +216, uncommitted): the TV shows a QR code; the phone
  fills `assets/pair/pair.html` and the details land in the M3U/Xtream fields (nothing is saved
  until the user presses Add Playlist). `PhonePairingSession` (`lib/services/phone_pairing_service.dart`),
  UI `widgets/phone_pair_panel.dart`. **Wi-Fi path (default):** a one-session `HttpServer` on the
  TV's private IPv4, random port, 8-char token URL `http://<ip>:<port>/p/<token>`; deliver the
  result only *after* the HTTP response is closed (closing the server force-drops the connection —
  the phone showed a failure for a send that worked). **Relay path** (button "Phone not on this
  Wi-Fi?"): QR = `kPairRelayBase/p#<sessionId>.<key>`; the phone AES-GCM-encrypts in WebCrypto
  (needs HTTPS), PUTs ciphertext; the TV polls every 2 s only while that code is shown and decrypts
  with `cryptography`. Relay server = `tools/pair_relay/` (stdlib Python, memory-only, no logs), live at
  `https://pair.vespertv.app` since 2026-10-13 (own nginx block + cert; see that folder's README).
  An HTTPS page can't call the TV's plain-HTTP LAN address (mixed content), so the two paths need
  two codes — no automatic fallback. The panel hides the Status pane and the resume pill.
- **Resume pill switch:** Settings > General > "Show the 'Hold > to resume' reminder"
  (`vesper_show_resume_pill`, device-wide, default on) → `LiveResumeHint.pillEnabled`; screens hide
  it temporarily with `LiveResumeHint.hideWhileMounted()` (Sports, the phone-pairing panel). Both
  pills check `LiveResumeHint.pillAllowed`. Hold-Right still resumes when hidden.
- **Languages (English + French 1.0.4+227; Spanish + Italian added 2026-10-14, +236, unreleased):** es.dart/it.dart mirror fr.dart's 588 keys (check with a key/placeholder diff); `{s}` plural strings are rephrased in es/it (canal/canales, giorno/giorni don't take an 's'); `trSports` has per-language words/ordinals (`_sportsLanguages`); `trPlural` treats 0 as singular only in French. `lib/l10n/l10n.dart` — English text in
  the code is the key: `tr('Settings')`, placeholders `tr('Season {season}', {'season': n})`,
  `trPlural(n, one, other)` (French treats 0 as singular), `trSports()` pattern-translates ESPN's
  English statuses/standing lines ("Final/OT" → "Fin/Prol.", "Top 5th" → "Haut 5e").
  `lib/l10n/fr.dart` (`kFr`) holds the French; a missing key falls back to English. Not gen-l10n
  on purpose: many strings live in services/dialogs without a BuildContext. Setting: Settings >
  General > Language (Automatic / English / Français), device-wide key `vesper_language`, applied in
  `main()` before `runApp` (splash is translated too). Changing it pops to home, and main.dart keys
  home on `viewerId|L10n.code` so the whole UI remounts. `Intl.defaultLocale` follows it (dates via
  `DateFormat.MMMEd()`/`jm()` are locale-aware; French gets 24 h). `flutter_localizations` (needed
  `intl` ^0.20) translates Flutter's own widgets. **Rules:** wrap every new user-visible string in
  `tr()` and add its French to `fr.dart` (same placeholders); never `tr()` a string that is also an
  id in logic (tab ids 'TV'/'Movies'/…, group 'All'/'Favorites', standings column labels, palette
  labels) — translate those at the display site (`Text(tr(tab))`). Québec French, short forms on
  narrow TV labels (MAJ, PJ/V/D/DP, NIP). Data from providers/ESPN (channel, team, league names)
  stays as-is.
- **European Portuguese (2026-11-26):** `lib/l10n/pt.dart` (`kPt`) by Ricardo Simões (GitHub PR #19, Portugal; 
  informal "tu", Portugal's terms: ecrã, ligação, fornecedor, comando, Fontes, Diferido), started from es.dart on 11-24; the 76
  strings added after that were filled in by Claude in his style (marked block at the end of the file, for his review).
  Wired like Ukrainian: `l10n.dart` (import, `Locale('pt')`, `_dictionaries`, `_ptOrdinal` `2.º`, Sports words), Settings +
  Vesper AI language pickers (`Português (Portugal)`), `VoiceInput.language` `pt-PT`. A Brazilian device (`pt`) gets it too.
  test/l10n_portuguese_test.dart (coverage vs French, placeholders, UI + scores).
- **Polish (2026-11-12, unreleased):** `lib/l10n/pl.dart` (`kPl`, machine-authored, not native-reviewed) mirrors the 2,466 keys of the other
  dictionaries; `test/l10n_polish_test.dart` checks key coverage, placeholders and plurals. Wired in `l10n.dart` (locale, `_dictionaries`,
  `_plOrdinal`, `_sportsLanguages['pl']`), the General-settings picker (`settings_catalog.dart` `languages`), the Vesper AI `language` setting
  and `VoiceInput.language` (`pl-PL`). **Plurals:** Polish has three forms (1 / 2-4 / 5+), so `trPlural` looks up `"$other#few"` in `kPl` for
  2-4 (22-24 ... but not 12-14); the plain `other` key is the 5+ form. Most count strings are written as `"Groups: {n}"` to dodge declension, and
  the English `{s}` plural marker is dropped (the Polish test ignores `{s}` after a letter). **Not Polish:** the built-in voice commands
  (`vesper_commands.dart` understands EN/FR/ES/IT/DE/EL only, so the example commands stay English in the texts) and the Media Hub stream-language
  list (`stream_languages.dart`, `archive_playback_settings.dart`). README / site still say six languages: update them when it ships.
- **Phone mode (1.0.6+232, 2026-10-14):** one APK for everything — no separate phone build
  (same `applicationId`, one updater asset, one Downloader code). `TvHomeScreen` adapts:
  portrait + width < 600 (`_compact`) shows one column at a time via an `IndexedStack`
  (`_phonePage` 0 tabs / 1 groups / 2 content, keeps scroll positions), a "← title" header, Back
  walks 2→1→0 then asks to exit; tab tap → groups, group tap → content; starts (and lands after
  rotating to portrait) on the content page. Live region in portrait = 16:9 video on top, list or
  Timeline below. Landscape phone = the TV layout; on touch/mouse (`!isTelevision`) picking a group
  moves focus into the content so the tabs/groups collapse, and tapping a collapsed strip expands
  it (`_collapsible`, wrappers always present so the column never remounts). Layout "auto" now
  always uses `TvHomeScreen`; only Layout = "Phone" still shows the old `HomeScreen` (to delete).
  Add Playlist stacks its 3 panes in one scroll page when width < 600; My Teams stacks list over
  details; Standings keeps every column and scrolls sideways on touch (TV still drops columns —
  a remote can't scroll sideways). Tested on the owner's Xiaomi (`2509FPN0BC`, 1200x2608 @480dpi,
  adb serial `4ec647bc`). Ideas not done: narrower Timeline channel column in portrait, hide the
  resume pill when the preview already plays that channel, other Sports screens in portrait,
  delete `HomeScreen`.
- **Transfer to another device (1.0.8+240, 2026-10-14):** Settings (last row) > Transfer to another
  device > Send / Receive. No account, no VPS: the sender runs a one-time HTTP server
  (`TransferSendSession`, ports 47821-47825, 10 min, one use) on its LAN IPv4. Code = 9 digits:
  last octet of the sender's IPv4 (3) + a 6-digit secret; the receiver assumes its own first three
  octets. **Two-router homes** (owner: PC on TP-Link 192.168.1.x, Formuler on Helix 10.0.0.x) break
  that assumption → after "Couldn't find the other device" the receiver offers "Type the address
  instead" (keypad gets a dot key; the sender shows "This device: <ip>"). Crypto: receiver sends an
  X25519 public key + HMAC(code); sender checks it (5 wrong → session ends), replies with its key +
  HMAC + AES-GCM payload keyed by HKDF(X25519 shared secret, code). Payload =
  `StorageService.exportForTransfer()` (every SharedPreferences key, type-tagged) minus device-only
  keys (`_transferSkipExact`/`_transferSkipPrefixes`: layout mode, legacy enabled flag, PIN lockout,
  EPG/What's New caches, full-sync timestamps). Receiving: clearCache + EPG + catalog DB wiped,
  `importForTransfer` replaces every transferable key, then `exit(0)` (services hold old state;
  a fresh start is the clean reload). Real-world size: ~0.8 MB for the owner's setup (channel links
  + hidden groups across several playlists). Tested: unit tests (round trip, wrong code, lockout) +
  Formuler → PC send. The **receive UI on a real box and the replace step on a real device are not
  yet tested** — watch for reports.
- **Transfer over the internet (1.0.14+271, 2026-10-16; relay deployed to the VPS 2026-10-16, backup in
  `/root/backup-pair-20261016-084326`, live round trip passed):** Transfer > Send
  is now the internet path (the Wi-Fi one is a "Both devices on the same Wi-Fi?" tile at the
  bottom of that screen — kept so transfers work without our relay) → pick 1 h / 24 h / 7 days → the setup (same export) is gzipped,
  AES-GCM-encrypted and PUT to the relay's **vault** (`tools/pair_relay/relay.py`, `/api/v/<id>`,
  on disk in `/var/lib/pair-relay`, ≤7 days, 8 MB/blob, 2 GB total, pruned every 5 min). Code =
  16 digits → PBKDF2 (60k) → HKDF → blob id + write token (relay keeps its SHA-256) + AES key, so
  the relay can't read it or find its code. Receive takes 9 (Wi-Fi) or 16 (internet) digits and
  picks the path by length; the download works any number of times until expiry. The sender keeps
  `{code, expires}` in `vesper_cloud_transfer` (device-only, excluded from transfers) to show it
  again with Done / Upload again (deletes the old one) / Delete now. `lib/services/cloud_transfer.dart`,
  test `test/cloud_transfer_test.dart` (runs relay.py locally). **Cloud sync later** reuses the
  vault as is: linked devices share a random master secret (`VaultKeys.fromMaster`), re-upload on
  change with a refreshed long TTL (raise `VAULT_MAX_TTL`), envelope `kind` = 'sync'.
- **1.0.15 (+284, 2026-10-16) — favourites per tab, playlist labels, phone touches:**
  - **No Favorites tab any more** (`_tabs` = TV / Movies / TV Shows). Movies/TV Shows group column:
    What's New, **Favourites**, All, groups. Favourites (`_showFavorites`, same lifecycle as
    `_showWhatsNew`) shows starred titles (one row per playlist, "Favourites · name", pseudo-group
    title `__favorites__` so it reuses the row key / first-poster node machinery) then only the
    favourited groups (" · playlist" suffix when mixed). TV's Favourites entry =
    `PlaylistManager.favoriteLiveChannelsWithGroups` (starred + every channel of a favourited live
    group, per playlist). Owner rejected "pin favourited groups to the top of the list" — keep
    favourites behind the one entry.
  - **Playlist labels** with 2+ playlists: Search result cards (`PosterCard.sourceLabel`), TV
    Favourites live list (`_PlaylistDividerRow` inside the first row's item, so row indexes stay),
    Timeline guide (gold tag inside the channel cell, `_playlistTagFor`, never an extra row).
  - **12/24 h clock** (Settings > General, `TimeFormat` in `lib/utils/time_format.dart`, device-wide,
    default 24 h); every time display goes through `TimeFormat.hm/dateTime/dayTime`.
  - **Splash greeting bank** (`lib/utils/splash_greeting.dart`): 15 compliments (owner: positive
    reinforcement, not jokes), cycled one per cold start, index in `vesper_splash_greeting`
    (device-only). Add one = one line + fr/es/it.
  - **Phone:** search icon in the phone header bar; tapping the video in `PlayerScreen` toggles both
    bars on any touch device (`_touch` = `!isTelevision` — `_isTvLayout` is true for a phone held
    sideways, that hid the top bar); hidden top bar ignores taps; **rotate** button in the top bar
    (`_toggleRotation`, forces landscape/portrait without the system lock, released on leaving). Owner
    wants it in the top bar, not floating. Browse posters on Android touch: tap = preview in the hero,
    tap again / double tap = open (`PosterCard.tapToPreview`, Windows already did this).

- **Subtitles & add-ons (1.0.18+309, 2026-10-18; Windows since +336 — `widgets/desktop_subtitles.dart`:
  media_kit tracks + add-on files loaded as data, `Video` draws them, same per-series memory via
  `SubtitleTracks.seriesChoiceFor`):**
  - **Embedded tracks:** the vendored plugin's `SubtitleBridge.java` (see CLAUDE.md §9) lists text
    tracks (PGS/VobSub/DVB image subs skipped) and selects one; cues arrive on an EventChannel and
    `widgets/subtitle_overlay.dart` draws them over `PlayerScreen` (bottom 48, tags stripped). Text
    tracks start **disabled** on every player (Multiview, live). Dart side: `services/subtitle_tracks.dart`
    (`SubtitleTracks`, `languageName`). The player id is the controller's `textureId`
    (`SubtitleTracks.playerIdOf`, the one place with the visible-for-testing ignore).
  - **Online (add-ons):** `services/addon_service.dart` — Stremio protocol, **subtitles resource only**
    (stream add-ons, debrid ones included, go in Media Hub sources instead). Settings > Add-ons (`screens/settings/addons_screen.dart`,
    hidden on Windows) lists the official OpenSubtitles v3 add-on **off** by default; users can add any
    subtitle add-on by manifest link (hold OK = remove). Title → IMDb id via Cinemeta search
    (keyless; Xtream movies `xt_vod_` + episodes `xt_ep_` only; episode = `tt:season:episode` from the
    `S{n}E{n}` name prefix, series name/year from `channel.group`). Downloaded SRT/VTT goes through
    `controller.setClosedCaptionFile` (`SubtitleTracks.useExternal`); the overlay then draws
    `value.caption`. Results sorted app language, English, rest.
  - **Memory:** last 3 online languages (`addOnlineSubtitleLang`) shown in the Subtitles list as
    one-press "Online" entries. A choice made during an episode is saved per series
    (`SubtitleTracks.rememberForSeries`, key `playlistId::group`) and reapplied on every later episode
    by the overlay (`applyForSeries`: same language + label for embedded, first add-on match for
    online); Off forgets it. Movies never auto-apply (owner).
  - Audio: no "audio add-ons" exist (the protocol has catalog/meta/stream/subtitles only); other-language
    audio has to be in the provider's file — the Audio track picker shows it (verified on a
    French/English MobLand file).
- **Player bar (1.0.18):** one row — title left, buttons centred (capped at 60 % width, scale down,
  `VisualDensity.compact`), badges + time right; VOD seek bar above it is 24 px. The old
  chevron-revealed second row is gone (`showMore`/`onToggleMore` now only mean "fullscreen caller").
  Down opens the bar **with Play/Pause focused** (`PlayerScreen._focusBottomBar`, `playFocusNode`).
  Picker sheets (audio, subtitles, online results, Recall) use `TvMenuTile` (ListTile showed a pastel
  focus fill on TV). OK with no bar focused on a live channel toggles the CH+/- info card (4 s,
  45 % black).


## Next episode air date (Codex, unreleased)

The shared series detail header (IPTV and Media Hub, narrow and wide) shows the earliest known
upcoming episode as `Next episode: SxxEyy · date`, or a date alone when numbering is missing.
`NextEpisodeAirDate` is non-focusable; queue order, Play/Resume, watched marks and season controls
are unchanged. A future airing is schedule information, not a promise of a playable stream.

`EpisodeAirDateService` prefers the episode air dates already in `SeriesDetails`. Without a usable
future date, a known TMDB series id can use the user-configured TMDB key and `/tv/{id}`
`next_episode_to_air`; a known IMDb id can use the existing Cinemeta `/meta/series/{id}.json` videos.
No name search, guessing, embedded key, provider URL/credential forwarding or watch-state request.
Missing identities, dates or metadata failures hide the line without blocking playback.

Calendar-only dates include today because their airing time is unknown; ISO timestamps compare
instants and display their local calendar date. Invalid dates/placeholders are dropped. The cache
is bounded to 128 identities, six hours positive / ten minutes empty, reselects the next episode
as time passes, and shares in-flight requests. Late responses cannot replace another show.
EN/FR/ES/IT/EL text; dates follow the selected UI language.

Reference schemas: https://developer.themoviedb.org/reference/tv-series-details and
https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/api/responses/meta.md
Fixtures and widget checks: `test/episode_air_date_test.dart`. Real-device check pending;
IPTV without future metadata needs a known TMDB id plus the existing user TMDB key.


## Media Hub movie resume source (Codex, 2026-10-23; unreleased)

- `archive_playback.dart` records the selected movie stream through
  `ArchiveResumeSource`. Resume with an unfinished saved position reuses that
  choice from the freshly fetched stream list instead of reopening the picker.
- Match the same add-on and exact URL fingerprint first, then a unique full
  name/title fingerprint (allows refreshed signed Debrid/TorBox links). Never
  guess from quality alone or choose a different file silently.
- Resume probes the fresh selection with a one-byte range GET, following redirects
  once and passing the resulting URL to either platform's player. Missing,
  ambiguous or unreachable selection falls back to available choices; an HTTP
  failure is excluded. A sole alternative plays, multiple alternatives use the
  existing picker, none uses the existing no-playable-stream message.
- Store hashes only, never signed URLs, source manifest credentials or file labels.
  Keys contain the same channel id as progress and use the viewer suffix, so Media
  Hub transfer exclusion and viewer deletion also cover them.
- Original selections from older builds were not saved: choose once after this
  change. Play from beginning / completed titles keep normal source selection.
  Movie progress ids and episode/auto-next behavior are unchanged.
- HTTP reachability cannot promise codec support or detect every provider's
  successful-HTTP placeholder clip. Existing player/ArchiveReadyWatch handles
  errors/clips after startup. No real-account/native playback verified here.


## Per-profile theme colours (Codex, 2026-10-24; unreleased)

- `StorageService.getPaletteId`/`setPaletteId` use the viewer suffix. Main keeps
  the original `nox_palette_id` key unchanged; other viewers have independent keys.
- `StorageService.init` snapshots the old shared palette into existing non-Main
  profiles once, preserving explicit profile palettes. The migration marker travels
  with backup/transfer; importing an old backup removes it and migrates next launch.
- New profiles start with the normal default (Platinum), including when copying
  Main's lists/history. A missing viewer palette never falls back to Main's colour.
- `ViewerProfileService.switchTo` invokes its `onViewerChanged` callback after
  saving the active id and reloading playback, before announcing the switch.
  main.dart wires `AppPreferences.reloadPaletteForViewer` to rebuild the app theme.
  Device settings and avatar colours are unchanged; no playlist/network reload.

## Cinemeta catalog visibility (Codex, 2026-10-24; unreleased)

Settings > Media Hub sources > **Show Cinemeta catalog**, on by default. Off
hides the automatic Popular / New / Featured rows attached to stream-only
Cinemeta sources, their genre choices and catalog search results. Custom
catalogs, tracker lists, Favourites and Recently watched remain available;
stream-only add-ons stay enabled to play IMDb titles from catalog/list add-ons.
Cinemeta metadata (posters, movie details, episode lists) remains available.
The setting is shared like Media Hub sources, persists across restarts and
travels with Media Hub data in backup/transfer. Toggling clears current search
and genre filters and applies immediately; enabling refreshes catalog rows.
Regression: `test/archive_cinemeta_catalog_test.dart`. Not built or box-tested.

## Wide cards (2026-11-08, Claude, `claude/wide-cards`)
Settings > Interface > Tabs > **Wide cards** (`AppPreferences.wideCards`, key `vesper_wide_cards`, device
look, off by default; AI settings key `wide_cards`). TV home Movies / TV Shows rows (category, Continue
Watching, watch list, favourites) become 16:9 cards 1.1x taller than posters (`_wideBrowseCards`,
`_browseScale` in tv_home_screen.dart; portrait phones keep posters). `PosterCard.wideStyle`: the
backdrop (`anyBackdropUrl`), else the poster on the left over a 24 px decode of itself (soft blur, no
filter) + dim. Visible cards without one ask `WideArtQueue` (utils/wide_art_queue.dart: after 450 ms on
screen, 2 at a time, newest first, cancelled when scrolled away, a miss never re-asked per session):
movies = `getHeroVodDescription` (get_vod_info, backdrop saved to the catalog DB), shows =
`getHeroSeriesDescription` (most panels already send it in get_series). M3U movies: poster style only.
The Expand catalog grid follows it too (`GroupCatalogScreen._wide`, sizes `PosterCard.wideStyle*`).
Not yet wide: Media Hub rows (fixed stride math + its own focused wide card), Search.

## Data pool overlay (2026-11-29, Claude, `claude/stats-overlay`)
Owner, after davidbenWered's provider sent a 6 Mbit/s episode at 4.5 (LOG-8JJQCQ): "a download speed and data
overlay so users can see how much they are actually downloading. Also the stream data request and what the provider
is giving ... tick some parts of the data pool to keep as an overlay ... 4 corners and ... transparency ... similar to
a RTSS overlay". Settings > Advanced > **Data pool overlay** (folding section): on/off, Overlay corner (4), Overlay
transparency (0 / 25 / 50 / 75 / 100 % of the black background; 100 = text with a shadow), one toggle per line
(`utils/data_overlay_options.dart`: download, need, data, buffer ticked by default; video, audio, dropped, reconnects
(Android only)). Device keys `vesper_data_overlay*`: transfers / backups keep them, sync never (each box its own).
- `services/stream_meter.dart` (`StreamMeter`, pure Dart, tested): Download speed = bytes over the last 5 s; Data used
  = Android's network byte counter since the player opened / mpv's `cache-speed` added up (gaps > 3 s not counted);
  Stream needs = the file's average (movie / episode with size + duration), else **measured** = bits per second of
  stream that arrived (played while playing + what the buffer gained, last minute, 10 s minimum, buffer drops left
  out: works for live MPEG-TS, which declares nothing), else the declared bitrate (HLS BANDWIDTH). mpv: `video-bitrate`
  + `audio-bitrate` (its own packet measure) when there is no file average.
- `StreamReading.slow` (Download speed in amber): the 30 s average under 90 % of Stream needs after 20 s of samples,
  never while a movie / episode rests on a full buffer (StatsBridge `loading` false / mpv `demuxer-cache-idle`; not live: HLS waits between segments), which also
  appends "buffer full". Read-ahead connections show as "· N connections".
- `widgets/data_pool_overlay.dart`: `DataPoolOverlayPanel` (Table of label / value, tabular figures, 12 px on phones,
  14 elsewhere), `AndroidDataPoolOverlay` (StatsBridge `getStats` once a second; new keys `loading`, `bitrate`,
  `codecs`, `audioMime`, `audioCodecs`, `audioChannels`, `audioBitrate`), `DesktopDataPoolOverlay` (only the mpv
  properties the ticked lines need). `DataPoolOverlay.positioned` = an AnimatedPositioned the players place under
  their bars: Android `PlayerScreen._dataOverlayTop/_dataOverlayBottom` (under the touch top bar, under the clock in a
  top-right corner, above the measured bar / options row `_optionsRowKey`), `DesktopPlayerScreen._dataOverlay` (same
  lift as the Data pool card). Not in PiP or the guide preview; Multiview has its own switch (Stream info, below).
Same day, owner: "only have it shown when it's On in the settings. Also add a size % alongside the transparency":
**Overlay size** (75 / 100 / 125 / 150 / 200 %, `vesper_data_overlay_size`, scales text + padding) and a player
**Hide overlay / Show overlay** button shown only while the Settings switch is on (`vesper_data_overlay_shown`, device,
default shown, never synced; `AppPreferences.dataOverlayVisible` = switch && shown && a line ticked): Android options row
tile `data_overlay` (so `opt:data_overlay` for Remote buttons), the phone pill's More (`PlayerControls.onToggleDataOverlay`),
computers' bar button + **O** key, Apple TV options tile, iPhone pill More. The button never changes the Settings switch, so
it doesn't disappear when used.
Tests: test/stream_meter_test.dart (24), player_touch_layout_test (+1). Not box-tested.
**Rebuffers** (GitHub #32, ajama-1984, 2026-12-02; owner: "You can implement issue #32"): the times the picture
stopped to buffer on this channel / file and their total time ("2 · 3.4 s"; 01:15 past a minute), counted for the
whole session (not only while the overlay or card is open), on the overlay (id `rebuffers`, ticked by default, under
Buffered) and both Stream info cards. Rules on both players: from the stream's first real playback (never its first
load / the Live buffer fill), never a seek's wait or 2 s after it, never while paused (a pause during a stall stops
its time); counted when the stall starts, its time includes a stall still going on.
- Android: vendored `VideoPlayer.sessionStalls` / `sessionStallMs()` (the `stallCounter` listener: STATE_READY arms
  the session; BUFFERING with playWhenReady and no seek within 2 s = one; `onPlayWhenReadyChanged(false)` ends the
  time), reset by a native zap (`replaceNativeStream` keeps the player); StatsBridge `rebuffers` / `rebufferMs`. A new
  player (most channel changes, each catch-up request) starts at 0 by itself. The Send-log `stalls` / `lastStallMs`
  are unchanged (they run on across zaps).
- Computers / iPhone / Apple TV: `services/rebuffer_count.dart`: `RebufferCount` (pure rules, tested) fed by
  `MpvRebuffers` (kept per player with `RebufferCount.attach`; the overlay and cards read `RebufferCount.of(player)`,
  any player object, so another engine attaches its own count): mpv `core-idle` (no = playing: arms the session), `seeking`,
  `paused-for-cache` (the underrun itself) through `NativePlayer.observeProperty`, media_kit `stream.playing` for
  pauses. media_kit's `buffering` is not used: it also goes on at every file start and with `core-idle` while seeking.
  `openDesktopStream` calls `MpvRebuffers.begin(player, channel.id)`: another channel = 0; the same one (recovery
  reopen, a catch-up jump) carries on.
Tests: VideoPlayerTest `rebuffersCountStallsAfterTheFirstReadyWithoutSeekWaits`, test/rebuffer_count_test.dart (8).
Not box-tested.
**Multiview: Stream info on every screen** (AMD, Discord #suggestions "Option for stream info when using multiview", Planned;
owner 2026-12-06: "This is for a data pool / stream info on a multiview screen"): the overlay's ticked lines on each Multiview
screen, with that screen's own player's numbers. Its own switch, separate from the full-screen player's: `vesper_data_overlay_multiview`
(`AppPreferences.dataOverlayMultiview`, device-only like the other overlay keys, in `_syncSkipExact`, off), turned on / off by
Multiview's header button **Stream info** (gold while on; Android + Apple TV headers, computers' header row; not on a portrait
phone's header), each screen's OK menu **Show stream info / Hide stream info** (Android, Apple TV, phones' tap menu) and
Settings > Advanced > Data pool overlay > **Stream info in Multiview** (the corner / transparency / size / lines rows show when
either switch is on). Same lines, corner, transparency and size as the overlay.
- `widgets/data_pool_overlay.dart` `MultiviewStreamInfo`: the box in the overlay's corner of one screen, text size from the
  screen's height (`fontSizeFor`: height / 24 in half steps, 9-14, then the Overlay size %), shrunk to fit (`FittedBox`
  scaleDown inside the room left), 6 px from the edges, under the name bar at the top (28 px), above the sound badge bottom
  right (34 px), above a full screen's bar while it shows (`barLift` 96). `DataPoolOverlayPanel.fontSize` (null = the
  player's 12 / 14) passed through `AndroidDataPoolOverlay` / `DesktopDataPoolOverlay`.
- Android `MultiviewScreen._streamInfo` (an `AndroidDataPoolOverlay` per playing, initialized screen: StatsBridge
  `getStats` once a second per screen, besides the 10 s Send-log poll) -> `MultiviewCellTile.info`; computers / iPhone /
  Apple TV `DesktopMultiviewScreen._streamInfo` (`DesktopDataPoolOverlay` per screen's mpv player) -> the Apple TV tile, the
  computers' grid cell and full tile. `MultiviewCellTile` now always wraps the picture in one Stack (picture first): a badge
  or the box coming and going never re-parents the video view. Settings read in build (`watchMultiviewInfo`: `select`
  asserts inside the grid's LayoutBuilder). Log `Multiview: stream info on|off` / `DesktopMultiview: ...`.
- `MultiviewHeaderStrip` (Android, Apple TV and the computers' / iPhone's headers): the buttons and the sound hint (computers:
  or Swap mode's pill) scroll as one strip when the bar is too narrow (the test font overflowed it by 50 px at 1280 wide with
  Stream info added; a portrait iPhone overflowed even before; a button past the edge stayed focusable unseen); the remote's
  focus scrolls a button into view, the hint goes last.
- 4 strings x 8 languages; remote.html (Multiview rows + Data pool overlay row) + guide.json. test/multiview_stream_info_test.dart
  (10: box size / place, the picture kept, Android Multiview menu on / off with the screen's player polled, Settings rows,
  Apple TV / computers header button, portrait iPhone and narrow TV headers). Not box-tested; mpv side only in widget tests (no player there).

## Radio screen (2026-12-02, Claude, `claude/radio-screen`)
Owner: "a *radio screen saver* for when people just listen to radio channels without image. Right now it's just the
previous video that just freezes" (chose it over dimming the UI). Android's native-surface zap keeps one player and
surface, and mpv's texture keeps its last frame, so a stream with sound and no video track left the channel before's
last picture up.

- **Detection** (`services/radio_detect.dart`): Android = a StatsBridge sample with an audio format and no video format
  (`mime` / `height` absent; a video format without a size still counts as a picture); mpv = `current-tracks/video/id`
  empty + `audio-params/channel-count` > 0, skipped while `vid=no` (the Apple TV plane turns the picture off during a TV
  mode switch). `RadioWatch`: 3 readings a second apart turn it on, one with a picture turns it off. Only polled while
  playing and the ticker is on.
- **Where:** Android `RadioLayer` in `VideoPlayerPane`'s Stack over the picture (`fullScreen: true` from PlayerScreen
  outside picture-in-picture; previews compact); names `PlaybackService.liveChannel`, no guide lines in catch-up.
  Computers / iPhone / Apple TV `DesktopRadioLayer` inside `PlaneVideo` (full = `fit != null`), channel from
  `desktopChannelOf(player)` (an Expando set by `openDesktopStream`). Multiview tiles unchanged.
- **Screen** (`widgets/radio_screen.dart`, `RadioScreen`): black, logo (`memCacheWidth` only, radio icon fallback), name,
  Now / Next from the guide, 5 level bars (4 fps, not the real sound: neither player hands the app audio samples) and the
  clock. Full screen: drifts to a new place every 30 s (6 s glide), dims to 15 % after 2 min without a key / tap / mouse
  (a HardwareKeyboard handler that returns false + a global pointer route: keys still reach the player). IgnorePointer +
  ExcludeFocus. Previews / under 640 px wide: logo, name, "Radio".
- Send log: `Radio: "<name>" plays without a picture: radio screen` / `... shows a picture again`.
- 1 string ("Radio") x 8 languages; remote.html "A radio channel" + guide.json. test/radio_screen_test.dart (10).
## Connection check (2026-12-02, Claude, `claude/connection-check`)
Critical (#suggestions "Track connections": "when there are multiple playlists, if the total connections are already in use
for the provider and you attempt to open a new one, drop down to a different provider"). Owner: "I don't want to slow 90% of
the users experience for one request" -> "Build ... behind a toggle in playback - call it: connection check / and add a
description. Also ... show active connections for a server with 5 and if 2 people are active on it".

- **Settings > Playback > Live TV > Connection check** (`vesper_connection_check`, device-only, in `_syncSkipExact`, off).
  Off = `ConnectionCheck.pick` returns at once: nothing asked, nothing looked up.
- **Why ask first:** a refusal was already covered (the open fails -> backup servers -> "Switch to another copy", cross-playlist
  on by default). Many panels instead cut the OLDEST stream, so the other TV dies while the new channel plays: only asking
  before opening helps there.
- **`services/connection_check.dart`:** only for a live channel (not catch-up / trailers: `transientPlayback`), on an Xtream
  account with a known limit (`ConnectionAccount.limited`: `PlaylistManager.connectionAccountOf`, key = server host + user
  name, so two playlists on one login share it), not behind Tuliprox / Dispatcharr (`serverInMiddle`: their counts aren't
  the provider's), and only when another account has a copy (`PlaylistManager.failoverCandidatesFor(crossPlaylist: true)`).
  Asks `XtreamApiService.connectionStatus` (`user_info.active_cons` / `max_connections`, every device on the account), 0.8 s
  cap (no answer = opens as usual), answer kept 15 s. Room = max - others - this device's other streams, where others =
  active - this device's streams at the answer (`myStreams`: Android `RecordingService.streamsInUse`, mpv
  `desktopStreamsByPlaylist`) and the stream this open replaces is free (`replacingPlaylist`: the check runs while it still
  plays). Full = the first copy on an account with room; else an unlimited one (not asked); else an M3U / in-the-middle copy
  as a last resort; else opens as usual. The channel keeps id / name / guide (`copyWith(url, httpHeaders)`); TopNotice
  "{full} is full ({active} of {max} in use): playing from {other}".
- **Hooks:** Android `PlaybackService._playChannel` (after the recording question, before teardown) and
  `MultiviewScreen._assign`; computers / iPhone / Apple TV `openDesktopStream` (main, mini player, Multiview, recovery).
- **Playlist Manager:** "In use now: 2 of 5" / "3 (no limit)" under Max connections (`ConnectionCheck.inUse`, asked when
  the page opens, shares the 15 s answer; orange when full; nothing when the provider doesn't answer).
- Send log: `ConnectionCheck: <playlist> N of M in use: room for "<channel>" (X ms)` / `...: "<channel>" plays from
  <playlist> (<copy>, X ms)` / `<playlist> didn't answer in X ms: "<channel>" opens as usual`.
- **Playlist selector badge** (owner: "a green number when there is free connections and a red number when it's maxed
  out"): the groups column's Jump to playlist menu shows `ConnectionBadge` at each row's end (`RollDownMenuItem.trailing`):
  "2/5" green, "5/5" red, "3/∞" green with no limit; asked when the menu opens (`inUse`, 15 s answers), filled in when the
  provider answers (the menu never waits), nothing for M3U / no answer. Works whether Connection check is on or off.
- **Multiview's channel picker** (owner: "a cue in multiview ... when adding a channel ... beside the playlist name ... the
  same kind of 1/4 cue in small"): each channel row's right side = `ConnectionSourceTag` (the playlist's name with 2+
  playlists shown, then `ConnectionBadge(small: true)`), Android `_ChannelPickerScreen` before the resolution tag and
  computers / iPhone / Apple TV `_ChannelPickerDialog`. `ConnectionCheck.inUse` shares one request per account
  (`_asking`): every row of one account = one player_api call, then the 15 s answer.
  **2026-12-03 (owner, Apple TV 1144: "I don't see the connection check in multiview"):** those two lists are only
  Search and add. OK on an empty screen / Change channel / Add screen open the guide-style picker
  (`SportsModeLivePanel`) on both Multiviews: its channel rows now carry the same tag (`showConnections: true`, Sports
  Trak's panel has none).
  Same day (owner: "the same playlist option/jump from the main guide so a user can skip to the next playlist to add a
  channel there"): with 2+ playlists that picker's groups column has a **Playlists** row under Favourites; OK = "Jump to
  playlist" (`showRollDownMenu`, groups count + `ConnectionBadge` per playlist in Multiview), the pick puts the cursor on
  that playlist's first group. Sports Trak's panel gets the jump too, without the badges. No Hide / Show there.
- **This device's own streams are counted now** (2026-12-03, same test: Blcktv "3/3" red in the Playlists menu after
  leaving Multiview, only the preview playing): `inUse` = the others' streams from the provider's last answer + this
  device's streams at the moment (`_counted`, as `_room` already did for `pick`), so a stream this device closed within
  the 15 s stops counting. On mpv a stopped player kept counting until its dispose (`_streamAccounts`):
  `forgetDesktopStream` drops it when the full-screen player stops for Multiview, when Multiview's screens stop on Back,
  and when a stream is refused (DRM / playlist off). Send log per answer: `ConnectionCheck: <playlist> answered N of M
  in use (this device: K: Blcktv x1)`; a provider still counting closed streams shows there as N > K + the others.
- 8 strings x 8 languages; remote.html row + guide.json. Tests: connection_check_test (12), connection_badge_test (5).
  Not box-tested.
## Search: Row / List per category (2026-12-02, Claude, `claude/search-lists`)
Owner: "I'd like to improve our global search too. Especially channels. A single row isn't great. Maybe add the options to view
each categories as List and for channel show the EPG similar to the Live view guide"; chose a switch per category, Live TV as
a list by default.

- **Each heading** (Live TV, Movies, TV Shows, the Media Hub's two) has a count and a **Row / List** switch
  (`SearchViewSwitch`, widgets/search_list_tiles.dart); remembered per viewer in `vesper_search_views` (`live:list,movies:row`,
  `StorageService.getSearchViews`); every category opens as a row (1140 had `live` = list; owner on 1140: "for channels row
  should be default actually otherwise you can't see any other content").
- **List lines** (`SearchListTile`): channels = `SearchChannelTile` (logo, name, playlist, now + progress bar, Next HH:MM title:
  the Live view's line, `EpgService.getCurrentProgram` / `getNextProgram`); movies / shows / Media Hub = `SearchTitleTile`
  (poster, title, rating · quality · N sources). OK opens, hold OK = the card's hold action (`HoldToActivate`), at most 150 per
  list (`_listMax`, then "Showing 150 of N: type more to narrow it down").
- **One flat lazy list** (`_buildResultRows`): each category's heading, then its card row or its lines, so a long list costs
  only the lines on screen (cache extent 600 px keeps the next line built for Down).
- **Remote** (`_moveRowFocus` / `_enterZone`): in a list Up / Down walk its lines; Up past the first = its switch, Down past
  the last = the next category; arriving from below lands on a list's last line. Up from a card row = its switch (owner on
  1140: Movies' / TV Shows' switches out of reach), Left on a line / at a card row's start = the switch too
  (`_keepInRow(atStart:)`); on the switch OK flips, Down = the first result, Up = the category above. The search field shows a
  gold ring while the remote is on it on TV (`focusedBorder` while read-only: Up "landed nowhere" on 1140). Lines scroll
  with `Scrollable.ensureVisible` jumps (keepVisibleAtEnd / AtStart by direction; the first line shows the heading).
- 3 strings x 8 languages; remote.html "Search channels" row + guide.json. Tests: test/search_lists_test.dart (4);
  global_title_search_test + search_source_menu_test pinned to the row view (written for the cards). Not box-tested.
## External player: per stream + automatic (2026-12-03, Claude, `claude/external-player`)
Discord: a NordVPN user (ESPN blocks VPN servers, so Sports Trak failed) wanted VesperTV left out of the VPN (split
tunnelling) while the video still goes through it in another player app. Owner: "easier job for us to allow external
player than maintaining our own", then "per stream (channel movie etc) - open in external player ... either *launch all
streams* (through a setting that says so) in external player or only selected one. When this is on. The player menu option
bar has a: external player button". Android only (everything is hidden elsewhere: `ExternalPlayer.onAndroid`).

- **Settings > Playback > Player:** **Player app** (always on Android): Ask each time (Android's chooser) or one of the apps
  Android lists for a video link (`vesper_external_player_app` = package, '' = Ask each time chosen, missing = never set:
  "Not set", works as Ask each time; `_label` = its name). **Open in the external player automatically**: Off (default,
  only the streams the viewer picks) / Live TV / Movies & episodes / Everything (`vesper_external_player_mode`). Device-only:
  the `vesper_external_player` prefix is in `_transferOnlySkipPrefixes` (never transferred or synced, a backup keeps it).
  The app list is asked each time a Settings screen opens (`_RecordingVolumes.initState` -> `ExternalPlayer.loadApps`).
- **One decision** (`services/external_player.dart`): `ExternalPlayer.kindOf` (live = `isLive`, Media Hub Live TV, catch-up
  `cu_`; else movie / episode; null = always here: trailers `transientPlayback`, recordings `rec_`, DRM
  `StreamDrm.headerKey`, files `/`, `file:`, `content:`, VesperTV's loopback links such as usenet sessions, no link).
  Automatic: `shouldHandle(channel, mode, android:)` / `wants`; per stream: `canOpen` (Android + `kindOf`). `handOff(channel,
  {force, from})`: true = the other app took it, false = VesperTV's player as before; `force` = the viewer's pick (mode
  ignored, every other check kept), `from` = start there (the player tile).
- **handOff:** Media Hub Live TV link resolved (`resolveLive`); Kotlin `check` (picked app still installed and takes this
  link, else APP_GONE / CANT_OPEN / NO_APP: TopNotice "... Playing in VesperTV." and the caller plays it here, nothing
  stopped); the recording question (`PlaybackService.confirmOpen`); the preview / mini player stops (`playback.stop()`: one
  provider connection, a movie's place saved); start = `from`, else the saved place for movies / episodes (not a Trakt /
  Simkl fraction) or the preview's position for catch-up; the recorder's tee link when that channel records (`openUrlFor`);
  `LiveStreamFormat.urlFor`. Completes when the other app closes: History / Continue Watching (`recordWatched`), last channel
  for live, and for movies / episodes position + duration (a 0 never wipes; MX's `playback_completion` = the end), Tuliprox
  VOD progress, Trakt / Simkl start + stop (80 % = watched).
- **Kotlin** `ExternalPlayerBridge.kt` (channel `vespertv/external_player`, request 4714): `apps` (queryIntentActivities
  VIEW + `video/*` on http / https samples, VesperTV left out), `check`, `open` (ACTION_VIEW, a picked app launched by its
  activity: MX Player only returns a result for http(s) links then; Ask each time = `Intent.createChooser` +
  EXTRA_EXCLUDE_COMPONENTS for VesperTV's own on API 24+). Extras: `title`, `headers` String[] k, v... (MX; the playlist's
  headers + VesperTV's User-Agent when it has none), `position` Int ms (MX / Just Player read an Int, VLC getLong then
  getInt), `return_result`. Results: MX / Just Player `position` / `duration` (Int) + `end_by`. `onResume` with a hand-off
  still open = back without a result. Sources in the file's header. Manifest `<queries>`: VIEW + `video/*` (alone, http, https).
- **VLC (owner's Homatics, VLC 3.7.2, APKs 1156-1161):** through its link handler (StartActivity, for a result) VLC
  relaunched its player twice and closed it ("the app flashed but VLC doesn't play it"); its VideoPlayerActivity is singleTask
  + finishOnTaskLaunch, and opened for a result it landed in a new task beside VLC's own (VLC already open): VLC's
  PLAY_FROM_VIDEOGRID then opened a second player there and both stopped. Now (`ExternalPlayerBridge.vlcPlayer`, `open`)
  VideoPlayerActivity directly, NEW_TASK + CLEAR_TASK, `startActivity` (no result: Android cancels a new task's result
  anyway), `position` as a Long; owner-confirmed on 1158 (channel + movie). VLC kept no resume point for the stream either,
  so **`VlcProgressWatch.kt`** (1161) connects to VLC's PlaybackService as a MediaBrowser (vlc-android `onGetRoot` answers
  every caller once VLC may read storage: All files access / media permission) 2.5 s after the launch, follows its media
  session (title = the `title` sent or the first title shown, `METADATA_KEY_DURATION`, PLAYING / PAUSED / BUFFERING time +
  rate; STOPPED at 0 never counts) and `onResume` answers `{position, duration}` = MX's result shape for `_afterPlay`. Log
  `VesperExternalPlayer: VLC session followed` / `VLC stopped at N s of M s`; owner-confirmed on 1161 (UglyDolls, "Resume
  · 71 min left" = 1077 s of 5246 s). VLC refusing the connection = `vlc: refused` in the answer -> Dart TopNotice once
  (`keyExternalPlayerVlcTold`, device-only by the `vesper_external_player` prefix; never for live) "VesperTV couldn't see
  where VLC stopped ... allow VLC's storage access"; Settings > Player app's help adds the VLC sentence (storage access +
  passthrough) while VLC is the chosen app (`ExternalPlayer.vlcPackage`). No sound in VLC on the Homatics (its own decoder,
  `too low audio sample frequency (0)`): VLC Settings > Audio > Digital audio output (passthrough) on (owner).
- **Movie page "Play in external player"** (1162, owner's photo: "remove this cast button (since we have it by scrolling
  down too) and change it for Play in external player"): `MovieDetailScreen` drops Cast (the names stay in the header line,
  TMDB portraits below: Down from the buttons; Up from them = Play), and on Android with a Player app set up
  (`ExternalPlayer.showsPlayerButton`, the player tile's rule) shows Play in external player = `openInExternalPlayer` (from
  the saved place). Shows (SeriesDetailScreen) and Media Hub pages keep their Cast. iptv_cast_portraits_test: movies reach
  the portraits with Down (+1 test for the button).
- **Continue Watching holds** (1159, owner: "The contour watching row also don't have a Hold key"): TV home Movies / TV
  Shows row = `_holdMovie` / `_holdSeries(resume: episode)` (title menu + Open in external player for what OK resumes);
  Home's row `_HomeItem.resume` -> the hold menu's external row (not on a NEW-episode card). Media Hub's own Continue
  Watching cards: not (they resume a remembered stream through `openArchiveContinuation`).
- **Per stream, "Open in external player"** (`screens/external_player_open.dart`: `externalPlayerOption` row +
  `openInExternalPlayer` = `handOff(force)`, else VesperTV's full-screen player): TV home channel hold menu (live list +
  Timeline guide, `_showChannelOptions`), Home's card hold menu (`_rowMenu`, channel cards, not games), movie poster holds
  (`showTitleHoldMenu(external:)` -> `TitleHoldAction.external`: TV home Movies, Expand catalog `GroupCatalogScreen`,
  Search), provider episodes (`SeriesDetailScreen._holdEpisode`: on Android a menu Mark as watched / Open in external player
  instead of the direct toggle). Not offered: show
  posters (no single stream), Search's channel hold (a direct
  favourite toggle).
- **Media Hub** (1163, owner: "Media hub doesn't offer the external player anywhere but through the option bar"): no link
  exists before a stream is picked, so `playArchiveTitle(external: true)` picks it as Play does (resume pick / Largest file /
  Auto-play / the list) and calls `handOff(force: true)` (the app can't open it = VesperTV's player + notice). Entry points
  (Android + `ExternalPlayer.inUse`): the title page's **Play in external player** in the Cast button's place
  (`ArchiveDetailScreen`; the names line + Cast and credits below stay), a film card's hold menu (`holdHubTitleMenu` ->
  `showTitleHoldMenu(external:)`), a show page episode's hold menu (`SeriesDetailScreen.playEpisodeExternally`, set by
  `openArchiveSeries`: one episode, no Up Next). test/hub_episode_external_test.dart (2).
- **Player tile "External player"** (`PlayerScreen` options row, id `external_player`, trailing after Search; reorderable):
  shown when `ExternalPlayer.showsPlayerButton` = Android + `inUse` (a Player app chosen, Ask each time included, or the
  automatic mode not Off) + `kindOf(stream) != null`. `_openExternalPlayer`: position (movies / episodes / catch-up), stop,
  close the page, `handOff(force, from:)`; the app can't open it = the player opens again. Remote arrows: `opt:external_player`
  "Open in external player" in `PlayerArrow.actions`, offered on Android only (`PlayerArrow.offered`).
- **Automatic hooks** (Android branch, before `playback.play` / the push): TV home `_selectChannel`, `_previewOrOpenChannel`,
  `_previewOrOpenCatchup`, `_openPreviewFullScreen`; phone Home `_playChannel`; Search `_openChannel`;
  MovieDetailScreen `_play`; SeriesDetailScreen `_play`; `playArchiveTitle`; ArchiveLiveTvScreen `_play`; SportsScreen
  `_play`; `openLauncherCard` (live cards); remote buttons' Full screen; LiveResumeHint; Vesper AI `playChannel` (not
  awaited). Startup "Resume last channel in full screen" with Live TV automatic: no early play / cover, the pill instead
  (`ExternalPlayer.takesLiveTv`, main.dart): VesperTV never opens another app by itself.
- **Not covered / stays here:** the guide preview, Home mini player, Multiview, Sports Trak's preview, trailers,
  recordings / downloads, DRM, usenet; inside the other app no Live pause, catch-up controls, Sources, Up Next (one title
  per hand-off), recording, Data pool, Silo heartbeats; VLC and Just Player don't take headers from an intent (VLC sends
  its own User-Agent); computers / iPhone / Apple TV (media_kit) unchanged.
- 13 strings x 8 languages; remote.html "Watch in VLC, MX Player or another player app" + guide.json.
  test/external_player_test.dart (26). Not box-tested.
- **Grid for movies / shows / Media Hub** (2026-12-03, `claude/search-grid`; owner on Apple TV 1144 via the apple session: "for
  VOD and tv shows (media hub included) users would prefer a grid type instead of list. And use either the normal poster or
  16:9 if it's on for them"): their second view is a poster grid (switch **Row / Grid**, `SearchViewSwitch.grid`; Live TV
  keeps Row / List; the saved value stays `list`). `_ResultRow.columns` = cards a line (`_gridColumns`: page width - 20 over
  card width + 12), `_gridLines` = one lazy entry per line; cards = `PosterCard` (`_titleCard(grid: true)`, the hub's own),
  16:9 `wideStyle` with Settings > Wide cards (not a portrait phone; backdrop from the title / get_vod_info / series info).
  Remote: Up / Down a line (`_moveRowFocus` steps `columns`; Down onto a shorter last line = its last card; Up past the
  first line = the switch), Right / Left explicit and wrapping to the next / previous line, Left on the first card = the
  switch; arriving from below = the last line's first card. Capped at 150 like the lists. 1 string ("Grid") x 8 languages.
  Tests: search_lists_test (+3). Not box-tested.

## Dispatcharr DVR: Record on the server (2026-12-03, Claude, `claude/dispatcharr-dvr`)
The viewer's Dispatcharr (Settings > Dispatcharr) records a channel of its playlist even with the device off, like
Tuliprox's "Record on the server": hold menu + player Channel schedule rows (Record on the server, Record every episode on
the server = a Dispatcharr series rule, every airing / new only; Record weekly on the server = a Dispatcharr recurring
rule for 1 / 3 / 6 months, set on the server's clock with package:timezone and ended early when the server's and the
device's summer time dates differ), Recordings > On the Dispatcharr server (play, stop, cancel, delete, stop a series or
weekly rule), a ready / stopped early / failed notice for every recording this device saw recording (looks every 150 s
only while on screen and something records or starts within 10 min). Only accounts with Dispatcharr DVR Access = Manage (admins)
see the record rows; View (the users' default) / None get one line saying recording needs DVR Access: Manage (menus and
Recordings), View lists and plays. Shared Dart: Android, Apple TV, iPhone, computers (Recordings shows there once
`DispatcharrDvr.serverDvr` is on). Details, endpoints, permissions, gaps: dev-notes/dispatcharr.md (last section). 19
strings x 8 languages; remote.html Recordings row + guide.json.
## Guide updates: Every hour + the Updating cue (2026-12-03, Claude, `claude/epg-hourly-cue`)
Users: "Have a 1h interval option" and "Have a visual cue that it's still loading". Owner: TiviMate shows no programmes
while it refreshes, "but that would cost the loss of the current EPG": the current guide stays on screen, a light cue says
it's updating.

- **Every hour** (Settings > Playlists & sources > TV guide (EPG) > General > Auto-refresh interval, "1 hour"): `AppConstants.refreshIntervalOptions`
  starts with `hourlyRefreshMinutes` (60); 12 h stays the default. Picked = helper text under the field (more of the box; 3 h
  or more on a slow box). An old install's stored 60 (the 15-120 min choices before the guide database) stays 12 h:
  `StorageService.getRefreshInterval` takes 60 only with `vesper_refresh_hourly` (set by `setRefreshInterval(60)`, removed by
  any other choice). Owner ("Apply all three", 2026-12-03): **closed, the guide updates every 3 h at most**
  (`ContentDue.guideInterval`, `minGuideMinutes` 180; the app's own timer stays hourly while it runs); the help text says so.
- **No stacked updates:** the timer's ticks go through `EpgService.autoRefreshTick`: skipped while an update runs, and when a
  full update STARTED less than `minAutoGap` (3/4 of the interval: 45 min for hourly) ago and loaded (`_lastUpdateStart` <=
  `lastUpdated`). From the start, not the end, so a 20-min hourly update still runs every hour; a failed one doesn't count
  (its guides keep `_scheduleRetry`'s 15/30/60/120 min, the next tick tries everything). Log `EpgService: auto-update skipped:
  ...`.
- **The cue** (`widgets/guide_updating_cue.dart`, `GuideUpdatingCue`): "Updating TV guide…" ("... 2 of 5" with several guides)
  in a small black pill, accent border + a static sync icon. Timeline guide: the right end of the hours line (beside the past
  view's Now chip); Live list view: over the video's top left, beside the list. It listens to `EpgService.updating`
  (`ValueNotifier<GuideUpdateProgress?>`, `(guide, guides)`, 0 = waiting for the live lists, null = no update) only, inside
  its own RepaintBoundary: a step to the next guide repaints the pill alone, never the rows or the TV screen. **No spinner**
  on purpose: an indeterminate spinner draws a frame every vsync for the whole update (minutes on the Homatics, §10 frame
  cost). **Full updates only** (owner): automatic, Update EPG Now, the first load, a playlist's new guides (`loadAdded`), free
  guides added in Settings (`loadGuides`), the closed-app update in the app; never the quiet retry of failed guides
  (`_retryFailed` -> `_runRefresh(cue: false)`: `isLoading` true, `updating` / `loadingGuide` untouched).
- **"Loading guide…"** (`noGuideDataLabel`) instead of "No program data available" while `EpgService.guideLoading`
  (`loadingGuide`, a ValueNotifier: `updating != null` or the first update due) = a full update runs, or the first one is due (`startAutoRefresh` with no update stored, until a run ends or no playlist has a guide): a
  whole empty Timeline row, its holes (`_holeBlock`), a catch-up row's live rest, the description panels (`_GuideNowPanel`,
  `_ProgramDetails`) and the Live list's "No program data" line; and (owner) the player's Channel schedule
  (`ChannelSchedulePanel`), info card (`LiveChannelInfoCard`), live info bar (`LiveInfoBar`), guide line (`EpgGuide`) on both
  players (DesktopPlayerScreen uses the same widgets) and Search's channel lines (`SearchChannelTile`) through
  `NoGuideDataText` / a ValueListenableBuilder on `loadingGuide`: only that text / line rebuilds when an update starts or ends. Was `isLoading || lastUpdated == null` on whole empty rows
  only ("Loading EPG…"): it stayed "Loading" for good after a failed first update or with no guide at all. The rows already
  rebuilt when `isLoading` flips (`_RowInputs.epgLoading`), so no new rebuilds.
- Shared Dart: every platform (TvHomeScreen is the UI on TV boxes, phones, computers, iPhone, Apple TV). Not changed: Sports
  Trak's "No program data".
- 4 strings x 8 languages; remote.html "How often the guide updates" + guide.json. Tests: epg_hourly_update_test (9),
  guide_updating_cue_test (3), no_guide_data_text_test (3), content_updates_test (+1).

## Frosted tab bar (2026-12-03, Claude, `claude/phone-frosted-pill`)
Owner (a screenshot of a music app on an iPhone, its bottom tab bar and mini player pill frosted but see-through): "I
like how this app's home bar is frosted but see through. I think we should add something like that to both our phone
platforms as an option in appearance." Settings > Appearance > Look > **Frosted tab bar** (`AppPreferences.frostedTabBar`,
per viewer `vesper_frosted_tab_bar`, off; AI settings key `frosted_tab_bar`, `phoneOnly`).
- **Phones only:** `FrostedTabBar.device` (widgets/phone_pill_bar.dart) = not `isTelevision`, not `isDesktopTarget`, not
  `isAppleTv` (Android phone, iPhone); the Settings row also needs `shortestSide < 600` (a tablet's layout has no pill).
  `FrostedTabBar.on(prefs)` gates the look at run time too (a synced value does nothing on a TV / computer).
- **Which pills:** the TV home's portrait-phone tab bar (`_buildPhoneTabBar`, `_frostedPill = _compact && on`) and the
  Media Hub's phone pill (`_buildPhonePill`, `_phoneLayout && on`). Not the player's pill (`PlayerPill`): it always sits
  over full-screen video (Android's platform view / native surface, which a Flutter blur can't see; mpv's texture on
  iPhone, where the blur would run again on every video frame for the whole film), and its bar hides anyway. Not the
  "Hold > to resume" chip (a solid chip, not a pill). No mini player sits above the phone tab bar (Home mini player is
  off on phones).
- **The glass:** `PhonePillShell(frosted: true)`: `RepaintBoundary` > `ClipRRect` (radius 34) > `BackdropFilter`
  (`ImageFilter.blur` sigma 24, `enabled: GlassBlur.backdrop`) > dark tint 45 % -> 60 % (`0x732B3039` -> `0x990D0F13`) +
  the sheen + a thin light rim all round (`_GlassRimPainter(frosted:)`), no drop shadow. Nothing animates; off = the old
  shell exactly.
- **The page runs under it:** `PhonePillLayout` (a `CustomMultiChildLayout`) lays the pill out first, then the page:
  off = the page above the pill (the old Column), on = the whole height with `_UnderPillConstraints` carrying the pill's
  height to a `LayoutBuilder` that sets the page's MediaQuery bottom padding to it (Scaffold `extendBody`'s way, same
  frame) and `PhonePillInset`. Same widgets both ways: switching never remounts the page (scroll places kept). Lists with
  no padding pick the MediaQuery up (groups, live list, Movies / TV Shows rows); lists with their own add
  `PhonePillInset.of` (Home's page scroll and Media Hub's rows: 40 + inset; the Timeline guide: a trailing
  `SliverToBoxAdapter` in both the labels' and the grid's lists + the grid's height). `_uiText` re-provides the
  screen's own MediaQuery (State context), so it puts the inset back. The TV home's SafeArea turns `bottom` off and its
  16 px bottom minimum moves to the pill (`PhonePillBar.bottomMinimum`, `_safeMinimum`); the Media Hub's SafeArea too
  (the pill's own SafeArea keeps the home indicator): the pill doesn't move when it's switched.
- 2 strings x 8 languages; remote.html "See-through tab bar on a phone" + guide.json. Tests:
  test/phone_frosted_tab_bar_test.dart (13: the row on phones only + off, the layout, Media Hub, TV home, Home),
  vesper_settings_tool_test (+1). Not run on a phone: blur cost and look on a real Android phone / iPhone unchecked.
