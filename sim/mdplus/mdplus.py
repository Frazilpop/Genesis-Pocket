"""The files MD+'s bench plays, and its ears.

    python3 -I sim/mdplus/mdplus.py make DIR          the ROMs' names, .cue and .wav files
    python3 -I sim/mdplus/mdplus.py check DIR HEARD PART   what was heard in one part against them

What should be heard is worked out here from the .wav files on their own: each sample of the
Pocket's 48,000 a second from the 16 of the file's around its moment, with the filter's exact
sinc where the core has a table and a straight line, and the volume, fades and pauses as they
were asked. It has to agree within a few parts in 65,536, sample for sample.
"""
import importlib.util
import math
import os
import random
import struct
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location('sinc', os.path.join(HERE, '../../tools/mdplus-sinc.py'))
sinc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sinc)

GAME = 'Folder/My Game (v1.2) [MD+]'
CUE = ('\ufeffREM COMMENT "FILE of things"\r\n'
       'TITLE "TRACK 02"\r\n'
       'FILE "01.wav" WAVE\r\n  TRACK 01 AUDIO\r\n    INDEX 01 00:00:00\r\n'
       'FILE "Track 02.wav" WAVE\r\n'
       '  TRACK 02 AUDIO\r\n'
       '    INDEX 01 00:00:00\r\n'
       '\r\n'
       'file "Track 03 (a longer name than the others).wav" wave\n'
       '\ttrack 03 audio\n'
       '\t\tindex 00 01:30:00\n'
       '\t\tindex 01 00:00:04\n'
       '\t\trem loop 5\n'
       'FILE "Track 04.wav" WAVE\n  TRACK 4 AUDIO\n    REM NOLOOP\n    INDEX 01 00:00:00\n'
       'FILE "Track 05.wav" WAVE\n  TRACK 05 AUDIO\n    INDEX 01 00:00:00\n'
       'FILE "Track 06.wav" WAVE\n  TRACK 06 AUDIO\n    INDEX 01 00:00:00\n'
       'FILE "Track 07.wav" WAVE\n  TRACK 07 AUDIO\n    REM LOOP\n    INDEX 01 00:00:00\n'
       'FILE "Track 08.wav" WAVE\n  TRACK 08 AUDIO\n    INDEX 01 00:01:02\n'
       'FILE "Track 09.wav" WAVE\n  TRACK 09 AUDIO\n    INDEX 01 00:00:00\n'
       'FILE "Track 10.wav" WAVE\n  TRACK 10 AUDIO\n    INDEX 01 00:00:00\n'
       'FILE Music\\17.wav WAVE\n  TRACK 17 AUDIO\n    INDEX 01 00:00:00').encode()


def tune(n, seed, rate=44100):
    """two sides that are never alike and never the same twice: tones that slide about under 9 kHz"""
    rnd = random.Random(seed)
    sides = []
    for _ in range(2):
        parts = [(rnd.uniform(60, 9000), rnd.uniform(0.3, 3), rnd.uniform(0, 6.28), rnd.uniform(0.05, 0.3)) for _ in range(4)]
        out = []
        ph = [p[2] for p in parts]
        for i in range(n):
            v = 0
            for k, (f, w, _, a) in enumerate(parts):
                ph[k] += 2 * math.pi * f * (1 + 0.1 * math.sin(w * i / rate * 6.28)) / rate
                v += a * math.sin(ph[k])
            out.append(max(-32767, min(32767, round(v * 30000))))
        sides.append(out)
    return list(zip(*sides))


def wav(path, frames, rate=44100, fmt=16, before=(), channels=2, tag=1, after=False, says=0):
    """`after`: another chunk after the sound, which otherwise ends the file; `says`: samples its header has and the file hasn't"""
    data = b''.join(struct.pack('<hh', *f) for f in frames) if channels == 2 else b''.join(struct.pack('<h', f[0]) for f in frames)
    f = struct.pack('<HHIIHH', tag, channels, rate, rate * 2 * channels, 2 * channels, 16)
    f = f.ljust(fmt, b'\0') if fmt != 18 else f + b'\0\0'
    body = b'WAVEfmt ' + struct.pack('<I', len(f)) + f
    for name, b in before:
        body += name + struct.pack('<I', len(b)) + b + b'\0' * (len(b) & 1)
    body += b'data' + struct.pack('<I', len(data) + 4 * says) + data
    if after:
        body += b'LIST' + struct.pack('<I', 6) + b'after!'
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, 'wb').write(b'RIFF' + struct.pack('<I', len(body)) + body)


def make(d):
    f = d + '/Folder/'
    for name in ('plain.md', 'patched, no cue.md', GAME + '.md', 'noext'):
        os.makedirs(os.path.dirname(d + '/' + name), exist_ok=True)
        open(d + '/' + name, 'wb').write(bytes(512))
    open(d + '/' + GAME + '.cue', 'wb').write(CUE)
    open(d + '/noext.cue', 'wb').write(b'FILE Folder/01.wav WAVE\nTRACK 01 AUDIO\nINDEX 01 00:00:00\n')
    wav(f + '01.wav', tune(3000, 1))
    wav(f + 'Track 02.wav', tune(13230, 2), after=True)
    wav(f + 'Track 03 (a longer name than the others).wav', tune(13230, 3), before=[(b'LIST', b'INFOISFT\x0e\0\0\0Lavf60.16.100\0')])
    wav(f + 'Track 04.wav', tune(9600, 4, 48000), rate=48000, before=[(b'junk', b'odd')])
    wav(f + 'Track 05.wav', tune(9000, 5), channels=1)
    wav(f + 'Track 07.wav', tune(44100 * 8, 7))
    wav(f + 'Track 08.wav', tune(50000, 8), fmt=18)
    wav(f + 'Track 09.wav', tune(1777, 9))
    wav(f + 'Track 10.wav', tune(3000, 10), says=5000)
    wav(f + 'Music/17.wav', tune(4001, 17), fmt=40, tag=0xFFFE)


def frames(path):
    b = open(path, 'rb').read()
    at = 12
    while b[at:at + 4] != b'data':
        at += 8 + struct.unpack('<I', b[at + 4:at + 8])[0] + (b[at + 4] & 1)
    n = struct.unpack('<I', b[at + 4:at + 8])[0]
    n = min(n, len(b) - at - 8)         # (one is cut short)
    v = struct.unpack(f'<{n // 2}h', b[at + 8:at + 8 + n])
    return list(zip(v[::2], v[1::2]))


class Player:
    """one track, a sample of the Pocket's at a time"""
    rows = {}

    def __init__(self, src, start=0, loop=None, step=147, volume=256):
        self.src, self.at, self.loop, self.step = src, start, loop, step
        self.past = [(0, 0)] * 16
        self.place = 0
        self.level, self.down, self.fade, self.acc, self.on = 256, False, 0, 0, True
        self.volume = volume

    def copy(self):
        p = Player.__new__(Player)
        p.__dict__.update(self.__dict__)
        p.past = list(self.past)
        return p

    def do(self, c):
        hi, lo = c >> 8, c & 255
        if hi == 0x13:
            self.down, self.fade, self.acc = True, lo, 0
        if hi == 0x14:
            self.down = False
        if hi == 0x15:
            self.volume = lo + (lo >> 7)

    def next(self):
        if not self.on:
            self.level = max(0, self.level - 1)
        elif not self.down:
            self.level = min(256, self.level + 1)
        elif self.level:
            if self.fade == 0:
                self.level -= 1
            else:
                self.acc += 2
                if self.acc >= 5 * self.fade:
                    self.acc -= 5 * self.fade
                    self.level -= 1
        if not self.level:
            return 0.0, 0.0
        self.place += self.step
        if self.place >= 160:
            self.place -= 160
            if self.at < len(self.src):
                s = self.src[self.at]
                self.at += 1
                if self.at == len(self.src) and self.loop is not None:
                    self.at = self.loop
            else:
                s = (0, 0)
            self.past = self.past[1:] + [s]
        r = self.rows.get(self.place)
        if r is None:
            r = self.rows[self.place] = exact(self.place / 160)
        g = self.level * self.volume / 65536
        return g * sum(c * s[0] for c, s in zip(r, self.past)), g * sum(c * s[1] for c, s in zip(r, self.past))


def exact(x0):
    out = []
    for t in range(16):
        x = t - 7 - x0
        w = sinc.i0(sinc.BETA * math.sqrt(max(0.0, 1 - (x / 8) ** 2))) / sinc.i0(sinc.BETA)
        s = 1.0 if x == 0 else math.sin(math.pi * sinc.CUTOFF * x) / (math.pi * sinc.CUTOFF * x)
        out.append(s * w)
    k = sinc.LEVEL / sum(out)
    return [v * k for v in out]


class Ear:
    def __init__(self, path):
        self.h, self.marks = [], []
        for line in open(path):
            if line[0] == '#':
                self.marks.append((len(self.h), line[2:].strip()))
            else:
                a, b = line.split()
                self.h.append((int(a), int(b)))
        self.checks = self.failed = 0
        self.worst = 0.0
        self.held = {}
        for m, (_, t) in enumerate(self.marks):
            if t.startswith('state'):
                self.hold(m)
        self.compared = 0

    def hold(self, m):
        """a state made: one sample is heard over and over from mark m to the next. All but one of them
        out, and what is left should go on as if it had never been"""
        a, b = max(0, self.marks[m][0] - 3), self.marks[m + 1][0]
        i = next(k for k in range(a, b) if len(set(self.h[k:k + 20])) == 1)
        j = i
        while j + 1 < len(self.h) and self.h[j + 1] == self.h[i]:
            j += 1
        if self.h[i] == (0, 0):
            j = b                       # (nothing to be heard: the time it took)
        del self.h[i + 1:j + 1]
        self.held[m] = i
        self.marks = [(k if n <= m else max(i + 1, k - (j - i)), t) for n, (k, t) in enumerate(self.marks)]

    def ok(self, cond, what):
        self.checks += 1
        if not cond:
            self.failed += 1
            print('FAILED:', what)

    def match(self, p, a, b, console=(0, 0)):
        """the greatest difference from sample a up to b"""
        worst = 0.0
        for i in range(a, b):
            want = p.next()
            for s in (0, 1):
                w = max(-32768, min(32767, want[s] + console[s]))
                worst = max(worst, abs(self.h[i][s] - w))
        return worst

    def track(self, m, p, what, until=None, tail=True):
        """the track that mark m asks for, and the commands after it, up to one that `until` names"""
        at = self.marks[m][0]
        n = m + 1
        stop = (lambda t: t.startswith('cmd 11') or t.startswith('cmd 12') or (t.startswith('load') and t[5] != '0') or t in ('ended', 'nothing', 'reset', 'away') or t.startswith('console') or t.startswith('game'))
        # (what came before is hushed in 5 ms: past it, if there was anything)
        i = at
        if any(h != (0, 0) for h in self.h[max(0, at - 4):at + 8]):
            while i < len(self.h) - 20 and any(h != (0, 0) for h in self.h[i:i + 20]):
                i += 1
            at = i
        while i < len(self.h) and self.h[i] == (0, 0):
            i += 1
        best = None
        first = max(at, i - 40)
        for s in range(first, min(i + 4, len(self.h) - 300)):
            e = self.match(p.copy(), s, s + 260)
            if best is None or e < best[0]:
                best = (e, s)
        if best is None:
            self.ok(False, f'{what}: nothing is heard')
            return None
        i = best[1]
        began = i
        worst = 0.0
        while n < len(self.marks):
            t_at, t = self.marks[n]
            if stop(t):
                break
            if t.startswith('state') and self.held[n] >= i:
                w = [int(x, 16) for x in t.split()[1:]]
                worst = max(worst, self.match(p, i, self.held[n] + 1))
                i = self.held[n] + 1
                self.ok((w[3] << 16 | w[4], w[0] & 511) == (p.at, p.level), f'{what}: the state has sample {w[3] << 16 | w[4]} at {w[0] & 511}, and {p.at} at {p.level} was heard')
            if t.startswith('cmd') and t_at > i:
                worst = max(worst, self.match(p, i, t_at - 3))
                i = t_at - 3
                c = int(t.split()[1], 16)
                tries = []
                for late in range(0, 9):
                    q = p.copy()
                    e = self.match(q, i, i + late)
                    q.do(c)
                    e = max(e, self.match(q, i + late, i + late + 400))
                    tries.append((e, late))
                e, late = min(tries)
                worst = max(worst, self.match(p, i, i + late))
                p.do(c)
                i += late
            n += 1
        end = self.marks[n][0] if n < len(self.marks) else len(self.h)
        worst = max(worst, self.match(p, i, end - 2))
        self.compared += end - 2 - began
        self.worst = max(self.worst, worst)
        self.ok(worst <= 6, f'{what}: {end - began} samples, as much as {worst:.1f} from the file')
        return p, began, end


def check(d, heard, part):
    e = Ear(heard)
    f = d + '/Folder/'
    t2, t3 = frames(f + 'Track 02.wav'), frames(f + 'Track 03 (a longer name than the others).wav')
    t4, t7, t8 = (frames(f + f'Track 0{n}.wav') for n in (4, 7, 8))
    t1, t9, t17 = frames(f + '01.wav'), frames(f + 'Track 09.wav'), frames(f + 'Music/17.wav')
    whole = lambda src, start=0, step=147: (lambda: Player(src, start, None, step))
    t8_from = whole(t8, 77 * 588)
    want = {
        'games': [],
        'commands': [
            ('cmd 1102', whole(t2), 'played once'),
            ('cmd 1203', lambda: Player(t3, 4 * 588, 9 * 588), 'round from REM LOOP\'s place, faded, stopped, gone on, its volume changed')],
        'console': [
            ('cmd 1101', whole(t1), 'the console: played once'),
            ('cmd 1203', lambda: Player(t3, 4 * 588, 9 * 588), 'the console: round, faded, on, stopped, on, softer'),
            ('cmd 1209', lambda: Player(t9, 0, 0, volume=201), 'the console: another, as soft as the last was made, stopped')],
        'loaded': [
            ('load', None, 'the console, a state loaded: round, faded, on, stopped, on, softer'),
            ('cmd 1209', lambda: Player(t9, 0, 0, volume=201), 'and another after it')],
        'files': [
            ('cmd 1204', whole(t4, 0, 160), 'REM NOLOOP, at 48,000'),
            ('cmd 1111', whole(t17), 'a name with no quotes, in a folder, from Windows'),
            ('cmd 1108', t8_from, 'INDEX 01 some way in, an 18-byte fmt'),
            ('cmd 1209', lambda: Player(t9, 0, 0), 'the whole of a file round and round'),
            ('cmd 120a', lambda: Player(frames(f + 'Track 10.wav')[:2048], 0, 0), 'a file cut short, round from its last whole reading'),
            ('cmd 1205', None, 'a mono file'),
            ('cmd 1106', None, 'a file that isn\'t there'),
            ('cmd 1263', None, 'a track that isn\'t there')],
        'one on another': [
            ('cmd 1102', 0, ''), ('cmd 1203', 0, ''),
            ('cmd 1108', t8_from, 'the last of three'),
            ('cmd 1102', 'paused', 'stopped before it began, then on'),
            ('cmd 1102', 'console', 'over the console\'s sound')],
        'lost': [
            ('cmd 1108', t8_from, 'no size for the .cue'),
            ('cmd 1102', whole(t2), 'after two commands lost'),
            ('cmd 1108', t8_from, 'after an answer lost'),
            ('cmd 1102', whole(t2), 'over readings that fail'),
            ('cmd 1103', None, 'a .cue that can\'t be read')],
        'memory': [
            ('cmd 1203', lambda: Player(t3, 4 * 588, 9 * 588, volume=193), 'round, faded, a state made in each'),
            ('cmd 1108', lambda: Player(t8, 77 * 588, None, volume=193), 'a state made before it began'),
            ('cmd 1107', lambda: Player(t7, 0, 0, volume=193), 'another, before a state is loaded'),
            ('load', None, 'round, from a state'),
            ('load', None, 'in a fade, from a state, and on'),
            ('load', None, 'waiting, from a state, and on'),
            ('load', None, 'not yet begun, from a state')],
        'memory again': [
            ('cmd 1203', lambda: Player(t3, 4 * 588, 9 * 588, volume=193), 'a state made as it plays, and in a fade'),
            ('cmd 1107', lambda: Player(t7, 0, 0, volume=193), 'another'),
            ('load', None, 'a state with no track'),
            ('cmd 1107', lambda: Player(t7, 0, 0, volume=193), 'over a state from before these words'),
            ('load', 0, ''), ('load', None, 'one state on another'),
            ('load', 0, ''), ('cmd 1102', lambda: Player(t2, volume=193), 'a command on a state'),
            ('load', None, 'a state at its track\'s end'),
            ('cmd 1107', 0, ''),
            ('load', None, 'waking')],
        'long': [('cmd 1107', 'long', 'the ring round and round, the Pocket away')],
        'slow': [('cmd 1102', 'slow', 'read slower than it plays')],
        'another': [
            ('cmd 1207', lambda: Player(t7, 0, 0), 'REM LOOP with no number'),
            ('cmd 1108', t8_from, 'after another game'),
            ('cmd 1207', lambda: Player(t7, 0, 0), 'before a game that comes over a command'),
            ('cmd 1101', whole(t1), 'a ROM with no extension')],
    }[part.replace('longest', 'long')]
    plays = [i for i, (_, t) in enumerate(e.marks) if t.startswith(('cmd 11', 'cmd 12')) or (t.startswith('load') and t[5] != '0')]
    e.ok([e.marks[i][1][:len(w[0])] for i, w in zip(plays, want)] == [w[0] for w in want] and len(plays) == len(want), 'the tracks asked for are the ones looked for')
    # up to the first track there is nothing
    e.ok(all(h == (0, 0) for h in e.h[:e.marks[plays[0]][0] if plays else len(e.h)]), 'silence until a track is played')
    for m, (_, how, what) in zip(plays, want):
        at = e.marks[m][0]
        end = e.marks[m + 1][0] if m + 1 < len(e.marks) else len(e.h)
        if how == 0:
            continue
        if e.marks[m][1].startswith('load'):
            w = [int(x, 16) for x in e.marks[m][1].split()[1:]]
            on, down, loop, placed, level = w[0] >> 13 & 1, w[0] >> 12 & 1, w[0] >> 11 & 1, w[0] >> 10 & 1, w[0] & 511
            k, vol, at = w[1] >> 8, w[1] & 255, w[3] << 16 | w[4]
            if not on or (k == 2 and at >= len(t2)):
                e.ok(all(h == (0, 0) for h in e.h[e.marks[m][0] + 262:end]), f'{what}: silence')
                continue
            # (what each track is, by its number: its sound, where it starts, where it goes round to)
            src, start, back = {3: (t3, 4 * 588, 9 * 588), 8: (t8, 77 * 588, 0)}[k]
            p = Player(src, at if placed else start, back if loop else None, volume=vol + (vol >> 7))
            p.down, p.fade = bool(down), w[2] >> 8
            p.level = (level if down else 0) if placed else 256
            on = m
            if down and level == 0:
                on = next(j for j in range(m, len(e.marks)) if e.marks[j][1] == 'cmd 1400')
                e.ok(all(h == (0, 0) for h in e.h[e.marks[m][0] + 262:e.marks[on][0]]), f'{what}: silence while it waits')
                p.down = False
            r = e.track(on, p, what)
            if r and not loop:
                e.ok(r[0].at == len(src), f'{what}: to its last sample')
            continue
        if how is None:         # what was playing is hushed in 256 samples, and nothing comes
            e.ok(all(h == (0, 0) for h in e.h[at + 262:end]), f'{what}: silence')
        elif how == 'paused':
            on = m + 2
            assert e.marks[on][1] == 'cmd 1400'
            e.ok(all(h == (0, 0) for h in e.h[at:e.marks[on][0]]), f'{what}: silence while it waits')
            p = Player(t2)
            p.level = 0
            e.track(on, p, what)
        elif how == 'console':
            c = (30720, -30720)
            p0 = [c if h == c else h for h in e.h[at:end]]
            i = next(k for k, h in enumerate(p0) if h != c)
            best = min((e.match(Player(t2), s, s + 260, c), s) for s in range(at + i - 40, at + i + 3))
            worst = e.match(Player(t2), best[1], end - 6, c)
            full = sum(h[0] == 32767 or h[1] == -32768 for h in e.h[at:end])
            e.ok(worst <= 6, f'{what}: as much as {worst:.1f} out')
            e.ok(full > 50, f'{what}: held at full scale, {full} samples')
            reset = next(k for k in range(m, len(e.marks)) if e.marks[k][1] == 'reset')
            r = e.marks[reset][0]
            e.ok(any(h != (0, 0) for h in e.h[r - 100:r]) and all(h == (0, 0) for h in e.h[r + 262:r + 400]), 'Reset Core stops it')
        elif how == 'long':
            p, _, _ = e.track(m, Player(t7, 0, 0), what)
            away = next(k for k in range(m, len(e.marks)) if e.marks[k][1] == 'away')
            stop = next(k for k in range(m, len(e.marks)) if e.marks[k][1] == 'cmd 1300')
            a, b = e.marks[away][0], e.marks[stop][0]
            worst = e.match(p, a - 2, b - 2)
            e.compared += b - a
            e.ok(worst <= 6, f'{what}: {b - a} samples more, as much as {worst:.1f} from the file')
        elif how == 'slow':     # with gaps: every sample still comes, so the sound's energy does
            got = sum(h[0] ** 2 for h in e.h[at:e.marks[m + 1][0]])
            p = Player(t2)
            ref = sum(p.next()[0] ** 2 for _ in range(14500))
            gaps = sum(h == (0, 0) for h in e.h[at:e.marks[m + 1][0]])
            e.ok(abs(got / ref - 1) < 0.05 and gaps > 2000, f'{what}: {got / ref:.3f} of the sound, {gaps} samples of silence')
        else:
            r = e.track(m, how(), what)
            if r and e.marks[m + 1][1] == 'ended':
                p, a, b = r
                e.ok(p.at == len(p.src) and all(h == (0, 0) for h in e.h[b + 40:e.marks[min(m + 2, len(e.marks) - 1)][0]]), f'{what}: to its last sample ({p.at} of {len(p.src)}), then silence')
    print(f'{part}, heard: {e.checks} checks, {e.failed} failed; {e.compared} samples compared, {e.worst:.1f} at the most from what they should be')
    return e.failed != 0


if __name__ == '__main__':
    if sys.argv[1] == 'make':
        make(sys.argv[2])
    else:
        sys.exit(check(*sys.argv[2:5]))
