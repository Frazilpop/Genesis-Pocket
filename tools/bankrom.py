#!/usr/bin/env python3
"""A 32 MB cartridge for the simulation (tools/bank-test.sh): 64 banks of 512 KB, each with
its number at its end, and a few hundred bytes of 68000 code that look at them.

    python3 -I tools/bankrom.py OUT.bin

The code puts every bank in every window the mapper has (the registers at A130F3 to
A130FF, 080000 to 3FFFFF) and reads the number back. Then it leaves the windows on banks
that differ only in the number's sixth bit from ones nearby and goes on reading them, so
that a save state has them to keep. The screen is green while all is right, and red for
good once a bank is wrong; black, the ROM isn't read at all.
"""
import struct
import sys

BANK, BANKS = 0x80000, 64
VDP_DATA, VDP_CTRL = 0xC00000, 0xC00004
CODE = 0x200
LEFT = {w: 71 - 8 * w for w in range(1, 8)}     # window: the bank it is left on (63, 55 ... 15)

b, labels, fixes = bytearray(), {}, []


def w(*xs):
    for x in xs:
        b.extend(struct.pack('>H', x & 0xFFFF))


def l(x):
    b.extend(struct.pack('>I', x & 0xFFFFFFFF))


def branch(op, to):                             # a 16-bit displacement: 6000 bra, 6600 bne, 51CE dbra d6
    w(op)
    fixes.append((len(b), to))
    w(0)


def mark(bank):
    return 0x42414E00 | bank                    # 'BAN' and the number; its complement after it


def backdrop(colour):
    w(0x23FC); l(0xC0000000); l(VDP_CTRL)       # move.l #CRAM 0,VDP_CTRL
    w(0x33FC, colour); l(VDP_DATA)              # move.w #colour,VDP_DATA


w(0x46FC, 0x2700)                               # move.w #$2700,sr
w(0x23FC); l(0x53454741); l(0xA14000)           # move.l #'SEGA',$A14000
w(0x33FC, 0x0100); l(0xA11100)                  # move.w #$100,BUSREQ: the Z80 stopped, and
w(0x33FC, 0x0100); l(0xA11200)                  # its reset let go, which holds the YM2612 in reset too
for reg in (0x8004, 0x8144, 0x8700, 0x8F02):
    w(0x33FC, reg); l(VDP_CTRL)                 # move.w #reg,VDP_CTRL
w(0x7E01)                                       # moveq #1,d7: the window
labels['window'] = len(b)
w(0x3007, 0xD040)                               # move.w d7,d0; add.w d0,d0
w(0x43F9); l(0xA130F0)                          # lea $A130F0,a1
w(0xD2C0)                                       # adda.w d0,a1: its register
w(0x2207, 0x7413, 0xE5A9)                       # move.l d7,d1; moveq #19,d2; lsl.l d2,d1
w(0x0681); l(BANK - 8)                          # addi.l #$7FFF8,d1
w(0x2441)                                       # movea.l d1,a2: the window's last eight bytes
w(0x7C00 | BANKS - 1)                           # moveq #63,d6: the bank
labels['bank'] = len(b)
w(0x3286)                                       # move.w d6,(a1)
w(0x2612, 0x282A, 0x0004)                       # move.l (a2),d3; move.l 4(a2),d4
w(0x2A3C); l(mark(0))                           # move.l #'BAN'0,d5
w(0x8A06)                                       # or.b d6,d5
w(0xB685); branch(0x6600, 'wrong')              # cmp.l d5,d3; bne wrong
w(0x4685, 0xB885); branch(0x6600, 'wrong')      # not.l d5; cmp.l d5,d4; bne wrong
branch(0x51CE, 'bank')                          # dbra d6,bank
w(0x5247, 0x0C47, 0x0008)                       # addq.w #1,d7; cmpi.w #8,d7
branch(0x6600, 'window')
for window, bank in LEFT.items():
    w(0x33FC, bank); l(0xA130F0 + 2 * window)   # move.w #bank,its register
labels['watch'] = len(b)
for window, bank in LEFT.items():
    w(0x0CB9); l(mark(bank)); l((window + 1) * BANK - 8)    # cmpi.l #mark,the window's end
    branch(0x6600, 'wrong')
backdrop(0x00E0)
branch(0x6000, 'watch')
labels['wrong'] = len(b)
backdrop(0x000E)
branch(0x6000, 'wrong')
for at, to in fixes:
    b[at:at + 2] = struct.pack('>h', labels[to] - at)

rom = bytearray(BANK * BANKS)
rom[0:8] = struct.pack('>II', 0x00FFFE00, CODE)
rom[8:0x100] = struct.pack('>I', CODE + labels['wrong']) * 62
for at, n, s in ((0x100, 16, 'SEGA SSF'), (0x110, 16, '(C)FRAZ 2026.DEC'), (0x120, 48, 'GENESIS POCKET BANK TEST'),
                 (0x150, 48, 'GENESIS POCKET BANK TEST'), (0x180, 14, 'GM 00000000-00'), (0x190, 16, 'J'), (0x1F0, 16, 'JUE')):
    rom[at:at + n] = s.ljust(n).encode()
rom[0x1A0:0x1B0] = struct.pack('>IIII', 0, len(rom) - 1, 0xFF0000, 0xFFFFFF)
rom[CODE:CODE + len(b)] = b
for bank in range(BANKS):
    end = (bank + 1) * BANK
    rom[end - 8:end] = struct.pack('>II', mark(bank), ~mark(bank) & 0xFFFFFFFF)
open(sys.argv[1], 'wb').write(rom)
