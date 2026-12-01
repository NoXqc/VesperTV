# Cloud sync (sync code, no accounts)

Owner decisions (2026-11-04): no login, no data collection; a **sync code** links devices; data
is encrypted on the device and only the code holder can read it; the server deletes a sync
after **3 months without any device checking in**. Hosted on the VPS relay (`tools/pair_relay`,
`pair.vespertv.app`), next to Transfer's vault. ~400 active users (estimate) is tiny for it.

## What the server sees
An opaque id, a hashed write token, a version number, the expiry and ciphertext (≤ 4 MB).
No IP is stored (nginx `access_log off`, the relay logs no requests); a per-IP request counter
lives in memory only for rate limiting.

## Keys and codes
- **Sync secret**: 16 random bytes, made by the first device, kept by every linked device
  (device-only pref `vesper_sync_link`). `VaultKeys.fromMaster(secret)` gives the sync id, write
  token and AES-256-GCM key (the same HKDF scheme as Transfer, label space `vesper-vault-v1`).
  Never typed; nothing to brute-force offline.
- **Link code** (to add a device): 16 digits, the same as Transfer's code. The linked device
  uploads the secret to the **vault** (`/api/v/`, 10 minutes, envelope `kind: sync-link`); the new
  device types the code (or scans the QR, below) and gets the secret. `X-Vault-Once: 1` makes each
  link code single-use, for one device; Transfer uploads stay multi-read. Every link/recovery
  code for that secret shares the same limit of 4 devices per sync.
- **Scan to link (2026-11-20, owner: "Sync a phone? Scan the QR code"):** the Link a device QR
  holds `https://pair.vespertv.app/sync#<16 digits>` (`syncLinkUrl`); the code is after the `#`,
  which browsers never send, so it never reaches the server. Android opens VesperTV for it (an
  App Link: manifest `autoVerify` filter + the relay's `/.well-known/assetlinks.json` with the
  release cert), `SyncLinkBridge.kt` -> `SyncLinks` (lib/services/sync_link.dart) ->
  `openSyncLink`: Sync with the join screen filled in, Join focused, **it joins only on OK** (a
  stranger's QR would otherwise put this device's setup into their sync); a device that already
  syncs only gets a notice. Opened by a link on a fresh install, the "add your first playlist?"
  prompt is skipped. Without the app (or a verified link), the relay's `/sync` page shows the code
  and an "Open VesperTV" button (`intent://sync?c=` -> `vespertv://sync`). The recovery code's QR
  stays plain text. iPhone: not done (would need universal links).
- **Recovery code**: the secret itself, 26 characters of Crockford base32 (`ABCD-EFGH-…`). Shown
  once at setup ("Save this code. It's the only way back in if you lose all your devices. We
  can't recover it."), again behind the profile PIN, and as a QR. Optional in Backup & restore.
- **Reset sync code** (leak / sold box): overwrite the old encrypted snapshot with a reset
  marker, drop all its device slots, then start a new sync from this device's local data
  using a new secret and the same device id. Other devices must link again. Save the new
  recovery code. The marker expires after 30 days and refuses uploads meanwhile (410).

## What syncs (v1)
The same keys Transfer copies (`StorageService._transferable`): playlists, every viewer's
favourites, hidden groups/channels, own groups, watch positions, history, Sports Trak, Media Hub
sources/favourites/resume, settings. Device-only keys (layout, enabled playlists on this box,
caches, PIN lockout, current viewer, backup timer) never sync. Profile photos and imported M3U
files do not sync. **Continue Watching does sync** (since 2026-11-04): each viewer's
`recently_played*` cache file travels as a `file:<name>` key, merges newest first (`mergeSync`
`newestFirst`; Media Hub Recently watched too, by source + title) and is live (`reloadForViewer`).
A missing file means "unknown", never "cleared" (`SyncEngine.keepWhenMissing`): Android may empty the
cache folder, and sync writes the history back instead of wiping every device.

## Profiles (checked 2026-11-04)
- Every profile syncs: the list (`nox_viewer_profiles`, merged per id), each one's keys (`__vp_<id>`
  suffix) and Continue Watching file. Which profile is active stays per device; switching on one box
  never moves another. One sync per device covers all profiles (Settings is PIN-gated for kids).
- Parental PIN (hashed) syncs, so it's the same everywhere; lockout counters stay per device.
- Deleting a profile removes it everywhere; a box using it falls back to Main at its next launch
  (`ViewerProfileService` init). Its history file counts as removed, not "missing"
  (`keepHistoryWhenMissing`).
- **Not synced: profile photos** (files up to 2 MB each): other devices show the default avatar.
- Profiles match on join by trimmed, case/accent-insensitive name. Main never remaps; only the
  first local duplicate claims an unambiguous server profile. Other duplicates keep their data.
  See `dev-notes/sync-profile-matching.md` for held migrations, suffixes and history-file ids.

## Size (measured 2026-11-04)
Owner's Windows install: 69 keys, 40 KB gzipped. Synthetic heavy user (13 playlists x ~1650 hidden
groups, 3 profiles, 3000 watched titles): ~600 KB gzipped, hidden groups = most of it. Cap raised
1 MB -> 4 MB (owner OK). Every upload is the whole snapshot: ~600 KB per push for such a user, at most
every 2 min while watching. If Send log `Sync: … pushed N KB` shows big users, split the snapshot
into parts (progress / lists / rest) so playback only sends a few KB.

## Applying while the app runs
Services read storage once at launch and keep their own copy, so a pulled value they own could be
saved back over by them. So:
- **Live keys** (`StorageService.isLiveSyncKey`: favourites, favourite groups/order, own groups,
  hidden groups/channels, watch positions, palette) are written at once and the app runs the
  profile-switch reload (`applyActiveViewer`, `reloadForViewer`, `reloadPaletteForViewer`).
- **Everything else** (playlists, Media Hub, settings, Sports Trak) is **held**
  (`SyncState.deferred`): already merged and on the server, written at the next launch, before the
  services load, by `CloudSyncService.applyHeldBeforeLoad` (every launch, also Fast startup): the
  same merge with the base standing in for the server (`SyncEngine.applyHeld`, no network). An
  empty `cloud_sync.json.held` file beside the state says something is held, so a launch with
  nothing held costs one file check. With Fast startup off, `syncBeforeLoad` (online, max 4 s)
  runs after it as before. A join that remapped playlist/profile ids holds everything, favourites
  included, until that launch.
  Held keys are never pushed back as old values. A local edit to one goes on top of what the sync
  meant to write (`rebaseHeldEdit`: lists by entry, JSON objects such as own groups / editor edits
  field by field, plain values = the edit), and the key stays held in the saved state until a
  round completes, so a round cut short (network, busy) rebases it again next time.
- **1.0.71 regression (fixed 2026-11-20, +922):** the fast launch (c2e5994) skipped the pre-load
  sync with Fast startup on (the default) and nothing else wrote held keys: linked TVs never got
  playlists / settings / editor changes, and after a remapping join nothing at all. An edit there
  plus one failed round then sent the stale list up as removals (TV 1's favourites 3 -> 1), and a
  new own group replaced the other TV's (non-list values were "the edit"). Tests in
  `cloud_sync_test.dart` (`linkedTvs`).
- The engine uploads before writing anything, and skips the round if the user changed one of the
  keys meanwhile (`SyncResult.busy`).

Wiring (`main.dart`): cold sync right after `StorageService.init`, then `startAutomatic()` (every
5 min), `AppLifecycleListener` resume, and `noteLocalChange` on PlaylistManager / ArchiveService /
PlaybackService notifications (at most one change-sync per 2 min, only if something differs).
Send log: `Sync: N in, N held, pushed N KB, T ms` / `Sync: failed (kind)`; never values.

## Merge (on the device; the server only stores the blob)
Each device keeps the **base**: the last snapshot it agreed with the server. On sync, per key:
- unchanged here since base → take the server's value (or its removal);
- changed here, not on the server → keep ours;
- changed on both → by kind:
  - **string list** (favourites, hidden sets): 3-way set merge (server's list + our additions −
    our removals);
  - **JSON list of objects with `id`** (playlists, Media Hub sources, viewer profiles): 3-way per
    id, the same rules per entry, newer stamp wins an entry both changed;
  - anything else: newest stamp wins (each key's stamp = when a device first uploaded the change).
- A device **joining** (no base yet) merges its lists in but takes the server's scalar values.

Uploads are conditional (`If-Match: <version>`); a 412 means another device uploaded meanwhile:
download, merge again, retry (max 3).

## Timing
Push a few seconds after a change (debounced) and when leaving the player; pull at start, when
the app comes back to the screen, when a show/movie page opens, and every 5 minutes while open
(`If-None-Match` → 304, a few bytes). No push notifications (they'd need Google/Amazon).

## Logins that refresh themselves (phase 3)
- Trakt/Simkl refresh tokens rotate: the device that refreshes must sync the new token at once.
- Jellyfin/Emby/Plex logins are per device: sync the server + user, each device signs in once.

## Server API (`relay.py`, `/api/sync/<id>`)
All current clients send `X-VesperTV-App` and a random `X-Sync-Device` id. A sync has at most
4 device slots, stored as hashes and last check-in times in `dev`; no hardware ids. Valid GETs
(including 304) and PUTs enroll/check in the device. A slot expires after 30 days idle; its
last-seen write is throttled to once an hour. New link/recovery codes never reset this budget.

- `GET` → 200 blob + `ETag: "<version>"`, 304 on `If-None-Match` match, 404. Refreshes the
  active snapshot's 3-month expiry (at most once a day); reset markers never extend their expiry.
- `PUT` (`X-Vault-Token`, `If-Match: "<version>"`, `"0"` = create) → 204 + new `ETag`;
  412 version mismatch, 403 wrong token, 413 over 4 MB, 507 shared disk cap. A reset adds
  `X-Sync-Revoke: 1`, overwrites the old snapshot, drops `dev`, sets `revoked: true` and a fixed
  30-day expiry. Further PUTs to that id get 410, including resets retried after success.
- Fourth device on GET/PUT → **403**, `X-Sync-Error: device-limit`, `X-Sync-Max-Devices: 3`.
  The client throws `SyncDeviceLimit`; the service clears its state and shows `SyncStatus.full`.
  This differs from 403 for a wrong write token, which has no device-limit header.
- `DELETE /api/sync/<id>/device` (`X-Vault-Token`, `X-Sync-Device`) → 204 / 404; frees only
  this device's slot, retaining the snapshot and other devices. Wrong token = 403, malformed
  device/token = 400. Stop syncing calls it best effort before deleting the local sync state.
- `DELETE /api/sync/<id>` (`X-Vault-Token`) → 204 / 404; removes the entire server copy.
- 429 over 1200 requests/hour per IP (in memory). Shares the vault's 2 GB disk cap.
- Legacy clients without `X-Sync-Device` remain allowed/unaccounted while
  `PAIR_SYNC_REQUIRE_DEVICE` is unset/0 (+609/+610 compatibility). With it set to 1, missing
  device ids are rejected with 400 on the slot-checking paths. Invalid supplied ids are always
  rejected. Changing that flag needs separate owner approval; no count endpoint was added.

`/api/v/<id>` link uploads add `X-Vault-Once: 1`: first GET returns the encrypted blob and deletes
both files; later GETs return 404. Vault uploads without that header retain Transfer's normal
multi-read lifetime. The relay never decrypts either snapshot or reset marker.

## Phases
1. **Core (this branch):** relay endpoint + tests; `cloud_sync.dart` (secret, link/recovery
   codes, client with retries), `sync_merge.dart` (pure merge), storage export/apply; unit +
   local-relay tests. No UI, no app wiring.
2. **App:** lifecycle + live apply + Send log (done, Claude); Settings > Device & data > **Sync**
   screen, playlist matching on join, relay tests/deploy prep, docs (Codex, HANDOFF pickup).
3. **Logins + polish:** token rotation, per-device media-server sign-in, reminder to save the
   recovery code, Backup & restore option.

Deploying the relay change needs the owner's OK (back up the service, restart only pair-relay).

## Device limit + reset wipe (Claude, 2026-11-04, owner-approved design)
- **4 devices per sync**, counted per sync (secret), not per link code: every code and the
  recovery code lead to the same sync id, so a new code never resets the count.
  Each device keeps a random `SyncState.deviceId` (state file key `device`; old states get one at
  their next sync) and sends `X-Sync-Device` on every sync call. The relay keeps a hash of it +
  last check-in in the meta (`dev`); a 4th id gets **403 + `X-Sync-Error: device-limit`**
  (`X-Sync-Max-Devices: 3`) -> `SyncDeviceLimit` -> `SyncStatus.full` (engine stopped, nothing
  kept). `joinWithLinkCode`/`joinWithRecoveryCode` throw `SyncDeviceLimit` for the screen.
  A device silent **30 days** loses its slot. **Stop syncing** frees the slot first
  (`DELETE /api/sync/<id>/device`, best effort). Requests without a device id are allowed and not
  counted until `PAIR_SYNC_REQUIRE_DEVICE=1` (test builds +609/+610 don't send one).
- **Link codes are single-use** (`X-Vault-Once: 1`): the relay deletes the code on the first
  download. Transfer codes are unchanged (any number of downloads until expiry).
- **Reset sync code** PUTs the reset marker with `X-Sync-Revoke: 1`: the encrypted snapshot is
  overwritten, all device slots dropped, later PUTs on the old id get **410**, and the marker
  itself is deleted after **30 days** (devices that were offline still learn of the reset).
  The resetting device keeps its device id on the new sync.
- Limitation (no accounts): a modified build could reuse another device's id. Fine for the
  normal app / casual sharing.

## Devices on this sync (Claude, 2026-11-29)
Reddit (Individual-Room27): "How can I see which devices are limited so I can manage them and avoid
waiting 30 days for a slot?" Settings > Backup & devices > Sync > **Devices on this sync**
(`_SyncDevicesScreen`): every place in use, most recently seen first, with the device's name, an icon
(TV / phone / computer), "This device" or "Last synced: <time>"; OK on another device = **Remove**.
- **Names never reach the server in clear:** each device sends `X-Sync-Label` on its sync calls =
  `SyncDeviceLabel` JSON (`n` name, `k` kind, `a` app version) sealed with the sync's vault key
  (`sealVaultBlob`, AAD = sync id), base64url. The relay keeps it beside the slot hash (`lbl` in the
  meta, dropped with the slot) and returns it in the list; any device holding the secret opens it.
  The sealed text is cached per sync + text (`_sealedLabels`): a new one each call would rewrite the
  meta each time. `describeSyncDevice`: Android `ro.product.manufacturer` + `model` (`syncDeviceName`
  drops a repeated maker), TV = `DeviceTypeService.isTelevision`; Apple TV; iPhone / iPad; computers
  `Windows · <hostname>`. 1.0.73 and older send no label: "A device without a name".
- **Relay:** `GET /api/sync/<id>/devices` (X-Vault-Token; X-Sync-Device marks `you`) -> `{max, idle,
  now, devices: [{id, seen, you, label?}]}`; `DELETE /api/sync/<id>/devices/<slot>` (X-Vault-Token)
  frees the slot and puts its hash in `gone` for 30 days: that device's next GET / PUT gets **403 +
  `X-Sync-Error: device-removed`** -> `SyncRemoved` -> `SyncStatus.removed` (engine stopped; linking
  it again gives it a new device id). Reset drops `gone` with everything else.
- **A device refused for the limit can make room:** `CloudSyncService._refused` keeps the secret it
  tried (memory only) so the Sync page shows Devices on this sync under the limit message; Remove ->
  `joinAgain()` -> back to the Sync page when it got the place.
- Tests: tools/pair_relay/test_sync.py (list, remove + gone, labels, reset), test/sync_devices_test.dart
  (sealed names against a local relay, removed device, refused device makes room, names).

## Lists a device left out are kept (Claude, 2026-12-01, GitHub #29)

A key missing from a device's upload used to be a removal everywhere. A build whose export drops lists (the non-Android
builds before 1.0.74 lost every string list after a restart, 5231a10) then emptied every other device's hidden groups at
their next sync (paulsmid: Mac + Android TV, every hidden group back after an update). Now hidden / shown groups, hidden
channels, starred groups and favourites (`keepSyncListWhenMissing`, sync_merge.dart) missing on the server while this
device and the base still hold them read as unchanged there (`SyncEngine.keepWhenServerMissing`, `_withKeptKeys`): this
device keeps its list and its upload puts it back. The same rule covers this device's own export (`keepWhenMissing`). The
app never removes these keys (none = an empty list, a deleted playlist keeps its keys); the one real removal is a deleted
profile's keys (`deleteViewerData`): a key of a profile missing from the synced profile list (`syncViewerIds`) still goes.
Log: `Sync: kept N list(s) another device left out: ...`; `syncKeyLabel` shortens playlist ids so keys stop showing as
`<token>`. test/sync_keep_lists_test.dart.

### CODEX PICKUP (sync device limit — completed 2026-11-04)
Done by Claude (committed on `claude/cloud-sync`): relay (`tools/pair_relay/relay.py`), client
(`cloud_sync.dart`, `cloud_sync_service.dart`, `cloud_transfer.dart`), the link-code test updated.
Initial checks: analyze 16, `test/cloud_sync_test.dart` 12/12, relay unittest OK.
**Codex follow-up checklist (items 1–5 now complete; verification below):**
1. **Sync screen** (`lib/screens/settings/sync_screen.dart`):
   - `SyncStatus.full` banner (like `revoked`): "This sync already has 4 devices. Stop syncing on
     one of them, then try again. A device unused for 30 days frees its place on its own."
   - Join screen: catch `SyncDeviceLimit` from `joinWithLinkCode`/`joinWithRecoveryCode` and show
     the same text (don't treat it as a wrong code).
   - **Reset confirmation text** (owner wording, polish it): "Resetting the sync code removes all
     your encrypted data from the server. Every other device stops syncing and must be linked
     again with a new code. Save the new recovery code." (replaces "Other devices will stop
     syncing until you link them again. Save the new recovery code.")
   - Link-a-device screen: say the code works for **one** device.
   - Optional: "Devices: n of 3" needs a relay count endpoint; skip unless the owner asks.
2. **Translations** for every new string: fr, es, it, el, de.
3. **Tests**: relay unittest cases (4th device 403 on GET and PUT, leave frees a slot, 30-day idle
   frees a slot, revoke drops `dev` + 30-day exp + 410 on PUT, `X-Vault-Once` deletes on first GET,
   Transfer vault still multi-read, `PAIR_SYNC_REQUIRE_DEVICE`); update
   `test_metadata_contains_only_hashed_token_expiry_size_version` for `dev`/`revoked`/`once`.
   Dart: limit -> `SyncStatus.full`, stop() calls leave, reset keeps deviceId, old state without
   `device` gets one.
4. **Docs**: remote guide Sync tab + FAQ + homepage "05 / SYNC" section in `docs/index.html`
   (4 devices, single-use link code, reset wording), README/help index regen, this file's Server
   API section (new endpoint/headers/status codes).
5. **Deploy prep only**: relay redeploy steps in `tools/pair_relay/README.md`. **Do not deploy,
   push, merge to main or release** without the owner's OK.

Codex verification (2026-11-04): analyzer **16 issues found**; **1,229 Flutter tests passed**
(including all 19 Sync widget tests and 17 core sync tests); **18 relay unittests passed**,
including the disposable smoke with device ids required. Guide extraction: **102 answers**;
**17 Node help tests** and **6 Python help deployment-script tests** pass locally.
The full-state join test also caught/fixed a parent-route focus steal: status changes under
the join page no longer move focus away from its retry action. All new strings have
FR/ES/IT/EL/DE entries. The relay-only redeploy instructions preserve compatibility for
+609/+610 (`PAIR_SYNC_REQUIRE_DEVICE` unset/0); changing that flag requires separate approval.
No deployment, push, merge to main, release, version bump or device installation was performed.
Exact commit and results: main-checkout `HANDOFF.md`.
