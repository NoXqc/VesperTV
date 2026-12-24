# Family photos (2026-12-23, `claude/family-photos`)

Owner: "I like family photo we'd have to find a way to first, not store them on the Vps and two store them in the app so they can have an
album and also use them as *screen saver* alongside the sleep timer", "a small pop-up when the *receiver* gets a photo. Hey *nice adjective*
you received a photo from ABC look at it now or visit your album later", "Family photo could sit in More and have a row in home if wanted".
Drawn, then: "Yes I like the family photo plan". The drawings: `dev-notes/family-photos/*.html` (open in a browser; removed before the merge
to main).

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
- `family_post.dart`: what the pages ask of the transport (`FamilyPhotoDoor` = the TV's side, `FamilyPhotoPost` = the phone's).
