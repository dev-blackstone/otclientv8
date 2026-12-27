#!/usr/bin/env python3
"""Generate placeholder sounds for the game_sounds module.

Every file is synthesized (no samples), so the result is free to use and can be
regenerated at any time. Replace single files with real recordings later; this
script only writes the names listed in EFFECTS, WORK, STEPS, MUSIC and AMBIENT below and
never touches other files in data/sounds/rc.

    pip install soundfile          (brings numpy and libsndfile with Vorbis)
    python tools/sounds/make_placeholders.py            all files
    python tools/sounds/make_placeholders.py combat/hit_1 music/town

The style is medieval and magical: plucked lute and harp strings, church bells,
a choir-like pad, recorder, drones, frame and war drums, horns and low strings.
Effects are mono so the client can pan them. Music and ambient loops are built
on a circular buffer, so they loop without a click.
"""
import argparse
import os
import sys
import zlib

import numpy as np
import soundfile as sf

SR = 22050
OUT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                    "..", "..", "data", "sounds", "rc"))


# ---------------------------------------------------------------- basics

def secs(d):
    return int(round(d * SR))


def tt(n):
    return np.arange(n) / SR


def osc(freq, n, shape="sine", duty=0.5):
    f = np.broadcast_to(np.asarray(freq, dtype=np.float64), (n,))
    ph = np.cumsum(f) / SR
    p = ph % 1.0
    if shape == "sine":
        return np.sin(2 * np.pi * ph)
    if shape == "square":
        return np.where(p < duty, 1.0, -1.0)
    if shape == "saw":
        return 2 * p - 1
    if shape == "tri":
        return 1 - 4 * np.abs(p - 0.5)
    raise ValueError(shape)


def sweep(f0, f1, n):
    return f0 * (f1 / f0) ** np.linspace(0, 1, n)


def noise(rng, n):
    return rng.uniform(-1, 1, n)


def env(n, attack=0.005, decay=0.2, hold=0.0):
    t = tt(n)
    a = np.clip(t / attack, 0, 1) if attack > 0 else np.ones(n)
    return a * np.exp(-np.maximum(t - attack - hold, 0) / decay)


def adsr(dur, attack=0.01, release=0.1, n=None):
    """Attack, sustain for dur, then release. Length is dur + release."""
    total = n or secs(dur + release)
    t = tt(total)
    a = np.clip(t / max(attack, 1e-4), 0, 1)
    r = np.clip(1 - (t - dur) / max(release, 1e-4), 0, 1)
    return a * r


def band(x, lo=None, hi=None, order=2, circular=False):
    """Zero-phase Butterworth-shaped filter done in the frequency domain."""
    n = len(x)
    m = n if circular else 1 << int(np.ceil(np.log2(max(n, 2) * 2)))
    X = np.fft.rfft(x, m)
    f = np.fft.rfftfreq(m, 1 / SR)
    H = np.ones_like(f)
    if hi:
        H /= np.sqrt(1 + (f / hi) ** (2 * order))
    if lo:
        H /= np.sqrt(1 + (lo / np.maximum(f, 1e-6)) ** (2 * order))
    return np.fft.irfft(X * H, m)[:n]


def reverb(x, rng, time=1.2, mix=0.25, circular=False):
    ir_n = secs(time)
    ir = rng.standard_normal(ir_n) * np.exp(-tt(ir_n) * 6.9 / time)
    pre = secs(0.012)
    ir[:pre] *= np.linspace(0, 1, pre)
    ir = band(ir, hi=4500)
    ir /= np.sqrt(np.sum(ir ** 2))
    if circular:
        m = len(x)
        wet = np.fft.irfft(np.fft.rfft(x) * np.fft.rfft(ir, m), m)
        return x * (1 - mix) + wet * mix
    m = len(x) + ir_n
    dry = np.concatenate([x, np.zeros(ir_n)])
    wet = np.fft.irfft(np.fft.rfft(dry, m) * np.fft.rfft(ir, m), m)
    return dry * (1 - mix) + wet * mix


def at(total, sig, start):
    """Place sig into a silent buffer of `total` samples at `start` seconds."""
    out = np.zeros(total)
    s = secs(start)
    if s >= total:
        return out
    k = min(len(sig), total - s)
    out[s:s + k] += sig[:k]
    return out


def pad(x, n):
    return x[:n] if len(x) >= n else np.concatenate([x, np.zeros(n - len(x))])


def sparks(rng, n, count, lo, hi, decay=0.01, spread=None):
    """Sparse clicks (crackle, gravel, glitter) spread over the first `spread` s."""
    out = np.zeros(n)
    last = n if spread is None else min(n, secs(spread))
    for _ in range(count):
        s = int(rng.integers(0, max(last - 1, 1)))
        k = min(secs(decay * 6), n - s)
        out[s:s + k] += rng.uniform(0.3, 1) * rng.choice([-1, 1]) * np.exp(-tt(k) / decay)
    return band(out, lo=lo, hi=hi)


def partials(freq, n, ratios, decays, amps=None):
    amps = amps or [1.0] * len(ratios)
    out = np.zeros(n)
    for r, d, a in zip(ratios, decays, amps):
        if freq * r < SR / 2:
            out += a * osc(freq * r, n) * env(n, 0.001, d)
    return out


def finish(x, peak=0.85, fade=True):
    x = x - np.mean(x)
    if fade:
        fi, fo = secs(0.002), secs(0.02)
        x[:fi] *= np.linspace(0, 1, fi)
        x[-fo:] *= np.linspace(1, 0, fo)
        # drop the silent tail
        idx = np.nonzero(np.abs(x) > 1e-4 * np.max(np.abs(x)))[0]
        if len(idx):
            x = x[:idx[-1] + 1]
    return (x / (np.max(np.abs(x)) or 1) * peak).astype(np.float32)


def heard(x):
    """How the ear weighs a sound (A-weighting): deep tones count far less than their raw level."""
    f2 = np.fft.rfftfreq(len(x), 1 / SR) ** 2 + 1e-9
    a = 12194 ** 2 * f2 ** 2 / ((f2 + 20.6 ** 2) * np.sqrt((f2 + 107.7 ** 2) * (f2 + 737.9 ** 2)) * (f2 + 12194 ** 2))
    return np.fft.irfft(np.fft.rfft(x) * a * 1.2589, len(x))


def loud(x, level=0.21, peak=0.8):
    """Raise a short sound until its loudest 200 ms are heard at `level` (rms, A-weighted); peaks are rounded off softly."""
    w = secs(0.2)

    def shape(gain):
        return peak * np.tanh(x * gain / peak)

    lo, hi = 0.0, 40.0
    for _ in range(30):
        mid = (lo + hi) / 2
        rms = np.sqrt(np.convolve(heard(shape(mid)) ** 2, np.ones(w) / w).max())
        lo, hi = (mid, hi) if rms < level else (lo, mid)
    return shape(lo).astype(np.float32)


def mtof(m):
    return 440.0 * 2 ** ((m - 69) / 12)


# ---------------------------------------------------------------- medieval instruments

def string(freq, dur, rng, ring=1.2, soft=0.5):
    """A plucked string (Karplus-Strong): lute with soft=0.5, harp brighter and longer."""
    n = secs(dur)
    p = max(2, int(SR / freq))
    actual = SR / p
    need = int(n * freq / actual) + 2
    buf = band(rng.uniform(-1, 1, p * 4), hi=min(5000, freq * 8))[:p]
    decay = np.exp(np.log(0.001) / max(ring * actual, 1))
    out = np.empty(need)
    i = 0
    while i < need:
        k = min(p, need - i)
        out[i:i + k] = buf[:k]
        buf = decay * ((1 - soft) * buf + soft * np.roll(buf, -1))
        i += p
    # tune the integer period to the exact pitch
    pos = np.arange(n) * freq / actual
    return np.interp(pos, np.arange(need), out) * np.minimum(1, (n - np.arange(n)) / max(secs(0.01), 1))


def lute(freq, dur, rng):
    return string(freq, max(dur, 0.4) + 0.6, rng, ring=1.1, soft=0.5)


def harp(freq, dur, rng):
    return string(freq, max(dur, 0.6) + 1.6, rng, ring=2.6, soft=0.3)


BELL = [0.5, 1.0, 1.183, 1.506, 2.0, 2.514, 2.662, 3.011, 4.166]
BELL_DECAY = [3.0, 1.6, 1.1, 0.9, 0.7, 0.45, 0.4, 0.3, 0.2]
BELL_AMP = [0.5, 1.0, 0.6, 0.45, 0.5, 0.3, 0.25, 0.2, 0.12]


def bell(freq, dur=0, rng=None, length=3.0):
    n = secs(length)
    strike = 1 + 0.6 * np.exp(-tt(n) / 0.01)
    return partials(freq, n, BELL, BELL_DECAY, BELL_AMP) * strike


VOWELS = {"ah": [(730, 1.0, 90), (1090, 0.5, 110), (2440, 0.22, 170)],
          "oo": [(320, 1.0, 60), (800, 0.35, 90), (2240, 0.08, 150)],
          "uh": [(520, 1.0, 80), (1190, 0.45, 110), (2390, 0.15, 160)]}


def voice_source(freq, n, rng, voices=4, vib=0.006):
    src = np.zeros(n)
    for v in range(voices):
        det = 1 + rng.uniform(-0.006, 0.006)
        f = freq * det * (1 + vib * osc(rng.uniform(4.5, 5.8), n) * np.clip(tt(n) * 2, 0, 1))
        src += osc(f, n, "saw")
    return src / voices


def formants(x, vowel):
    return sum(band(x, lo=f - bw, hi=f + bw) * g for f, g, bw in VOWELS[vowel])


def choir(freq, dur, rng, vowel="ah", attack=0.35, release=0.7):
    n = secs(dur + release)
    x = formants(voice_source(freq, n, rng), vowel) + band(noise(rng, n), lo=2000, hi=5000) * 0.02
    return x * adsr(dur, attack, release, n)


def recorder(freq, dur, rng):
    n = secs(dur + 0.15)
    vib = 1 + 0.004 * osc(5.2, n) * np.clip((tt(n) - 0.25) * 3, 0, 1)
    x = osc(freq * vib, n) + 0.22 * osc(freq * 2 * vib, n) + 0.05 * osc(freq * 3 * vib, n)
    chiff = band(noise(rng, n), lo=freq, hi=freq * 4) * env(n, 0.002, 0.04) * 0.4
    breath = band(noise(rng, n), lo=freq * 0.9, hi=freq * 2.5) * 0.06
    return (x + breath) * adsr(dur, 0.04, 0.12, n) + chiff


def drone(freq, dur, rng):
    """Hurdy-gurdy / organ drone: buzzing, softened saws."""
    n = secs(dur + 0.6)
    x = sum(osc(freq * d, n, "saw") for d in (1, 1.004, 2.002)) / 3
    return band(x, hi=900) * adsr(dur, 0.5, 0.6, n)


def strings_low(freq, dur, rng, attack=0.03):
    n = secs(dur + 0.15)
    x = sum(osc(freq * d * (1 + 0.004 * osc(5.5 + i, n)), n, "saw") for i, d in enumerate((1, 1.003, 0.997)))
    return band(x / 3, hi=1600) * adsr(dur, attack, 0.12, n)


def horn(freq, dur, rng):
    n = secs(dur + 0.2)
    f = freq * (1 - 0.02 * np.exp(-tt(n) / 0.05))
    x = osc(f, n, "saw")
    swell = adsr(dur, 0.12, 0.2, n)
    return (band(x, hi=500) * 0.7 + band(x, hi=1500) * 0.5 * swell) * swell


def frame_drum(rng, low=True):
    k = secs(0.7)
    f0, f1 = (110, 68) if low else (190, 150)
    body = osc(sweep(f0, f1, k), k) * env(k, 0.002, 0.16 if low else 0.08)
    skin = band(noise(rng, k), lo=150, hi=1400) * env(k, 0.001, 0.025) * (0.5 if low else 0.8)
    return body + skin


def war_drum(rng):
    k = secs(1.0)
    return (osc(sweep(80, 42, k), k) * env(k, 0.003, 0.3) + band(noise(rng, k), hi=320) * env(k, 0.002, 0.12) * 0.8
            + band(noise(rng, k), lo=600, hi=2400) * env(k, 0.001, 0.015) * 0.3)


def jingle(rng):
    k = secs(0.25)
    x = np.zeros(k)
    for _ in range(6):
        f = rng.uniform(4200, 9000)
        x += at(k, osc(f, k) * env(k, 0.001, rng.uniform(0.03, 0.08)), rng.uniform(0, 0.02))
    return x * 0.3 + band(noise(rng, k), lo=5000) * env(k, 0.001, 0.04) * 0.4


# ---------------------------------------------------------------- effects

def metal(freq, n, decay=0.15):
    return partials(freq, n, [1, 2.41, 3.93, 5.36], [decay, decay * 0.7, decay * 0.5, decay * 0.35], [1, 0.6, 0.4, 0.25])


def thud(rng, n, f0=120, f1=50, decay=0.06):
    return osc(sweep(f0, f1, n), n) * env(n, 0.002, decay) + band(noise(rng, n), hi=500) * env(n, 0.002, decay * 1.2)


def hit(rng, v):
    n = secs(0.5)
    if v == 0:    # steel on steel
        x = thud(rng, n) * 0.6 + metal(rng.uniform(1050, 1250), n, 0.12) * 0.5 + band(noise(rng, n), lo=2500) * env(n, 0.0005, 0.012)
    elif v == 1:  # blunt blow on leather
        x = thud(rng, n, 140, 45, 0.08) * 0.6 + band(noise(rng, n), lo=500, hi=2600) * env(n, 0.001, 0.045) * 1.2
    else:         # slash
        k = secs(0.12)
        swish = band(noise(rng, k), lo=1800, hi=7000) * np.sin(np.linspace(0, np.pi, k)) ** 2
        x = at(n, swish * 0.7, 0) + at(n, thud(rng, n, 120, 60, 0.05) + band(noise(rng, n), lo=600, hi=2000) * env(n, 0.001, 0.03), 0.07)
    return loud(finish(reverb(x, rng, 0.45, 0.15)))


def flesh(rng, v):
    """a blow landing on a body (blood effect): a wet smack over a dull thump, no metal"""
    n = secs(0.35)
    body = thud(rng, n, 95 + 15 * v, 40, 0.07)
    smack = band(noise(rng, n), lo=300, hi=2000) * env(n, 0.001, 0.045) * 1.2
    wet = band(noise(rng, n), lo=900, hi=3000) * env(n, 0.004, 0.07) * (0.45 + 0.1 * v)
    return loud(finish(reverb(body * 0.6 + smack + wet, rng, 0.35, 0.1), peak=0.6))


def block(rng, v):
    n = secs(0.9)
    wood = partials(260 + 40 * v, n, [1, 2.3, 4.1], [0.06, 0.04, 0.02], [1, 0.5, 0.3])
    ring = metal(430 + 70 * v, n, 0.35) * 0.45
    click = band(noise(rng, n), lo=1500) * env(n, 0.0005, 0.008)
    return finish(reverb(wood + ring + click + thud(rng, n, 100, 55, 0.05) * 0.6, rng, 0.6, 0.2))


def poff(rng):
    n = secs(0.6)
    puff = band(noise(rng, n), lo=300, hi=1600) * env(n, 0.02, 0.1)
    fizz = sparks(rng, n, 20, 3000, 8000, 0.004, spread=0.3) * env(n, 0, 0.15) * 0.5
    return finish(reverb(puff + fizz, rng, 0.6, 0.25))


def explosion(rng):
    n = secs(1.8)
    blast = band(noise(rng, n), hi=1000) * env(n, 0.004, 0.25)
    rumble = band(noise(rng, n), hi=170, order=3) * env(n, 0.01, 0.6) * 1.6
    sub = osc(sweep(85, 30, n), n) * env(n, 0.003, 0.35) * 0.9
    crackle = sparks(rng, n, 70, 900, 5000, 0.004, spread=0.9) * env(n, 0.0, 0.4) * 1.3
    return finish(reverb(blast + rumble + sub + crackle, rng, 1.3, 0.25))


def fire(rng, v):
    n = secs(0.9)
    whoosh = band(noise(rng, n), lo=300 + 100 * v, hi=2400) * env(n, 0.06, 0.25)
    roar = band(noise(rng, n), hi=260) * env(n, 0.04, 0.35) * 1.4
    crackle = sparks(rng, n, 35, 1200, 6000, 0.003, spread=0.6) * 1.2
    return finish(reverb(whoosh + roar + crackle, rng, 0.7, 0.2))


def energy(rng, v):
    """Arcane lightning: crackling sparks over a low hum and a bright shimmer."""
    n = secs(0.8)
    crack = sparks(rng, n, 90 + 30 * v, 1500, 8000, 0.002, spread=0.35) * env(n, 0, 0.2) * 1.6
    hum = sum(osc(55 * h * (1 + 0.1 * v), n) / h for h in (1, 2, 3, 4)) * env(n, 0.01, 0.2) * 0.5
    shimmer = osc(2400 + 400 * v, n) * (0.5 + 0.5 * osc(23, n)) * env(n, 0.01, 0.15) * 0.2
    return finish(reverb(crack + hum + shimmer, rng, 0.8, 0.3))


def earth(rng):
    n = secs(1.0)
    rumble = band(noise(rng, n), hi=240) * env(n, 0.01, 0.3) * 1.4
    gravel = sparks(rng, n, 60, 700, 2600, 0.006, spread=0.5) * env(n, 0, 0.3) * 1.3
    return finish(reverb(rumble + thud(rng, n, 95, 40, 0.12) + gravel, rng, 0.6, 0.15))


def death(rng):
    n = secs(1.6)
    x = choir(mtof(38), 0.6, rng, "oo", 0.15, 0.8)
    x = pad(x, n) * np.linspace(1, 0.6, n)
    whisper = band(noise(rng, n), lo=1500, hi=4200) * env(n, 0.2, 0.25) * 0.35
    low = band(osc(sweep(73, 55, n), n, "saw"), hi=400) * env(n, 0.05, 0.4) * 0.5
    return finish(reverb(x + whisper + low, rng, 1.6, 0.4))


def holy(rng):
    n = secs(2.2)
    x = sum(pad(choir(mtof(m), 0.5, rng, "ah", 0.08, 0.9), n) for m in (74, 78, 81)) * 0.6
    x += pad(bell(mtof(86)), n) * 0.35
    x += band(noise(rng, n), lo=6000) * env(n, 0.05, 0.3) * 0.08
    return finish(reverb(x, rng, 1.8, 0.45))


def ice(rng, v):
    n = secs(0.9)
    x = np.zeros(n)
    for i in range(7):
        f = rng.uniform(1900, 5200) * (1 + 0.08 * v)
        x += at(n, osc(f, n) * env(n, 0.001, rng.uniform(0.06, 0.25)), i * rng.uniform(0.01, 0.05))
    crack = band(noise(rng, n), lo=2200) * env(n, 0.0005, 0.015) * 2
    return finish(reverb(x * 0.5 + crack, rng, 1.0, 0.35))


def splash(rng):
    n = secs(0.6)
    x = band(noise(rng, n), lo=300, hi=2600) * env(n, 0.004, 0.1)
    for _ in range(7):
        k = secs(rng.uniform(0.03, 0.06))
        b = osc(sweep(rng.uniform(350, 600), rng.uniform(900, 1500), k), k) * env(k, 0.002, 0.015)
        x += at(n, b * 0.5, rng.uniform(0.02, 0.3))
    return finish(reverb(x, rng, 0.5, 0.15))


def critical(rng):
    n = secs(2.0)
    x = pad(hit(rng, 0), n) + at(n, bell(mtof(84), length=1.8) * 0.4, 0.01)
    return finish(reverb(x, rng, 1.0, 0.25))


def glissando(rng, notes, gap, fn=harp, n=None):
    n = n or secs(gap * len(notes) + 2.0)
    x = np.zeros(n)
    for i, m in enumerate(notes):
        x += at(n, fn(mtof(m), 0.6, rng), i * gap)
    return x


def teleport(rng):
    n = secs(2.2)
    gl = glissando(rng, [62, 66, 69, 74, 78, 81, 86, 90], 0.045, n=n)
    swell = osc(sweep(400, 1600, n), n) * adsr(0.5, 0.4, 0.3, n) * 0.15
    glitter = np.zeros(n)
    for _ in range(14):
        k = secs(0.08)
        glitter += at(n, osc(rng.uniform(2500, 5000), k) * env(k, 0.001, 0.02), rng.uniform(0.1, 0.9))
    return finish(reverb(gl + swell + glitter * 0.3, rng, 1.6, 0.4))


def magic(rng):
    n = secs(2.0)
    x = glissando(rng, [69, 73, 76, 81], 0.06, n=n)
    x += sparks(rng, n, 30, 3500, 9000, 0.004, spread=0.6) * 0.4
    return finish(reverb(x, rng, 1.4, 0.4))


def whoosh(rng, dur, lo, hi, n=None):
    n = n or secs(dur)
    k = secs(dur)
    shape = np.zeros(n)
    shape[:k] = np.sin(np.linspace(0, np.pi, k)) ** 2
    hi_band = band(noise(rng, n), lo=lo * 2, hi=hi) * np.linspace(1, 0, n)
    lo_band = band(noise(rng, n), lo=lo, hi=hi / 2) * np.linspace(0, 1, n)
    return (hi_band + lo_band) * shape


def m_throw(rng):
    return finish(whoosh(rng, 0.3, 450, 2600), 0.7)


def m_bow(rng, v):
    n = secs(0.5)
    twang = string(150 + 25 * v, 0.35, rng, ring=0.25, soft=0.5)
    return finish(at(n, twang * 0.8, 0) + at(n, whoosh(rng, 0.25, 600, 3500), 0.02) * 0.6, 0.8)


def m_stone(rng):
    n = secs(0.4)
    return finish(whoosh(rng, 0.35, 180, 1300, n) + osc(sweep(140, 90, n), n) * env(n, 0.01, 0.08) * 0.3, 0.8)


def m_element(rng, kind):
    n = secs(0.8)
    w = whoosh(rng, 0.4, 300, 2600, n)
    if kind == "fire":
        extra = sparks(rng, n, 25, 1200, 6000, 0.003, spread=0.4) + band(noise(rng, n), hi=300) * env(n, 0.03, 0.15)
    elif kind == "energy":
        extra = sparks(rng, n, 50, 1500, 8000, 0.002, spread=0.3) * 1.2
    elif kind == "death":
        extra = pad(choir(mtof(45), 0.2, rng, "oo", 0.05, 0.3), n) * 0.6
        w = w * 0.6
    elif kind == "earth":
        extra = sparks(rng, n, 30, 600, 2500, 0.006, spread=0.35) + osc(sweep(90, 50, n), n) * env(n, 0.003, 0.08) * 0.6
    elif kind == "ice":
        extra = sum(at(n, osc(rng.uniform(2500, 5000), n) * env(n, 0.001, 0.05), rng.uniform(0, 0.25)) for _ in range(4)) * 0.4
    else:  # holy
        extra = pad(bell(mtof(91), length=0.8), n) * 0.3
    return finish(reverb(w + extra, rng, 0.6, 0.2), 0.8)


def hurt(rng, v):
    """A body blow and a short grunt (a voiced 'uh'), no bleeps."""
    n = secs(0.35)
    f = sweep(135 + 20 * v, 95, n)
    grunt = formants(osc(f, n, "saw"), "uh") * env(n, 0.01, 0.07) * 0.8
    blow = thud(rng, n, 130, 55, 0.05) + band(noise(rng, n), lo=500, hi=2000) * env(n, 0.001, 0.02) * 0.6
    return finish(blow + at(n, grunt, 0.015), 0.75)


def level_up(rng):
    n = secs(3.2)
    x = glissando(rng, [62, 66, 69, 74, 78, 81, 86], 0.07, n=n)
    x += at(n, bell(mtof(74), length=2.8) * 0.35, 0.45)
    x += sum(at(n, choir(mtof(m), 1.0, rng, "ah", 0.4, 1.2), 0.3) for m in (62, 66, 69, 74)) * 0.35
    return finish(reverb(x, rng, 2.0, 0.45))


def loot(rng):
    """Coins clinking into a pouch."""
    n = secs(0.6)
    x = np.zeros(n)
    for i in range(5):
        f = rng.uniform(2800, 4600)
        x += at(n, metal(f, n, rng.uniform(0.04, 0.09)) * rng.uniform(0.5, 1), i * rng.uniform(0.03, 0.06))
    x += band(noise(rng, n), lo=300, hi=1200) * env(n, 0.005, 0.05) * 0.3
    return finish(reverb(x, rng, 0.4, 0.15), 0.75)


# --- crafting and gathering (server opcode 14) -----------------------------------------------

def chop(rng, v):
    """An axe biting into wood: a hollow knock with a woody body and a few splinters."""
    n = secs(0.6)
    knock = band(noise(rng, n), lo=300, hi=1800) * env(n, 0.0005, 0.03)
    body = partials(rng.uniform(170, 210) * (1 + 0.1 * v), n, [1, 2.3, 3.7], [0.09, 0.05, 0.03], [1, 0.5, 0.25])
    splinter = sparks(rng, n, 6, 1500, 6000, 0.004, spread=0.12) * 0.35
    return finish(reverb(knock * 0.9 + body * 0.6 + splinter, rng, 0.5, 0.18), 0.8)


def tree_fall(rng):
    """A last chop, the trunk creaking, then leaves and a heavy thud."""
    n = secs(2.4)
    creak_n = secs(0.9)
    creak = osc(sweep(140, 90, creak_n) * (1 + 0.03 * osc(23, creak_n)), creak_n, "saw")
    creak = band(creak, lo=200, hi=1600) * adsr(0.6, 0.2, 0.3, creak_n) * 0.35
    leaves = band(noise(rng, n), lo=1500, hi=7000) * adsr(0.5, 0.25, 0.5, n) * 0.25
    x = pad(chop(rng, 0), n) + at(n, creak, 0.25) + at(n, leaves, 1.0) + at(n, thud(rng, secs(1.0), 90, 35, 0.18) * 1.3, 1.45)
    return finish(reverb(x, rng, 1.0, 0.2), 0.8)


def pick(rng, v):
    """A pick striking rock: a hard click, a short ring of the iron head and some grit."""
    n = secs(0.7)
    click = band(noise(rng, n), lo=1200, hi=8000) * env(n, 0.0003, 0.008)
    ring = metal(rng.uniform(1900, 2300) * (1 + 0.06 * v), n, 0.07) * 0.35
    rock = thud(rng, n, 160, 70, 0.04) * 0.5
    grit = sparks(rng, n, 14, 1500, 7000, 0.003, spread=0.25) * 0.3
    return finish(reverb(click + ring + rock + grit, rng, 0.7, 0.25), 0.8)


def ore_found(rng):
    """Rock breaking off and tumbling, with a small bright chime: something worth keeping."""
    n = secs(1.6)
    x = pad(pick(rng, 1), n)
    x += at(n, band(noise(rng, secs(0.5)), lo=200, hi=2500) * env(secs(0.5), 0.005, 0.12) * 0.6, 0.08)
    x += at(n, sparks(rng, secs(0.6), 22, 800, 5000, 0.006) * 0.6, 0.12)
    x += at(n, bell(mtof(88), length=1.2) * 0.12, 0.3) + at(n, bell(mtof(93), length=1.0) * 0.08, 0.38)
    return finish(reverb(x, rng, 0.9, 0.25), 0.8)


def tool_break(rng):
    """Wood cracking and an iron head clattering to the ground."""
    n = secs(1.2)
    crack = sparks(rng, n, 25, 600, 6000, 0.003, spread=0.06) * 1.2
    x = crack + at(n, metal(rng.uniform(900, 1100), secs(0.4), 0.06), 0.2) * 0.5
    x += at(n, metal(rng.uniform(1300, 1500), secs(0.3), 0.04), 0.33) * 0.35
    x += at(n, thud(rng, secs(0.4), 130, 60, 0.04) * 0.6, 0.2)
    return finish(reverb(x, rng, 0.6, 0.2), 0.75)


def harvest(rng, v):
    """A scythe or knife swishing through stalks, then rustling."""
    n = secs(0.9)
    k = secs(0.22)
    swish = band(noise(rng, k), lo=2000 + 500 * v, hi=8000) * np.sin(np.linspace(0, np.pi, k)) ** 2
    rustle = band(noise(rng, n) * (0.6 + 0.4 * np.abs(osc(13 + 4 * v, n))), lo=1200, hi=6000) * env(n, 0.02, 0.18)
    snaps = sparks(rng, n, 8, 1500, 5000, 0.003, spread=0.2) * 0.3
    x = at(n, swish * 0.7, 0) + at(n, rustle * 0.45 + snaps, 0.12)
    return finish(reverb(x, rng, 0.4, 0.12), 0.7)


def smithing(rng):
    """Three hammer blows on an anvil, ringing out."""
    n = secs(2.4)
    x = np.zeros(n)
    for i, (t, a) in enumerate([(0.0, 1.0), (0.42, 0.8), (0.84, 1.0)]):
        k = secs(1.4)
        blow = metal(rng.uniform(1150, 1250), k, 0.35) * 0.6 + partials(2900, k, [1, 1.52], [0.2, 0.12], [0.3, 0.2])
        blow += band(noise(rng, k), lo=2500) * env(k, 0.0003, 0.01) * 0.8
        x += at(n, blow * a, t)
    return finish(reverb(x, rng, 1.2, 0.25), 0.8)


def cooking(rng):
    """Food hitting a hot grill: a hiss swelling into sizzle and fat crackle."""
    n = secs(2.2)
    hiss = band(noise(rng, n), lo=3000, hi=10000) * adsr(1.4, 0.05, 0.7, n)
    hiss *= 0.7 + 0.3 * band(noise(rng, n), hi=12)  * 8
    crackle = sparks(rng, n, 60, 1500, 8000, 0.002, spread=1.8) * 0.8
    pops = sparks(rng, n, 8, 300, 2000, 0.01, spread=1.6) * 0.5
    return finish(reverb(hiss * 0.5 + crackle + pops, rng, 0.4, 0.1), 0.7)


def alchemy(rng):
    """Liquid bubbling in a flask, a cork pop and a glass clink."""
    n = secs(2.0)
    x = np.zeros(n)
    for _ in range(18):
        k = secs(0.06)
        f = rng.uniform(500, 1400)
        x += at(n, osc(sweep(f, f * 1.8, k), k) * env(k, 0.002, 0.015) * rng.uniform(0.3, 0.8), rng.uniform(0.0, 1.2))
    x += at(n, band(noise(rng, secs(0.1)), lo=400, hi=2500) * env(secs(0.1), 0.001, 0.01) * 1.2, 1.35)
    x += at(n, partials(3200, secs(0.6), [1, 2.7, 5.1], [0.25, 0.12, 0.06], [1, 0.4, 0.2]) * 0.5, 1.5)
    return finish(reverb(x, rng, 0.8, 0.25), 0.75)


def enchanting(rng):
    """A rising shimmer of bells over a soft choir."""
    n = secs(2.8)
    gl = glissando(rng, [69, 72, 76, 79, 81, 84], 0.09, fn=lambda f, d, r: bell(f, length=1.6), n=n) * 0.5
    pad_ = choir(mtof(57), 1.4, rng, "oo", 0.4, 0.9) * 0.4 + choir(mtof(64), 1.4, rng, "oo", 0.4, 0.9) * 0.3
    return finish(reverb(gl + pad(pad_, n), rng, 2.0, 0.4), 0.75)


def crafting(rng):
    """Handwork: a few taps, a scrape and something set down."""
    n = secs(1.4)
    x = np.zeros(n)
    for t in (0.0, 0.18, 0.34):
        x += at(n, chop(rng, 1)[:secs(0.25)] * 0.5, t)
    k = secs(0.3)
    x += at(n, band(noise(rng, k), lo=800, hi=4000) * np.sin(np.linspace(0, np.pi, k)) * 0.3, 0.6)
    x += at(n, thud(rng, secs(0.3), 150, 80, 0.05) * 0.6, 1.0)
    return finish(reverb(x, rng, 0.5, 0.15), 0.7)


def munch(rng, v):
    """A crisp first crunch, softer chews after it, then a small swallow (the user wanted it cooler)."""
    n = secs(1.05)
    x = np.zeros(n)
    # the bite: a dense crackle of tiny breaks, bright noise and the jaw closing
    k = secs(0.14)
    crunch = sparks(rng, k, 28, 2000, 8000, 0.0025) * 0.9
    crunch += band(noise(rng, k), lo=1500, hi=6500) * env(k, 0.002, 0.03) * 0.7
    crunch += thud(rng, k, 150, 60, 0.035) * 0.45
    x += at(n, crunch, 0.0)
    # chews: lower and wetter, each a bit quieter
    t = rng.uniform(0.17, 0.21)
    for i in range(2 + v):
        k = secs(0.13)
        wobble = 0.6 + 0.4 * np.abs(osc(rng.uniform(16, 24), k))
        chew = band(noise(rng, k), lo=350, hi=2200) * env(k, 0.006, 0.04) * wobble
        chew += sparks(rng, k, 5, 1200, 4000, 0.002) * 0.25 + thud(rng, k, 110, 70, 0.025) * 0.2
        x += at(n, chew * (0.6 - 0.12 * i) * rng.uniform(0.9, 1.1), t)
        t += rng.uniform(0.15, 0.19)
    # the swallow: a short falling tone with a soft click
    k = secs(0.12)
    gulp = osc(sweep(320, 150, k), k) * env(k, 0.01, 0.05) * 0.22
    gulp += band(noise(rng, k), lo=200, hi=900) * env(k, 0.002, 0.015) * 0.15
    x += at(n, gulp, min(t + 0.05, 1.05 - 0.13))
    return finish(reverb(x, rng, 0.25, 0.06), 0.65)


def chew(rng, v):
    """Soft food (cheese, cake, meat): muffled, wet chews without crackle, then a swallow."""
    n = secs(1.0)
    x = np.zeros(n)
    t = 0.0
    for i in range(3 + v):
        k = secs(0.15)
        wobble = 0.5 + 0.5 * np.abs(osc(rng.uniform(12, 18), k))
        c = band(noise(rng, k), lo=180, hi=1100) * env(k, 0.012, 0.05) * wobble
        c += thud(rng, k, 95, 60, 0.03) * 0.25
        x += at(n, c * (0.75 - 0.1 * i) * rng.uniform(0.9, 1.1), t)
        t += rng.uniform(0.16, 0.2)
    k = secs(0.12)
    gulp = osc(sweep(300, 150, k), k) * env(k, 0.01, 0.05) * 0.2
    x += at(n, gulp, min(t + 0.04, 1.0 - 0.13))
    return finish(reverb(x, rng, 0.2, 0.05), 0.6)


def drink(rng, v):
    """A drink: two or three gulps, each a short falling tone with a soft wet pop."""
    n = secs(0.95)
    x = np.zeros(n)
    t = 0.05
    for i in range(2 + v):
        k = secs(0.16)
        f = rng.uniform(260, 340)
        g = osc(sweep(f, f * 0.55, k), k) * env(k, 0.01, 0.06) * 0.5
        g += band(noise(rng, k), lo=300, hi=1500) * env(k, 0.002, 0.012) * 0.25
        x += at(n, g * rng.uniform(0.85, 1.0), t)
        t += rng.uniform(0.24, 0.3)
    return finish(reverb(x, rng, 0.25, 0.08), 0.6)


def grab(rng, v):
    """An item taken or put down: a leather/cloth rustle and a soft knock."""
    n = secs(0.35)
    k = secs(0.12)
    rustle = band(noise(rng, k), lo=700, hi=4500) * np.sin(np.linspace(0, np.pi, k)) ** 2
    x = at(n, rustle * 0.5, 0) + at(n, thud(rng, secs(0.2), 220 + 40 * v, 120, 0.025) * 0.7, 0.07)
    return finish(reverb(x, rng, 0.25, 0.08), 0.55)


def coins(rng):
    """A short clink of a few coins in the hand."""
    n = secs(0.45)
    x = np.zeros(n)
    for i in range(3):
        x += at(n, metal(rng.uniform(3000, 4800), n, rng.uniform(0.03, 0.06)) * rng.uniform(0.5, 1), i * rng.uniform(0.025, 0.05))
    return finish(reverb(x, rng, 0.3, 0.12), 0.6)


def step(rng, ground, v):
    """One footstep: the heel, then the sole a moment later. Hard floors click, soft ones only rustle or crunch."""
    n = secs(0.34)
    late = 0.055 + 0.012 * v

    def both(make, sole=0.6):
        return at(n, make(), 0) + at(n, make() * sole, late)

    if ground == "stone":      # boots on paving
        x = both(lambda: thud(rng, n, 210 - 20 * v, 95, 0.022) * 0.8
                 + band(noise(rng, n), lo=1500, hi=5200) * env(n, 0.0006, 0.012) * 0.9)
        x += band(noise(rng, n), lo=2500, hi=7000) * env(n, 0.03, 0.03) * 0.10
        return finish(reverb(x, rng, 0.35, 0.12), 0.8)
    if ground == "wood":       # hollow planks
        x = both(lambda: partials(172 + 14 * v, n, [1, 1.9, 3.1], [0.05, 0.03, 0.015], [1, 0.5, 0.25]) * env(n, 0.001, 0.06)
                 + band(noise(rng, n), lo=500, hi=2600) * env(n, 0.0008, 0.012) * 0.6)
        return finish(reverb(x, rng, 0.25, 0.1), 0.8)
    if ground == "grass":      # blades brushing past a soft tread
        x = thud(rng, n, 95, 55, 0.03) * 0.35
        x += band(noise(rng, n), lo=1800, hi=6500) * env(n, 0.02, 0.05) * (0.6 + 0.4 * np.abs(osc(31 + 7 * v, n))) * 0.5
        return finish(x, 0.6)
    if ground == "earth":      # packed soil with a few crumbs
        x = both(lambda: thud(rng, n, 120 - 8 * v, 60, 0.03) * 0.8 + band(noise(rng, n), lo=300, hi=1800) * env(n, 0.003, 0.025) * 0.6)
        x += sparks(rng, n, 5, 1500, 4000, 0.003, spread=0.12) * 0.12
        return finish(x, 0.65)
    if ground == "sand":       # a dry, dull slide
        x = band(noise(rng, n), lo=700, hi=3800) * env(n, 0.03, 0.055) + thud(rng, n, 90, 50, 0.03) * 0.3
        return finish(x, 0.6)
    if ground == "snow":       # the crunch of pressed snow: many small cracks, squeezed tighter and tighter
        n = secs(0.42)
        x = np.zeros(n)
        for i in range(46):
            t = 0.01 + 0.24 * rng.uniform(0, 1) ** 0.8
            k = secs(0.03)
            x += at(n, band(noise(rng, k), lo=900 + 600 * rng.uniform(0, 1), hi=5200) * env(k, 0.0005, 0.005), t) * rng.uniform(0.3, 1)
        x += band(noise(rng, n), lo=600, hi=2600) * env(n, 0.05, 0.06, hold=0.05) * 0.5
        x += thud(rng, n, 100, 60, 0.04) * 0.3
        return finish(x, 0.75)
    x = band(noise(rng, n), lo=500, hi=3500) * env(n, 0.008, 0.06) * 0.7      # shallow water
    for i in range(6):
        k = secs(0.05)
        f = rng.uniform(500, 1300)
        x += at(n, np.sin(2 * np.pi * np.cumsum(sweep(f, f * 1.7, k)) / SR) * env(k, 0.003, 0.014), rng.uniform(0.02, 0.2)) * 0.4
    return finish(x, 0.7)


STEPS = {"step/%s_%d" % (ground, v + 1): (lambda r, g=ground, i=v: loud(step(r, g, i), 0.12))
         for ground in ("stone", "wood", "grass", "earth", "sand", "snow", "water") for v in range(3)}


WORK = {
    "work/chop_1": lambda r: chop(r, 0), "work/chop_2": lambda r: chop(r, 1), "work/tree_fall": tree_fall,
    "work/pick_1": lambda r: pick(r, 0), "work/pick_2": lambda r: pick(r, 1), "work/ore": ore_found,
    "work/tool_break": tool_break,
    "work/harvest_1": lambda r: harvest(r, 0), "work/harvest_2": lambda r: harvest(r, 1),
    "work/smithing": smithing, "work/cooking": cooking, "work/alchemy": alchemy,
    "work/enchanting": enchanting, "work/crafting": crafting,
    "interface/munch_1": lambda r: munch(r, 0), "interface/munch_2": lambda r: munch(r, 1),
    "interface/chew_1": lambda r: chew(r, 0), "interface/chew_2": lambda r: chew(r, 1),
    "interface/drink_1": lambda r: drink(r, 0), "interface/drink_2": lambda r: drink(r, 1),
    "interface/grab_1": lambda r: grab(r, 0), "interface/grab_2": lambda r: grab(r, 1),
    "interface/coins": coins,
}


EFFECTS = {
    "combat/hit_1": lambda r: hit(r, 0), "combat/hit_2": lambda r: hit(r, 1), "combat/hit_3": lambda r: hit(r, 2),
    "combat/flesh_1": lambda r: flesh(r, 0), "combat/flesh_2": lambda r: flesh(r, 1),
    "combat/block_1": lambda r: block(r, 0), "combat/block_2": lambda r: block(r, 1),
    "combat/poff": poff, "combat/explosion": explosion,
    "combat/fire_1": lambda r: fire(r, 0), "combat/fire_2": lambda r: fire(r, 1),
    "combat/energy_1": lambda r: energy(r, 0), "combat/energy_2": lambda r: energy(r, 1),
    "combat/earth": earth, "combat/death": death, "combat/holy": holy,
    "combat/ice_1": lambda r: ice(r, 0), "combat/ice_2": lambda r: ice(r, 1),
    "combat/splash": splash, "combat/critical": critical,
    "spell/teleport": teleport, "spell/magic": magic,
    "missile/throw": m_throw, "missile/bow_1": lambda r: m_bow(r, 0), "missile/bow_2": lambda r: m_bow(r, 1),
    "missile/stone": m_stone,
    "missile/fire": lambda r: m_element(r, "fire"), "missile/energy": lambda r: m_element(r, "energy"),
    "missile/death": lambda r: m_element(r, "death"), "missile/earth": lambda r: m_element(r, "earth"),
    "missile/ice": lambda r: m_element(r, "ice"), "missile/holy": lambda r: m_element(r, "holy"),
    "damage/hurt_1": lambda r: hurt(r, 0), "damage/hurt_2": lambda r: hurt(r, 1),
    "interface/level_up": level_up, "interface/loot": loot,
}


# ---------------------------------------------------------------- loops

class Loop:
    """A circular mix buffer: anything that runs past the end wraps to the start."""

    def __init__(self, seconds):
        self.n = secs(seconds)
        self.buses = {}

    def add(self, bus, sig, start):
        b = self.buses.setdefault(bus, np.zeros(self.n))
        s = secs(start) % self.n
        i = 0
        while i < len(sig):
            k = min(len(sig) - i, self.n - s)
            b[s:s + k] += sig[i:i + k]
            i += k
            s = 0

    def get(self, bus):
        return self.buses.get(bus, np.zeros(self.n))


def melody(rng, chords, scale, bars, start_bar, rhythms):
    """A simple line: chord tones on downbeats, scale steps in between."""
    notes = []
    prev = scale[len(scale) // 2]
    for b in range(bars):
        chord = chords[(start_bar + b) % len(chords)]
        beat = 0.0
        for dur in rhythms[int(rng.integers(len(rhythms)))]:
            if dur < 0:  # rest
                beat += -dur
                continue
            if beat == int(beat):
                tones = [t + 12 * o for t in chord for o in (0, 1, 2)]
                tones = [t for t in tones if scale[0] <= t <= scale[-1]] or tones
                prev = min(tones, key=lambda t: abs(t - prev) + rng.uniform(0, 3))
            else:
                i = int(np.argmin([abs(s - prev) for s in scale]))
                i = int(np.clip(i + rng.choice([-1, 1, 1, 2]), 0, len(scale) - 1))
                prev = scale[i]
            notes.append(((start_bar + b) * 4 + beat, prev, dur))
            beat += dur
    return notes


def mixdown(loop, rng, spec, verb_time, verb_mix, peak=0.75):
    out = np.zeros(loop.n)
    send = np.zeros(loop.n)
    for bus, (gain, lo, hi, wet) in spec.items():
        x = band(loop.get(bus), lo=lo, hi=hi, circular=True) * gain
        out += x
        send += x * wet
    out += reverb(send, rng, verb_time, 1.0, circular=True) * verb_mix
    return finish(out, peak, fade=False)


def music_town(rng):
    """A market dance in D Dorian: lute, recorder, drone and frame drum."""
    bpm, bars = 104, 16
    beat = 60 / bpm
    L = Loop(bars * 4 * beat)
    prog = [([50, 53, 57], 38), ([48, 52, 55], 36), ([50, 53, 57], 38), ([45, 48, 52], 33),
            ([53, 57, 60], 41), ([48, 52, 55], 36), ([50, 53, 57], 38), ([50, 53, 57], 38)]
    for bar in range(bars):
        chord, root = prog[bar % len(prog)]
        t0 = bar * 4 * beat
        L.add("drone", drone(mtof(38), 4 * beat, rng) + drone(mtof(45), 4 * beat, rng) * 0.6, t0)
        arp = [chord[0] + 12, chord[2] + 12, chord[1] + 24, chord[2] + 12, chord[0] + 24, chord[2] + 12, chord[1] + 24, chord[2] + 12]
        for i, m in enumerate(arp):
            L.add("lute", lute(mtof(m), 0.5 * beat, rng) * (1 if i % 2 == 0 else 0.7), t0 + i * 0.5 * beat)
        L.add("lute", lute(mtof(root + 12), beat, rng) * 0.9, t0)
        for b, low in ((0, True), (1.5, False), (2, True), (3, False), (3.5, False)):
            L.add("drum", frame_drum(rng, low) * (1 if low else 0.6), t0 + b * beat)
        if bar % 2 == 1:
            L.add("jingle", jingle(rng), t0 + 2 * beat)
    scale = [62, 64, 65, 67, 69, 71, 72, 74, 76, 77]
    rhythms = [[1, 0.5, 0.5, 2], [1.5, 0.5, 1, 1], [0.5, 0.5, 1, 2], [1, 1, 1, 1], [2, 1, 1]]
    chords = [c for c, _ in prog]
    a = melody(rng, chords, scale, 4, 4, rhythms)
    b = melody(rng, chords, scale, 4, 8, rhythms)
    for bt, m, d in a + b + [(x + 32, m, d) for x, m, d in a]:
        L.add("recorder", recorder(mtof(m), d * beat * 0.92, rng), bt * beat)
    return mixdown(L, rng, {
        "drone": (0.12, None, 700, 0.3), "lute": (0.4, None, 4000, 0.35), "drum": (0.45, None, None, 0.15),
        "jingle": (0.15, None, None, 0.2), "recorder": (0.3, None, None, 0.45)}, 1.6, 0.3)


def music_wilderness(rng):
    """Open land in A Aeolian: rolling harp, a far choir, a lonely recorder, a bell now and then."""
    bpm, bars = 70, 12
    beat = 60 / bpm
    L = Loop(bars * 4 * beat)
    prog = [([57, 60, 64], 45), ([53, 57, 60], 41), ([48, 52, 55], 36), ([55, 59, 62], 43),
            ([57, 60, 64], 45), ([55, 59, 62], 43), ([52, 55, 59], 40), ([57, 60, 64], 45)]
    for bar in range(bars):
        chord, root = prog[bar % len(prog)]
        t0 = bar * 4 * beat
        for m in chord:
            L.add("choir", choir(mtof(m), 4 * beat, rng, "ah", 1.0, 1.2), t0)
        L.add("harp", harp(mtof(root), 2 * beat, rng), t0)
        for i, m in enumerate((chord[0] + 12, chord[1] + 12, chord[2] + 12, chord[0] + 24, chord[2] + 12, chord[1] + 12)):
            L.add("harp", harp(mtof(m), beat, rng) * 0.7, t0 + (0.5 + i * 0.5) * beat)
        if bar % 4 == 0:
            L.add("bell", bell(mtof(69)), t0)
    scale = [64, 65, 67, 69, 71, 72, 74, 76]
    rhythms = [[2, 2], [3, 1], [-2, 2], [4], [1, 1, 2]]
    chords = [c for c, _ in prog]
    for bt, m, d in melody(rng, chords, scale, 6, 4, rhythms):
        L.add("recorder", recorder(mtof(m), d * beat * 0.95, rng), bt * beat)
    return mixdown(L, rng, {
        "choir": (0.12, None, 3000, 0.7), "harp": (0.4, None, None, 0.5), "bell": (0.12, None, None, 0.9),
        "recorder": (0.28, None, None, 0.6)}, 2.6, 0.45)


def music_underground(rng):
    """Deep halls in D Phrygian: low drone, humming choir, distant bells and drips of harp."""
    bpm, bars = 54, 9
    beat = 60 / bpm
    L = Loop(bars * 4 * beat)
    prog = [[50, 53, 57], [51, 55, 58], [50, 53, 57], [48, 51, 55]]
    for bar in range(bars):
        t0 = bar * 4 * beat
        L.add("drone", drone(mtof(26), 4 * beat, rng) + drone(mtof(33), 4 * beat, rng) * 0.6, t0)
        for m in prog[bar % len(prog)]:
            L.add("choir", choir(mtof(m - 12), 4 * beat, rng, "oo", 1.5, 1.5), t0)
    scale = [62, 63, 65, 67, 69, 70, 72, 74]
    for _ in range(10):
        L.add("harp", harp(mtof(int(rng.choice(scale))), 1, rng), float(rng.integers(0, bars * 4)) * beat)
    for _ in range(3):
        L.add("bell", bell(mtof(int(rng.choice([50, 57]))), length=4.0), float(rng.integers(0, bars * 4)) * beat)
    return mixdown(L, rng, {
        "drone": (0.25, None, 350, 0.4), "choir": (0.2, None, 1500, 0.8), "harp": (0.2, None, 3000, 0.9),
        "bell": (0.12, None, 2000, 1.0)}, 3.2, 0.55)


def music_battle(rng):
    """War in E Phrygian: war drums, driving low strings, horn calls and a choir."""
    bpm, bars = 120, 16
    beat = 60 / bpm
    L = Loop(bars * 4 * beat)
    prog = [([52, 55, 59], 40), ([53, 57, 60], 41), ([52, 55, 59], 40), ([50, 53, 57], 38)]
    call = [(0, 0, 1), (1, 3, 0.5), (1.5, 5, 0.5), (2, 7, 1.5), (3.5, 5, 0.5)]
    for bar in range(bars):
        chord, root = prog[(bar // 2) % 4]
        t0 = bar * 4 * beat
        for b in (0, 0.75, 1.5, 2, 3, 3.5):
            L.add("war", war_drum(rng) * (1 if b in (0, 2) else 0.6), t0 + b * beat)
        L.add("frame", frame_drum(rng, False) * 0.6, t0 + 1 * beat)
        L.add("frame", frame_drum(rng, False) * 0.6, t0 + 3 * beat)
        for i in range(8):
            m = root + (7 if i in (3, 6) else 0)
            L.add("strings", strings_low(mtof(m), 0.42 * beat, rng), t0 + i * 0.5 * beat)
        for m in chord:
            L.add("choir", choir(mtof(m), 4 * beat, rng, "ah", 0.3, 0.5), t0)
        if bar >= 4 and bar % 2 == 0:
            for b, step, d in call:
                L.add("horn", horn(mtof(chord[0] + step), d * beat * 0.9, rng), t0 + b * beat)
    return mixdown(L, rng, {
        "war": (0.8, None, None, 0.1), "frame": (0.3, None, None, 0.2), "strings": (0.3, None, 1600, 0.2),
        "choir": (0.1, None, 2800, 0.5), "horn": (0.3, None, 2200, 0.35)}, 1.6, 0.3)


def slow_mod(rng, n, seconds, cycles=(1, 2, 3, 5)):
    """A smooth modulation that repeats exactly every loop."""
    t = tt(n)
    m = sum(rng.uniform(0.3, 1) * np.sin(2 * np.pi * c / seconds * t + rng.uniform(0, 6.3)) for c in cycles)
    return (m - m.min()) / (m.max() - m.min())


def ambient_wind(rng):
    S = 30.0
    n = secs(S)
    low = band(noise(rng, n), lo=150, hi=700, circular=True) * (0.3 + 0.7 * slow_mod(rng, n, S))
    high = band(noise(rng, n), lo=700, hi=1900, circular=True) * slow_mod(rng, n, S, (2, 3, 7)) ** 2 * 0.6
    whistle = band(noise(rng, n), lo=860, hi=940, order=4, circular=True) * slow_mod(rng, n, S, (3, 4)) ** 3 * 2.5
    return finish(low + high + whistle, 0.6, fade=False)


def ambient_cave(rng):
    # few, quiet drips: players found frequent loud ones annoying (2026-12-21). The room keeps the
    # level it had before (rms 0.083); drips peak at about a third of what they did (0.59 -> 0.2).
    S, DRIPS = 60.0, 5
    L = Loop(S)
    L.add("room", band(noise(rng, L.n), hi=170, circular=True) * (0.6 + 0.4 * slow_mod(rng, L.n, S)), 0)
    for i in range(DRIPS):
        k = secs(0.25)
        f0 = rng.uniform(700, 1100)
        drip = osc(sweep(f0, f0 * rng.uniform(1.5, 2.0), k), k) * env(k, 0.002, 0.04) * rng.uniform(0.6, 1)
        L.add("drip", drip, (i + rng.uniform(0.25, 0.75)) * S / DRIPS)   # evenly spread, no clusters
    room = band(L.get("room"), hi=170, circular=True)
    room = room / (np.sqrt(np.mean(room ** 2)) or 1) * 0.083
    drips = reverb(L.get("drip"), rng, 2.2, 0.55, circular=True)
    drips = drips / (np.max(np.abs(drips)) or 1) * 0.2
    x = room + drips
    return (x - np.mean(x)).astype(np.float32)


def ambient_town(rng):
    # calm (the user found the first version too busy, 2026-12-21): a 60 s loop with a slow, soft murmur,
    # a few unhurried birds, two distant smithy rounds and one chapel bell
    S = 60.0
    L = Loop(S)
    n = L.n
    for lo, hi in ((220, 900), (300, 1200)):
        pts = rng.uniform(0, 1, int(S * 1.5))   # 1.5 swells a second instead of 5: no chatter
        syl = np.interp(np.arange(n) / n * len(pts), np.arange(len(pts) + 1), np.append(pts, pts[0]))
        syl = np.clip(syl - 0.4, 0, None) ** 1.5
        L.add("murmur", band(noise(rng, n), lo=lo, hi=hi, circular=True) * syl, 0)
    for i in range(6):
        t0 = (i + rng.uniform(0.2, 0.8)) * S / 6
        for j in range(int(rng.integers(1, 3))):
            k = secs(rng.uniform(0.12, 0.2))
            f = rng.uniform(2000, 2700)
            L.add("bird", osc(sweep(f, f * rng.uniform(1.1, 1.3), k), k) * adsr(k / SR * 0.7, 0.02, 0.05, k),
                  t0 + j * 0.35)
    for i in range(2):
        t0 = (i + rng.uniform(0.3, 0.7)) * S / 2
        for j in range(3):
            L.add("smith", metal(1150, secs(0.5), 0.12), t0 + j * 0.9)
    L.add("chapel", bell(mtof(55), length=6.0), rng.uniform(0, S))
    wind = band(noise(rng, n), lo=120, hi=450, circular=True) * (0.3 + 0.7 * slow_mod(rng, n, S))
    out = (band(L.get("murmur"), lo=200, hi=1200, circular=True) * 0.3 + wind * 0.4
           + reverb(L.get("bird"), rng, 1.2, 0.4, circular=True) * 0.08
           + reverb(L.get("smith"), rng, 1.6, 0.7, circular=True) * 0.035
           + reverb(L.get("chapel"), rng, 3.0, 0.65, circular=True) * 0.05)
    return finish(out, 0.5, fade=False)


MUSIC = {
    "music/town": music_town, "music/wilderness": music_wilderness,
    "music/underground": music_underground, "music/battle": music_battle,
}
AMBIENT = {"ambient/wind": ambient_wind, "ambient/cave": ambient_cave, "ambient/town": ambient_town}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("names", nargs="*", help="only these sounds (e.g. combat/hit_1)")
    ap.add_argument("--out", default=OUT, help="target folder (default: data/sounds/rc)")
    args = ap.parse_args()
    table = {**EFFECTS, **WORK, **STEPS, **MUSIC, **AMBIENT}
    names = args.names or list(table)
    unknown = [n for n in names if n not in table]
    if unknown:
        sys.exit("unknown sound(s): " + ", ".join(unknown))
    for name in names:
        rng = np.random.default_rng(zlib.crc32(name.encode()))
        data = table[name](rng)
        path = os.path.join(args.out, name + ".ogg")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        # libsndfile's Vorbis writer overflows the stack on large writes: feed it in blocks
        with sf.SoundFile(path, "w", SR, 1, format="OGG", subtype="VORBIS") as f:
            for i in range(0, len(data), 4096):
                f.write(data[i:i + 4096])
        print("%-24s %5.1f s  %6.1f KB" % (name, len(data) / SR, os.path.getsize(path) / 1024))


if __name__ == "__main__":
    main()
