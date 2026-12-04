"""KnockSense brag soundtrack: 96 BPM lo-fi in C, 20 s, knocks as the hero sound.
Everything sits on one beat grid counted from sample 0."""
import numpy as np, wave

SR = 48000
DUR = 20.0
N = int(SR * DUR)
B = 60 / 96            # 0.625 s
rng = np.random.default_rng(7)

def mtof(m): return 440.0 * 2 ** ((m - 69) / 12)
def T(beat): return beat * B

def spec_filter(x, lo=None, hi=None, order=2):
    """Zero-phase Butterworth-shaped filter in the frequency domain."""
    n = len(x); X = np.fft.rfft(x); f = np.fft.rfftfreq(n, 1 / SR)
    g = np.ones_like(f)
    if hi: g *= 1 / np.sqrt(1 + (f / hi) ** (2 * order))
    if lo: g *= 1 / np.sqrt(1 + (lo / np.maximum(f, 1e-6)) ** (2 * order))
    return np.fft.irfft(X * g, n)

class Bus:
    def __init__(self): self.L = np.zeros(N); self.R = np.zeros(N)
    def add(self, t, sig, gain=1.0, pan=0.0):
        i = int(round(t * SR))
        if i >= N: return
        sig = sig[: N - i] * gain
        l = np.cos((pan + 1) * np.pi / 4); r = np.sin((pan + 1) * np.pi / 4)
        self.L[i:i + len(sig)] += sig * l * 1.414; self.R[i:i + len(sig)] += sig * r * 1.414

def env(n, a, d):  # attack (s), exponential decay time constant (s)
    t = np.arange(n) / SR
    e = np.exp(-t / d)
    if a > 0: e *= np.clip(t / a, 0, 1)
    return e

# ---------------- instruments ----------------
def knock(strength=1.0):
    """Knuckle on an aluminium case: short click + woody body tuned to C."""
    n = int(.35 * SR); t = np.arange(n) / SR
    body = (np.sin(2 * np.pi * 130.8 * t) * np.exp(-t / .045) * .9 +
            np.sin(2 * np.pi * 261.6 * t + .4) * np.exp(-t / .03) * .55 +
            np.sin(2 * np.pi * 523.3 * t + 1.1) * np.exp(-t / .012) * .3)
    pitch_drop = np.sin(2 * np.pi * (180 * t - 120 * t * t)) * np.exp(-t / .02) * .5
    click = spec_filter(rng.standard_normal(n), lo=900, hi=5000) * np.exp(-t / .004) * .7
    s = body + pitch_drop + click
    return s / np.max(np.abs(s)) * strength

def kick():
    n = int(.4 * SR); t = np.arange(n) / SR
    f = 48 + 70 * np.exp(-t / .03)
    ph = 2 * np.pi * np.cumsum(f) / SR
    return np.sin(ph) * np.exp(-t / .16) * np.clip(t / .002, 0, 1)

def rim():
    n = int(.25 * SR); t = np.arange(n) / SR
    tone = np.sin(2 * np.pi * 410 * t) * np.exp(-t / .018) * .5
    nz = spec_filter(rng.standard_normal(n), lo=1500, hi=7000) * np.exp(-t / .05) * .6
    return tone + nz

def hat(open_=False):
    n = int(.2 * SR); t = np.arange(n) / SR
    return spec_filter(rng.standard_normal(n), lo=7000, hi=14000) * np.exp(-t / (.07 if open_ else .022))

def epiano(m, dur, vel=1.0):
    """Soft electric piano: sine + bell partial, tremolo, slow decay."""
    n = int((dur + 1.2) * SR); t = np.arange(n) / SR; f = mtof(m)
    det = 1.0015
    s = (np.sin(2 * np.pi * f * t) + .6 * np.sin(2 * np.pi * f * det * t + .3)) * np.exp(-t / 1.6)
    s += .35 * np.sin(2 * np.pi * f * 2 * t) * np.exp(-t / .35)
    s += .12 * np.sin(2 * np.pi * f * 3.98 * t) * np.exp(-t / .08)
    s *= 1 + .18 * np.sin(2 * np.pi * 4.6 * t)
    rel = np.clip(1 - (t - dur) / .35, 0, 1)
    s *= rel * np.clip(t / .004, 0, 1)
    return s * vel * .18

def pad(ms, dur, swell=.6):
    n = int((dur + .8) * SR); t = np.arange(n) / SR
    s = np.zeros(n)
    for m in ms:
        f = mtof(m)
        for k, a in [(1, 1), (2, .35), (3, .15), (4, .07)]:
            for d in (.997, 1.003):
                s += a * np.sin(2 * np.pi * f * k * d * t + rng.uniform(0, 6.28))
    e = np.clip(t / swell, 0, 1) ** 2 * np.clip(1 - (t - dur) / .8, 0, 1)
    return spec_filter(s * e, hi=1800) * .035

def bass(m, dur):
    n = int((dur + .1) * SR); t = np.arange(n) / SR; f = mtof(m)
    s = np.sin(2 * np.pi * f * t) + .25 * np.sin(4 * np.pi * f * t) + .08 * np.sin(6 * np.pi * f * t)
    e = np.clip(t / .008, 0, 1) * np.exp(-t / 1.2) * np.clip(1 - (t - dur) / .08, 0, 1)
    return s * e * .42

def bell(m, vel=1.0):
    n = int(1.4 * SR); t = np.arange(n) / SR; f = mtof(m)
    s = np.sin(2 * np.pi * f * t) * np.exp(-t / .5) + .3 * np.sin(2 * np.pi * f * 2.0 * t) * np.exp(-t / .2) \
        + .1 * np.sin(2 * np.pi * f * 3.01 * t) * np.exp(-t / .07)
    return s * np.clip(t / .003, 0, 1) * vel * .16

def pop():
    n = int(.12 * SR); t = np.arange(n) / SR
    f = 1050 - 350 * (t / .12)
    return np.sin(2 * np.pi * np.cumsum(f) / SR) * np.exp(-t / .03) * .35

def tick():
    n = int(.03 * SR); t = np.arange(n) / SR
    return spec_filter(rng.standard_normal(n), lo=2500, hi=9000) * np.exp(-t / .004) * .5

# ---------------- arrangement ----------------
dry, verb, drums, keys, low = Bus(), Bus(), Bus(), Bus(), Bus()

CHORDS = [  # (start beat, len beats, voicing, bass note)
    (3, 1, [53, 57, 60, 64], 41),        # pickup Fmaj7 on beat 3
    (4, 4, [53, 57, 60, 64], 41),        # Fmaj7
    (8, 4, [52, 55, 59, 62], 40),        # Em7
    (12, 4, [50, 53, 57, 60], 38),       # Dm7
    (16, 4, [55, 59, 60, 64], 36),       # Cmaj7
    (20, 4, [53, 57, 60, 64], 41),       # Fmaj7
    (24, 2, [50, 53, 57, 60], 38),       # Dm7
    (26, 2, [53, 59, 64], 43),           # G13
    (28, 4, [52, 55, 59, 62, 67], 36),   # Cmaj9, rings out
]
for (b0, ln, v, bn) in CHORDS:
    final = b0 == 28
    for j, m in enumerate(v):
        keys.add(T(b0) + j * .012, epiano(m, T(ln) * (1.0 if final else .9), 1.15 if final else 1.0), pan=-.25 + .5 * j / max(1, len(v) - 1))
    if not final and ln == 4:   # lazy push on the "and" of 2
        for j, m in enumerate(v[1:]):
            keys.add(T(b0 + 1.5) + j * .01, epiano(m + 12 if j == 2 else m, T(1.2), .55), pan=.2)
    if b0 >= 4 and not final:
        low.add(T(b0), bass(bn, T(min(ln, 2) - .25)))
        if ln == 4:
            low.add(T(b0 + 2.5), bass(bn + 7 if b0 != 16 else bn + 12, T(.75)), .8)
            low.add(T(b0 + 3.5), bass(bn + 12, T(.4)), .6)
        elif b0 == 26:
            low.add(T(b0 + 1), bass(bn, T(.4)), .7)
    if final:
        low.add(T(b0), bass(bn, T(3.6)), 1.1)
        low.add(T(b0), bass(bn + 12, T(3.6)), .35)

dry.add(T(3), pad([53, 57, 60, 64], T(25), swell=1.4), 1.0)
dry.add(T(28), pad([52, 55, 59, 62, 67, 72], T(3.5), swell=.05), 1.6)

# drums: groove from beat 4 to beat 27 (stops for the outro knocks)
for b in np.arange(4, 27, 1.0):
    pos = (b - 4) % 4
    if pos in (0, 2): drums.add(T(b), kick(), .9)
    if pos == 1.0 or pos == 3.0: drums.add(T(b), rim(), .22, pan=.15)
for b in np.arange(4, 27, .5):
    drums.add(T(b), hat(open_=(b % 2 == 1.5)), .07 if b % 1 else .045, pan=-.3)
drums.add(T(5.5), kick(), .5); drums.add(T(13.5), kick(), .5); drums.add(T(21.5), kick(), .5)
for b in (3.5,): drums.add(T(b), hat(), .07, pan=-.3)        # pickup hat into the groove

# bell melody under scenes 4-5
MEL = [(17, 79), (17.5, 76), (18.5, 74), (19, 76), (20.5, 81), (21, 79), (21.5, 76), (22.5, 72), (24, 77), (24.5, 76), (25, 74), (26, 74), (26.5, 77)]
for b, m in MEL: keys.add(T(b), bell(m, .9), pan=.35)

# ---------------- sound effects (same grid, same room) ----------------
K = Bus()
K.add(T(1), knock(1.0), 1.9, pan=-.05)        # hook knock 1
K.add(T(2), knock(1.0), 2.0, pan=.05)         # hook knock 2 -> music starts on beat 3
for b in (5, 10, 17, 22):                     # every cut is a knock
    K.add(T(b), knock(.8), .38)
for i, (b, n) in enumerate([(12, 2), (13, 3), (14, 4), (15, 2)]):   # table rows
    for k in range(n): K.add(T(b + k / 4), knock(.7), .26, pan=-.2 + .13 * i)
K.add(T(18), knock(.8), .4); K.add(T(18.25), knock(.8), .4)           # knock on the menu-bar icon
dry.add(11.25, tick(), .35); dry.add(11.29, pop(), .55, pan=.3)       # click -> menu opens
for m, dt in ((81, 0), (88, B / 2)):                                   # Laptop Guard chime (A5, E6 over Fmaj7)
    dry.add(T(23) + dt, bell(m, 1.6), 1.0, pan=.4)
K.add(T(27), knock(1.0), 1.4); K.add(T(27.5), knock(1.0), 1.5)         # outro knock knock
K.add(T(28), knock(1.0), .55)                                          # lands with the final chord

# ---------------- mix ----------------
def sidechain(x):
    g = np.ones(N)
    for b in np.arange(4, 27, 2.0):
        i = int(T(b) * SR); n = int(.3 * SR); t = np.arange(n) / SR
        seg = 1 - .28 * np.exp(-t / .09)
        g[i:i + n] = np.minimum(g[i:i + n], seg[: max(0, min(n, N - i))])
    return x * g

keysL, keysR = sidechain(keys.L), sidechain(keys.R)
lowL, lowR = sidechain(spec_filter(low.L, hi=900)), sidechain(spec_filter(low.R, hi=900))
dL, dR = spec_filter(drums.L, hi=9000), spec_filter(drums.R, hi=9000)

# room / plate reverb (stereo, decorrelated)
irn = int(1.6 * SR); tt = np.arange(irn) / SR
def ir(seed):
    r = np.random.default_rng(seed).standard_normal(irn) * np.exp(-tt / .42)
    return spec_filter(r, lo=200, hi=5000) * .06
irL, irR = ir(1), ir(2)
def conv(x, h):
    n = 1 << int(np.ceil(np.log2(len(x) + len(h))))
    return np.fft.irfft(np.fft.rfft(x, n) * np.fft.rfft(h, n), n)[: len(x)]
sendL = keysL * .35 + K.L * .55 + dry.L * .5 + dR * .05
sendR = keysR * .35 + K.R * .55 + dry.R * .5 + dL * .05
wetL, wetR = conv(sendL, irL), conv(sendR, irR)

# vinyl crackle, very low
cr = np.zeros(N); idx = rng.integers(0, N, 260); cr[idx] = rng.uniform(-1, 1, 260)
cr = spec_filter(cr, lo=1500, hi=8000) * .9 + spec_filter(rng.standard_normal(N), lo=3000, hi=9000) * .0025

L = keysL + lowL + dL + K.L * .9 + dry.L + wetL + cr
R = keysR + lowR + dR + K.R * .9 + dry.R + wetR + cr

# gentle low cut + tilt, glue, fade
L, R = spec_filter(L, lo=30), spec_filter(R, lo=30)
t = np.arange(N) / SR
fade = np.clip((DUR - t) / 1.4, 0, 1) ** 1.5
L *= fade; R *= fade
peak = max(np.max(np.abs(L)), np.max(np.abs(R)))
L, R = L / peak * 1.25, R / peak * 1.25
L, R = np.tanh(L) / np.tanh(1.25), np.tanh(R) / np.tanh(1.25)
L, R = L * .89, R * .89        # about -1 dBFS peak
rms = np.sqrt(np.mean(np.concatenate([L, R]) ** 2))
print('peak', max(np.max(np.abs(L)), np.max(np.abs(R))).round(3), 'rms dBFS', round(20 * np.log10(rms), 1))

out = (np.stack([L, R], 1) * 32767).astype('<i2')
with wave.open('audio.wav', 'wb') as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR); w.writeframes(out.tobytes())
