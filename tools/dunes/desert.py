# Copyright (C) 2026 VesperTV contributors
# SPDX-License-Identifier: GPL-3.0-only
"""A desert: a height field of dunes, lit from the side (see pictures.py)."""
import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter

NX, NZ = 2600, 4200          # metres, 1 m a sample; x = across, z = away
rng = np.random.default_rng(11)


def smooth_noise(nx, nz, cell, seed):
    """Value noise, cubic-ish, one octave."""
    r = np.random.default_rng(seed)
    gx, gz = nx // cell + 4, nz // cell + 4
    g = r.random((gz, gx)).astype(np.float32)
    im = Image.fromarray(g, mode='F').resize((gx * cell, gz * cell), Image.BICUBIC)
    a = np.asarray(im, dtype=np.float32)
    return a[cell:cell + nz, cell:cell + nx]


def fbm(nx, nz, cell, seed, octaves=3):
    out = np.zeros((nz, nx), np.float32)
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        c = max(6, cell >> o)
        out += amp * smooth_noise(nx, nz, c, seed + o * 17)
        tot += amp
        amp *= 0.45
    return out / tot


def dune_profile(t, crest=0.70):
    """Long windward slope, sharp crest, steep slip face."""
    up = np.clip(t / crest, 0, 1)
    down = np.clip((1 - t) / (1 - crest), 0, 1)
    a = up ** 1.55
    b = down ** 1.15
    return np.where(t < crest, a, b)


def heights(seed, angle=0.32, lam=230.0, amp=30.0):
    z, x = np.mgrid[0:NZ, 0:NX].astype(np.float32)
    w1 = fbm(NX, NZ, 420, seed, 3)
    w2 = fbm(NX, NZ, 260, seed + 100, 3)
    ca, sa = np.cos(angle), np.sin(angle)
    u = (x * ca + z * sa) / lam + (w1 - 0.5) * 4.4
    cell_amp = 0.35 + 1.25 * w2
    h = amp * cell_amp * dune_profile(u - np.floor(u))
    # smaller dunes riding on the backs of the large ones
    ub = (x * np.cos(-0.5) + z * np.sin(-0.5)) / 74.0 + (w2 - 0.5) * 5.0
    h += 4.6 * fbm(NX, NZ, 180, seed + 7, 2) * dune_profile(ub - np.floor(ub), 0.66)
    h += 26 * (fbm(NX, NZ, 900, seed + 31, 2) - 0.5)
    return h


def sample(a, x, z):
    x = np.clip(x, 0, NX - 2.001)
    z = np.clip(z, 0, NZ - 2.001)
    xi, zi = x.astype(np.int32), z.astype(np.int32)
    fx, fz = x - xi, z - zi
    i = zi * NX + xi
    f = a.ravel()
    return (f[i] * (1 - fx) + f[i + 1] * fx) * (1 - fz) + (f[i + NX] * (1 - fx) + f[i + NX + 1] * fx) * fz


def render(cfg, W=1920, H=1080, S=1.0):
    h = heights(cfg['seed'], cfg.get('angle', 0.32), cfg.get('lam', 230.0), cfg.get('amp', 30.0))
    h = gaussian_filter(h, 1.5)
    # sun along x: one running maximum gives every shadow
    tan = np.tan(np.radians(cfg['sun_el']))
    side = cfg.get('side', 1)                       # +1: light from the right
    xs = np.arange(NX, dtype=np.float32)
    hh = h if side > 0 else h[:, ::-1]
    ray = hh - (xs * tan)[None, :]                  # height where the light line crosses x = 0
    m = np.maximum.accumulate(ray[:, ::-1], axis=1)[:, ::-1]
    gap = m - ray
    lit = 1 - np.clip(gap / 2.2, 0, 1)
    if side < 0:
        lit = lit[:, ::-1]
    lit = gaussian_filter(lit, 1.3)
    dzdz, dzdx = np.gradient(gaussian_filter(h, 0.8))

    cx, cz = NX * cfg.get('cx', 0.5), 60.0
    cy = sample(h, np.array([cx], np.float32), np.array([cz], np.float32))[0] + cfg['cam_h']
    fov = cfg.get('fov', 0.62)
    horizon = cfg['horizon']                        # share of the height
    px, py = np.meshgrid(np.arange(W, dtype=np.float32), np.arange(H, dtype=np.float32))
    dx = (px / W - 0.5) * 2 * fov
    dy = -(py / H - horizon) * 2 * fov * H / W
    dz = np.ones_like(dx)

    dist = np.full(W * H, np.inf, np.float32)
    alive = np.flatnonzero((dy < 0.09).ravel())
    ddx, ddy = dx.ravel(), dy.ravel()
    t = np.full(alive.size, 8.0, np.float32)
    prev = t.copy()
    while alive.size:
        X, Z, Y = cx + ddx[alive] * t, cz + t, cy + ddy[alive] * t
        g = Y - sample(h, X, Z)
        hit = g <= 0
        if hit.any():
            lo, hi, k = prev[hit].copy(), t[hit].copy(), alive[hit]
            for _ in range(9):
                mid = (lo + hi) / 2
                under = cy + ddy[k] * mid - sample(h, cx + ddx[k] * mid, cz + mid) <= 0
                hi = np.where(under, mid, hi)
                lo = np.where(under, lo, mid)
            dist[k] = hi
        out = (t > NZ - 80) | (np.abs(X - NX / 2) > NX / 2 - 4)
        keep = ~hit & ~out
        alive, prev, t, g = alive[keep], t[keep], t[keep], g[keep]
        t = t + np.maximum(0.35 + prev * 0.0035, g * 0.30)

    d = dist.reshape(H, W)
    ground = np.isfinite(d)
    dd = np.where(ground, d, 0)
    X, Z = cx + dx * dd, cz + dd
    nx, nz = -sample(dzdx, X, Z), -sample(dzdz, X, Z)
    # wind ripples, near only, across the slope
    warp = sample(fbm(NX, NZ, 40, cfg['seed'] + 5, 2), X, Z)
    fade = np.clip(1 - dd / cfg.get('ripple_far', 210), 0, 1) ** 1.4
    phase = (X * 0.80 + Z * 0.60) * 2 * np.pi / cfg.get('ripple', 2.3) + warp * 26
    rip = np.cos(phase) * fade * cfg.get('ripple_amp', 0.17)
    nx = nx + rip * 0.80
    nz = nz + rip * 0.60
    ln = np.sqrt(nx * nx + nz * nz + 1)
    el = np.radians(cfg['sun_el'] + cfg.get('lift', 6))
    L = np.array([side * np.cos(el) * 0.93, np.sin(el), np.cos(el) * cfg.get('back', 0.36)])
    L /= np.linalg.norm(L)
    lam_ = np.clip((nx * L[0] + L[1] + nz * L[2]) / ln, 0, 1)
    sh = sample(lit, X, Z)
    key = (lam_ ** cfg.get('gamma', 1.0)) * sh
    amb = 0.5 + 0.5 / ln
    sun, shade = np.array(cfg['sun'], np.float32), np.array(cfg['shade'], np.float32)
    col = shade[None, None] * amb[..., None] + sun[None, None] * key[..., None]

    # sky
    v = np.clip(py / H / horizon, 0, 1)[..., None]
    top, low = np.array(cfg['sky_top'], np.float32), np.array(cfg['sky_low'], np.float32)
    sky = top + (low - top) * v ** cfg.get('sky_pow', 2.4)
    for disc in cfg.get('discs', []):
        sky = disc_over(sky, px, py, **disc)
    haze = 1 - np.exp(-dd / cfg['haze'])
    fogc = low * cfg.get('fog', 1.0)
    col = col * (1 - haze[..., None]) + fogc[None, None] * haze[..., None]
    img = np.where(ground[..., None], col, sky)
    # blown sand along the horizon
    band = np.exp(-((py / H - horizon - 0.012) / cfg.get('dust_h', 0.05)) ** 2)[..., None]
    img = img + band * np.array(cfg.get('dust', [0, 0, 0]), np.float32)
    img = 1 - np.exp(-img * cfg.get('exposure', 1.6))
    img = np.clip(img, 0, 1) ** (1 / 2.2)
    n = np.random.default_rng(3).normal(0, S * cfg.get('grain', 0.006), (H, W, 1)).astype(np.float32)
    return np.clip(img + n, 0, 1)


def disc_over(sky, px, py, x, y, r, color, phase=None, glow=None, glow_r=3.0, body=None):
    dxp, dyp = (px - x) / r, (py - y) / r
    rr = np.sqrt(dxp ** 2 + dyp ** 2)
    if glow is not None:
        g = np.exp(-np.clip(rr - 1, 0, None) * glow_r)[..., None]
        sky = sky + g * np.array(glow, np.float32)
    edge = np.clip((1 - rr) * r / 2.2 + 0.5, 0, 1)[..., None]
    face = np.array(color, np.float32)[None, None] * np.ones_like(sky)
    if phase is not None:                           # a crescent: a ball lit from one side
        zc = np.sqrt(np.clip(1 - rr ** 2, 0, 1))
        lx, ly, lz = phase
        l = np.clip(dxp * lx + dyp * ly + zc * lz, 0, 1)[..., None]
        face = face * l ** 0.8 + (sky * 0.85 if body is None else np.array(body, np.float32))
    return sky * (1 - edge) + face * edge


CFG = {
    'night': dict(
        seed=21, sun_el=11, cam_h=34, horizon=0.40, haze=1500, side=1, exposure=1.5,
        sun=[0.44, 0.165, 0.042], shade=[0.0050, 0.0034, 0.0034],
        sky_top=[0.0022, 0.0018, 0.0022], sky_low=[0.075, 0.029, 0.010], sky_pow=3.2,
        dust=[0.030, 0.012, 0.004], fog=0.8,
        discs=[dict(x=1752, y=262, r=86, color=[0.95, 0.70, 0.46], phase=(0.86, 0.30, -0.28),
                    glow=[0.018, 0.009, 0.004], glow_r=1.4),
               dict(x=1608, y=176, r=26, color=[0.80, 0.72, 0.64], phase=(0.86, 0.30, -0.05),
                    glow=[0.006, 0.004, 0.003], glow_r=1.6)]),
    'black': dict(
        seed=21, sun_el=12, cam_h=34, horizon=0.40, haze=1700, side=1, exposure=1.5,
        sun=[0.44, 0.44, 0.43], shade=[0.0016, 0.0016, 0.0017],
        sky_top=[0.0, 0.0, 0.0], sky_low=[0.030, 0.030, 0.029], sky_pow=4.0,
        dust=[0.012, 0.012, 0.012], fog=0.8,
        discs=[dict(x=1716, y=268, r=96, color=[0.0, 0.0, 0.0],
                    glow=[0.62, 0.62, 0.60], glow_r=6.5)]),
    # From higher up, no moons: behind posters, lists and settings.
    'calm': dict(
        seed=5, sun_el=11, cam_h=78, horizon=0.13, haze=1500, side=1, exposure=1.35, fov=0.60,
        lam=300.0, amp=22, sun=[0.44, 0.165, 0.042], shade=[0.0050, 0.0034, 0.0034],
        sky_top=[0.004, 0.0025, 0.002], sky_low=[0.075, 0.029, 0.010],
        dust=[0.02, 0.008, 0.003], fog=0.8, ripple=2.6, ripple_far=260, ripple_amp=0.12),
}
