"""An original, bouncy soundtrack for the App Store previews, synthesised
here so it is free to use with nothing to license or credit: a marimba-like
lead, a bouncing bass, a soft pad and light drums at 120 BPM in C major
(C, G, Am, F), with bubble "bloops" wherever the video bursts bubbles.

    track(duration, bloops, path)   writes a 48 kHz stereo 16-bit WAV

Pure Python (no numpy), so it runs under the macOS /usr/bin/python3.
"""

import array
import math
import random
import wave

SR = 48000
BPM = 120
BEAT = 60 / BPM
BAR = 4 * BEAT

# C major, chords as MIDI notes (root, third, fifth).
CHORDS = [(48, 52, 55), (43, 47, 50), (45, 48, 52), (41, 45, 48)]      # C G Am F
# Lead: eight eighth-notes per bar, as MIDI notes (0 = rest). Two phrases
# that answer each other, over the four chords.
PHRASE_A = [
    [72, 76, 79, 76, 81, 79, 76, 0],
    [74, 79, 83, 79, 81, 79, 74, 0],
    [76, 72, 76, 81, 84, 81, 76, 0],
    [77, 81, 84, 81, 79, 77, 76, 74],
]
PHRASE_B = [
    [79, 0, 76, 79, 84, 0, 83, 81],
    [79, 0, 74, 79, 83, 0, 81, 79],
    [76, 0, 72, 76, 81, 79, 76, 72],
    [77, 0, 81, 79, 77, 76, 74, 71],
]


def hz(m):
    return 440.0 * 2 ** ((m - 69) / 12)


class Mix:
    def __init__(self, seconds):
        self.n = int(seconds * SR) + SR
        self.l = array.array("f", bytes(4 * self.n))
        self.r = array.array("f", bytes(4 * self.n))

    def add(self, start, samples, gain=1.0, pan=0.0):
        i0 = int(start * SR)
        gl, gr = gain * math.cos((pan + 1) * math.pi / 4), gain * math.sin((pan + 1) * math.pi / 4)
        l, r = self.l, self.r
        for k, v in enumerate(samples):
            i = i0 + k
            if i >= self.n:
                break
            if i >= 0:
                l[i] += v * gl
                r[i] += v * gr


def marimba(m, dur=0.45):
    f = hz(m)
    n = int(dur * SR)
    out = []
    w1, w4 = 2 * math.pi * f / SR, 2 * math.pi * f * 3.93 / SR
    for i in range(n):
        t = i / SR
        env = math.exp(-t * 7.5) * min(1.0, i / 60)
        out.append(env * (math.sin(w1 * i) + 0.35 * math.exp(-t * 30) * math.sin(w4 * i)))
    return out


def bass(m, dur=0.24):
    f = hz(m)
    n = int(dur * SR)
    w = 2 * math.pi * f / SR
    out = []
    for i in range(n):
        t = i / SR
        env = math.exp(-t * 9) * min(1.0, i / 80)
        s = math.sin(w * i)
        out.append(env * (s + 0.25 * math.sin(2 * w * i)))
    return out


def pad(chord, dur):
    n = int(dur * SR)
    ws = [2 * math.pi * hz(m + 12) / SR for m in chord]
    out = []
    for i in range(n):
        t = i / SR
        env = min(1.0, t / 0.4) * min(1.0, (dur - t) / 0.4)
        v = 0.0
        for j, w in enumerate(ws):
            v += math.sin(w * i * (1 + 0.002 * j)) + 0.3 * math.sin(2 * w * i)
        out.append(env * v / len(ws))
    return out


def kick():
    n = int(0.25 * SR)
    out, ph = [], 0.0
    for i in range(n):
        t = i / SR
        f = 45 + 90 * math.exp(-t * 30)
        ph += 2 * math.pi * f / SR
        out.append(math.exp(-t * 14) * math.sin(ph))
    return out


def noise_hit(dur, decay, rnd, bright=0.9):
    n = int(dur * SR)
    out, prev = [], 0.0
    for i in range(n):
        x = rnd.uniform(-1, 1)
        hp = x - prev * bright          # crude high-pass
        prev = x
        out.append(math.exp(-i / SR * decay) * hp)
    return out


def bloop(rise=1.0):
    """A bubble: a short sine whose pitch glides up, with a soft attack."""
    n = int(0.16 * SR)
    out, ph = [], 0.0
    for i in range(n):
        t = i / SR
        f = (380 + 1500 * (t / 0.16) ** 1.6) * rise
        ph += 2 * math.pi * f / SR
        env = min(1.0, t / 0.008) * math.exp(-t * 18)
        out.append(env * math.sin(ph))
    return out


def track(duration, bloops, path, seed=5):
    rnd = random.Random(seed)
    mix = Mix(duration)
    bars = int(math.ceil(duration / BAR))
    k, hat, snare = kick(), noise_hit(0.04, 120, rnd), noise_hit(0.14, 30, rnd, 0.3)
    lead_cache, bass_cache = {}, {}
    for b in range(bars):
        t0 = b * BAR
        chord = CHORDS[b % 4]
        mix.add(t0, pad(chord, BAR + 0.3), 0.07)
        if b >= 1 and t0 < duration - BAR * 0.5:           # drums and bass come in after a bar
            for beat in range(4):
                tb = t0 + beat * BEAT
                if beat in (0, 2):
                    mix.add(tb, k, 0.5)
                else:
                    mix.add(tb, snare, 0.07)
                mix.add(tb + BEAT / 2, hat, 0.035, pan=0.3)
            for e in range(8):
                note = chord[0] - 12 + (12 if e % 2 else 0)
                if note not in bass_cache:
                    bass_cache[note] = bass(note)
                mix.add(t0 + e * BEAT / 2, bass_cache[note], 0.30)
        phrase = PHRASE_A if (b // 4) % 2 == 0 else PHRASE_B
        for e, note in enumerate(phrase[b % 4]):
            if note and t0 + e * BEAT / 2 < duration - 0.3:
                if note not in lead_cache:
                    lead_cache[note] = marimba(note)
                pan = -0.35 if e % 2 else 0.35
                mix.add(t0 + e * BEAT / 2, lead_cache[note], 0.20 if b else 0.12, pan=pan)
    # A last chord rings out under the brand.
    last = duration - 2.6
    for m in CHORDS[0]:
        mix.add(last, marimba(m + 24, 2.4), 0.13)
    # Bubbles: a little cluster of bloops at each burst.
    for t in bloops:
        for j in range(3):
            mix.add(t + j * 0.07 + rnd.uniform(0, 0.03), bloop(rnd.uniform(0.85, 1.35)), 0.10,
                    pan=rnd.uniform(-0.6, 0.6))

    # Fade in a touch, fade out over the last second, normalise to -1 dBFS.
    n = int(duration * SR)
    peak = max(max(abs(v) for v in mix.l[:n]), max(abs(v) for v in mix.r[:n])) or 1.0
    g = 0.89 / peak
    out = array.array("h", bytes(4 * n))
    for i in range(n):
        t = i / SR
        fade = min(1.0, t / 0.05) * min(1.0, (duration - t) / 1.0)
        out[2 * i] = int(max(-1, min(1, mix.l[i] * g * fade)) * 32767)
        out[2 * i + 1] = int(max(-1, min(1, mix.r[i] * g * fade)) * 32767)
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(out.tobytes())
    return path


if __name__ == "__main__":
    import sys
    track(float(sys.argv[1]) if len(sys.argv) > 1 else 28.0, [3.0, 6.0], sys.argv[2] if len(sys.argv) > 2 else "music-test.wav")
