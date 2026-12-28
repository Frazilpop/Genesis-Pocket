"""A game patched for MD+, as far as the console is concerned: 68000 code written out by
hand, the same way as tools/testrom.py, that sends every command the way the real patches
do, and says what it read.

    python3 -I tools/mdplusrom.py OUT.md

3 MB and a bit: a game with its save RAM banked in over 200000, and its patch's code past
the end, at 300000, called while the RAM is in. What it finds goes to FF1000, a word each
(sim/top/mdplus.svh knows what they should be), and FF0FFE says A55A when it is done.
Nothing in it makes a sound but the music.
"""
import struct
import sys

SIZE = 0x300800
OPEN, COMMAND, STATUS = 0x0003F7FA, 0x0003F7FE, 0x0003F7FC


class Code:
    def __init__(self, org):
        self.org, self.b, self.n = org, bytearray(), 0

    def w(self, *ws):
        for x in ws:
            self.b += struct.pack('>H', x & 0xFFFF)

    def l(self, x):
        self.b += struct.pack('>I', x)

    def move_w(self, v, a):             # move.w #v,a
        self.w(0x33FC, v); self.l(a)

    def move_b(self, v, a):
        self.w(0x13FC, v & 0xFF); self.l(a)

    def note(self, a):                  # move.w a,(a5)+ : read it and write it down
        self.w(0x3AF9); self.l(a)

    def command(self, c):               # as the patches do it: in, the command, out
        self.move_w(0xCD54, OPEN)
        self.move_w(c, COMMAND)
        self.note(STATUS)
        self.move_w(0, OPEN)

    def ms(self, n):                    # move.w #k,d1; dbra d1,* : 10 clocks of 7.67 MHz each
        self.w(0x323C, n * 767); self.w(0x51C9, 0xFFFE)

    def until_over(self):               # tst.w STATUS; bne.s back, with the window open
        self.move_w(0xCD54, OPEN)
        self.w(0x4A79); self.l(STATUS)
        self.w(0x6600 | (-8 & 0xFF))
        self.move_w(0, OPEN)


c = Code(0x200)
c.w(0x46FC, 0x2700)                     # move.w #$2700,sr
c.w(0x1039); c.l(0xA10001)              # TMSS: move.b $A10001,d0; andi.b #$F,d0; beq
c.w(0x0200, 0x000F, 0x670A)
c.w(0x23FC); c.l(0x53454741); c.l(0xA14000)
for v in (0x9F, 0xBF, 0xDF, 0xFF):      # the PSG silent
    c.move_b(v, 0xC00011)
c.w(0x4BF9); c.l(0xFF1000)              # lea $FF1000,a5

# the save RAM in: it is there at 200001, and the ROM still at 300000
c.move_b(0x01, 0xA130F1)
c.move_b(0x5A, 0x200001)
c.w(0x7000)                             # moveq #0,d0
c.w(0x1039); c.l(0x200001)              # move.b $200001,d0
c.w(0x3AC0)                             # move.w d0,(a5)+          0: 005A
c.note(0x300000)                        #                          1: the code's first word, 303C
c.w(0x4EB9); c.l(0x300000)              # jsr $300000
c.w(0x3AC0)                             # move.w d0,(a5)+          2: BEEF
c.move_b(0x00, 0xA130F1)

# the window shut, open, and shut again
c.note(OPEN)                            # 3: the ROM's, 1111
c.note(COMMAND)                         # 4: the ROM's, 3333
c.move_w(0xCD54, OPEN)
c.note(OPEN)                            # 5: CD54
c.note(0x3F7F6)                         # 6: 4241
c.note(0x3F7F8)                         # 7: 5445
c.note(STATUS)                          # 8: 0
c.note(0x3F7F4)                         # 9: the ROM's, 0AAA
c.note(0x40000)                         # 10: the ROM's, 0BBB
c.move_w(0x1234, OPEN)
c.note(OPEN)                            # 11: 1111

c.command(0x1101)                       # 12: 1
c.until_over()
c.ms(6)
c.command(0x1203)                       # 13: 1
c.ms(70); c.ms(60)
c.command(0x1304)                       # 14: 1, fading
c.ms(60)
c.command(0x1600)                       # 15: 0, faded
c.command(0x1400)                       # 16: 1, on
c.ms(20)
c.command(0x1300)                       # 17: 0, stopped
c.ms(12)
c.command(0x1400)                       # 18: 1
c.ms(20)
c.command(0x15C8)                       # 19: 1, softer
c.ms(20)
c.command(0x1209)                       # 20: 1, another track
c.ms(80)
c.command(0x1300)                       # 21: 0
c.ms(10)
c.move_w(0xA55A, 0xFF0FFE)
c.w(0x60FE)                             # bra *

rom = bytearray(SIZE)
rom[0:8] = struct.pack('>II', 0x00FFFE00, 0x200)
for i in range(2, 64):
    rom[i * 4:i * 4 + 4] = struct.pack('>I', 0x200 + len(c.b) - 2)


def text(at, s, n):
    rom[at:at + n] = s.ljust(n).encode('ascii')


text(0x100, 'SEGA MEGA DRIVE', 16)
text(0x120, 'MD+ TEST', 48)
text(0x150, 'MD+ TEST', 48)
text(0x180, 'GM 00000001-00', 14)
text(0x190, 'J', 16)
rom[0x1A0:0x1B0] = struct.pack('>IIII', 0, SIZE - 1, 0xFF0000, 0xFFFFFF)
rom[0x1B0:0x1BC] = b'RA' + struct.pack('>HII', 0xF820, 0x200001, 0x203FFF)
text(0x1F0, 'JUE', 16)
rom[0x200:0x200 + len(c.b)] = c.b
for a, v in ((0x3F7F4, 0x0AAA), (0x3F7F6, 0x0111), (0x3F7F8, 0x0222), (OPEN, 0x1111), (STATUS, 0x2222), (COMMAND, 0x3333), (0x40000, 0x0BBB)):
    rom[a:a + 2] = struct.pack('>H', v)
rom[0x300000:0x300006] = struct.pack('>HHH', 0x303C, 0xBEEF, 0x4E75)     # move.w #$BEEF,d0; rts
open(sys.argv[1], 'wb').write(rom)
