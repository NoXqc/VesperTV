# The TV home redraws only when something on it changed (2026-12-23, `claude/tv-redraw`)

From the interface speed audit (dev-notes/interface-speed-audit/TV-A..C.md): `TvHomeScreen` watched `PlaybackService`,
`EpgService` and `AppPreferences` whole, and depended on the route over it (`ModalRoute.of`). Every notify and every
dialog opening / closing drew the whole screen, 50-150 ms on the Homatics.

## The rule
The State still watches everything. `build()` first asks `_keepsPicture()`; when nothing it draws changed it returns the
**very same widget** (`_lastBuilt`), and Flutter stops there, as it already did behind an opaque page. It keeps the
picture only when it is certain:
- the player, the guide or a page over it is what told it (their `notifyCount` / `isCurrent` moved), and
- no `setState` of its own, no new widget from above, not just back from behind an opaque page, and
- every value of `_drawnFrom()` is the same.

Anything else draws, as before. **A new read of a service in the build goes into `_drawnFrom()`, or into a small widget
that listens for itself.** Left out = the screen stays on the old value.

Movies, TV Shows, Favourites tab: only a guide notify and a page *opening* are skipped. A player notify and a page
closing draw as before (watched marks and progress are read from the saved positions). Home as a phone's root tab: draws
for everything.

## What the build reads, and who follows it
| Source | Read by the screen's own build | Where it is now |
|---|---|---|
| PlaybackService | `currentChannel`, `catchup` (only whether there is one), `liveChannel`, `pendingResumeChannel`, `error` | `_drawnFrom()` (`catchup` begins and ends together with `currentChannel` / `liveChannel`) |
| | `recentLiveChannels` (History group) | frozen in `_historySnapshot`, set in a setState |
| | `recentlyPlayed`, saved positions (browse tabs) | browse tabs draw on every player notify |
| | everything else (buffering, position, switching, badges) | listens for itself: `VideoPlayerPane`, `_IfPlaying`, `_BlockNowPlaying`, the guide's `_onPlaybackForTags`, the plain list's `Consumer` |
| DesktopMiniPlayer | the channel in the preview (through `_playingLive`) | `_drawnFrom()`; the preview box has its own listener |
| EpgService | now / next in the now cards, the idle preview, the plain list's lines; the guide's rows and `guideLoading` | each part watches the service itself (`_GuideNowPanel`, `_ProgramDetails`, `_CurrentProgramLine`, `_idlePreview`, `_TimelineGuide`) |
| | `updating` | a ValueNotifier, `GuideUpdatingCue` |
| the clock | now cards, idle preview, `_CurrentProgramLine` | `_HomeMinute` (moves when a build is drawn or kept: exactly when they moved before); the guide has its own 30 s timer |
| AppPreferences | 69 settings | **left as it was**: any setting changed draws (`notifyCount`) |
| MediaQuery, Theme | size, text size, insets, column line / text colours | `_drawnFrom()` |
| the route | nothing drawn | only `didChangeDependencies` work, the resume pill (`_syncLiveGuideResumeHint`) and Apple TV's root report, both kept in `_keepPicture()` |
| PlaylistManager | lists, groups, favourites... | **left as it was**: `liveViewSignature()` -> setState (dev-notes/tv-guide-speed.md) |
| Recordings, network folder, server DVR, watch list, TvPip, family photos | | **left as they were**: their listeners call setState |

`_videoHiddenForSports` and the magnifier's focus change without a setState of their own, so they are in `_drawnFrom()`.

`_TimelineGuide` no longer depends on the route (it asks through `route()`), and keeps its picture behind an opaque page:
with its own guide listener it would have rebuilt under the player.

`_buildTimelinePreviewBox` asks the *target* platform (`usesMediaKitTarget`): the same answer on every device, and a test
of Android's screen on a PC now gets Android's preview (it got the computers' one, so nothing tested ours).

## Way back
Settings > Advanced > Device fixes > **Redraw the whole TV screen on every change** (`vesper_redraw_home_always`, off,
this device only): on = as before this change, at once.

## The check
`RedrawCheck` (lib/utils/redraw_check.dart), on in every test (`flutter_test_config.dart`): after a kept picture the
screen is drawn again and compared (widgets, texts, colours, sizes). A difference fails the test. Without it, as the app
runs: `flutter test --dart-define=HOME_REDRAW_CHECK=false`. It can't see what a painter paints, a progress bar's
position, or a widget's field that isn't in its diagnostics (a custom widget's own fields: its children are compared).
It says nothing when the wall clock's minute changed since the picture was drawn (the guide's now line).
Its second drawing also heals the screen: a test that asserts on such a field turns it off.

`test/tv_home_redraws_test.dart`: the counts, and one test per value. Each value, each part of the rule and each part's
own listener was taken out in turn: a test failed every time, except the magnifier's focus (its column's setState comes
with every change known today; it is in the list to be safe). One test lists what the screen depends on: a new inherited
widget fails it.

## Counts (whole-screen drawings, test, guide focused)
| | before | now |
|---|---|---|
| OK on a channel (preview) | 2 | 1 |
| the next channel | 2 | 1 |
| a dialog open + close | 2 | 0 |
| a page over it + Back | 2 | 1 |
| a guide update | 1 | 0 |

The fake player starts at once; a real start sends more player notifies (~5 drawings on the box), all but the channel
change skipped. In the owner's box log (225 whole-screen drawings) player, guide and pages were about 60; the
screen's own setState was 125 and coming back from another page 36: those draw as before.

Send log: `Frames: ... homeKept=N` = pictures kept in that window, beside `homeCause=[...]`.

## On the owner's Homatics (2026-12-23, build 1424 without it, 1425 with it, one run each)
| | whole-screen drawings | slow frames |
|---|---|---|
| in and out of full screen | 16 -> 4 | 10 -> 3 % |
| the channel menu, open and closed | 4 -> 0 | 9 -> 9 % |
| 12 channel changes | 18 -> 6 | |

Looked at there, nothing left behind on the screen: channel and group changes, the clock and the now line at rest, full screen and back,
the channel menu over the guide, More, Multiview and back, Recordings, Home, Settings, a photo's pop-up. A guide update wasn't seen there (its tests are
above). The ~1 s frame on 4K channel changes was something else: `NativeVideoSurface`'s slow copy, dev-notes/bugs-and-fixes.md.
