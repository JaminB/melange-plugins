#!/usr/bin/env python3
"""Generate CHOAM's three interface sounds into mod/sounds/.

  python tools/make_sounds.py          write the files
  python tools/make_sounds.py --check  verify the files on disk (exit 1 on any difference)

key.wav    a soft keycap tick when a yellow key or a command key is pressed (about 60 ms)
go.wav     two short rising blips when a command runs (about 170 ms)
alert.wav  two bell-like pulses when a price alert or an error toast appears (about 450 ms)

Sixteen-bit mono PCM at 44.1 kHz, each far under wum.audio's 2 MiB limit, synthesised here from sines, a little noise
and exponential envelopes (the approach of plugins/sandtide/tools/make_sounds.py, trimmed down). Nothing comes from the
game or any recording. Randomness comes from seeded random.Random instances, so the output is deterministic. Every sound
is faded over 3 ms at both ends, peaks at -6 dBFS and keeps its RMS under -18 dBFS: soft, well below the game's own
effects. Stdlib only.
"""
from __future__ import annotations

import io
import math
import random
import struct
import sys
import wave
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "mod" / "sounds"
SR = 44100
PEAK = 10 ** (-6.0 / 20)
RMS_MAX = 10 ** (-18.0 / 20)
FADE = 0.003
TWO_PI = 2 * math.pi


def n_of(t: float) -> int:
    return int(round(t * SR))


def tone(freq: float, dur: float, tau: float, att: float = 0.002, partials=((1.0, 1.0),), start: float = 0.0,
         total: float | None = None):
    """A decaying sine (with optional partials (ratio, gain)) placed `start` seconds into a buffer of `total` s."""
    total = total if total is not None else start + dur
    out = [0.0] * n_of(total)
    s0 = n_of(start)
    for i in range(n_of(dur)):
        t = i / SR
        a = min(1.0, t / att) * math.exp(-t / tau)
        v = sum(g * math.sin(TWO_PI * freq * r * t) for r, g in partials)
        if s0 + i < len(out):
            out[s0 + i] += a * v
    return out


def mix(*bufs):
    n = max(len(b) for b in bufs)
    out = [0.0] * n
    for b in bufs:
        for i, v in enumerate(b):
            out[i] += v
    return out


def click(rng: random.Random, dur: float, tau: float, total: int):
    out = [0.0] * total
    for i in range(min(n_of(dur), total)):
        out[i] = (rng.random() * 2 - 1) * math.exp(-i / SR / tau)
    return out


def master(x, rms_cap=RMS_MAX):
    """DC-block, fade the ends, then set the peak to -6 dBFS and pull the level down when the RMS is above its cap."""
    mean = sum(x) / len(x)
    x = [v - mean for v in x]
    f = n_of(FADE)
    for i in range(min(f, len(x))):
        g = i / f
        x[i] *= g
        x[-1 - i] *= g
    peak = max(abs(v) for v in x) or 1.0
    x = [v * PEAK / peak for v in x]
    rms = math.sqrt(sum(v * v for v in x) / len(x))
    if rms > rms_cap:
        x = [v * rms_cap / rms for v in x]
    return x


def wav_bytes(x) -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(b"".join(struct.pack("<h", max(-32767, min(32767, int(round(v * 32767))))) for v in x))
    return buf.getvalue()


def make_key():
    rng = random.Random(1001)
    n = n_of(0.07)
    body = tone(1250, 0.07, 0.012, partials=((1.0, 1.0), (2.01, 0.25)), total=0.07)
    tick = click(rng, 0.006, 0.0015, n)
    return master([0.8 * a + 0.35 * b for a, b in zip(body, tick)])


def make_go():
    a = tone(660, 0.09, 0.030, partials=((1.0, 1.0), (2.0, 0.18)), total=0.17)
    b = tone(990, 0.12, 0.040, partials=((1.0, 1.0), (2.0, 0.15)), start=0.05, total=0.17)
    return master(mix(a, b))


def make_alert():
    bell = ((1.0, 1.0), (2.76, 0.30), (5.4, 0.12))
    a = tone(880, 0.22, 0.075, partials=bell, total=0.45)
    b = tone(1175, 0.24, 0.085, partials=bell, start=0.19, total=0.45)
    return master(mix(a, b))


def build() -> dict[str, bytes]:
    return {"mod/sounds/key.wav": wav_bytes(make_key()), "mod/sounds/go.wav": wav_bytes(make_go()),
            "mod/sounds/alert.wav": wav_bytes(make_alert())}


def main(argv: list[str]) -> int:
    check = "--check" in argv
    plugin = OUT.parent.parent
    bad = []
    for rel, data in build().items():
        path = plugin / rel
        if check:
            if not path.is_file():
                bad.append(f"missing: {rel}")
            elif path.read_bytes() != data:
                bad.append(f"differs: {rel}")
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
            print(f"wrote {rel} ({len(data)} bytes)")
    if bad:
        print("\n".join("check: " + b for b in bad), file=sys.stderr)
        print("make_sounds: out of date; run it without --check and commit the result", file=sys.stderr)
        return 1
    if check:
        print("make_sounds: up to date")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
