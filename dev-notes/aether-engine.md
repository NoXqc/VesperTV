# AetherEngine: the second player on Apple (iOS / tvOS 18+)

Owner, 2026-12-02, after seeing Lume's engine list: "a more proficient player for
newer OS and keep the ability to run on older OS (our mpv player) having the app
switch automatically and even let the users try to force one or the other". Then
"build the whole code just don't build an IPA for now".

[AetherEngine](https://github.com/superuser404notfound/AetherEngine) (LGPL-3.0 with
an App Store exception, by Vincent Herbst): FFmpeg opens the stream, VideoToolbox
decodes, Apple's own AVPlayer presents. Unlike mpv on Apple it keeps Apple's HDR
path: Dolby Vision / HDR10 / HLG switch the TV's mode (Match Content), and E-AC-3
Atmos passes through to a receiver. Its own benchmark (M1 Mac, 4K HDR MKV) puts
mpv at more than 20 times its GPU power. Used by about 25 apps, Lume and Silo's
Apple client among them. Pinned to **7.78.0** (`engine/Package.swift`, exact).

## What plays with what

| Device | Full screen | Preview, mini player, Multiview, trailers |
| --- | --- | --- |
| Apple TV / iPhone / iPad on tvOS / iOS 18+, engine in the build | AetherEngine (Settings > Playback > Video player) | mpv |
| Older systems, simulator, a build without the engine | mpv | mpv |
| Android, computers | unchanged | unchanged |

Settings > Playback > **Video player** (only where the engine can run; device-only
key `vesper_player_engine`, kept by a backup, never transferred):

- **Automatic** (default): AetherEngine; a stream that fails to open there (before
  its first picture, not a provider refusal) plays with mpv in the same screen
  at the same place, and that link stays on mpv for the rest of the run
  (`PlayerEngine.noteFailed`).
- **AetherEngine**: no switch to mpv (for testing what fails).
- **mpv**: as before.

Full screen taken over from the guide's preview keeps the preview's mpv player
(no reconnect). Only a full screen that opens its own player (movies, episodes,
Media Hub, recordings, the network folder, live channels started from Home rows /
search / Sports Trak...) gets AetherEngine. Back from an AetherEngine live channel
reopens it in the guide's preview with mpv once the engine let go of the stream
(one connection), a catch-up or a movie just ends.

## Pieces

- `third_party/vesper_aether/engine/` (Swift package, product `VesperAetherEngine`,
  dynamic, iOS / tvOS 18): `VesperAetherBridge.swift`, an `@objc` class
  (`VesperAetherBridge`) that takes and gives dictionaries, one `AetherEngine` +
  `AetherPlayerView` per player id. Swift 5 language mode, everything
  `@MainActor`. Written against the documented API (docs/api.md of 7.78); values
  whose exact type the docs leave open go out as `Any` and optionals through
  `opt(_:)`, so a field being optional or not doesn't break the build.
- `third_party/vesper_aether/{ios,tvos}/Classes/VesperAetherPlugin.swift` (one file,
  `test/aether_plugin_sources_test.dart` keeps the copies equal and the selectors
  matching the bridge's): loads the framework, forwards the `vesper/aether`
  channel, and shows each player's view behind the transparent Flutter view
  (`AetherPlane`, like the Apple TV mpv plane `VesperVideoPlane`; each keeps the
  Flutter view see-through while the other's picture shows).
- Dart: `lib/services/aether/aether_player.dart` (`AetherPlayer`, a media_kit
  `PlatformPlayer`: `Player(platformPlayer: AetherPlayer())` takes the same calls
  and gives the same `state` / `stream` as mpv, so `DesktopPlayerScreen` keeps its
  code), `player_engine.dart` (`PlayerEngine`: availability, the choice, the
  Automatic switch; `isAetherPlayer`, `aetherOf`, `mpvOf`), `aether_timeshift.dart`,
  `lib/widgets/aether_video.dart` (the hole + where it is).

### Embedded, never linked

The app's minimum stays iOS 15 / tvOS 15. A framework the app links is loaded at
launch, and the engine's iOS 18 symbols would stop the app on an older system. So:

1. CI builds the engine (`tools/apple/build_aether_engine.sh <ios|tvos> <dir>`,
   device slice only; an installed Xcode 27 is used for it when the runner has one)
   into `third_party/vesper_aether/<platform>/Frameworks/*.xcframework`
   (`VesperAetherEngine` with AetherEngine's resource bundle inside, plus FFmpeg's
   `AetherLib*` frameworks). Not committed; cached by the engine's sources.
2. The podspec vendors them; CocoaPods copies and signs them into the app.
3. The Podfiles' `post_integrate` removes their `-framework` flags from every
   xcconfig CocoaPods wrote: copied, not linked.
4. `VesperAetherPlugin` loads `Frameworks/VesperAetherEngine.framework` with
   `Bundle.load` only after `#available(iOS 18, tvOS 18)`, finds
   `VesperAetherBridge` with `NSClassFromString` and calls it through the
   `VesperAetherCalls` @objc protocol (`unsafeBitCast`).

Two FFmpegs in one app: mpv's is inside `Mpv.framework`, which exports only
`mpv_*`; the engine's are its own dynamic `AetherLib*` frameworks (two-level
namespace). AetherEngine's installation.md says that setup needs nothing more.

App Store: an embedded framework whose minimum is ABOVE the app's is reported to
pass Apple's check (ITMS-90208 is about one below it). Not tried yet: run one
validation before the first TestFlight with the engine.

A failed engine build step (`continue-on-error`) leaves the app on mpv with a
warning; Settings then has no Video player row.

## Channel `vesper/aether`

Dart -> native: `available`, `create {id}`, `open {id, url, headers, start, live,
dvr, autoplay, audioLanguages, audioDelay}` (answers after the load: `{ok}` or
`{ok: false, kind, message, domain, code}` or `{cancelled}`), `play`, `pause`,
`seek {seconds}`, `liveEdge`, `rate`, `volume {0..1}`, `audioDelay {seconds}`,
`audioTrack {index}`, `subtitleTrack {index | -1}`, `stop`, `dispose`,
`frame {id, x, y, w, h}` (window points), `hide`.

Native -> Dart: `event {id, type, ...}`: `state` (engine state + playback phase),
`time` (4 Hz: pos, dur, buf, live, edge, lo, hi, behind), `tracks`, `video` (size,
pixel aspect, format, sourceFormat, dvProfile, codec, fps, bitrate, decoders,
route, audioDelivery, container), `firstFrame`, `sub {lines}` (10 Hz: the cues at
the picture's time, picture subtitles read as text with
`recognizesBitmapSubtitleText`), `error` (a session that died after its load),
`ended`, `log`. And `log [lines]`: the engine's own log, once a second, at most 60
lines, links removed on the Dart side (`AetherChannel.withoutLinks`).

## How the app's features map

- **Picture modes**: the bridge sets `videoGravity = .resize`; `AetherVideo` sizes
  the hole with `VideoFit.sizeIn` (the engine's source size x pixel aspect) and the
  view fills it; the screen edge crops. Its `OverflowBox` is loose both ways (a
  tight parent's minimum stretched a fitted box back to the whole pane).
- **Subtitles**: the app's `SubtitleView` from the engine's lines (Subtitle style
  applies). `maximumSubtitleAdvanceSeconds = 0` (no second read of a remote MKV).
- **Audio / subtitle tracks**: media_kit tracks with the engine's ids; a pick
  costs the engine a session-preserving reload (its rule).
- **Audio delay**: in the open (`audioDelaySeconds`), a change through
  `setAudioDelay` (`DesktopAudio`).
- **Live pause & rewind**: `dvrWindowSeconds` = Settings' minutes at the open;
  `DesktopTimeshift` runs unchanged on `AetherTimeshiftMpv`, which answers its
  `demuxer-cache-state` reads from the engine's `seekableLiveRange` / live edge.
  No copy file: its size limit never applies (the engine keeps at most a quarter
  of the free space, 2 GB).
- **Reconnects**: the engine's own; `liveSourceReset` -> back off, ask it to renew
  the source (`retryLiveSourceRecovery`); refused or 4 in a minute -> `ended`, and
  `DesktopLiveRecovery` (waits, backup servers, copies) reopens. mpv's freeze
  guard is skipped (`nativeVideoFrameRecovery` on live).
- **Badges / Data pool / overlay**: from the `video` event (HDR10 / Dolby Vision /
  HLG badge, Atmos for an Atmos track; the Data pool rows under mpv's names,
  `DesktopStreamStats.aetherValues`). No network counters: the overlay's download
  lines stay empty. **Rebuffers** (GitHub #32): `AetherPlayer.rebuffers`, mpv's
  `RebufferCount` rules fed from the engine's phases (`_feedRebuffers`, changes
  only: phase `playing` = not idle, `rebuffering` / `stalled(...)` = cache wait,
  `seeking`, not playing = paused); `_openAether` calls `beginRebuffers(channel.id)`
  (another channel = 0, a reopen carries on) and attaches it to the media_kit
  Player (`RebufferCount.attach`), where the overlay's AetherPlayer branch and the
  card read it. Assumes the engine reports a stall as `rebuffering` /
  `stalled(...)` after `playing`: check the Send log's phases on a real stall.
- **tvOS display**: the engine writes the HDR / frame-rate criteria itself
  (`displayCriteriaOwner .engine`), `matchContentEnabled` = the Apple TV's own Match
  Content switch. The app's `AppleTvDisplayMatch` only acts on mpv players.
- **Background**: tvOS drops a video session in the background, iOS a paused one
  after its grace window; back on screen the bridge reloads at the place
  (`needsForegroundVideoRestore`), live channels reopen through
  `AppleTvComeback` as before.
- **PiP (iPhone)**: as with mpv: the engine stops, `IosPip` floats the link.
- **Radio screen (to do at the next rebase, main 7de220ca's `claude/radio-screen`):**
  `DesktopRadioLayer` (over `PlaneVideo`) reads mpv only (`current-tracks/video/id`,
  `desktopChannelOf` from `openDesktopStream`), so an AetherEngine full screen on a
  sound-only channel shows black, not the logo / name / guide. Give `AetherVideo` the
  same layer fed from the engine (`video` event with no size + an audio track ->
  `RadioScreen(full: true)`).
- Not on AetherEngine: mpv properties of any kind, `StreamOpenCheck` (the engine's
  failure carries the HTTP status: `sourceRefused (403)` in Send log), the
  Apple TV render-size steps, the guide's preview / Multiview.

## Send log

`PlayerEngine: AetherEngine ready (AetherEngine 7.78.0) on tvOS 26.x · choice auto`
or `... not used (needs iOS / tvOS 18 ...)` / `(not in this build)`;
`PlayerEngine: <channel> plays with AetherEngine (...)`; `PlayerEngine: <channel>
did not open with AetherEngine: <kind>: mpv plays it`; `Aether[full screen]: ...`
(open failures, ended, resets, session errors); `AetherEngine: ...` (the engine's
own lines); `AetherVideo: at WxH x,y (...)`.

## Not checked yet (2026-12-02)

Nothing native ran: no IPA was built (owner). Before the first Apple build with it:
the engine compiles with the runner's Xcode (26.6, or 27 when present), the
bridge's calls against 7.78's real signatures, the framework embedded and loaded
on 18+ (and not loaded on the iPhone 8 / iOS 16), the plane behind Flutter on iPhone
(only the Apple TV mpv plane did that before), Dolby Vision + Atmos on Game Room,
one App Store validation. Dart side: analyze + tests (aether_player_test,
player_engine_test, aether_video_test, aether_plugin_sources_test).
