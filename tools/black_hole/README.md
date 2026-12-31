# Cosmos' black hole: how its picture is made

Our own render (no footage, no stock picture): `bh.cpp` marches light round a Schwarzschild hole through a thick disc of gas.

1. `build.bat`, then `bh.exe 2040 1148 2 0.76824 0.4294 0.0979 6.2 -4.5 final.f32 final.aux` (~1 min on 13 threads):
   size, samples, where the hole is, its shadow's radius / width, the view's height over the disc and its roll in degrees.
2. `python grade.py`: glow, colours, the blue haze -> `final.png`; as WebP (quality 92) = `assets/black_hole/gas.webp`.
3. `python flow.py`: where the gas at each point of a 171 x 97 grid was up to 4 s before and after, how near it is, the
   stars -> `hole.bin` = `assets/black_hole/ways.bin`. `lib/widgets/black_hole.dart` draws both.

The hole's place is in all three and in `BlackHole.heart` (of 1920 x 1080; the picture has a margin of 60 x 34 round that,
for the view's drift). Python needs numpy, scipy and opencv.
