# Blu-ray films in Dolby Vision (profile 7 played as 8.1, Android)

2026-12-23, `claude/dolby-vision`. Owner: "Get one of them on Dolby vision". Built and tested on the PC,
**not run on a box yet** (list at the end).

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
  That is read from media3's source, not seen on the box: the Send log line below names the decoder, also
  with the switch off.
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

## Only the box can show

1. The TV really switches to Dolby Vision, and the picture looks right (dark scenes, skin): one FEL film
   and one MEL film. The Send log line says which it is.
2. The Send log names a `dolby-vision` decoder. If it names an `hevc` one, the box refused quietly and
   media3 took HEVC: HDR10, as before.
3. Start, resume, seeks, Faster downloads, TrueHD passthrough and subtitles on such a film.
4. No dropped frames on a 100 Mbit/s remux (32-bit ARM).
5. A profile 8 film, a profile 5 one and an HDR10 one look as before with the switch on.
