#!/usr/bin/env python3
"""Generates the floor / wall / net textures with Pillow.  Usage: python3 make_textures.py ."""
import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

OUT = sys.argv[1] if len(sys.argv) > 1 else "textures"
os.makedirs(OUT, exist_ok=True)

HW, HL, R, C = 40.0, 55.0, 6.0, 14.0
GW = 11.0
PPM = 20            # pixels per metre
W, Hh = int(2 * HW * PPM), int(2 * HL * PPM)
SS = 2              # supersampling for the line layers

BLUE = (40, 130, 255)
ORANGE = (255, 120, 25)
WHITE = (225, 235, 250)


def to_px(x, y, k=1):
    return ((x + HW) * PPM * k, (HL - y) * PPM * k)


def floor_polygon():
    P = [(HW, -HL + C), (HW, HL - C), (HW - C, HL), (-HW + C, HL), (-HW, HL - C), (-HW, -HL + C),
         (-HW + C, -HL), (HW - C, -HL)]
    n = len(P)

    def inward(i):
        a, b = np.array(P[i]), np.array(P[(i + 1) % n])
        e = (b - a) / np.linalg.norm(b - a)
        return np.array([-e[1], e[0]])

    out = []
    for i in range(n):
        n0, n1 = inward((i - 1) % n), inward(i)
        out.append(tuple(np.array(P[i]) + R * (n0 + n1) / (1 + n0 @ n1)))
    return out


def base_floor():
    ys = np.linspace(HL, -HL, Hh)[:, None]          # top row = +Y (orange end)
    t = (ys + HL) / (2 * HL)                          # 0 blue .. 1 orange
    blue = np.array([13, 22, 44], float)
    orange = np.array([44, 26, 15], float)
    mid = np.array([18, 20, 27], float)
    col = np.where(t < 0.5, blue + (mid - blue) * (t / 0.5)[..., None] if False else 0, 0)
    img = np.zeros((Hh, W, 3), float)
    for c in range(3):
        a = np.where(t < 0.5, blue[c] + (mid[c] - blue[c]) * (t / 0.5), mid[c] + (orange[c] - mid[c]) * ((t - 0.5) / 0.5))
        img[:, :, c] = a
    # long soft bands for speed perception
    xs = np.linspace(-HW, HW, W)[None, :]
    band = (np.sin(ys / 5.5 * math.pi) * 0.5 + 0.5) * 5.0
    img += band[..., None]
    # tile grid
    gx = (np.abs(((xs + 100) % 2.5) - 1.25) > 1.2).astype(float) * 6.0
    gy = (np.abs(((ys + 100) % 2.5) - 1.25) > 1.2).astype(float) * 6.0
    img += np.maximum(gx, gy)[..., None]
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGB")


def draw_lines(drw, k):
    def line(pts, color, wm=0.35):
        drw.line([to_px(x, y, k) for x, y in pts], fill=color + (255,), width=max(1, int(wm * PPM * k)), joint="curve")

    def circle(cx, cy, r, color, wm=0.35):
        a = [to_px(cx - r, cy + r, k), to_px(cx + r, cy - r, k)]
        drw.ellipse([a[0][0], a[0][1], a[1][0], a[1][1]], outline=color + (255,), width=max(1, int(wm * PPM * k)))

    poly = floor_polygon()
    inset = 0.6
    # perimeter, blue half / orange half
    pts = poly + [poly[0]]
    for a, b in zip(pts[:-1], pts[1:]):
        col = BLUE if (a[1] + b[1]) / 2 < 0 else ORANGE
        line([a, b], col, 0.9)
    # centre line + circle
    line([(-HW + 5, 0), (HW - 5, 0)], WHITE, 0.5)
    circle(0, 0, 13.0, WHITE, 0.5)
    circle(0, 0, 1.3, WHITE, 1.3)
    # goal boxes
    for sy, col in ((-1, BLUE), (1, ORANGE)):
        y_edge = sy * (HL - R)
        y_in = sy * (HL - R - 15)
        line([(-GW - 9, y_edge), (-GW - 9, y_in), (GW + 9, y_in), (GW + 9, y_edge)], col, 0.5)
        circle(0, y_in, 11.0, col, 0.3)
    # corner arcs at the four big boost pads (decorative rings)
    for sx in (-1, 1):
        for sy in (-1, 1):
            col = BLUE if sy < 0 else ORANGE
            circle(sx * 30.0, sy * 40.0, 3.4, col, 0.25)
        circle(sx * 34.0, 0.0, 3.4, WHITE, 0.25)


def build_floor():
    base = base_floor()
    emi = Image.new("RGBA", (W * SS, Hh * SS), (0, 0, 0, 255))
    d = ImageDraw.Draw(emi)
    draw_lines(d, SS)
    emi = emi.resize((W, Hh), Image.LANCZOS).convert("RGB")
    lines_mask = emi.convert("L").point(lambda v: min(255, v * 2))
    lit = Image.composite(emi, base, lines_mask)
    lit.save(os.path.join(OUT, "floor_albedo.png"), optimize=True)
    glow = emi.filter(ImageFilter.GaussianBlur(3)).point(lambda v: min(255, int(v * 0.7)))
    emi2 = Image.blend(emi, glow, 0.5)
    emi2.save(os.path.join(OUT, "floor_emission.png"), optimize=True)


def build_wall():
    """Dark metal wall panels (tile = 8 m) + glowing diamond lattice per team (emission textures)."""
    import random
    n = 512
    img = Image.new("RGB", (n, n), (62, 68, 84))
    d = ImageDraw.Draw(img)
    for x in (0, n // 2):
        d.rectangle([x, 0, x + 5, n], fill=(24, 27, 36))
    d.rectangle([0, 0, n, 5], fill=(24, 27, 36))
    d.rectangle([0, n - 6, n, n], fill=(24, 27, 36))
    for x in (0, n // 2):
        d.rectangle([x + 14, 14, x + n // 2 - 10, n - 14], outline=(84, 92, 112), width=3)
    rnd = random.Random(7)
    arr = np.asarray(img).astype(np.int16)
    arr += np.array([rnd.randint(-4, 4) for _ in range(n * n)], dtype=np.int16).reshape(n, n, 1)
    Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8)).save(os.path.join(OUT, "wall_panel.png"), optimize=True)

    for name, col in (("blue", (30, 130, 255)), ("orange", (255, 120, 20))):
        big = 4
        e = Image.new("RGB", (n * big, n * big), (0, 0, 0))
        dd = ImageDraw.Draw(e)
        per = (n // 2) * big
        # tileable diamonds: lines x+y = k*per and x-y = k*per (drawn with wrap-around margins)
        for k in range(-2, 6):
            c = k * per
            dd.line([(c, 0), (c - n * big, n * big)], fill=col, width=7 * big // 2)
            dd.line([(c, 0), (c + n * big, n * big)], fill=col, width=7 * big // 2)
        # dim vertical panel seams
        for x in (0, n // 2 * big):
            dd.rectangle([x, 0, x + 3 * big, n * big], fill=tuple(int(c * 0.35) for c in col))
        e = e.resize((n, n), Image.LANCZOS)
        glow = e.filter(ImageFilter.GaussianBlur(2.5))
        e = Image.blend(e, glow, 0.45)
        e = e.point(lambda v: int(v * 0.8))
        e.save(os.path.join(OUT, f"wall_emission_{name}.png"), optimize=True)


def _person(d, cx, top, w, col, rnd, skin):
    # head
    hr = w * 0.19
    d.ellipse([cx - hr, top, cx + hr, top + 2 * hr], fill=skin)
    # hair cap
    if rnd.random() < 0.7:
        hc = rnd.choice([(30, 22, 16), (60, 40, 24), (20, 20, 22), (110, 78, 40), (150, 150, 150)])
        d.pieslice([cx - hr, top - 1, cx + hr, top + 2 * hr], 180, 360, fill=hc)
    # torso (rounded)
    tw = w * 0.46
    d.rounded_rectangle([cx - tw, top + 2 * hr + 1, cx + tw, top + 2 * hr + w * 0.9], radius=int(w * 0.18), fill=col)
    # raised arm sometimes
    if rnd.random() < 0.18:
        d.rectangle([cx + tw - 1, top + 2 * hr - w * 0.3, cx + tw + 3, top + 2 * hr + w * 0.4], fill=skin)


def build_crowd():
    import random
    TW, TH = 512, 74
    SK = [(236, 190, 150), (205, 150, 110), (150, 100, 70), (100, 66, 44), (245, 210, 180)]
    PAL = {
        "blue": [(40, 120, 255), (30, 90, 220), (240, 240, 245), (25, 40, 90), (90, 170, 255)],
        "orange": [(255, 130, 30), (230, 90, 20), (240, 240, 245), (90, 40, 15), (255, 180, 80)],
        "mix": [(40, 120, 255), (255, 130, 30), (240, 240, 245), (40, 44, 56), (190, 40, 40), (60, 160, 90),
                (30, 90, 220), (230, 90, 20)],
    }
    for name, pal in PAL.items():
        rnd = random.Random(sum(map(ord, name)))
        k = 3
        img = Image.new("RGB", (TW * k, TH * k), (14, 15, 22))
        d = ImageDraw.Draw(img)
        # seat backs
        n_seat = 20
        sw = TW * k / n_seat
        for i in range(n_seat):
            cx = (i + 0.5) * sw + rnd.uniform(-sw * 0.06, sw * 0.06)
            if rnd.random() < 0.06:
                continue  # empty seat
            col = rnd.choice(pal)
            _person(d, cx, TH * k * rnd.uniform(0.04, 0.12), sw * 0.95, col, rnd, rnd.choice(SK))
        img = img.resize((TW, TH), Image.LANCZOS)
        # camera flashes
        px = img.load()
        for _ in range(7):
            x, y = rnd.randrange(TW), rnd.randrange(TH // 2)
            for dx in range(-1, 2):
                for dy in range(-1, 2):
                    if 0 <= x + dx < TW and 0 <= y + dy < TH:
                        px[x + dx, y + dy] = (255, 255, 255)
        # darken the bottom (seat shadow)
        arr = np.asarray(img).astype(np.float32)
        grad = np.linspace(1.0, 0.45, TH).reshape(TH, 1, 1)
        arr = arr * grad
        Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8)).save(
            os.path.join(OUT, "crowd.png" if name == "mix" else f"crowd_{name}.png"), optimize=True)


def build_ads():
    """LED advertisement boards (256 x 32): bold simple graphic patterns in 3 colour schemes."""
    import random
    W2, H2 = 256, 32
    schemes = {"blue": ((6, 14, 40), (60, 170, 255), (200, 235, 255)),
               "orange": ((40, 14, 4), (255, 140, 30), (255, 225, 170)),
               "white": ((18, 20, 26), (235, 240, 255), (110, 140, 255))}
    for i, (name, (bg, c1, c2)) in enumerate(schemes.items()):
        rnd = random.Random(30 + i)
        k = 4
        img = Image.new("RGB", (W2 * k, H2 * k), bg)
        d = ImageDraw.Draw(img)
        d.rectangle([0, 0, W2 * k - 1, 3 * k], fill=c1)
        d.rectangle([0, H2 * k - 3 * k, W2 * k - 1, H2 * k - 1], fill=c1)
        # chevrons
        for x in range(10, 130, 14):
            d.polygon([(x * k, 7 * k), ((x + 8) * k, 16 * k), (x * k, 25 * k), ((x + 4) * k, 25 * k),
                       ((x + 12) * k, 16 * k), ((x + 4) * k, 7 * k)], fill=c1 if (x // 14) % 2 == 0 else c2)
        # block "letters"
        x = 150
        for _ in range(6):
            wdt = rnd.choice([5, 7, 9])
            d.rectangle([x * k, 8 * k, (x + wdt) * k, 24 * k], fill=c2)
            if rnd.random() < 0.6:
                d.rectangle([(x + 2) * k, 12 * k, (x + wdt - 2) * k, 16 * k], fill=bg)
            x += wdt + 4
        # LED dot grid look
        img = img.resize((W2, H2), Image.LANCZOS)
        arr = np.asarray(img).astype(np.float32)
        yy, xx = np.mgrid[0:H2, 0:W2]
        arr *= (0.78 + 0.22 * ((xx % 2 == 0) & (yy % 2 == 0))).reshape(H2, W2, 1)
        Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8)).save(os.path.join(OUT, f"ad_{name}.png"), optimize=True)



def build_net():
    n = 128
    img = Image.new("RGBA", (n, n), (255, 255, 255, 0))
    d = ImageDraw.Draw(img)
    d.rectangle([0, 0, n - 1, n - 1], outline=(235, 245, 255, 210), width=5)
    d.line([(0, 0), (n, n)], fill=(235, 245, 255, 90), width=2)
    img.save(os.path.join(OUT, "net.png"), optimize=True)


def build_particle():
    n = 64
    yy, xx = np.mgrid[0:n, 0:n]
    r = np.sqrt((xx - n / 2 + 0.5) ** 2 + (yy - n / 2 + 0.5) ** 2) / (n / 2)
    a = np.clip(1 - r, 0, 1) ** 2
    arr = np.zeros((n, n, 4), np.uint8)
    arr[..., :3] = 255
    arr[..., 3] = (a * 255).astype(np.uint8)
    Image.fromarray(arr, "RGBA").save(os.path.join(OUT, "particle.png"), optimize=True)


if __name__ == "__main__":
    build_floor()
    build_wall()
    build_crowd()
    build_ads()
    build_net()
    build_particle()
    for f in sorted(os.listdir(OUT)):
        print(f, os.path.getsize(os.path.join(OUT, f)) // 1024, "KB")
