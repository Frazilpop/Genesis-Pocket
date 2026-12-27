"""The Pocket's side of the loader: Chip32, the small machine it runs on, and the files.

    python3 -I sim/loader/chip32.py --dist DIR --slot 0=GAME [--slot 10=SAVE] [--slot 330=BIN] [--out SCRIPT]

Runs core.json's chip32_vm on data.json's slots as Analogue's documents say the Pocket does
(openFPGA docs, Chip32 VM), and writes what reaches the core as a script the bench plays
(sim/top/tb.sv, start_by_loader):

    b N              bitstream N started
    w ADDR DATA      a word written on the bridge
    f SLOT SIZE      a file loaded: Data slot request write with its size, then its bytes
    c                Data slot access all complete, and the Pocket goes on with its start

Stricter than the Pocket where that finds mistakes: memory the program doesn't fill is
random, opening a slot with no file is an error (the Pocket would open its file browser), a
file left open under a LOADF is one, and so is a program that ends well without HOST 0x4002.
Only the instructions a loader has a use for are here; any other stops it.
"""
import json
import random
import sys

MEM = 0x2000


class Stopped(Exception):
    pass


class Pocket:
    def __init__(self, program, cores, slots, files, fail=()):
        """slots: data.json's by id; files: a slot's bytes by its id; fail: (what, slot) that go wrong"""
        rnd = random.Random(32)
        self.m = bytearray(rnd.randrange(256) for _ in range(MEM))
        self.m[:len(program)] = program
        self.cores, self.slots, self.files, self.fail = cores, slots, files, set(fail)
        self.r = [0] * 16
        self.pc, self.z, self.c = 2, False, False
        self.stack = []
        self.open, self.at = None, 0
        self.events, self.lines, self.line = [], [], ''
        self.bitstream, self.went_on = None, False
        self.exit = None
        self.crash = None
        self.steps = 0

    # ---- memory, little end first ----
    def get(self, a, n):
        return int.from_bytes(bytes(self.m[(a + i) % MEM] for i in range(n)), 'little')

    def text(self, a):
        out = ''
        while self.m[a % MEM]:
            out += chr(self.m[a % MEM])
            a += 1
        return out

    def show(self, s):
        for ch in s:
            if ch == '\n':
                self.lines.append(self.line)
                self.line = ''
            else:
                self.line += ch

    def error(self, why):
        """the error vector: a second error ends it"""
        if self.crash:
            raise Stopped(f'{why}, after {self.crash}')
        self.crash = f'{why} at {self.here:04x}'
        self.r_err = self.here
        self.pc = 0

    def run(self):
        while self.exit is None:
            self.steps += 1
            if self.steps > 100000:
                raise Stopped('never ends')
            self.step()
        if self.exit == 0 and not self.went_on:
            raise Stopped('ended well without HOST 0x4002: the Pocket would wait for ever')
        return self

    def imm(self, n):
        v = self.get(self.pc, n)
        self.pc += n
        return v

    def slot_file(self, what, n):
        if n not in self.slots:
            self.error(f'{what} of slot {n}, which data.json has not')
            return None
        return self.files.get(n)

    def step(self):
        self.here = self.pc
        lo, op = self.m[self.pc % MEM], self.m[(self.pc + 1) % MEM]
        self.pc += 2
        x, y, r = lo & 15, lo >> 4, self.r
        if op >= 0x60:                                  # jp, call: condition in the top four bits
            to, cond = ((op << 8 | lo) & 0xFFF) << 1, op >> 4
            take = [True, not self.z, self.z, not self.c, self.c][(cond - 6) if cond < 0xB else (cond - 0xB)]
            if take:
                if cond >= 0xB:
                    self.stack.append(self.pc)
                self.pc = to
        elif op in range(0x08, 0x10) or op in range(0x18, 0x20):
            self.alu(op & 7, x, self.imm(4 if op & 0x10 else 2))
        elif op in range(0x28, 0x30):
            self.alu(op & 7, x, r[y])
        elif op == 0x39:                                # test Rx,Ry: Rx's text, to its end
            a, b = r[x], r[y]
            self.z = self.c = False
            while True:
                if a >= MEM or b >= MEM:
                    break
                if not self.m[a]:
                    self.z = True
                    break
                if not self.m[b]:
                    self.c = True
                    break
                if self.m[a] != self.m[b]:
                    break
                a, b = a + 1, b + 1
        elif op == 0x3A:
            if self.bitstream is None:
                raise Stopped('a word on the bridge with no bitstream in')
            self.events.append(('w', r[x], r[y]))
        elif op == 0x40:
            self.show(self.text(r[x]))
        elif op == 0x41:
            self.show(f'{r[x]:0{2 << y}X}'[-(2 << y):] if y < 3 else str(r[x]))
        elif op == 0x42:
            self.pc = self.stack.pop()
        elif op == 0x45:
            r[x], r[y] = 3, self.r_err
        elif op == 0x46:
            self.exit = lo
        elif op == 0x53:                                # loadf
            if self.open is not None:
                return self.error('LOADF with a file open')
            if self.bitstream is None:
                raise Stopped('LOADF with no bitstream in')
            f = self.slot_file('LOADF', r[x])
            self.z = f is not None and ('load', r[x]) not in self.fail
            if self.z:
                self.events.append(('f', r[x], len(f)))
        elif op == 0x56:                                # open
            if self.open is not None:
                return self.error('OPEN with a file open')
            f = self.slot_file('OPEN', r[x])
            if f is None:
                raise Stopped(f'OPEN of slot {r[x]}, which has no file: the file browser')
            self.z = ('open', r[x]) not in self.fail
            if self.z:
                self.open, self.at, self.open_slot = f, 0, r[x]
                r[y] = len(f)
        elif op == 0x57:
            if self.open is None:
                return self.error('CLOSE with no file open')
            self.open = None
        elif op == 0x58:                                # seek
            if self.open is None:
                return self.error('SEEK with no file open')
            self.z = r[x] <= len(self.open) and ('seek', self.open_slot) not in self.fail
            if self.z:
                self.at = r[x]
        elif op == 0x59:                                # read
            if self.open is None:
                return self.error('READ with no file open')
            part = self.open[self.at:self.at + r[y]]
            self.z = len(part) == r[y] and ('read', self.open_slot) not in self.fail
            for i, v in enumerate(part):
                self.m[(r[x] + i) % MEM] = v
            self.at += len(part)
        elif op == 0x5B:
            if r[x] not in self.cores:
                return self.error(f'CORE {r[x]}, which core.json has not')
            self.bitstream = r[x]
            self.events.append(('b', r[x]))
        elif op == 0x5C:
            if r[x] != 0x4002:
                raise Stopped(f'HOST {r[x]:x}')
            self.went_on = True
            self.events.append(('c',))
        elif op == 0x5D:                                # queryslot
            self.z = r[x] in self.slots and r[x] in self.files
        else:
            raise Stopped(f'instruction {op:02x}{lo:02x} at {self.here:04x} isn\'t here')

    def alu(self, k, x, v):
        a = self.r[x]
        if k == 0:
            n = v
        elif k in (1, 7):
            n = a & v
        elif k == 2:
            n = a | v
        elif k == 3:
            n = a ^ v
        elif k == 4:
            n = a + v
            self.c = n >> 32 != 0
        else:
            n = a - v
            self.c = n < 0
        n &= 0xFFFFFFFF
        self.z = n == 0
        if k < 6:
            self.r[x] = n


def dist(folder):
    core = json.load(open(f'{folder}/core.json'))['core']
    data = json.load(open(f'{folder}/data.json'))['data']['data_slots']
    program = open(f"{folder}/{core['framework']['chip32_vm']}", 'rb').read()
    return program, {int(str(c['id']), 0): c['filename'] for c in core['cores']}, {int(str(s['id']), 0): s for s in data}


def script(p):
    return ''.join({'b': lambda e: f'b {e[1]:x} 0\n', 'w': lambda e: f'w {e[1]:x} {e[2]:x}\n',
                    'f': lambda e: f'f {e[1]:x} {e[2]:x}\n', 'c': lambda e: 'c 0 0\n'}[e[0]](e) for e in p.events)


if __name__ == '__main__':
    args, files, out, folder = sys.argv[1:], {}, None, None
    while args:
        k, v, args = args[0], args[1], args[2:]
        if k == '--dist':
            folder = v
        elif k == '--slot':
            n, path = v.split('=', 1)
            files[int(n, 0)] = open(path, 'rb').read()
        elif k == '--out':
            out = v
        else:
            sys.exit(f'chip32.py: unknown {k}')
    p = Pocket(*dist(folder), files).run()
    if out:
        open(out, 'w').write(script(p))
    else:
        print(script(p), end='')
    for line in p.lines:
        print(f'  on the screen: {line}')
    if p.exit:
        sys.exit(f'chip32.py: the loader stopped the start ({p.crash or "its own message"})')
