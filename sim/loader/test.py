"""The loader on a Pocket of its own (chip32.py): what it starts, what it loads, and what it
does when the card lets it down. Run by tools/loader-test.sh, with any games to try too."""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from chip32 import Pocket, Stopped, dist  # noqa: E402

DIST = 'dist/Cores/frazilpop.Genesis'
program, cores, slots = dist(DIST)
checks = failed = 0


def ok(cond, what):
    global checks, failed
    checks += 1
    if not cond:
        failed += 1
        print('FAILED:', what)


def game(serial='T-00000 ', size=0x4000):
    g = bytearray(size)
    g[0x183:0x183 + len(serial)] = serial.encode()
    return bytes(g[:size])


def run(files, fail=()):
    p = Pocket(program, cores, slots, files, fail)
    p.run()
    return p


def whole(files, bitstream, what):
    """a start that goes right: the bitstream, the core in reset, the ROM's size in the table
    before the ROM, each file once and in data.json's order, then all complete"""
    p = run(files)
    e = p.events
    ok(p.exit == 0 and not p.lines and not p.line, f'{what}: it starts, with nothing on the screen')
    ok(e[0] == ('b', bitstream), f'{what}: bitstream {bitstream}, first of all ({e[0]})')
    ok(sum(x[0] == 'b' for x in e) == 1, f'{what}: one bitstream')
    ok(e[1] == ('w', 0xF8000000, 0x434D0010), f'{what}: the core put into reset next')
    rom = e.index(('f', 0, len(files[0])))
    ok(('w', 0xF8002000, 0) in e[:rom] and ('w', 0xF8002004, len(files[0])) in e[:rom], f'{what}: the ROM in the table before it goes in')
    ok([x[1:] for x in e if x[0] == 'f'] == [(n, len(files[n])) for n in slots if n in files], f'{what}: every file, once, in order')
    ok(e[-1] == ('c',) and sum(x[0] == 'c' for x in e) == 1, f'{what}: then all complete')
    ok(not any(x[0] == 'w' and x[1] == 0xF800200C for x in e), f'{what}: the save\'s size in the table is the core\'s to write')
    return p


# which bitstream: the serials core_top.sv has only in the one with the SVP
src = open('src/fpga/core/core_top.sv').read()
part = src[src.index('`ifdef SVP_CHIP'):]
svp = re.findall(r'cart_id == "(.{8})"', part[:part.index('`endif')])
others = sorted(set(re.findall(r'cart_id(?:\[63:8\])?\s*==\s*"(.+?)"', src)) - set(svp))
ok(sorted(svp) == ['G-7001  ', 'MK-1229 '], f'core_top.sv\'s SVP serials: {svp}')
for s in svp:
    whole({0: game(s)}, 1, s)
for s in others + ['MK-1229', 'MK-12290', 'MK-1228 ', 'G-7001 -', 'G-7001', ' MK-1229', 'mk-1229 ', '\xff' * 8]:
    p = Pocket(program, cores, slots, {0: game().replace(b'T-00000 ', s.encode('latin-1').ljust(8, b'\0')[:8])}).run()
    ok(p.bitstream == 0, f'{s!r}: the main bitstream')

# the files there and not
save, short, anz = bytes(0x20000), bytes(0x1FFF), bytes(4)
for s, n in (('T-00000 ', 0), ('MK-1229 ', 1)):
    whole({0: game(s), 10: save}, n, f'{s} with a save')
    whole({0: game(s), 10: short}, n, f'{s} with an emulator\'s short save')
    whole({0: game(s), 330: anz}, n, f'{s} with analogizer.bin')
    whole({0: game(s), 10: save, 330: anz}, n, f'{s} with both')
for size in (0, 1, 0x182, 0x183, 0x18A):
    whole({0: game(size=size)}, 0, f'a file of {size} bytes, too short for a serial')
whole({0: game('MK-1229 ', 0x18B)}, 1, 'the shortest file with a serial')

# the card letting it down: never a start with the save left out
both = {0: game(), 10: save, 330: anz}
for f, line in ((('open', 0), 'The game couldn\'t be read.'), (('load', 0), 'The game couldn\'t be read.'),
                (('load', 10), 'The save couldn\'t be read. Try again.')):
    p = run(both, [f])
    ok(p.exit == 1 and p.lines == [line] and ('c',) not in p.events, f'{f[0]} of slot {f[1]} fails: "{line}" and no start ({p.exit}, {p.lines})')
for f in (('open', 330), ('load', 330)):
    p = run(both, [f])
    ok(p.exit == 0 and not p.lines and ('f', 10, len(save)) in p.events, f'{f[0]} of analogizer.bin fails: the game starts without it')
for f in (('seek', 0), ('read', 0)):
    ok(run(both, [f]).bitstream == 0, f'{f[0]} for the serial fails: the main bitstream')

# an error in the program itself says where
p = Pocket(program[:4] + b'\x00\x57' + program[6:], cores, slots, both)    # CLOSE with nothing open
p.run()
ok(p.exit == 1 and p.lines == ['Loader error 0x03 at 0x0004'], f'an error in the program: {p.lines}')

# core.json and the files beside it, by Analogue's rules
ok(sorted(cores) == [0, 1] and len(set(cores.values())) == 2, f'core.json\'s bitstreams: {cores}')
ok(all(len(f) <= 15 for f in list(cores.values()) + ['loader.bin']), 'file names of 15 characters at most')
ok(len(program) < 0x1B00, 'the program ends before its buffer')
for m in re.findall(rb'[ -~]{12,}', program):
    ok(len(m) <= 40, f'a message of {len(m)} characters')

for path in sys.argv[1:]:
    g = open(path, 'rb').read()
    p = whole({0: g}, int(g[0x183:0x18B].decode('latin-1') in svp), os.path.basename(path))
    print(f'  {os.path.basename(path)}: {cores[p.bitstream]}')

print(f'loader-test: {checks} checks, {failed} failed')
sys.exit(failed != 0)
