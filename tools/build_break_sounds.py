#!/usr/bin/env python3
"""The quiet sounds under the pause pictures (assets/sounds/breaks/*.ogg), worked out by this script: fire, water, waves, cave, night.
Everything is made on a circle, so the end runs into the start without a seam.

  python3 tools/build_break_sounds.py [name ...]        needs numpy and soundfile; then tools/godot.sh --import"""
import pathlib, sys
import numpy as np
import soundfile as sf

SR = 44100
OUT = pathlib.Path(__file__).resolve().parents[1] / "assets/sounds/breaks"
rng = np.random.default_rng(20261231)


def noise(n, shape):
    """Endless noise: random phases, shape(f) = how loud each frequency is."""
    f = np.fft.rfftfreq(n, 1 / SR)
    spec = shape(np.maximum(f, 1.0)) * np.exp(2j * np.pi * rng.random(f.size))
    spec[0] = 0
    x = np.fft.irfft(spec, n)
    return x / np.sqrt(np.mean(x * x))


def band(low, high, slope=0.0, soft=2.0):
    return lambda f: (f / 1000.0) ** slope / (1 + (low / f) ** (2 * soft)) / (1 + (f / high) ** (2 * soft))


def slow(n, seconds, low, high):
    """An endless curve between low and high that changes within about so many seconds."""
    steps = max(3, int(round(n / SR / seconds)))
    points = rng.random(steps)
    at = np.arange(n) / n * steps
    i = at.astype(int)
    t = 0.5 - 0.5 * np.cos((at - i) * np.pi)
    return low + (high - low) * (points[i % steps] * (1 - t) + points[(i + 1) % steps] * t)


def put(out, at, s, pan, gain):
    i = (int(at) + np.arange(s.size)) % out.shape[0]
    out[i, 0] += s * gain * np.cos(pan * np.pi / 2)
    out[i, 1] += s * gain * np.sin(pan * np.pi / 2)


def room(x, seconds, bright, wet):
    """A room around it: folded with noise that dies away, on the circle, too."""
    n = x.shape[0]
    t = np.arange(n) / SR
    out = x.copy()
    for c in range(2):
        ir = noise(n, band(120, bright)) * np.exp(-6.9 * t / seconds)
        ir /= np.sqrt(np.sum(ir * ir))
        out[:, c] += wet * np.fft.irfft(np.fft.rfft(x[:, c]) * np.fft.rfft(ir), n)
    return out


def both(n, make):
    return np.stack([make(), make()], axis=1)


def fire():
    n = 24 * SR
    out = both(n, lambda: noise(n, band(45, 260, -0.6)) * slow(n, 1.1, 0.35, 1.0)) * 0.022
    out += both(n, lambda: noise(n, band(900, 5200, -0.5)) * slow(n, 0.5, 0.15, 1.0)) * 0.008
    for rate, long, loud, low, high in ((16, 0.0022, 0.10, 1600, 7500), (3.2, 0.006, 0.26, 900, 5200), (0.55, 0.016, 0.55, 420, 3200)):
        for _ in range(rng.poisson(rate * n / SR)):
            m = int(SR * long * 9)
            t = np.arange(m) / SR
            d = long * rng.uniform(0.6, 1.5)
            s = rng.standard_normal(m) * np.exp(-t / d)
            f = np.fft.rfftfreq(m, 1 / SR)
            s = np.fft.irfft(np.fft.rfft(s) * band(low * rng.uniform(0.7, 1.3), high * rng.uniform(0.6, 1.2))(np.maximum(f, 1)), m)
            s *= np.minimum(1, t / 0.0003)
            s /= np.abs(s).max() + 1e-9
            put(out, rng.random() * n, s, rng.uniform(0.25, 0.75), loud * rng.uniform(0.15, 1.0) ** 2)
    return room(out, 0.35, 3500, 0.18)


def bubbles(out, rate, low, high, loud, spread):
    n = out.shape[0]
    dense = slow(n, 0.8, 0.35, 1.0)
    for _ in range(int(rate * n / SR)):
        at = int(rng.random() * n)
        if rng.random() > dense[at]:
            continue
        f0 = low * (high / low) ** rng.random()
        d = 0.13 * (f0 ** -1.0 + 0.0072 * f0 ** -1.5 * 40) * 60 * rng.uniform(0.5, 1.3)      # large bubbles ring longer
        d = min(d, 0.06)
        m = int(SR * d * 6)
        t = np.arange(m) / SR
        s = np.sin(2 * np.pi * f0 * t * (1 + rng.uniform(0.2, 1.6) * t)) * np.exp(-t / d) * np.minimum(1, t / 0.0012)
        put(out, at, s, 0.5 + rng.uniform(-spread, spread), loud * rng.random() ** 2.2 * (low / f0) ** 0.35)


def water():
    n = 22 * SR
    out = both(n, lambda: noise(n, band(260, 1500, -0.8)) * slow(n, 1.6, 0.6, 1.0)) * 0.012
    bubbles(out, 120, 380, 2600, 0.10, 0.4)
    bubbles(out, 9, 210, 620, 0.22, 0.3)
    return room(out, 1.1, 2600, 0.30)


def waves():
    n = 28 * SR
    t = np.arange(n) / SR
    out = both(n, lambda: noise(n, band(40, 210, -0.8)) * slow(n, 3.0, 0.5, 1.0)) * 0.05
    for at, long, loud in ((2.0, 6.5, 1.0), (8.6, 5.4, 0.7), (14.4, 7.0, 0.95), (21.8, 5.6, 0.8)):
        d = (t - at) % (n / SR)
        rise, fall = long * 0.38, long * 0.62
        env = np.where(d < rise, 0.5 - 0.5 * np.cos(np.pi * d / rise), np.where(d < long, 0.5 + 0.5 * np.cos(np.pi * (d - rise) / fall), 0.0)) ** 1.6
        foam = np.where(d < long * 1.25, np.sin(np.pi * np.clip((d - rise * 0.8) / (long * 1.25 - rise * 0.8), 0, 1)) ** 2, 0.0)
        out += both(n, lambda: noise(n, band(90, 700, -0.7))) * env[:, None] * 0.075 * loud
        out += both(n, lambda: noise(n, band(700, 4200, -0.7))) * foam[:, None] * 0.020 * loud
    return out


def cave():
    n = 26 * SR
    out = np.zeros((n, 2))
    for _ in range(19):
        f0 = rng.uniform(780, 1900)
        m = int(SR * 0.16)
        t = np.arange(m) / SR
        s = np.sin(2 * np.pi * f0 * (t + 2.2 * t * t)) * np.exp(-t / rng.uniform(0.012, 0.03)) * np.minimum(1, t / 0.0008)
        at, pan, loud = rng.random() * n, rng.uniform(0.15, 0.85), rng.uniform(0.12, 0.5)
        put(out, at, s, pan, loud)
        if rng.random() < 0.45:
            put(out, at + SR * rng.uniform(0.09, 0.2), s, pan, loud * 0.35)
    out = room(out, 2.8, 2600, 0.75)
    return out + both(n, lambda: noise(n, band(45, 170, -0.7)) * slow(n, 4.0, 0.5, 1.0)) * 0.006


def night():
    n = 24 * SR
    out = both(n, lambda: noise(n, band(120, 520, -0.8)) * slow(n, 3.0, 0.4, 1.0)) * 0.008
    for _ in range(7):
        f0, pan, loud = rng.uniform(3900, 4900), rng.uniform(0.05, 0.95), rng.uniform(0.012, 0.05)
        count = rng.integers(26, 42)                              # chirps on the circle, a little uneven
        gap, pulses = rng.uniform(0.020, 0.026), rng.integers(3, 5)
        quiet = slow(n, 5.0, 0.0, 1.0)
        for c in range(count):
            at = (c + rng.uniform(-0.06, 0.06)) / count * n
            for p in range(pulses):
                m = int(SR * 0.013)
                t = np.arange(m) / m
                s = np.sin(2 * np.pi * f0 * np.arange(m) / SR) * np.sin(np.pi * t) ** 1.5
                put(out, at + p * gap * SR, s, pan, loud * quiet[int(at) % n] * (0.6 + 0.4 * p / pulses))
    return room(out, 0.8, 5000, 0.25)


ALL = {"fire": (fire, -28), "water": (water, -27), "waves": (waves, -26), "cave": (cave, -33), "night": (night, -31)}

if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    for name in sys.argv[1:] or ALL:
        make, level = ALL[name]
        x = make()
        x *= 10 ** (level / 20) / np.sqrt(np.mean(x * x))
        most = np.abs(x).max()
        if most > 0.8:                                            # single loud pops are rounded off
            x = np.where(np.abs(x) > 0.5, np.sign(x) * (0.5 + 0.35 * np.tanh((np.abs(x) - 0.5) / 0.35)), x)
        sf.write(OUT / f"{name}.ogg", x, SR, format="OGG", subtype="VORBIS")
        print(name, f"{x.shape[0] / SR:.0f} s", f"peak {np.abs(x).max():.2f}", f"seam {np.abs(x[0] - x[-1]).max():.4f}")
