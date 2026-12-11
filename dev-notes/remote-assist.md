# Remote assistance (owner, 2026-12-09)

Owner: "If Mom calls me ... go to remote assistance. Have a code and a family member would be able to control
Mom's box from their own [box] or their phone". Version 1 = **VesperTV only** (not the whole box, not other apps):
the helper sees VesperTV's screen and presses its buttons. Box to box, phone to box, computer to box, or a web page.

## Who does what
- **Mom (the host)**: Settings > Help > **Remote assistance** (one row with a drop-down: Get help / Help someone; where Mom's box can't be helped, only Help someone, and the row opens it directly) > **Get help** shows a 6-digit code. When someone joins: "Let
  <helper device> help you? Check number <NNNN>" (OK = yes). While a helper is connected a gold banner stays on screen
  ("<helper> is helping you · Hold Back to stop"). Holding Back 3 s, leaving VesperTV, the helper leaving or 60 min
  ends it. Nothing is kept afterwards.
- **The helper**: Settings > Help > Remote assistance > **Help someone** (any VesperTV: box, phone, computer, Apple) or
  `https://pair.vespertv.app/help` (nothing to install). Type the code, read the check number to Mom, then see her
  VesperTV and press its buttons: arrows, OK, Back, Home, Menu, Play/Pause, typing, and quick actions (Send log,
  Reload the channel). Everything else the helper reaches with the remote.

## What travels
- **Frames**: the host captures its Flutter UI (the app root's `RepaintBoundary`, so every route, dialog and overlay;
  native video surfaces show as black), at most every 350 ms and only when it changed, scaled to <= 960 px wide, JPEG
  (Android: `Bitmap.compress` in `RemoteAssistBridge.kt`; elsewhere `package:image` on an isolate), ~30-70 KB.
  A small status rides with each frame: playing channel / title, the screen's route name.
- **Input**: key presses (Android key codes + a hold duration), clicks and the wheel on the picture (see "The mouse and
  taps"), text, quick actions. The Android host injects them
  with `Activity.dispatchKeyEvent` (our own window: no permission needed; the same path as the real remote, so Fire OS
  quirks, RemoteKeyService, TvTextFieldGate all behave as for Mom's remote). Text = `KeyCharacterMap` events
  (VIRTUAL_KEYBOARD), the way a USB keyboard types into a focused field.
- Host on Apple TV / iPhone / computers: **not in v1** (no way to inject presses there yet: The Senate checks tvOS).
  Helper works everywhere (it's only a screen + HTTP).

## Crypto
- Each side makes a fresh X25519 key pair per session. Shared key = HKDF-SHA256(X25519 secret, salt = the 16 bytes
  of the session id, info = `vespertv-assist-v1`), 32 bytes.
- Every message / frame = AES-256-GCM: `nonce(12) || ciphertext || tag(16)`, AAD = `assist|<sid hex>|h2c` (host to
  helper) or `assist|<sid hex>|c2h`. The relay only ever sees sealed bytes.
- **Check number** = first 2 bytes of SHA-256(key || "check") as a big-endian number mod 10000, 4 digits with
  zeros. Both screens show it; Mom accepts only if the helper reads the same number (stops a relay that swapped keys).
- The 6-digit code only finds the session; it isn't a key. Single use, 10 min, failed joins limited per IP.

## Relay (`tools/pair_relay/assist_link.py`, memory only)
All calls send `X-VesperTV-App: 1`; session calls also `X-Assist-Token: <token>` (the caller's role comes from it).
| Call | Body | Answer |
|---|---|---|
| `POST /api/assist/open` | `{"pk": b64url}` (host key) | `{"code","sid","token"}`; 429 past 20 opens/h/IP; 503 when full |
| `POST /api/assist/join` | `{"code","pk"}` (helper key) | `{"sid","token","pk"}` (host key); 404 `X-Assist-Error: no-code`; 429 past 20 failed joins/h/IP |
| `GET /api/assist/<sid>/poll?after=N` | | waits <= 25 s: `{"next":N,"m":[b64url,...],"peer":bool,"pk":b64url?,"ended":bool}` (`pk` = the helper's key, host only, once joined) |
| `POST /api/assist/<sid>/send` | sealed bytes <= 64 KB | 204; the other side's queue (last 200 kept) |
| `POST /api/assist/<sid>/frame` | sealed bytes <= 768 KB, host only | 204; only the newest frame is kept; 429 `Retry-After: 1` past 5/s |
| `GET /api/assist/<sid>/frame?after=S` | helper only | waits <= 20 s for a frame newer than S: 200 sealed bytes + `X-Assist-Seq: S'`, else 204 |
| `POST /api/assist/<sid>/end` | | 204; both sides' polls answer `ended` |
Session ends: 60 min after open, 10 min unjoined, 90 s without a poll from a joined side. Caps: 60 sessions,
200 waiting polls. `GET /help` serves `assist.html`.

nginx (needs the owner's OK to deploy: back up, `nginx -t`, reload): `location /api/assist/ { client_max_body_size
1m; proxy_read_timeout 35s; limit_req zone=pairassist burst=40 nodelay; ... }` with `limit_req_zone
$binary_remote_addr zone=pairassist:1m rate=20r/s;`.

## Messages (JSON inside the seal)
Host to helper (`h2c`, through `send`): `{"t":"hello","name":"Living room box","check":"4821"}` after Mom accepts;
`{"t":"denied"}`; `{"t":"status","route":"...","playing":"CBC Montréal"|null}`; `{"t":"result","id":7,"ok":true,
"text":"LOG-ABC123"}` (a quick action's answer); `{"t":"bye"}`.
Frames (`frame`): `{"w":960,"h":540,"jpg":b64}` sealed (JSON so the status can ride along: `"playing"`, `"route"`).
Helper to host (`c2h`): `{"t":"hi","name":"Dom's phone"}` right after join; `{"t":"key","code":19,"hold":0}` (Android
KEYCODE_*; hold ms > 0 = a long press with repeats); `{"t":"tap","x":0.25,"y":0.75,"hold":0}` (a click on the picture;
`x` / `y` = fractions of the frame; hold ms > 0 = a long press); `{"t":"scroll","x":0.5,"y":0.5,"dy":-2}` (wheel notches
there, up negative, at most 10); `{"t":"text","v":"abc"}`; `{"t":"action","id":7,"a":"send_log"|
"reload_channel"}`; `{"t":"bye"}`.
Keys the helper can send: DPAD_UP 19, DOWN 20, LEFT 21, RIGHT 22, CENTER 23, BACK 4, HOME 3 (= VesperTV's Home page,
never Android's home), MENU 82, MEDIA_PLAY_PAUSE 85, MEDIA_REWIND 89, MEDIA_FAST_FORWARD 90, CHANNEL_UP 166,
CHANNEL_DOWN 167, DEL 67, ENTER 66, 0-9 = 7-16, GUIDE 172. The host refuses anything else.

## Code
- `lib/services/remote_assist/assist_crypto.dart` (keys, seal / open, check number), `assist_relay.dart` (HTTP client),
  `assist_host.dart` (Mom's side: session, consent, capture loop, injection, actions), `assist_helper.dart` (helper's
  side: session, frame stream, send).
- `android/.../RemoteAssistBridge.kt` (channel `vespertv/assist`: `encodeJpeg`, `key`, `tap`, `scroll`;
  `AssistPointerMap.kt` = the pointer maths).
- UI: `screens/settings/remote_assist_screen.dart` (Mom), `screens/remote_assist/assist_helper_screen.dart` (helper),
  `widgets/remote_assist_banner.dart`, `widgets/assist_pointer_area.dart` (the clickable picture); web helper `tools/pair_relay/assist.html` (WebCrypto X25519 / HKDF / AES-GCM).

## The mouse and taps (2026-12-11, owner: "Windows can't use the mouse on the box")
- **Helper** (computer, phone, tablet; `AssistPointerArea`, and the same rules in assist.html's `ASSIST-POINTER` block):
  left click or finger tap = `tap`; held 550 ms+ = a long press (sent as 700 ms at least); wheel / trackpad = `scroll`
  (one message per 120 ms at most, a fast wheel adds up); right-click = Back (a `key` 4, so it works on older hosts).
  A drag (over 14 px) and a second finger are nothing. A gold ring shows where the click went. The picture is drawn
  "contain", so places are mapped through the letterbox and the black bars do nothing. A TV box / Apple TV helper has no
  pointer on the picture: its remote forwards as before.
- **Host** (`RemoteAssistBridge.kt`): the frame is the app root's boundary = the whole Flutter view scaled down, so a
  fraction maps to the `FlutterView`'s place and size in the window (`AssistPointerMap.toWindow`). A tap = a
  touchscreen ACTION_DOWN, then ACTION_UP 40 ms (or the hold) later, through `Activity.dispatchTouchEvent`. The wheel =
  a mouse-source ACTION_SCROLL with AXIS_VSCROLL through `dispatchGenericMotionEvent`; Flutter's
  `AndroidTouchProcessor` turns that into a real scroll event (read in the engine source). Same queue as the keys (12
  at most), our own window only, only while connected.
- The focus highlight stays on a TV (`alwaysTraditional`). A click on a text field there only focuses it
  (`TvTextFieldGate`): Type text fills it, or OK opens the box's keyboard.
- A host on an older VesperTV ignores `tap` / `scroll` (its message switch has no default), so clicks do nothing there;
  right-click Back still works.
- A native video surface or web view is not in Flutter's picture (black), but a click there still reaches whatever is
  at that place.
- Not done: drag (press, move, release) for phone hosts.
- Checked 2026-12-11: Dart tests (`assist_helper_screen_test.dart`, `remote_assist_host_test.dart`),
  `AssistPointerMapTest.kt`, `test_assist_page.mjs`, and the web page in Chrome against a local relay and
  `assist_host_sim.mjs` (click, held click, right-click, wheel, black bars; the wheel with dispatched `WheelEvent`s).
  **Not run on any box or emulator**: the injected touch and scroll in a real VesperTV are unconfirmed. The web page
  needs deploying to `/opt/pair-relay/assist.html` (owner's OK).

## Web helper page (`tools/pair_relay/assist.html`, 2026-12-09)
One file, no external script / font / picture (the relay's CSP for `/help`). Its WebCrypto block (between the `ASSIST-CRYPTO-BEGIN` / `END` markers) is assist_crypto.dart's: X25519 -> HKDF -> AES-GCM, same AADs, same check number. Interop is pinned by `tools/pair_relay/assist_vectors.json` (made by `test/assist_web_vectors_test.dart`; rewrite with `ASSIST_VECTORS_WRITE=1` after a deliberate protocol change) and `node tools/pair_relay/test_assist_page.mjs` (the page's crypto gives Dart's key / check number / sealed bytes and opens Dart's seals; its key list = `AssistKeyCodes.allowed`; nothing from outside). `tools/pair_relay/assist_host_sim.mjs <relay url>` is a stand-in for Mom's box to try the page by hand against a local relay (checked in Chrome 2026-12-09: join, check number, picture, keys incl. digits, text, Send log result, Leave, wrong code). Flow: code (6 digits) -> check number + waiting -> screen + pad -> ended words; English / French by `navigator.language`; the bye is sealed ahead so closing the tab can end the session (`pagehide`, keepalive).

## Mom's box (`assist_host.dart`, `RemoteAssistBridge.kt`, 2026-12-09)
- Settings > Help > **Remote assistance** (Android only: `AssistHost.supported`; Apple can help, not be helped yet).
  `RemoteAssistScreen`: code -> "Let {name} help you?" + the check number (Yes / No) -> "{name} is helping you" + Stop.
  Leaving the page before a helper is connected ends the session; once connected it goes on (gold
  `RemoteAssistBanner` in the app root's Stack) until Stop, Mom holding Back 3 s (her own Back only: an
  injected Back is ignored through `_expectInjected`), the helper leaving, or VesperTV leaving the screen
  (`AppLifecycleListener.onHide`).
- Presses: only `AssistKeyCodes.allowed`, only while connected. Home / Guide / Play-Pause / rewind / FF run
  VesperTV's own remote actions (`RemoteButtons.runner`: 'home', 'guide', 'play_pause', 'rewind',
  'fast_forward'), never Android's keys (Home = Android's home, Guide = a firmware key on the Homatics, media
  keys can reach another app's player). The rest are dispatched to VesperTV's activity
  (`RemoteAssistBridge.kt`): key down, the remote's repeats while held (400 ms, then every 50 ms:
  `HoldToActivate` needs repeats as proof of a hold), key up. Back = the activity's `onBackPressed` only (its
  key events dispatched to the activity never reached the back callbacks). Android's input injection
  (`Instrumentation.sendKeySync`) is NOT usable: "Permission Denial: injectInputEvent() requires
  android.permission.INJECT_EVENTS" even into the app's own window (Android 14). 12 presses queued at most.
- Typing: `EditableTextState.userUpdateTextEditingValue` on the focused field (or the field under the
  focused widget), as the keyboard would (onChanged fires).
- Actions: Send log = the usual redacted log + `AppLog.send` (answers the LOG code); Reload = answered at once,
  `reloadCurrentChannel` runs behind.
- Screen: `AssistHost.captureKey` = a RepaintBoundary around the app root's builder Stack (main.dart);
  every 350 ms `toImage` at <= 960 px wide, raw RGBA, a sampled fingerprint (unchanged = skipped, but one
  every 5 s), JPEG q60 in Kotlin (`encodeJpeg`), sealed, `postFrame` (one in flight, a 429 skips). ~35 KB a
  frame at 960x540. Video surfaces are not in Flutter's picture: they show black.
- Local test: `--dart-define=VESPER_PAIR_RELAY=http://10.0.2.2:8931` (emulator -> PC) + `relay.py` with
  `PAIR_HOST=0.0.0.0 PAIR_PORT=8931 PAIR_PAGE=../../assets/pair/pair.html`.

### Checked (Android TV 14 emulator, local relay, 2026-12-09)
Scripted Python helper and the web page in Chrome: code (also 000 337), the same check number both sides, live
frames, arrows, OK, Back (closes the page, the session goes on), a 1.5 s OK hold opening Favourites' hold menu
(its release didn't pick a row), Guide opening the live guide, typing "sound" into Settings search, Send log
result (503 from the local relay: no webhook), Leave / bye ending it on the box. Not seen: a real box, a phone
host, a profile switch while helping, the production relay (not deployed).

Known v1 limit: the helper's Back is a route pop, never a Back key event, so a screen that reacts to the Back KEY
itself doesn't see it. Drawers / pickers are routes (`showGeneralDialog`) and close the same; the move modes don't
(TV group / channel Move Up / Down, the options row's tile order: Back ends the move there): the helper finishes a
move with OK. Delivering the key first and popping only when unhandled was left out: Android before 13 pops from an
unhandled Back key by itself, so it would pop twice there.

### Review (The Spartan, 2026-12-09), all fixed
Stop ended only after the bye was sent (up to 15 s of control); Yes could run twice (late OK repeat) and leak
a key handler / lifecycle listener / capture timer; one stray OK could consent (now 1.2 s + held-OK guard);
Guide / media keys could leave VesperTV; the profile selector had no capture boundary / banner; a capture
rendered the root every 350 ms even on a still screen (now only after Flutter drew a frame, keyframe =
the last JPEG again); a stale seal could land in a new session; Send log held presses; Mom's 3 s Back
release popped a page; typing could reach an unfocused field; executors leaked per activity.

One row, and the version (2026-12-10, owner on 1260: "the build version and number is now hidden in the help page ... they should be one setting with a drop down"): Help had two rows (`remote_assist` = Android only, `help_someone`) and the footer's version line sat below the last row where text can't take focus. Now `remote_assist` is one `SettingsChoice` (Get help / Help someone; `AssistHost.supported`, test hook `debugSupported`) or, elsewhere, a `SettingsLink` straight to Help someone; the id `help_someone` is gone (nothing linked to it). The Help page shows `SettingsVersionLine` under its header (outside the scroll list, always in view) and its footer keeps only the bug address + credits; the TV pane's list is in a `RevealListEnd` (maxHidden 0.7) so reaching the last row brings the credits up. Tests: test/settings_help_assist_test.dart.
