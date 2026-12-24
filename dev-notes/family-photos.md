# Family photos (2026-12-23, `claude/family-photos`)

Owner: "I like family photo we'd have to find a way to first, not store them on the Vps and two store them in the app so they can have an
album and also use them as *screen saver* alongside the sleep timer", "a small pop-up when the *receiver* gets a photo. Hey *nice adjective*
you received a photo from ABC look at it now or visit your album later", "Family photo could sit in More and have a row in home if wanted".
Drawn, then: "Yes I like the family photo plan" (the drawings: `dev-notes/family-photos/*.html` in this branch's history, up to 8ce03cab).

## The rules
- **Never saved on VesperTV's server.** On the same Wi-Fi the photo goes straight to the TV. From elsewhere it passes through the relay's
  memory, sealed on the phone, opened on the TV. A photo for a TV that is off waits on the phone.
- **Saved in the app only**: `<app support>/family_photos/` on the TV (`FamilyAlbum`), the phone's own waiting copies on the phone. Not in
  sync, Transfer or backups.
- The phone makes the photo (1920 px on its long side, JPEG): the TV never decodes a camera's 12-50 MP. Made anew, so the place it was
  taken (GPS) and the camera's data never leave the phone.
- Nobody sends without being let in once: own devices are (same sync), anyone else is asked for on the TV.
- Nothing runs for people who don't use it: no poll without a sender from elsewhere, no keep-awake without a photo.

## Where what is
- `lib/services/family_photos/family_photo.dart`: one photo, a delivery, the answers.
- `family_album.dart`: the album on the TV: files, list, limit, hearts, `arrived`.
- `lib/screens/family_photos/family_film_wait.dart`: Look now over a movie, an episode, a recording or catch-up pauses it until the
  viewer is back from the photos (the album too); a live channel goes on. Both players (`_filmPlaying` in main.dart).
- `family_post.dart`: what the pages ask of the transport (`FamilyPhotoDoor` = the TV's side, `FamilyPhotoPost` = the phone's).

## How a photo travels (`claude/family-photos-post`)
Files: `lib/services/family_photos/transport/`. `FamilyDoor` = the TV (`FamilyPhotoDoor`), `FamilyPost` = the phone
(`FamilyPhotoPost`; TVs and computers only receive), `family_wire.dart` = what they say, `family_relay.dart` = the server in between,
`family_invite_host.dart` = the code, `family_outbox.dart` = what waits on the phone, `family_notes.dart` = the device's own notes.

**One photo, one request.** `FamilyEnvelope`: a few open words (Wi-Fi only), the letter (who, words, photo id, the photo's own key; AES-GCM),
the photo (ChaCha20-Poly1305 with that key, in an isolate: a box takes ~3 times as long for AES in Dart). The TV reads the letter first and
opens the photo only for a phone that may send. The answer goes back sealed. A letter is bound to its TV and the TV's one-time challenge
(Wi-Fi) or to its place and message id (relay): copied elsewhere, or again, it opens nothing. The TV also keeps the ids of the last 400
photos: one that comes twice, or one deleted meanwhile, doesn't come back.

**The Wi-Fi first.** Play on TV's own server (port 47632) and search (UDP 47631), with their own routes and words: `/vtv-photo/hello`,
`/vtv-photo/send`, probe `photo?`. The server runs while Play on TV **or** Family photos is on; with Play on TV off its routes, its probe,
the remote and the phone setup answer as if they weren't there. `PlayOnTvPhotos` is all Play on TV knows about it.

**From elsewhere: the relay's memory.** A TV with VesperTV open, Family photos on and somebody let in holds one poll at its *place*
= sha256(token)[:32]; the token never leaves the TV and proves the place, so the relay (tools/pair_relay/photo_link.py) has nothing to
register or remember. A photo waits there at most 30 s, sealed. The phone asks "who is on?" first: nothing is uploaded for a TV that is
off, it waits on the phone. A server without this part (404 / 405 / 413 without `X-Photo-Error`) = the Wi-Fi only, asked again on the
next start.

**Who may send.** The sender = the phone's public key, the same over every way.
- A phone on one of the TV's syncs (household or profile): at once, sealed with the sync's keys (`own`).
- Anyone else on the Wi-Fi: "Let {name} send photos to this TV?", once. One question at a time (Play on TV's count too), 5 in 10 minutes, a
  no = nothing asked for 10 minutes, none before a profile is chosen. Allowed to *play* is not allowed to send photos.
- Through the relay nobody is ever asked about: the letter must open with a known sender's key.
- With a code: below.
- Taken off the list: refused, an own phone too, until a code lets it in again.

**The card.** Every answer to a phone that is let in brings the TV's card (id, public key, place, name): with it that phone can send from
elsewhere. A phone of the home gets it by opening its Family photos page once on the home Wi-Fi (no photo needed).

**A code** (somebody who was never on the Wi-Fi): six digits, 10 minutes, one use, on Remote assistance's sessions (`AssistRelay`,
`/api/photo/`, their own kind: a photo code opens no Remote assistance and the other way round). Keys are exchanged, both screens show the
same four digits: made of the shared key and a random number of each side, the phone's promised (hashed) before it sees the TV's, so a
server in between can't try keys until the digits match. The viewer says yes, the card goes over.

**What waits.** `<app support>/family_photos_out/`: one file per photo, `post.json` with a line per TV. Tried again when VesperTV comes to
the front, when the page opens, and each minute while in front and something waits (every fifth time the network is searched again). No
timer otherwise. 30 days, then "failed" (Try again starts over). Arrived ones stay on the list 30 days, 100 at most, for their hearts.

**Hearts.** The phone asks a TV (`news`); the answer names that phone's own photos only. It asked when the page opened or VesperTV came to
the front, 10 minutes apart: too slow (owner, 2026-12-24: "I can't see on my phone the heart I sent back from the box"). Now also by itself
while VesperTV is in front (`_newsGap`, `_armNews`): the page open (`FamilyPhotoPost.watched`) = every 10 s on the Wi-Fi, every minute through
the relay; for 15 minutes after a photo arrived = every 30 s / 2 minutes; a TV that didn't answer = a minute. Otherwise no timer. A heart that
comes back = a note at the top wherever the viewer is (`onHearts` -> `TopNotice`). With VesperTV closed on the phone nothing is asked: the
note comes when it is opened.

**Off to start (owner, 2026-12-24: "family photo should be off by default"), on phones, TVs and computers** (1429-1432: on, except computers).
A phone lists a TV of its sync only when that TV says it takes photos (`kFamilyPhotosFeature`), or was sent to before; none found = the page
says where to turn it on.

**On the device only:** every key starts with `family_photos_dev_` (`AppConstants.keyFamilyPhotosPrefix`), left out of sync, Transfer and
backups (`StorageService._transferSkipPrefixes`). TV: `senders`, `removed`, `taken`, `place`. Phone: `tvs`, `name`. The log
(`FamilyPhotos:`) has counts, sizes and answers, never names, words, codes, keys, places or addresses.

**Known limits.** The server sees that a place is open and how large a sealed photo is, not who sends. A phone that was taken off keeps
the card: it can still see whether the TV is open, its photos are refused. A phone of the home that never met the TV on the Wi-Fi can't
send from elsewhere (the page shows it as off) until it did, or a code. The four digits are confirmed on the TV only: the phone shows them
(`onCheck`) but takes the TV's yes without a question of its own, so somebody who controls the server could pass for the TV to a person who
doesn't compare the numbers.

Tests: family_photos_wire_test, family_photos_transport_test (real loopback sockets + a made-up relay), tools/pair_relay/test_photo_link.py.

## Checked on the owner's Homatics (2026-12-23, builds 1424-1428)
With the app on a phone emulator, and a made-up phone on the PC (`FamilyPost` in a throwaway test), over the Wi-Fi:
- the question "Let ... send photos?", the pop-up over the guide with a 4K channel playing, Look now, Later, Back to the same guide row;
- Look now over a recording: it stood still for as long as the photo was up (15 s), then went on by itself; a live channel goes on;
- the album, its filters, NEW, Delete; the row on Home with the photo at the top of the page; "1 new" in More; More -> tabs -> More;
- the show started by itself 10 minutes after the last key, any key only closed it;
- the switch: off = gone from More, the phone says it is off and keeps the photo; on again = everything as it was set. The album page under
  the settings stayed open (1426): it closes with them now (`_albumSettings`).

The relay part is on the server since 2026-12-24 (tools/pair_relay/README.md); checked from the PC over the internet with made-up
bytes, 1.5 MB there and the answer back in under 2 s.

Not seen on a device: a photo from outside the house with the real app, the iPhone's picker (its Swift was never
compiled), Apple TV, computers, a real HEIC photo, the show after the Sleep timer with a TV that has its own screen saver.
