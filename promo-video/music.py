# python music.py h|v  ->  work/music-<fmt>.wav
# The track of the 3.0 film: written for it, synthesised from nothing but this file. 120 bpm, D major. Every effect sits on a cue exported by the film.
import json, sys
import numpy as np
from scipy.signal import butter, sosfilt, fftconvolve
import soundfile as sf
SR = 48000; fmt = sys.argv[1]
J = json.load(open(f'work/cues-{fmt}.json')); TL, CUES, DUR = J['TL'], J['cues'], J['dur']
N = int(DUR * SR); rng = np.random.default_rng(7)
f = lambda m: 440 * 2 ** ((m - 69) / 12)
tt = lambda d: np.arange(int(d * SR)) / SR
def filt(x, kind, fc, order=2): return sosfilt(butter(order, np.array(fc) / (SR / 2), kind, output='sos'), x, axis=0)
class Bus:
    def __init__(s): s.a = np.zeros((N + SR * 6, 2))
    def add(s, x, t, g=1., pan=0.):
        i = int(round(t * SR))
        if x.ndim == 1: x = np.stack([x * np.cos((pan + 1) * np.pi / 4), x * np.sin((pan + 1) * np.pi / 4)], 1) * 1.2
        if i < 0: x = x[-i:]; i = 0
        s.a[i:i + len(x)] += x[:len(s.a) - i] * g
drums, bass, keys, lead, fx, verb = Bus(), Bus(), Bus(), Bus(), Bus(), Bus()
fade = lambda x, d=.004: x * np.minimum(1, np.minimum(np.arange(len(x)), np.arange(len(x))[::-1]) / (d * SR)).reshape(-1, *[1] * (x.ndim - 1))
tail = lambda x, d=.004: x * np.minimum(1, np.arange(len(x))[::-1] / (d * SR))
saw = lambda ph: 2 * (ph % 1) - 1
def polysaw(fr, t, ph0=0.):                                   # band-limited saw
    y = np.zeros_like(t); k = 1
    while k * fr < 15000 and k < 40: y += np.sin(2 * np.pi * (k * fr * t + k * ph0)) / k; k += 1
    return y * .6

# ---- drums
def kick(g=1.):
    t = tt(.42); p = 47 * t + 190 * .028 * (1 - np.exp(-t / .028)); x = np.sin(2 * np.pi * p) * np.exp(-t / .15)
    x += filt(rng.standard_normal(len(t)), 'highpass', 2500) * np.exp(-t / .004) * .35
    return tail(np.tanh(x * 1.9) * .82 * g, .02)
def clap():
    t = tt(.32); n = filt(rng.standard_normal(len(t)), 'bandpass', [900, 7500]); e = np.zeros_like(t)
    for d in (0, .011, .021): e += np.where(t >= d, np.exp(-(t - d) / .006), 0) * .6
    e += np.where(t >= .028, np.exp(-(t - .028) / .085), 0)
    return tail(n * e * .55 + np.sin(2 * np.pi * 195 * t) * np.exp(-t / .05) * .32, .02)
def hat(o=False):
    t = tt(.26 if o else .07); n = filt(rng.standard_normal(len(t)), 'highpass', 7800, 4)
    return tail(n * np.exp(-t / (.085 if o else .017)) * .42, .005)
def shaker():
    t = tt(.09); return tail(filt(rng.standard_normal(len(t)), 'bandpass', [5000, 11000]) * np.sin(np.pi * t / .09) ** 2 * .22)
def tom(m): t = tt(.35); return tail(np.sin(2 * np.pi * (f(m) * t + 2.2 * (1 - np.exp(-t / .03)))) * np.exp(-t / .1) * .7, .02)
def crash(d=2.6):
    t = tt(d); n = np.stack([filt(rng.standard_normal(len(t)), 'highpass', 4200) for _ in '12'], 1)
    return fade(n * (np.exp(-t / .55) * .3)[:, None], .002)

# ---- tuned instruments
def pluck(m, d=.9, br=1.):                                    # glassy marimba: the voice of every window
    t = tt(d); w = f(m); x = np.sin(2 * np.pi * w * t + 1.6 * br * np.exp(-t / .06) * np.sin(2 * np.pi * w * 4 * t)) * np.exp(-t / .24)
    x += .32 * np.sin(2 * np.pi * w * 2.003 * t) * np.exp(-t / .12) + .16 * br * np.sin(2 * np.pi * w * 5.4 * t) * np.exp(-t / .03)
    return tail(x * .42 * np.minimum(1, t / .0015), .05)
def bassn(m, d, bright=1.):
    t = tt(d); w = f(m); s = polysaw(w, t) * .5 + polysaw(w * 1.005, t, .3) * .5
    lo = filt(s, 'lowpass', 260); hi = filt(s, 'lowpass', 1500); e = np.exp(-t / .11) * bright
    x = lo * (1 - e) + hi * e; x = np.tanh((x * .9 + np.sin(2 * np.pi * w * t) * .42) * 1.5) * .55
    return fade(x * (.35 + .65 * np.exp(-t / .3)), .006)
def pad(ms, d, cut=1800, a=.05, r=.25):
    t = tt(d + r); L, R = np.zeros_like(t), np.zeros_like(t)
    for m in ms:
        for i, c in enumerate((-9, -4, 3, 8)):
            y = polysaw(f(m) * 2 ** (c / 1200), t, rng.random()); (L if i % 2 else R)[:] += y; (R if i % 2 else L)[:] += y * .35
    x = np.stack([L, R], 1) / len(ms) * .22; e = np.minimum(1, t / a) * np.clip((d + r - t) / r, 0, 1)
    return filt(x, 'lowpass', cut) * e[:, None]
def stab(ms, d=.2, cut=3800): return pad(ms, d, cut, .004, .09) * 2.0 * np.exp(-tt(d + .09) / .16)[:, None]
def leadn(m, d):
    t = tt(d + .12); v = f(m) * (1 + .0035 * np.sin(2 * np.pi * 5.4 * t) * np.clip((t - .14) / .15, 0, 1)); ph = np.cumsum(v) / SR
    x = sum(np.sin(2 * np.pi * ph * k) / k ** 1.15 for k in (1, 2, 3, 4, 5, 7)); x = filt(x, 'lowpass', 4200)
    return x * np.minimum(1, t / .006) * np.clip((d + .12 - t) / .12, 0, 1) * (.55 + .45 * np.exp(-t / .16)) * .24

# ---- effects
def whoosh(d, f0=350, f1=3800, peak=.6, p0=-.9, p1=.9, g=1.):
    n = int(d * SR); x = rng.standard_normal(n); u = np.arange(n) / n; out = np.zeros(n); hop = 1024; win = np.hanning(2 * hop)
    env = np.where(u < peak, (u / peak) ** 2.2, ((1 - u) / (1 - peak)) ** 1.6)
    for i in range(0, n - 2 * hop, hop):                      # moving band of noise
        c = f0 * (f1 / f0) ** np.sin(np.pi * min(1, (i + hop) / n / peak / 2 if (i + hop) / n < peak else .5 + ((i + hop) / n - peak) / (1 - peak) / 2))
        out[i:i + 2 * hop] += filt(x[i:i + 2 * hop], 'bandpass', [c * .6, min(c * 1.7, 20000)]) * win
    y = out * env * g; pan = p0 + (p1 - p0) * u
    return fade(np.stack([y * np.cos((pan + 1) * np.pi / 4), y * np.sin((pan + 1) * np.pi / 4)], 1), .01)
def thunk(m=45):                                              # paper and wood: a window touching down
    t = tt(.2); x = np.sin(2 * np.pi * (f(m) * t + 1.1 * (1 - np.exp(-t / .012)))) * np.exp(-t / .045) * .8
    return tail(x + filt(rng.standard_normal(len(t)), 'bandpass', [1400, 6500]) * np.exp(-t / .009) * .75, .02)
def click(b=1.):
    t = tt(.05); return tail(filt(rng.standard_normal(len(t)), 'bandpass', [1800, 9000]) * np.exp(-t / .0035) * b + np.sin(2 * np.pi * 1300 * t) * np.exp(-t / .006) * .4, .005)
def keycap(): x = np.zeros(int(.16 * SR)); a = click(); x[:len(a)] += a; x[int(.075 * SR):int(.075 * SR) + len(a)] += a * .35; t = tt(.16); return x + np.sin(2 * np.pi * 170 * t) * np.exp(-t / .02) * .5
def pop(m): t = tt(.16); return tail(np.sin(2 * np.pi * (f(m) * t - 9 * (np.exp(-t / .03) - 1) * .6)) * np.exp(-t / .035) * .6, .01)
def powerdown(): t = tt(.75); ph = np.cumsum(620 * np.exp(-t / .2) + 38) / SR; return tail(filt(np.sin(2 * np.pi * ph) + .5 * saw(ph), 'lowpass', 1600) * np.exp(-t / .26) * .6, .05)
def powerup(d=.5): t = tt(d); ph = np.cumsum(90 * (9 ** (t / d))) / SR; return fade(filt(np.sin(2 * np.pi * ph) + .3 * saw(ph), 'lowpass', 2600) * (t / d) ** 1.4 * .4, .012)
def sub(d=1.1): t = tt(d); return tail(np.sin(2 * np.pi * (36.7 * t + 60 * .07 * (1 - np.exp(-t / .07)))) * np.exp(-t / .36) * .95, .05)
def glideup(d):                                               # a soft tone that slides with the windows
    t = tt(.36); u = t / .36; h = 1 - np.exp(-t / .07); w = 440 * 2 ** ((h if d > 0 else 1 - h) * 7 / 12); return fade(np.sin(2 * np.pi * np.cumsum(w) / SR) * np.exp(-t / .12), .008)
def riser(d): u = np.arange(int(d * SR)) / int(d * SR); x = np.stack([filt(rng.standard_normal(len(u)), 'highpass', 1500) for _ in '12'], 1); return fade(x * (u ** 2.6 * .11)[:, None], .006)

# ---- harmony: Gmaj7 A6 F#m7 Bm7, home to D at the end
CH = {'G': (31, [59, 62, 66, 69]), 'A': (33, [57, 61, 64, 71]), 'F': (30, [57, 61, 64, 69]), 'B': (35, [57, 62, 66, 69]), 'D': (26, [57, 62, 66, 69]), 'E': (28, [59, 62, 66, 67])}
# two-second bars from the first frame to the last
end = TL['end']; BS = [float(x) for x in np.arange(0, DUR + 2, 2)]; bars = len(BS); eb = BS.index(end)
idx = lambda t: min(int(np.searchsorted(BS, t + 1e-6, 'right')) - 1, bars - 1); blen = lambda b: 2.
prog = ['D'] + ['B', 'G', 'D', 'A'] * 8; prog = prog[:bars]
prog[eb - 2] = 'G'; prog[eb - 1] = 'A'
for b in range(eb, bars): prog[b] = 'D'
chord = lambda t: CH[prog[idx(t)]]
drop, pull, back = TL['drop'], TL['off'], TL['back'][0]
cuts = [TL['s%d' % k] for k in range(2, 9)]
quiet = lambda t: pull - 1e-6 <= t < back - 1e-6              # the screens are dark: no kick, no bass
half = lambda t: TL['s4'] - 1e-6 <= t < TL['ws4'] - 1e-6      # the row follows the fingers: the drums hold back
kicks = []
K, C, H1, H2, SH = kick(), clap(), hat(), hat(True), shaker()
def K_(t, g=1.): drums.add(K, t, .92 * g); kicks.append((t, g))
# the opening: one hit, a pulse that opens up, cut for the drop
K_(0); drums.add(crash(1.2), 0, .45)
for i, t in enumerate(np.arange(0, drop, .125)): drums.add(H1 if i % 4 else SH, t, .16 + .3 * t / drop, .3 * (-1) ** i)
for i, t in enumerate(np.arange(0, drop, .25)): keys.add(stab([m + 12 for m in CH['D'][1]], .1, 900 + 2600 * t / drop), t, .3 + .25 * t / drop)
for t in (.5, 1., 1.5): K_(t, .55)
fx.add(riser(1.0), drop - 1.0, 1.)
t = drop; n = 0
while t < end - 1e-6:
    bar = idx(t); b4 = int(round((t - BS[bar]) / .25)); on8 = b4 % 2 == 0
    fillbar = any(abs(t - x) < .5 and t < x for x in cuts + [end])
    if not quiet(t):
        if half(t):
            if b4 in (0, 4): K_(t, .7)
            drums.add(SH, t, .6, -.3); drums.add(SH, t + .125, .32, .3)
            if b4 % 4 == 2: drums.add(click(.6), t, .5, .2)
        else:
            if on8 and not (fillbar and b4 == 6): K_(t)
            if b4 == 3 and bar % 2: K_(t, .55)
            if b4 in (2, 6): drums.add(C, t, .72)
            drums.add(H2 if b4 % 2 else H1, t, .62 if b4 % 2 else .45, .15)
            for q in (0, .125): drums.add(SH, t + q, .7 if q else .4, -.35)
    t += .25; n += 1
for x in cuts:                                                # little fills into each picture
    if x in (TL['s4'], TL['s7'] + 9): continue
    for i in range(3): drums.add(tom(50 - 4 * i), x - .375 + i * .125, .45, .4 - .4 * i)
for x in (drop, TL['row'], TL['s5'], TL['s6'], back, end): drums.add(crash(2.6 if x != end else 3.6), x, .55)
# bass: syncopated, one bar pattern (in 16ths)
for b in range(idx(drop), eb):
    r = CH[prog[b]][0]; r += 12 if r < 30 else 0
    for s, L, o, g in ((0, 3, 0, 1), (3, 1, 12, .7), (6, 2, 0, 1), (8, 1, 0, .8), (10, 2, 7, .85), (12, 2, 12, .75), (14, 2, 0, .9)):
        t = BS[b] + s * .125
        if s * .125 >= blen(b) or t < drop or t >= end or quiet(t) or (half(t) and s not in (0, 6, 8)): continue
        bass.add(bassn(r + o, L * .125 * .94, .9 if not half(t) else .3), t, .62 * g)
# chords: off-beat stabs over a pad
for b in range(idx(drop), eb):
    ms = CH[prog[b]][1]
    for t0 in (BS[b], BS[b] + 1):
        if t0 - BS[b] >= blen(b) or t0 < drop: continue
        q = quiet(t0); keys.add(pad(ms, 1., 700 if q else 1500 if half(t0) else 1900, .03 if not q else .2), t0, .62 if q else .5)
    for s in (2, 5, 10, 13):
        t = BS[b] + s * .125
        if s * .125 < blen(b) and t >= drop and not quiet(t) and not half(t): keys.add(stab([m + 12 for m in ms[1:]] + [ms[0]], .13), t, .42)
# the tune: it glides up in steps of three and comes to rest at the end of every second bar
HOOK = [[(0, 78, 1.5), (3, 81, 1.5), (6, 83, 1.5), (9, 81, 1), (10, 78, 2), (12, 76, 1.5), (14, 74, 1.8)],
        [(0, 76, 1.5), (3, 78, 1.5), (6, 81, 3.5), (12, 78, 3.4)],
        [(0, 74, 1.5), (3, 78, 1.5), (6, 83, 1.5), (9, 81, 1), (10, 78, 2), (12, 76, 1.5), (14, 78, 1.8)],
        [(0, 76, 1.5), (3, 73, 1.5), (6, 76, 3.5), (12, 81, 3.4)]]
shape = {'B': 0, 'G': 2, 'D': 1, 'A': 3, 'F': 2, 'E': 0}
for b in range(idx(drop), eb):
    t0 = BS[b]; busy = TL['s2'] <= t0 < TL['s2'] + 2 or t0 == TL['s3']
    if t0 < drop or half(t0) or busy or t0 == TL['s7']: continue
    for s, m, L in HOOK[shape[prog[b]]]:
        t = t0 + s * .125
        if quiet(t) or t < drop or t >= end - .3: continue
        x = leadn(m, L * .125 * .9); g = .5 if t0 >= back or t0 < TL['s2'] or t0 in (TL['s3'] + 2, TL['s6']) else .34
        lead.add(x, t, g, -.12); lead.add(pluck(m + 12, .5, .5), t, .2, .25); verb.add(x, t, .1)
        for k in (1, 2, 3): lead.add(x, t + .375 * k, g * .24 * .5 ** (k - 1), .6 * (-1) ** k)

# ---- effects on the cues
scale = [62, 64, 66, 69, 71, 74, 76, 78, 81, 83, 86, 88, 90, 93]
def note(t, m, g=.6, pan=0., br=1.): x = pluck(m, .9, br); fx.add(x, t, g, pan); verb.add(x, t, g * .5, pan)
def near(t, i): ms = sorted(m + o for m in chord(t)[1] for o in (0, 12, 24)); return ms[min(i, len(ms) - 1)]
for c in CUES:
    t, k, i = c['t'], c['k'], c.get('i', 0)
    if k == 'impact0': fx.add(sub(.8), t, .7); fx.add(thunk(40), t, .9)
    elif k == 'plane': x = whoosh(c['end'] - t, 320, 2700, .52, g=1.5); fx.add(x, t); verb.add(x, t, .22)
    elif k == 'land1': fx.add(thunk(43), t, 1.); [note(t + j * .03, near(t, 3 + j), .4, -.5 + .25 * j) for j in range(5)]
    elif k == 'key': fx.add(keycap(), t, 1.1, .3); note(t, near(t, 3 + c['n']), .4, .2)
    elif k == 'slide':                                        # up: the air rises; down: it falls
        x = whoosh(.42, 420, 3600, .34 if c['d'] > 0 else .2, -.15, .15, 1.15); fx.add(x if c['d'] > 0 else x * np.linspace(1, .6, len(x))[:, None], t); verb.add(x, t, .2)
        fx.add(glideup(c['d']), t, .34)
    elif k == 'soft': x = pad([74, 78, 81, 86], .22, 2200, .05, .3) * 2.2; fx.add(x, t, .8); verb.add(x, t, 1.1)
    elif k == 'pick': fx.add(click(1.2), t, 1.2, -.5); fx.add(pop(69 + 3 * i), t, .55, -.5)
    elif k in ('cut', 'cut3', 'cut4'): fx.add(sub(.9), t, .5)
    elif k == 'squeeze': fx.add(thunk(50 + 3 * i), t, .8); note(t, [74, 73, 71][i], .55, .2); fx.add(pop(74 - 4 * i), t, .4)
    elif k == 'row': fx.add(whoosh(.6, 380, 4200, .3, .8, -.8, 1.4), t - .06); fx.add(sub(1.), t, .6); [note(t + j * .045, near(t, 2 + j), .5, .7 - .23 * j) for j in range(7)]
    elif k == 'glide': fx.add(whoosh(.4, 500, 2400, .3, -.6, .6, .9), t); fx.add(glideup(-1), t + .02, .26); note(t + .06, near(t, 6 - i), .45, -.3)
    elif k == 'touch': fx.add(thunk(57), t, .45, .5)
    elif k == 'follow':                                       # the tune of the row under the fingers
        d = c['end'] - t; m = 5 if i == 0 else 3
        fx.add(whoosh(d + .25, 260, 1500, .6, .7, -.3, .8), t)
        for j in range(m): note(t + d * (j + .5) / m, near(t, 1 + j + 3 * i), .34, .6 - .25 * j)
    elif k == 'settle': fx.add(thunk(52), t, .6, -.3); note(t, near(t, 6 + i), .5, -.3)
    elif k == 'bind': fx.add(thunk(47 + 3 * i), t, .9, -.4 + .5 * i); fx.add(click(1.), t, .9); note(t, near(t, 4 + 2 * i), .6, -.4 + .5 * i)
    elif k == 'hold': fx.add(sub(.8), t, .5); fx.add(click(1.4), t, 1.3); fx.add(thunk(45), t, .8)
    elif k == 'dir': fx.add(whoosh(.26, 600, 2800, .4, *[(-.5, .5), (0, 0), (.5, -.5), (0, 0)][i], .8), t - .06); fx.add(click(.9), t, .9); note(t, [78, 74, 81, 86][i], .62, [.5, 0, -.5, 0][i])
    elif k == 'hop': fx.add(whoosh(.3, 700, 3200, .5, g=.8), t - .14); fx.add(thunk(49 + 2 * i), t, .85, [0, -.4, .4, 0, -.2][i]); note(t, near(t, [7, 4, 6, 8, 9][i]), .6, [0, -.4, .4, 0, -.2][i])
    elif k == 'turn': fx.add(whoosh(.5, 300, 2600, .45, -.7, .7, 1.4), t - .2); [note(t + j * .035, near(t, 4 + j), .36, -.6 + .3 * j) for j in range(5)]
    elif k == 'poweroff': fx.add(click(1.5), t, 1.6); fx.add(thunk(45), t, 1.); fx.add(powerdown(), t + .01, .95); x = powerdown(); verb.add(x, t, .5)
    elif k == 'wake': fx.add(click(1.2), t, .9); fx.add(powerup(.4), t, .7); note(t, 86, .4)
    elif k == 'home': fx.add(thunk(44 + 2 * i), t, .9, -.6 + .3 * i); note(t, [74, 78, 81, 83, 86][i], .7, -.6 + .3 * i)
    elif k in ('line1', 'line2'): fx.add(thunk(45), t, .6)
    elif k == 'ring': fx.add(thunk(45 + i), t, .75, .7 * (-1) ** i); note(t, scale[i + 3], .5, .7 * (-1) ** i)
    elif k == 'end':                                          # everything has landed: D major, ringing
        K_(t); fx.add(sub(2.), t, .85); fx.add(thunk(38), t, 1.2)
        long = min(4.6, DUR - t - .3); p = pad([50, 57, 62, 66, 69, 74], long * .3, 2600, .006, long * .85) * np.exp(-tt(long * 1.15) / 3.2)[:len(tt(long * .3 + long * .85)), None]; keys.add(p, t, 1.7); verb.add(p, t, .5)
        bass.add(bassn(38, 1.9, .8), t, .6)
        for j, m in enumerate((62, 66, 69, 74, 78, 81, 86)): note(t + j * .0625, m, .5, -.6 + .2 * j)
        for s, m, L in ((4, 81, 1.5), (6, 78, 1), (7, 76, 1), (8, 74, 7)): x = leadn(m, L * .125); lead.add(x, t + s * .125, .42); verb.add(x, t + s * .125, .3)
        note(t + 2, 86, .4, .2); note(t + 2.125, 90, .3, -.2); note(t + 2.25, 93, .3, .1)
        K_(t + 1, .45)
fx.add(riser(.9), back - .9, 1.1); fx.add(riser(1.), TL['row'] - 1., .9); fx.add(riser(1.8), end - 1.8, 1.)

# ---- mix: the kick ducks everything tonal; effects open a small space for themselves
L_ = N + SR * 6; duck = np.ones(L_)
for t, g in kicks:
    i = int(t * SR); d = tt(.3); e = 1 - .62 * g * np.exp(-d / .085) * np.minimum(1, d / .002); m = min(len(e), L_ - i); duck[i:i + m] = np.minimum(duck[i:i + m], e[:m])
env = np.abs(fx.a).max(1); a = np.exp(-1 / (.05 * SR)); env = np.maximum(sosfilt(butter(1, 9 / (SR / 2), output='sos'), env), 0); space = 1 / (1 + 1.5 * env)
ir_t = tt(1.7); ir = np.stack([filt(rng.standard_normal(len(ir_t)), 'bandpass', [280, 7000]) for _ in '12'], 1) * (np.exp(-ir_t / .36) * np.minimum(1, ir_t / .012))[:, None]; ir /= np.sqrt((ir ** 2).sum(0))
send = verb.a + drums.a * .035 + keys.a * .10 + lead.a * .22
wet = np.stack([fftconvolve(send[:, c], ir[:, c])[:L_] for c in (0, 1)], 1)
d2, s2_ = duck[:, None], space[:, None]
mix = drums.a * .85 + filt(drums.a, 'highpass', 3000) * .7 + bass.a * d2 * .85 + filt(bass.a, 'bandpass', [180, 1400]) * d2 * .5 + filt(keys.a, 'highpass', 170) * d2 * s2_ * 1.95 + lead.a * (.4 + .6 * d2) * s2_ * 1.15 + fx.a * .92 + filt(wet, 'highpass', 220) * (.5 + .5 * d2) * .62
mix = filt(mix, 'highpass', 36)[:N]; mix += filt(mix, 'highpass', 5000, 1) * .25
sf.write(f'work/stems-{fmt}-fx.wav', fx.a[:N] * .92 * .5, SR)
# glue, then a look-ahead limiter
def limit(x, ceil, la=.004, rel=.09):
    from scipy.ndimage import minimum_filter1d, uniform_filter1d
    pk = np.abs(x).max(1); g = np.minimum(1, ceil / np.maximum(pk, 1e-9)); w = int(la * SR) * 2 + 1; g = minimum_filter1d(g, w)
    r = np.exp(-1 / (rel * SR)); o = np.empty_like(g); c = 1.
    for i, v in enumerate(g): c = v if v < c else c * r + v * (1 - r); o[i] = c
    return x * uniform_filter1d(o, int(la * SR))[:, None]
from scipy.signal import resample_poly
drive = float(sys.argv[2]) if len(sys.argv) > 2 else .52
y = np.tanh(mix * .8 * drive) / .8
y = limit(y, .665)
y *= np.minimum(1, (N - np.arange(N)) / (.5 * SR))[:, None]
tp = np.abs(resample_poly(y, 4, 1, axis=0)).max(); print('true peak dBTP', round(20 * np.log10(tp), 2))
sf.write(f'work/music-{fmt}.wav', y, SR, subtype='PCM_24')
