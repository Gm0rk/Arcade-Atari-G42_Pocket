#!/usr/bin/env python3
"""
make_test_rom.py - the Pocket system simulation's ROM file: a 68000 test program

Writes test_rom.hex (the data slot 0 file as 32-bit bridge words, one per line, for
$readmemh in tb_pocket.sv) and test_rom.rom (the same bytes, the format of
tools/pocket_rom_pack.py: a 4 KB "G42P" header, then the image).

The program runs from the PSRAM (the 68000 program ROM on the Pocket) and checks the
memories the Pocket port moved or added, writing what it found where the testbench
looks:
    work RAM in SRAM ($FF8000-$FFFFFF): words, bytes, and the stack (jsr/rts)
    work RAM in block RAM ($FF1000)
    the 4 KB RAM at $E80000 (SRAM)
    the palette ($FC0010), read back
    the EEPROM: unlock ($E00060), write $C3 at $FA0020 (byte $10), read back
Result words at $FF1F00 (block RAM): one per check, $600D passed, $BADx failed; then
$FF1FFC = $600DC0DE when the program has finished. The watchdog is kicked throughout.

The header's configuration is Danger Express's (no SLOOP, no ASIC65, no ADC), the
simplest board; the image is the program only (64 KB): the SDRAM self-test and the
object prescan then read zeros, as they would for an empty set.

Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
"""
import struct, os

CFG = bytes([0x01, 0x00, 0x00, 0x04, 0x00, 0x3F, 0x10, 0x00])   # Danger Express
IMAGE = 0x10000

class Asm:
    def __init__(self, org):
        self.pc = org; self.words = {}; self.labels = {}; self.fix = []
    def w(self, *ws):
        for x in ws:
            self.words[self.pc] = x & 0xFFFF; self.pc += 2
    def l(self, x): self.w(x >> 16, x)
    def label(self, n): self.labels[n] = self.pc
    def dbra(self, d, lab):
        self.w(0x51C8 | d); self.fix.append((self.pc, lab, 16)); self.w(0)
    def bcc(self, op, lab):          # 8-bit displacement
        self.fix.append((self.pc, lab, 8)); self.w(op)
    def resolve(self):
        for at, lab, bits in self.fix:
            if bits == 16:
                self.words[at] = (self.labels[lab] - at) & 0xFFFF
            else:
                d = self.labels[lab] - (at + 2)
                assert -128 <= d <= 127 and d != 0
                self.words[at] |= d & 0xFF

def pat_sram(i): return ((i * 0x0101) ^ 0x5A5A) & 0xFFFF
def pat_bram(i): return ((i * 0x0103) ^ 0xA5A5) & 0xFFFF

def build():
    a = Asm(0x400)
    RES = 0xFF1F00
    def result_ok(n):  a.w(0x33FC, 0x600D); a.l(RES + 2 * n)        # move.w #$600D,RES+2n
    def result_bad(n): a.w(0x33FC, 0xBAD0 | n); a.l(RES + 2 * n)
    def kick():        a.w(0x33C0); a.l(0xE03800)                    # move.w d0,$E03800
    def check(n, lab_ok):
        # after a cmp: bne fail_n (bad), else ok
        a.bcc(0x6600, 'bad%d' % n); result_ok(n); a.bcc(0x6000, lab_ok)
        a.label('bad%d' % n); result_bad(n); a.label(lab_ok)

    a.w(0x46FC, 0x2700)                       # move.w #$2700,sr
    kick()
    # 1: fill SRAM $FF8000, 256 words
    a.w(0x41F9); a.l(0xFF8000)                # lea $FF8000,a0
    a.w(0x303C, 255)                          # move.w #255,d0
    a.w(0x7200)                               # moveq #0,d1
    a.label('f1')
    a.w(0x3401)                               # move.w d1,d2
    a.w(0x0A42, 0x5A5A)                       # eori.w #$5A5A,d2
    a.w(0x30C2)                               # move.w d2,(a0)+
    a.w(0x0641, 0x0101)                       # addi.w #$0101,d1
    a.dbra(0, 'f1')
    kick()
    # 2: fill block RAM $FF1000, 256 words
    a.w(0x43F9); a.l(0xFF1000)                # lea $FF1000,a1
    a.w(0x303C, 255)
    a.w(0x7200)
    a.label('f2')
    a.w(0x3401)
    a.w(0x0A42, 0xA5A5)
    a.w(0x32C2)                               # move.w d2,(a1)+
    a.w(0x0641, 0x0103)                       # addi.w #$0103,d1
    a.dbra(0, 'f2')
    kick()
    # 3: sums through a subroutine (the stack is in SRAM)
    a.w(0x4EB9); a.l(0x800)                   # jsr sums
    sum_s = sum(pat_sram(i) for i in range(256)) & 0xFFFF
    sum_b = sum(pat_bram(i) for i in range(256)) & 0xFFFF
    a.w(0x0C43, sum_s)                        # cmpi.w #sum_s,d3
    check(1, 'ok1')
    a.w(0x0C44, sum_b)                        # cmpi.w #sum_b,d4
    check(2, 'ok2')
    kick()
    # 4: SRAM byte writes: $FF8401 = $12, $FF8400 = $34 -> word $3412
    a.w(0x13FC, 0x0012); a.l(0xFF8401)        # move.b #$12,$FF8401
    a.w(0x13FC, 0x0034); a.l(0xFF8400)        # move.b #$34,$FF8400
    a.w(0x3639); a.l(0xFF8400)                # move.w $FF8400,d3
    a.w(0x0C43, 0x3412)
    check(3, 'ok3')
    # 5: RAM at $E80000 (SRAM)
    a.w(0x33FC, 0x1357); a.l(0xE80FFE)        # move.w #$1357,$E80FFE
    a.w(0x33FC, 0x2468); a.l(0xE80000)        # move.w #$2468,$E80000
    a.w(0x3639); a.l(0xE80FFE)                # move.w $E80FFE,d3
    a.w(0x0C43, 0x1357)
    check(4, 'ok4')
    # 6: palette entry 8
    a.w(0x33FC, 0x7C1F); a.l(0xFC0010)        # move.w #$7C1F,$FC0010
    a.w(0x3639); a.l(0xFC0010)
    a.w(0x0C43, 0x7C1F)
    check(5, 'ok5')
    # 7: EEPROM byte $10 = $C3 (unlock first), read back (low byte)
    a.w(0x33C0); a.l(0xE00060)                # move.w d0,$E00060
    a.w(0x33FC, 0x00C3); a.l(0xFA0020)        # move.w #$00C3,$FA0020
    a.w(0x3639); a.l(0xFA0020)                # move.w $FA0020,d3
    a.w(0x0243, 0x00FF)                       # andi.w #$00FF,d3
    a.w(0x0C43, 0x00C3)
    check(6, 'ok6')
    # done
    a.w(0x23FC); a.l(0x600DC0DE); a.l(0xFF1FFC)   # move.l #$600DC0DE,$FF1FFC
    a.label('idle')
    kick()
    a.bcc(0x6000, 'idle')

    # sums: d3 = sum of $FF8000 words, d4 = sum of $FF1000 words
    a.pc = 0x800
    a.w(0x41F9); a.l(0xFF8000)
    a.w(0x43F9); a.l(0xFF1000)
    a.w(0x303C, 255)
    a.w(0x7600)                               # moveq #0,d3
    a.w(0x7800)                               # moveq #0,d4
    a.label('s1')
    a.w(0x3418)                               # move.w (a0)+,d2
    a.w(0xD642)                               # add.w d2,d3
    a.w(0x3419)                               # move.w (a1)+,d2
    a.w(0xD842)                               # add.w d2,d4
    a.dbra(0, 's1')
    a.w(0x4E75)                               # rts

    # an unexpected exception: $BADF at $FF1FF0, stop
    a.pc = 0xA00
    a.w(0x33FC, 0xBADF); a.l(0xFF1FF0)
    a.label('hang')
    a.bcc(0x6000, 'hang')
    a.resolve()

    img = bytearray(IMAGE)
    struct.pack_into('>II', img, 0, 0x00FFFFF0, 0x00000400)   # SSP, PC
    for v in range(2, 64):
        struct.pack_into('>I', img, v * 4, 0xA00)
    for addr, w in a.words.items():
        struct.pack_into('>H', img, addr, w)
    return bytes(img)

def main():
    here = os.path.dirname(os.path.abspath(__file__))
    img = build()
    hdr = struct.pack('>I', 0x47343250) + CFG + struct.pack('>I', len(img))
    data = hdr.ljust(0x1000, b'\0') + img
    with open(os.path.join(here, 'test_rom.rom'), 'wb') as f:
        f.write(data)
    with open(os.path.join(here, 'test_rom.hex'), 'w') as f:
        for i in range(0, len(data), 4):
            f.write('%08x\n' % struct.unpack('>I', data[i:i + 4])[0])
    print('test_rom.hex: %d words (header + %d byte image)' % (len(data) // 4, len(img)))

if __name__ == '__main__':
    main()
