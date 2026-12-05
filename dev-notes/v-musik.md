# V-Musik (music from YouTube Music)

Owner, 2026-12-04: "the music section ... I do like the Square app that uses both YouTube Music and Spotify ...
adapt it to V-Musik", then the choices: **Spotify import only** (no Spotify account or playback), **no Google
sign-in** (signed-out YouTube Music), **music stops the live channel**, **its own tab**, **not in the App Store
builds**, "Keep it organic with quick picks (based on history) and all the rest a music app offers". Layout from
the owner's Square screenshots (mood chips, song grids four rows deep, big square cards, a floating mini player over
the tab pill, Now playing with the title pill, round controls and Now playing / Lyrics / Up next / Sound / Info).
Written fresh in Dart + Kotlin: no code from Square.

Branch `claude/v-musik` (worktree `VesperTV-claude-vmusik`, from main 340a4c17). Platforms: Android (phones and TV
boxes) and computers. Never iPhone / Apple TV (`MusicPlayer.supported` = not `appStoreBuild`).

## Where the music comes from

- **Catalogue**: YouTube Music's own web client, InnerTube `WEB_REMIX` (`services/music/ytm_client.dart`):
  `music.youtube.com/youtubei/v1/search | browse | next | music/get_search_suggestions`, no key, signed out, in the
  app's language (`hl` = `L10n.code`) for the device's country (`gl`). The first answer's `visitorData` is sent
  back (`x-goog-visitor-id`). Readers in `ytm_parser.dart` are lenient: an item they can't read is left out.
  - Mixed search (2025+ layout): a top-result card (`musicCardShelfRenderer`) + rows in `itemSectionRenderer`s
    whose byline starts with the row's kind in the viewer's language ("Song", "Titre"...): `searchRow: true` skips
    it. A filtered search (Songs chip, params `EgWKAQIIAWoQEAMQBBAJEAoQBRAREBAQFQ==`) has `musicShelfRenderer` rows
    without it.
  - Pages: `musicResponsiveHeaderRenderer` (album / playlist; artist in `straplineTextOne`, "13 songs • 1 hour" in
    `secondSubtitle`), `musicImmersiveHeaderRenderer` (artist; its Mix = `startRadioButton` watchEndpoint
    `RDEM...` + params `wAEB`), `musicHeaderRenderer` (moods). Album rows have no picture / album / artist: the
    page's are used (`trackFromListItem(page:)`).
  - **Long playlists**: the song shelf's LAST row is a `continuationItemRenderer` (continuationCommand token):
    `browse {continuation: token}` gives 100 more (`onResponseReceivedActions`). The section list's own
    `nextContinuationData` is "Related playlists", never songs.
  - Radio: `next` with `playlistId: RDAMVM<videoId>` (50 songs) + `nextRadioContinuationData` for 49 more each.
  - Signed-out Home (`FEmusic_home`) gives 2-10 shelves and doesn't page (its token answers nothing); Charts
    (`FEmusic_charts`), New releases (`FEmusic_new_releases`), Moods & genres (`FEmusic_moods_and_genres` + each
    button's `params`) work signed out.
  - Lyrics: YouTube Music's own (plain, LyricFind) from `next` -> tab `MPLYt...` -> browse; timed ones from LRCLIB
    first (`music_lyrics.dart`, `lrclib.net/api/get` then `/api/search`, UA names VesperTV as they ask).
- **The sound** (`YouTubeStreams.resolveAudio`, youtube_streams.dart): the **Vision Pro client's HLS** master
  (same as trailers, visitor id from `sw.js_data`), its audio-only rendition **GROUP-ID 234** (AAC-LC ~128 kbit/s,
  7 s MPEG-TS pieces; 233 = HE-AAC 48k). Measured 2026-12-04: every piece answers 200 to the last one; links last
  6 h (`expiresInSeconds` ~21540; kept until 15 min before). **Not** the single audio files (itag 140 / 251) the
  Android / iPhone clients list: without the token YouTube's own apps make, googlevideo serves bytes up to ~1 MB
  (206 at 1,000,000; 403 at 2,000,000 and for a whole-file GET), a minute of a song.
- **Loudness levelling**: the player answer's `playerConfig.audioConfig` (`perceptualLoudnessDb`,
  `loudnessTargetLkfs` -14): gain = min(0, target - loudness) (YouTube Music turns loud songs down, never up), else
  the rendition's `YT-EXT-ABSOLUTE-LOUDNESS`. Sound > Same loudness for every song (on).
- Bot check: a VPN / data-centre address gets "Sign in to confirm you're not a bot" from the player API (trailers'
  `botCheck`, shared): V-Musik pauses and says so.

## Playing

- `MusicPlayer` (services/music/music_player.dart, one for the app) owns the queue, shuffle (the playing song first,
  the rest shuffled; off = the old order + songs added since), repeat, the radio that keeps going (3 songs before
  the end: the radio's next songs, or a radio of an album's / playlist's last song when Autoplay is on), the sleep
  timer (N minutes, or End of this song = the engine pauses at the song's end), plays counted for history (30 s or
  half a short song, once per start) and the queue kept per profile (`vesper_music_queue`, device-only: V-Musik
  opens on it paused). Engine events are matched to the queue **by song id**, not only by place: an event sent
  before a reorder / a new queue reached the engine still names its song.
- **Android: `MusicService.kt`** (app module, media3 1.9.2 = the vendored video player's) - a `MediaSessionService`
  with its own ExoPlayer: the phone's notification, lock screen, headset / Bluetooth buttons, audio focus (a call
  pauses it), becoming-noisy pause, wake lock (network). Queue items are `vmusik://<videoId>` with the HLS type; a
  `ResolvingDataSource` asks Dart for the address when the player opens a song (`MusicLink.resolve`: the loading
  thread waits up to 25 s while the main thread asks Dart), so a 50-song radio costs nothing until each song comes
  up (ExoPlayer prepares the next one ahead). `MusicLink.kt` = MethodChannel `vespertv/music` (setQueue, insert,
  remove, move, skipTo, play, pause, seek, retry, repeat, levelling, pauseAtEnd, state, stop; events song / playing /
  state / tick 1 s / error / stopped / open). The service doesn't restart after its process died
  (`START_NOT_STICKY`) and stops when the app is swiped away (`onTaskRemoved`) or fully exited
  (`cleanUpFlutterEngine` -> `MusicLink.disconnect`): Dart finds the songs, so it goes with the engine. A warm exit
  (Back at the root = moveTaskToBack) keeps the music playing.
- Computers: `MpvMusicEngine` (media_kit, one Player apart from the video players), opens the next song when one
  ends, looks the next one up while a song plays.
- **Music and video never together** (owner): `MusicPlayer.stopVideo` (main.dart: PlaybackService.stop on Android,
  DesktopMiniPlayer.clear on computers) when music starts; `PlaybackService.play` and `openDesktopStream` call
  `pauseForVideo`. Opening V-Musik parks the live channel like Media Hub; back on the guide it plays again only if
  no music plays (`_resumeParkedLive` / `_resumeParkedDesktop`), else it waits behind "Hold > to resume".
- A song that fails: asked again once (`forgetAudio` + `retry`), then skipped with "Couldn't play {title}".

## Library and Home (per profile)

- `MusicLibrary` (music_library.dart): liked songs, the viewer's playlists, saved albums / playlists / artists
  (`vesper_music_library`, synced like favourites) and plays (`vesper_music_history`, device-only: rewritten every
  song, 1500 plays). Read from storage on use (cached by the stored text): a sync or profile switch shows at once.
- Home (music_home.dart, owner: "organic"): **Quick picks** = radios of the 3 songs played most lately (two-week
  half-life weights) + one more from ranks 4-15, taken in turns, without the seeds and songs heard in the last 2
  days (20); **Listen again** (most played in 30 days); **Your stations** (artists played most: their Mix from the
  artist page, else a radio of their song played most); **Forgotten favourites** (3+ plays, none in 3 weeks); then
  YouTube Music's signed-out shelves. Mood chips on top. New = new releases + charts. Radio = stations, song
  radios, moods. Library = Liked songs, History, New playlist, Import from Spotify, your playlists, saved pages.

## Spotify import (spotify_import.dart)

Library > Import from Spotify: a public playlist / album link (typed / pasted; on a TV also from the phone through
the QR page, `PhoneLinkScreen` kind link). Spotify's **embed page** (`open.spotify.com/embed/<kind>/<id>`,
`__NEXT_DATA__` -> `props.pageProps.state.data.entity` name + trackList: title, subtitle = artists joined with
", ", duration ms) - no account, no key. Each song is looked up with YouTube Music's Songs search (4 at a
time) and matched (`bestMatch`): same cleaned title (feat. / Remastered / Radio Edit left out) + one of its artists
(dominant), length within 3 s helps, 20 s off hurts; another artist's same-title song only as the first answer
within 2 s. Saved as the viewer's playlist (source = the link); "N of M songs found".

## Screens (lib/screens/music)

`music_screen.dart` (tabs: TV/computers a top pill like the TV home's, phones the bottom pill + the floating mini
player; Back on a TV: content -> pill -> leave), `music_tabs.dart`, `music_search.dart` (suggestions while typing,
results by kind; the field is `TvTextFieldGate`d), `music_page_screen.dart` (album / playlist / artist / mood and
the viewer's lists), `music_now_playing.dart`, `music_menus.dart` (hold OK / long press on a song: Play next, Add
to queue, Start radio, Like, Add to playlist..., Go to album / artist, Remove from queue / playlist / history),
`music_widgets.dart` (`MusicRows`: Up / Down row to row to the card each row was last on; `SongGridShelf` handles
Up / Down inside its columns first). No live blur anywhere (Now playing's backdrop = the artwork decoded 24 px
wide, stretched). Settings > General > Tabs > V-Musik; Minimalist hides it like Media Hub.

## Square's look, second round (owner's screenshots, 2026-12-04 evening)

- Artist page: the wide photo (`MusicPage.banner`, 1080 px from `musicImmersiveHeaderRenderer`) across the top, faded
  into the page, the name on it in a serif face; Mix · Play (big, white) · Follow (star = saved artist); chips
  "7.23M subscribers" / "67.1M monthly audience" (`subscribers`, `audience`); About (3 lines, MORE / LESS);
  "Top songs ›" opens the artist's whole song list.
- Search: YouTube Music's own filter chips (`MusicSearchResults.filters`: label + params from
  `chipCloudChipRenderer`, already in the viewer's language) after Everything; a chip = one list of that kind
  (`YtmClient.searchFiltered`).
- Song rows: a ⋯ button for touch / mouse (a remote holds OK; no extra stop per row).
- Library: chips Everything / Playlists / Artists / Albums, Search your library (phones, computers), Artists you
  follow (saved artists, round), then the tiles, your playlists, saved playlists and albums.
- Radio: "For you" sections first: the songs of the stations of the three artists played most
  (`MusicHome.radioFor`, kept 3 h).

## Alpha build

The tester build installs beside VesperTV (`com.nox.nox_iptv.alpha`, "VesperTV Alpha"): dev-notes/release.md 0.6.

## Review fixes (alpha 1195 review by the android session, made by the apple session, 2026-12-04)

- **App Store binary (A1, merge blocker):** V-Musik was gated only by `MusicPlayer.supported` (a getter), so an App
  Store build kept the music code and, through `resolveAudio`, YouTubeStreams' player call: `check_binary.py` found
  `/youtubei/v1/` and `/youtubei/v1/player`. Every way in now tests the const `kAppStoreBinary` (`supported`, main.dart,
  settings_catalog, app_preferences `musicTabHidden`, desktop_stream_setup, playback_service, tv_home_screen's parked-live
  checks + `_openMusic`, vesper_host) + early-outs in `YouTubeStreams.resolveAudio` and `YtmClient._call`. Proof (flutter
  assemble with VESPER_APPSTORE + check_binary.py): 0 words on this worktree and on the merged alpha 1196; without the
  define both strings are still there (Android keeps V-Musik).
- **Profile switch (V3):** `switchViewer` cancels the pending 2 s save (it wrote the emptied queue under the new
  profile's key); `saveNow` never erases a queue before `restore()` read that profile's (`_restored`).
- **Commands while the service starts (V1, MusicLink.kt):** commands sent while a start is pending wait in `waiting`, in
  order (the repeat mode after the first queue was always lost). Compile-checked only.
- **Engine settings after a queue (V2):** `_sendEngineSettings` = repeat + Loudness levelling + End of this song after
  every `setQueue` (`_start`, `play()`): levelling Off was never applied after a restart.
- **Lyrics (V4):** an answer for another song is dropped (quick skips).
- **Failures in a row (V5):** the third song in a row that can't play pauses the music with one notice; Play retries it
  (`maxSkipsInRow`, reset when a song plays or a new queue starts). 1 string x 8.
- **Alpha's Transfer / Restore close text (V6):** `{app} will close now...` with `kAppDisplayName` (key renamed in all 8
  languages).
- Tests: music_player_test (+4: V3, V2, V5 x2; tearDown calls `debugReset`, which cancels the save timer).
- **Second round (part 2 of the review):** **unreadable answers (V8):** `YtmClient._read` = `_call` + the parser; a
  parser error (a cast's TypeError when a field changes type) becomes `MusicUnavailable('unreadable')`, so every
  caller's Retry shows (it was a spinner for good); Home's `refresh()` catches anything and shows Retry (a failed
  refresh keeps what Home showed). **Spotify import dialog (V12):** a `DialogRoute` with showGlassMenu's look
  (`GlassFrost`), closed by reference in a `finally` (pop when on top, else `removeRoute`), like
  `runBehindProgressPage`; other errors say YouTube Music's message or "Something went wrong: {p}". **Lyrics (V7):**
  "no lyrics" is kept for the run only when both lookups answered (offline, a timeout or LRCLIB's search error page =
  asked again next time). **Shelf keys (V9):** `'$prefix-$i-$title'` / `'shelf-$i-$title'` (two shelves with one title
  shared a widget key and a remote row). **Song counts (V10):** `trPlural(n, '{n} song', '{n} songs')` (+ `#few` pl /
  uk, `#one` uk), the `{count} songs` key gone from the 8 languages. **Search (V11):** one counter each for
  suggestions, the search and a filter; a new search outdates all three, picking Everything outdates a filter still
  loading. **Other players (V13):** Android Multiview's `_assign` and `TrailerVideo` (title page + card trailers, both
  players) call `pauseForVideo` (gated like the rest, nothing when no music plays). Card trailers start on a card's
  focus: browsing Media Hub with music on now pauses it when a trailer starts (the owner's "never both"; ask him).
  Tests: music_lyrics_test (2, new), ytm_parser_test (+1, V8), music_screen_test (+1, V11).

## YouTube Music account: optional sign-in (android session, 2026-12-05)

Owner: "Anyway to *link* my YouTube/Gmail account to V musik- to get my quick picks and all that?", then "Do option one.
It's optional and doesn't break our no data collection since we don't keep anything on our server and logging from phone as
we usually do", and on the TV route: "VesperTV on the phone" (a phone's browser can't hand a Google sign-in to another
device). Done the way Metrolist / InnerTune / SimpMusic do it: Google's own sign-in page in a web view, then
music.youtube.com's cookies. Google's device-code sign-in (google.com/device) was the other option, refused: it needs a
Google Cloud app in the owner's name, shows "unverified app" to users and is capped at 100 of them.

- **Sign-in page** (`screens/music/music_google_sign_in.dart`): flutter_inappwebview, Android in texture mode (as the
  trailers' web view), Windows in its own WebView2 folder (`ytm_sign_in`, deleted after); Linux has no web view (Use your
  phone). Starts at YouTube Music's own Sign in link (ServiceLogin ... next=music.youtube.com); done = on
  music.youtube.com with SAPISID + a SID cookie (`YtmSignIn.signedIn`). The web view is wiped right away (all cookies =
  the whole Google session, web storage) and again when the page closes; only music.youtube.com's cookies are kept.
  Android's user agent loses "; wv" and "Version/4.0" (Google turns away sign-ins in app web views by that mark).
  **The remote on that page** (apple session, alpha 1198 on the TV emulator: the D-pad only reached the app bar's back
  arrow, the web view never had Android's focus): on Android the page sits in a `Focus` whose `onKeyEvent` returns
  `KeyEventResult.skipRemainingHandlers` (FlutterView then hands each key to the focused Android view), and once the page
  loads `WebViewFocus.kt` (channel `vespertv/webview_focus`) gives the shown web view on top Android's focus, so its own
  D-pad navigation and keyboard work as in a TV browser. Back still closes through PopScope.
- **Requests** (`YtmClient`): signed in = `cookie` + `authorization: SAPISIDHASH <time>_<sha1("time SAPISID
  https://music.youtube.com")>` + `x-goog-authuser: 0` + `x-origin`, and no anonymous `visitorData`. Set-Cookie answers
  renew the stored cookies (`YtmAccounts.renewed`, saved 5 s later). HTTP 401 = the sign-in is marked expired and the page
  is asked again signed out; an answer whose tracking params say `logged_in` 0 = expired too. Expired: V-Musik is signed
  out, Home and V-Musik settings say "YouTube Music signed this device out" with Sign in again.
- **Storage** (`services/music/ytm_account.dart`): `YtmAccounts`, one `YtmSignIn` per profile, in its own file, never in
  the settings store, so Transfer, backups, sync, Send log and the AI tools never see it. Android:
  `no_backup/ytm_accounts.json` (Android's own backup and its copy to a new phone leave that folder out), sealed with an
  AndroidKeyStore AES-GCM key (`SecretBox.kt`, alias `vespertv_secret_box`, not exportable: a copied file opens nowhere
  else); a box whose Keystore fails keeps it unsealed in the same folder. Computers: the app's support folder. A deleted
  profile's sign-in is forgotten (`ViewerProfileService.deleteProfile`).
- **Use your phone** (`services/music/ytm_link.dart`): the TV serves a page on port 8934 (else any) at
  `/y/<token>`; the QR is `http://<lan-ip>:<port>/y/<token>#<key>` (the key after the `#`, which browsers never send). The
  page's button is `intent://ytm?h=&t=&k=&n=#Intent;scheme=vespertv(-alpha);package=<this build's app>;S.browser_fallback_url=...#noapp;end`
  (without the app: "VesperTV isn't on this phone"). The phone (`YtmLinkBridge.kt` -> `YtmLinks` -> `MusicLinkForTvScreen`)
  signs in to Google there, seals the cookies with AES-GCM (the QR's key, AAD `vesper-ytm|<token>`) and POSTs them to
  `/y/<token>/in`; the TV checks them with YouTube Music's account menu and keeps them for the profile that asked. The
  phone only ever sends to a home-network address (10/8, 172.16/12, 192.168/16) and keeps nothing. The TV's server stops
  after one sign-in, 5 bad tries or 10 minutes. Nothing goes through pair.vespertv.app.
- **Signed in**: Home = the account's own `FEmusic_home` (its Quick picks, Listen again, mixes; `MusicHomeData.signedIn`,
  kept 15 minutes per sign-in); the rows made from this device's plays only when that Home doesn't come. Library
  (`YtmLibrary`): Your YouTube Music playlists (`FEmusic_liked_playlists`, Liked Music = `VLLM` among them, Episodes for
  later `VLSE` left out), albums (`FEmusic_liked_albums`), artists you follow (`FEmusic_library_corpus_artists`), up to 3
  more pages each, kept 10 minutes. A like in V-Musik = `like/like` / `like/removelike` on the account
  (`MusicLibrary.onLiked`). A counted play (30 s) = the account's history (`MusicPlayer.onPlayCounted` ->
  `YtmClient.addToHistory`: WEB_REMIX `player` signed in, then its `playbackTracking.videostatsPlaybackUrl` on
  music.youtube.com with `ver=2&c=WEB_REMIX&cpn=<16>`), switch "Add songs played here to my YouTube history" (on).
- **Where**: V-Musik settings (`screens/music/music_settings_screen.dart`): the Settings slot at the end of the tabs pill
  (TV boxes, computers), the round button at the top of Home (phones), Library > Your music > YouTube Music, and Settings >
  General > Tabs > V-Musik settings. Owner, same day: "I also don't see the settings for Musik".
- **Not checked**: a real sign-in (Claude never signs in with the owner's account), the D-pad inside the sign-in page on a
  TV box, whether Google ever refuses the page in the web view, brand accounts (always `x-goog-authuser: 0`, no account
  picker), the history ping actually landing in YouTube history. Tests: test/ytm_account_test.dart (18).

## Merge the bars when scrolling (phones, 2026-12-05)

Owner (Square screenshots): "at the top of the page it's two rows exactly like us. When scrolling down it merged into one
... Hitting the home hides the player bar and show the main row as a whole. Scrolling again merge them once more until you
hit home or scroll all the way to the top of the page". V-Musik settings > Look (phones only), off, per profile
(`MusicPlayer.mergeBars`, `mergeBars` in the music settings JSON). `MusicScreen._onScroll` reads the page's own vertical
list (depth 0): scrolled down = one bar (`_MergedBar`: round Home, the compact mini player with Play / Pause, round
Search); its Home = the whole tab row without the player (`_tabsShown`) until the next drag; the top of the page or another
tab = both bars. Only while a song is loaded and the keyboard is down. Not run on a phone yet.

## Import from Spotify: the whole library + through YouTube Music (2026-12-05)

Owner: "Build option 1 and 2 these settings should all be within V musik as eventually I might make it that a user can
turn off everything else and only use vesper for V-Musik if they choose to ... Almost as if V-Musik is a standalone app
within vesper". Library > Import from Spotify and V-Musik settings > Import open `SpotifyImportScreen`
(`screens/music/spotify_import_screen.dart`): Your whole Spotify library / One playlist or album (the link import as
before) / Through your YouTube Music account (a guide: a transfer service such as TuneMyMusic or Soundiiz, then the
sign-in; QR codes on a TV, links elsewhere). V-Musik settings also gained **Startup > Open VesperTV on V-Musik** (the same
device-only `vesper_start_section` as Settings > Profiles & startup > Open on).

- **The file** (`services/music/spotify_export.dart`): Spotify > Account > Privacy > Download your data > Account data, a
  ZIP (`my_spotify_data.zip`, a "Spotify Account Data" folder) or its JSON files. Read: `YourLibrary.json` (`tracks` =
  Liked Songs: track / artist / album; `albums`; `artists`), `Playlist1.json`... (`playlists[].items[].track`:
  trackName / artistName; episodes and local files skipped), `StreamingHistory_music_*.json` (endTime UTC / artistName /
  trackName / msPlayed) or Extended history's `Streaming_History_Audio_*.json` (ts / master_metadata_* / ms_played).
  Quick picks seed = the 40 songs played most (30 s or more) in the 90 days before the file's newest play, up to 10 play
  times each. Formats from Spotify's "Understanding your data" page and the fields people read from real downloads; the
  reader is lenient (an unknown file or field is skipped). Not yet run on a real download.
- **Getting it here**: phones and computers = the system file picker (file_selector: zip / json); TV boxes (and Linux) =
  `SpotifyFileServer` (`services/music/spotify_file_server.dart`): a page on port 8935 (else any) at `/s/<token>` that any
  phone's browser opens from the QR (iPhone too, no app): pick the ZIP, it POSTs to `/s/<token>/file?name=`, then
  `/s/<token>/done` reads it (on an isolate: `readSpotifyUpload`) and the TV moves on; 64 MB a file, 160 MB in all, 15 min,
  never through pair.vespertv.app.
- **The import** (`SpotifyLibraryImport`, `services/music/spotify_library_import.dart`): each song once whatever lists
  hold it (`SpotifyExport.keyOf`), looked up with `searchSongs` + `bestMatch` (the link import's matcher: the download has
  no song lengths, so only a same-artist match counts), 2 at a time with 350 ms between (thousands of searches at once
  could make YouTube ask this connection to prove it isn't a bot, which stops the music too); 8 lookups in a row without
  an answer = stop, what was found is kept (`stopped`: "import the same file again later"). Albums / artists: one
  `search` each (`pickAlbum`: title + artist in the card's line; `pickArtist`: the same name). Then ONE library save
  (`MusicLibrary.importLibrary`: no `onLiked`, Liked Songs on top in their order, a playlist an earlier import made
  (`source: spotify:export`) is replaced by name, saved items added once) and `importPlays` for the Quick picks. Stop =
  nothing added. It runs whatever screen is open; Library shows "Importing from Spotify: n of N".
- **The YouTube Music account too** (a switch, only signed in, off): each liked song `like/like`, each playlist a PRIVATE
  `playlist/create` (100 songs, then `browse/edit_playlist` ACTION_ADD_VIDEO 100 at a time). Albums / artists stay in
  V-Musik's library. Not run against a real account.
- Tests: test/spotify_library_import_test.dart (8: the files, the ZIP, extended history, each song once + one save + the
  account untouched + a second import, YouTube Music not answering, Stop, album / artist picks, the TV's upload page).

## Open on V-Musik (2026-12-05)

Owner: "Profiles and startup - launch on - V musik for me that's the most important part as I'd use my vesperTv app on
my.phone for the music 90% of the time. And keep that setting out of the sync". Settings > Profiles & startup > Startup >
Open on gains V-Musik (`AppPreferences.startSections` 'music', offered by `availableStartSections` only where
`AppPreferences.musicSupported` (set in main.dart's V-Musik block) and V-Musik isn't hidden; `effectiveStartSection`
falls back otherwise). main.dart's startup destinations open `MusicScreen` over the root, with the start section's crash
guard. No live channel resumes at start with it (`_autoResumeLastChannel`: "Open on V-Musik"; the early resume already
needs TV). The key `vesper_start_section` was already device-only for sync (`_syncSkipExact`); a Transfer or backup
still takes it to the new device (owner, 2026-11-12). test/startup_options_test.dart (+1).

Same change: `MusicPlayer.restore` resets autoplay / levelling / merged bars to their defaults before reading the profile's
own settings (a profile without saved settings kept the previous profile's switches).

## Not done yet / ideas

- Equalizer (Android `audiofx.Equalizer` on the session's audio id; mpv `af`), crossfade, downloads for offline
  (YouTube's terms), cast, Android Auto browsing (the session has no library tree), a TV home "now playing" cue
  when music plays behind other pages, a phone home-screen widget.
- Merging with `claude/live-tv-extras`: both add a sleep timer; V-Musik's strings were kept apart on purpose
  ("Stop the music", "{minutes} minutes" vs the live one's "Sleep timer", "{n} minutes").
