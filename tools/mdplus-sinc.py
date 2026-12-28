#!/usr/bin/env python3
"""The filter that takes a CD's 44,100 samples a second to the Pocket's 48,000.

    python3 -I tools/mdplus-sinc.py            write the table into src/fpga/core/mdplus_audio.sv
    python3 -I tools/mdplus-sinc.py --check    say whether it is the one there

An output sample falls 147/160 of a CD's after the one before, so at one of 160 places
between two of them. The table has a windowed sinc of 16 taps at every fourth place, and
mdplus_audio.sv takes the straight line between two of those by adding four look-ups. Half
the places are the other half backwards, so 21 rows of the 41 are kept. Flat to 15 kHz
within 0.1 dB, what it makes up more than 70 dB down there.

Each row adds up to 86/256 of full scale: how loud a CD is beside this core's YM2612, from
MiSTer's MD+ (93/256, set by ear against a console) and the two cores' FM levels, 6,144 and
5,696 for a channel at its loudest.
"""
import math
import re
import sys

TAPS, PLACES, CUTOFF, BETA, LEVEL = 16, 40, 0.95, 6.0, 86 / 256
FILE = 'src/fpga/core/mdplus_audio.sv'


def i0(x):
    s = t = 1.0
    k = 1
    while t > 1e-12 * s:
        t *= (x / 2 / k) ** 2
        s += t
        k += 1
    return s


def row(p):
    out = []
    for t in range(TAPS):
        x = t - (TAPS // 2 - 1) - p / PLACES
        w = i0(BETA * math.sqrt(max(0.0, 1 - (x / (TAPS / 2)) ** 2))) / i0(BETA)
        s = 1.0 if x == 0 else math.sin(math.pi * CUTOFF * x) / (math.pi * CUTOFF * x)
        out.append(s * w)
    k = LEVEL * 32768 / sum(out)
    return [round(v * k) for v in out]


def table():
    lines = []
    for p in range(PLACES // 2 + 1):
        r = row(p)
        lines.append(f"    // {p}/{PLACES}\n    " + ' '.join(f"16'h{v & 0xFFFF:04X}," for v in r[:8]) +
                     '\n    ' + ' '.join(f"16'h{v & 0xFFFF:04X}," for v in r[8:]))
    text = '\n'.join(lines)
    return text[:-1]        # (no comma after the last)


if __name__ == '__main__':
    src = open(FILE).read()
    m = re.search(r'(// tools/mdplus-sinc.py writes from here\n)(.*?)(\n?    // to here)', src, re.S)
    if '--check' in sys.argv[1:]:
        ok = m[2] == table()
        print('mdplus_audio.sv has', 'this table' if ok else 'another table')
        sys.exit(not ok)
    new = src[:m.start(2)] + table() + '\n    ' + src[m.end(2):].lstrip()
    open(FILE, 'w').write(new)
    print('written,', (PLACES // 2 + 1) * TAPS, 'words')
