# Blu-ray films in Dolby Vision (profile 7 played as 8.1, Android)

2026-12-23, `claude/dolby-vision`. Owner: "Get one of them on Dolby vision". Run on the owner's Homatics with real
Blu-ray copies on 2026-12-24 ("On the box", below). **The fix those copies needed (ce17e125, build 1429) is only on
`claude/family-photos`: `claude/dolby-vision` itself refuses them.** The picture itself still has to be judged by eye.

## What the viewer gets

Settings > Playback > Movies & TV Shows > **Blu-ray films in Dolby Vision** (Android, off by default, this
device only: a backup keeps it, Transfer and sync never carry it; Vesper AI key `dolby_vision_7`). With it
on, a movie or episode that is a 4K Blu-ray copy in MKV or MP4 plays in Dolby Vision on a box that has a
Dolby Vision decoder for profile 8 and none for 7, on a Dolby Vision TV. Today such a film plays as HDR10.

## Why the film shows in HDR10 today

- A disc's Dolby Vision is **profile 7**: an HDR10 picture (HEVC Main 10), a second picture layer (HEVC NAL
  unit type 63) and Dolby Vision data for every frame (the **RPU**, NAL unit type 62), in one track.
- media3 1.9.2 reads the MKV / MP4 record (`dvcC`) and calls the track `video/dolby-vision`,
  `dvhe.07.06`. For profiles 4 and 8 it also offers the box's HEVC decoders; for 7 it doesn't. So the box's
  Dolby Vision decoder should be the one that plays it today, as HDR10, although it doesn't list profile 7.
  Seen on the box, switch off: `c2.amlogic.dolby-vision.dav1.decoder` (Amlogic's Dolby Vision component made for
  AV1; inside it opens video/hevc), HDR10 colours.
- The owner's Homatics lists profiles 4, 5 and 8 (`dumpsys media.player`: 16, 32, 256; 7 would be 128).

**Renaming the track isn't enough.** Wholphin tried it on the same box (issue #244): the second layer must
go, the RPU must be rewritten as profile 8.1 and the codec name must say 8, all three, or the TV stays in
HDR10.

## How it works

Two new files in the vendored player, plain Java, **no native library** (libdovi was the fallback plan):

- `DolbyVisionRpu.java` rewrites one RPU as libdovi's mode 2 ("to 8.1") does. Most of it is copying bits:
  - the header says "no second layer";
  - the second layer's own numbers go;
  - for a full second layer (**FEL**) the reshaping curves become straight ones, because they were made for
    the two layers together; for an empty one (**MEL**) they stay;
  - the colour matrices become profile 8.1's;
  - brightness, trims and everything else stay bit for bit; new checksum.

  Anything it doesn't know, or a wrong checksum, is `UNREADABLE`, never half an RPU. Ported from libdovi
  (MIT, notice in the file).
- `DolbyVisionProfile7.java` sits between media3's reader and the player's buffer, like `MatroskaAtmos`. It
  looks at the first byte of each NAL unit: 63 is dropped, 62 is rewritten, the rest goes straight from
  the source into the player's buffer (never copied). Sample sizes and offsets are corrected for it.
  Nothing is allocated per picture.

Order: `TsSplice(DolbyVisionProfile7(MatroskaAtmos(media3)))`, in `HttpVideoAsset.fileExtractors`.

**When it is in the way at all.** Dart sends the reserved header `X-VesperTV-Dolby7` for a movie / episode
while the switch is on (`VodBuffering.withOnDemandHint`). `HttpVideoAsset` takes it out before any request.
The main surface player then says it can show it (`VideoAsset.convertDolbyVision`); texture players
(Multiview, Compatibility video) never do. No header, HLS / DASH or DRM = the readers are exactly the ones
from before.

**When it converts.** The track says `dvhe.07` / `dvh1.07`, the file's length is known, the box's Dolby
Vision decoders list profile 8 and none lists 7, and the TV takes Dolby Vision (the check media3 makes
itself). The box is asked only once a profile 7 track is there. The first picture is held until its RPU has
converted; only then does the player hear of the track, as `dvhe.08.xx`.

**Back to HDR10, never an error:**

| What happens | What the viewer gets |
| --- | --- |
| The first picture's data can't be read, or isn't there | The film exactly as media3 read it |
| One frame's data can't be read | That frame uses the frame before's |
| 48 of those in a row (2 s) | From the next keyframe on, the film as it was |
| The decoder refuses the film (`Status.refuseAfter`) | Prepared again as it was, at the same place |
| The decoder takes it and shows nothing for 8 s with 3 s+ buffered | The same |

A failed network, a sound error or another app taking the decoder doesn't count as a refusal.

## What it says

- Send log, one line per profile 7 film (also with the switch off), another if it changes:
  `DolbyVision: profile 7 (FEL) played as 8.1, decoder c2.amlogic.dolby-vision.dvhe.decoder`
  `DolbyVision: profile 7 left as it is (this device has no profile 8 decoder), decoder ...`
- logcat tag `VesperDolby`.
- Data pool, Video HDR: "Dolby Vision (profile 8.1, converted from profile 7)".
- Stats keys: `dolby7` (converted / left), `dolby7Layer`, `dolby7Why`, `dolby7Frames`, `dolby7Repeated`,
  `videoDecoder` (Dolby Vision video only).

## What stays HDR10

- A `.ts` / `.m2ts` file: media3 has no Dolby Vision in its TS reader, and a disc's m2ts keeps the second
  layer on a PID of its own.
- An MKV without the Dolby Vision record (older remuxes): media3 sees plain HDR10.
- The second layer as a track of its own, or in the MKV's block additions.
- A full second layer's extra picture detail is lost, as it is in HDR10 today. No box shows it from a file
  without a profile 7 decoder.

## Checked on the PC

- RPUs: libdovi's own test files (`src/test/resources/dovi`). MEL comes out byte for byte as libdovi's
  result. FEL does too with its curves kept, which is how libdovi's own file was made; with the curves
  emptied, every part is compared with libdovi's files. Every flipped bit and every cut in three of them is
  refused; 120,000 nonsense RPUs with a right checksum never throw.
- Films: MKV, MKV with block groups, MP4, fragmented MP4, with a read error at every place and small reads,
  against media3's own readers. A real ExoPlayer resumes, seeks, and falls back when its decoder refuses.
- Each guard was taken out once and a test failed for it.
- ffmpeg: a real x265 stream made into profile 7, converted, then read by ffmpeg: the same decoded picture
  (MD5) and 96 of 96 frames read as profile 8.
- Cost, `VESPER_BENCH=1` with `DolbyVisionBenchmarkTest` (100 Mbit/s film, into the player's own sample
  queue): media3 alone 27-38 ms per GB, converted 30-49. An hour of 100 Mbit/s is 45 GB, so about 0.2 s of
  a PC's CPU per hour of film. About 1.1 MB once per film (the held first picture), nothing per picture.

## On the box (owner's Homatics, 2026-12-24)

Real copies, played from Media Hub, build 1429, switch on:

| Film (copy) | Layer | Log | Frames dropped, by the box's own counter |
| --- | --- | --- | --- |
| Spider-Man: No Way Home (disc remux, 78 Mbit/s) | MEL | played as 8.1, `c2.amlogic.dolby-vision.dvhe.decoder`, `dvhe.08.06` | 7 of 4,906, over a start and jumps |
| Spider-Man: Far From Home (another maker's remux, 61 Mbit/s) | MEL | the same | 0 of 705 (30 s) |
| Gladiator II (disc remux, 75 Mbit/s) | FEL | the same | 3 of 6,562, over a start and jumps |
| No Way Home, switch off (build 1428) | MEL | left as it is, `...dav1.decoder` | 4 of 2,542 |

Jumps 1.5-2.3 s (1.8 s with the switch off), resume at the saved place, pause / play: fine. A profile 8 copy went to the
`dvhe` decoder as before with the switch on (1428).

**What the box found (1428 refused every real copy):** "its samples aren't plain pictures". A disc remux's video track
says `MaxBlockAdditionID` (0x55EE) above 0: room for extra data beside each picture. media3's MatroskaExtractor then flags
every sample `BUFFER_FLAG_HAS_SUPPLEMENTAL_DATA` and writes the picture's 4-byte size in front of it as a sample part of its
own (the extra data itself is only ever filled in for VP9). The PC's test films had none of it. Now the size goes, the flag
goes, and a film that isn't converted keeps both. Tests: `DolbyVisionFilm.extraData`.

**The TV's Dolby Vision logo proves nothing on this box:** it sends Dolby Vision to the TV all the time, menus too
(`/sys/class/amhdmitx/amhdmitx0/hdmi_hdr_status` = `DolbyVision-Std`). The decoder's name in the log does. Screenshots
show HDR video as black.

Which discs have it: Sony's three Spider-Man films do (the two played are MEL); Avengers: Infinity War and Endgame are HDR10 only on disc.

**The owner's eye (2026-12-24, Gladiator II, FEL, switch on): "Picture looks good".**

**Stays off by default** (owner, 2026-12-24, after I had suggested turning it on: "Leave it off for now less risky this way").
If it is ever turned on for everybody: ask `cannotShow` before the readers are wrapped, so that a box without the decoder keeps
exactly the readers it has now (today every film gets the wrapper once the switch is on), and do 4 below first.

**Data pool, "Decoder HDR: HDR10" on such a film is no fault:** it is the colour label of the decoded picture (PQ), which any
Dolby Vision 8.1 film has; users' Shield logs say the same for unconverted profile 8 films (`OMX.Nvidia.DOVI.decode`). "Video HDR"
is the line to read. Idea, not built: say Dolby Vision there when a Dolby Vision decoder plays profile 5 or 8.

## Still to see on a box

1. **By eye:** a MEL film (the FEL one is fine).
2. TrueHD passthrough and subtitles on such a film; one played for its whole length.
3. A 100 Mbit/s remux (32-bit ARM; 78 was the most so far).
4. A profile 5 film and an HDR10 one look as before with the switch on.
5. Another box than the Homatics. A log that names an `hevc` decoder = the box refused quietly and media3 took HEVC:
   HDR10, as before.
