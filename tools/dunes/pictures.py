# Copyright (C) 2026 VesperTV contributors
# SPDX-License-Identifier: GPL-3.0-only
"""Dunes's pictures (lib/utils/dunes.dart): original, made here, nothing taken.

    python tools/dunes/pictures.py            all of them (~3 min)
    python tools/dunes/pictures.py slabs      only the sand under the remote

Needs numpy, scipy and pillow. Writes assets/dunes/:
  night.jpg, black.jpg              1920x1080, the guide with its preview
  night_calm.jpg, black_calm.jpg    1280x720, everywhere else
  sand_*.jpg                        2000x176, two pixels to a logical one
"""
import os
import sys

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter

import desert

OUT = os.path.join(os.path.dirname(__file__), '..', '..', 'assets', 'dunes')

# dark and light sand; bone = Black sun's
SANDS = {
    'tan': ((176, 134, 84), (250, 226, 180)),
    'blue': ((13, 58, 108), (44, 122, 196)),
    'white': ((190, 178, 160), (255, 249, 238)),
    'bone': ((176, 176, 172), (252, 252, 248)),
}


def ramp(v, a, b):
    return np.clip((v - a) / (b - a), 0, 1)


def save(name, a, quality=88):
    im = (np.clip(a, 0, 1) * 255 + .5).astype('uint8')
    path = os.path.join(OUT, name + '.jpg')
    Image.fromarray(im).save(path, quality=quality, subsampling=0, optimize=True)
    print(name, im.shape[1], 'x', im.shape[0], os.path.getsize(path) // 1024, 'KB')


def slabs():
    """The focused row: wind ripples (long back, short face), lit from the right."""
    w, h = 2000, 176

    def noise(s, seed):
        n = np.random.default_rng(seed).normal(size=(h + 300, w + 300))
        n = gaussian_filter(n, s)[150:150 + h, 150:150 + w]
        return n / n.std()

    y, x = np.mgrid[0:h, 0:w].astype(float)
    warp = noise(34, 1) * 1.5 + noise(14, 2) * .42
    t = ((x * .93 + y * .36) / 14.5 + warp * 2.2 / (2 * np.pi)) % 1
    r = np.where(t < .68, (t / .68) ** 1.4, ((1 - t) / .32) ** 1.2)
    r = gaussian_filter(r * (.75 + .25 * noise(22, 5).clip(-1, 1)), .85)
    gy, gx = np.gradient(r)
    light = np.clip(.62 - gx * 1.95 - gy * .65 + noise(38, 3) * .05, 0, 1)
    grain = np.random.default_rng(8).normal(0, .035, (h, w))
    # Quiet under the title, livelier towards the loose end.
    calm = .26 + .34 * np.clip((x - 80) / 400, 0, 1)
    v = np.clip(.60 + (light - .60) * calm + grain * .8, 0, 1)[..., None]
    for n, (a, b) in SANDS.items():
        rgb = np.array(a) * (1 - v) + np.array(b) * v
        save('sand_' + n, rgb / 255, 86)
        flat = rgb[:, :600].mean((0, 1))
        print('   its grains: 0xFF%02X%02X%02X' % tuple(int(c + .5) for c in flat))


def deserts():
    px, py = np.meshgrid(np.arange(1920.), np.arange(1080.))
    left, low = 1 - ramp(px, 300, 620), ramp(py, 440, 620)
    for n in ('night', 'black', 'calm'):
        c = dict(desert.CFG[n])
        c['discs'] = [dict(d, x=d['x'] * 2, y=d['y'] * 2, r=d['r'] * 2)
                      for d in c.get('discs', [])]
        big = desert.render(c, 3840, 2160, 2.0).astype(np.float32)
        a = big.reshape(1080, 2, 1920, 2, 3).mean((1, 3))
        if n != 'calm':
            # Darker behind the groups, a little behind the guide's rows.
            save(n, a * ((1 - .50 * left) * (1 - .22 * low))[..., None])
            continue
        a = a * (.62 - .10 * ramp(py, 150, 300)
                 - .10 * (1 - ramp(px, 300, 700)))[..., None]
        im = Image.fromarray((np.clip(a, 0, 1) * 255 + .5).astype('uint8'))
        a = np.asarray(im.resize((1280, 720), Image.LANCZOS)).astype(np.float32) / 255
        save('night_calm', a)
        grey = a @ np.array([.45, .42, .13], np.float32) * 1.25 - .02
        save('black_calm', np.repeat(grey[..., None], 3, 2))


if __name__ == '__main__':
    os.makedirs(OUT, exist_ok=True)
    slabs()
    if 'slabs' not in sys.argv[1:]:
        deserts()
