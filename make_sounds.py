#!/usr/bin/env python3
"""Synthesises all sound effects + a music loop with numpy.  Usage: python3 make_sounds.py ."""
import os
import sys
import wave

import numpy as np

OUT = sys.argv[1] if len(sys.argv) > 1 else "sfx"
os.makedirs(OUT, exist_ok=True)
SR = 44100
rng = np.random.default_rng(7)


def save(name, x, gain=0.9):
    x = np.asarray(x, float)
    peak = np.max(np.abs(x)) or 1.0
    x = x / peak * gain
    pcm = (np.clip(x, -1, 1) * 32767).astype(np.int16)
    with wave.open(os.path.join(OUT, name + ".wav"), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())


def t_(d):
    return np.arange(int(SR * d)) / SR


def env_ad(n, a=0.01, d=0.2):
    t = np.arange(n) / SR
    e = np.minimum(1, t / max(a, 1e-4)) * np.exp(-t / d)
    return e


def lowpass(x, k):
    k = k * SR // 22050
    c = np.cumsum(np.insert(x, 0, 0))
    y = (c[k:] - c[:-k]) / k
    return np.concatenate([y, np.zeros(k)])[: len(x)]


def noise(n):
    return rng.standard_normal(n)


def band(n, lo, hi):  # FFT-filtered noise: loops seamlessly
    X = np.fft.rfft(noise(n)); f = np.fft.rfftfreq(n, 1 / SR)
    X[(f < lo) | (f > hi)] = 0
    y = np.fft.irfft(X, n)
    return y / np.max(np.abs(y))


def sine(f):
    return np.sin(2 * np.pi * f)


t = t_(1.0)
eng = sum((1.0 / h ** 0.9) * (1.6 if 3 <= h <= 8 else 1.0) * sine(55 * h * t + h * h) for h in range(1, 28))
eng = np.tanh(eng * (1 + 0.35 * sine(27 * t) + 0.2 * sine(14 * t)) * 0.8)
eng += 0.25 * band(len(t), 80, 1400) * (0.5 + 0.5 * sine(55 * t)) + 0.5 * sine(55 * t)
save("engine_loop", eng, 0.65)

t = t_(2.0)
bst = band(len(t), 50, 800) * (1 + 0.3 * sine(31 * t)) + 0.4 * band(len(t), 2000, 7000)
bst += 0.09 * sine(2400 * t + 3 * sine(6 * t)) + 0.35 * sine(55 * t)
save("boost_loop", np.tanh(bst * 1.3), 0.75)

t = t_(0.7)
spool = sine(600 * t + 1900 * t * t) * (t / 0.7) ** 0.5 + 1.4 * band(len(t), 800, 5000) * (t / 0.7)
spool += 1.5 * sine(60 * t) * np.exp(-t * 9)
save("turbo", spool * np.minimum(1, (0.7 - t) / 0.15), 0.8)

t = t_(0.55)
bov = band(len(t), 1500, 9000) * np.exp(-t * 6) * (0.55 + 0.45 * np.sign(sine(22 * t * (1 - 0.3 * t))))
save("blowoff", bov * np.minimum(1, t / 0.005), 0.65)

# jump: short rising blip
t = t_(0.18)
j = np.sin(2 * np.pi * (260 * t + 900 * t * t)) * env_ad(len(t), 0.003, 0.07)
save("jump", j, 0.7)

# dodge: whoosh
t = t_(0.35)
w = lowpass(noise(len(t)), 6) * np.sin(np.pi * t / 0.35) ** 1.5
w += 0.4 * np.sin(2 * np.pi * (180 + 600 * t) * t) * env_ad(len(t), 0.01, 0.12)
save("dodge", w, 0.8)

# ball hit: thump + click
t = t_(0.35)
h = np.sin(2 * np.pi * (95 * np.exp(-t * 9)) * t * 6) * env_ad(len(t), 0.001, 0.09)
h += 0.7 * lowpass(noise(len(t)), 3) * env_ad(len(t), 0.0005, 0.03)
h += sum(a * np.sin(2 * np.pi * f * t) * np.exp(-t * d) for f, a, d in ((48, 0.9, 12), (231, 0.35, 18), (547, 0.2, 25), (911, 0.12, 35)))
save("hit", np.tanh(h * 1.2), 0.95)

# wall / car bump
t = t_(0.25)
bmp = np.sin(2 * np.pi * 70 * t) * env_ad(len(t), 0.001, 0.06) + 0.5 * lowpass(noise(len(t)), 5) * env_ad(len(t), 0.0005, 0.04)
save("bump", bmp, 0.8)

# boost pad pickup: two-note chime
t = t_(0.4)
p = (np.sin(2 * np.pi * 880 * t) + 0.5 * np.sin(2 * np.pi * 1320 * t)) * env_ad(len(t), 0.002, 0.1)
t2 = t_(0.4)
p2 = (np.sin(2 * np.pi * 1320 * t2) + 0.4 * np.sin(2 * np.pi * 1760 * t2)) * env_ad(len(t2), 0.002, 0.12)
pp = np.concatenate([p[: int(SR * 0.1)], p2])
save("pad", pp, 0.6)

# countdown beep + go
t = t_(0.25)
save("beep", np.sin(2 * np.pi * 660 * t) * env_ad(len(t), 0.003, 0.12), 0.7)
t = t_(0.6)
save("go", (np.sin(2 * np.pi * 990 * t) + 0.5 * np.sin(2 * np.pi * 1485 * t)) * env_ad(len(t), 0.003, 0.3), 0.75)

# UI click
t = t_(0.08)
save("click", np.sin(2 * np.pi * 1100 * t) * env_ad(len(t), 0.001, 0.02), 0.6)

# goal: horn + crowd swell
t = t_(2.6)
horn = (np.sign(np.sin(2 * np.pi * 220 * t)) + np.sign(np.sin(2 * np.pi * 277 * t)) + np.sign(np.sin(2 * np.pi * 330 * t))) / 3.0
horn = lowpass(horn, 4) * np.minimum(1, t / 0.05) * np.exp(-np.maximum(0, t - 1.2) * 1.6)
crowd = lowpass(noise(len(t)), 5) * np.sin(np.pi * np.minimum(1, t / 2.6)) ** 0.7
boom = np.sin(2 * np.pi * (38 * t + 20 * (1 - np.exp(-t * 6)))) * np.exp(-t * 2.5)
save("goal", np.tanh(horn * 0.7 + crowd * 0.9 + boom), 0.95)

# final whistle
t = t_(1.0)
wh = np.sin(2 * np.pi * (2900 + 80 * np.sin(2 * np.pi * 28 * t)) * t) * np.minimum(1, t / 0.02) * np.exp(-np.maximum(0, t - 0.6) * 6)
save("whistle", wh, 0.7)

# crowd ambience loop (4 s)
n = SR * 4
c = lowpass(noise(n + 800), 8)
c[:800] = c[:800] * np.linspace(0, 1, 800) + c[n:n + 800] * np.linspace(1, 0, 800)
c = c[:n] * (1 + 0.25 * np.sin(2 * np.pi * 0.5 * np.arange(n) / SR))
save("crowd_loop", c, 0.35)

# ---- music loop: 8 bars @ 124 bpm, A minor ------------------------------------
bpm = 124
beat = 60.0 / bpm
bars = 8
total = int(SR * beat * 4 * bars)
mus = np.zeros(total)


def add(start_beats, sig):
    s = int(SR * beat * start_beats)
    e = min(total, s + len(sig))
    mus[s:e] += sig[: e - s]


def tone(freq, dur, kind="saw"):
    tt = t_(dur)
    if kind == "saw":
        x = 2 * ((tt * freq) % 1.0) - 1
        x = lowpass(x, 3)
    elif kind == "sub":
        x = np.sin(2 * np.pi * freq * tt) + 0.3 * np.sin(2 * np.pi * freq * 2 * tt)
    else:
        x = np.sin(2 * np.pi * freq * tt)
    return x * env_ad(len(tt), 0.005, dur * 0.5)


def hz(m):
    return 440.0 * 2 ** ((m - 69) / 12.0)


prog = [57, 53, 48, 55]  # A F C G roots (MIDI)
for bar in range(bars):
    root = prog[(bar // 2) % 4]
    for b_ in range(4):
        # kick on every beat
        tk = t_(0.25)
        kick = np.sin(2 * np.pi * (140 * np.exp(-tk * 18) + 45) * tk) * env_ad(len(tk), 0.001, 0.09)
        add(bar * 4 + b_, kick * 0.9)
        # off-beat bass
        add(bar * 4 + b_ + 0.5, tone(hz(root - 12), beat * 0.45, "sub") * 0.55)
        # hat
        th = t_(0.05)
        add(bar * 4 + b_ + 0.5, lowpass(noise(len(th)), 2)[: len(th)] * (1 - 0) * 0.0 + (noise(len(th)) - lowpass(noise(len(th)), 6)) * np.exp(-th * 90) * 0.25)
    # arpeggio on 8ths
    chord = [root, root + 3, root + 7, root + 12] if root != 48 and root != 55 else [root, root + 4, root + 7, root + 12]
    for k in range(8):
        add(bar * 4 + k * 0.5, tone(hz(chord[(k * 3) % 4] + 12), beat * 0.4, "saw") * 0.16)
save("music_loop", mus, 0.55)

for f in sorted(os.listdir(OUT)):
    print(f, os.path.getsize(os.path.join(OUT, f)) // 1024, "KB")
