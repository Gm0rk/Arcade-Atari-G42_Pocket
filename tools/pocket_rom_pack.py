#!/usr/bin/env python3
"""
pocket_rom_pack.py - build the Pocket's ROM file for one game from its MRA and the MAME zip

The Pocket has no MRA loader. This script does what Main_MiSTer does with an MRA
(the interleave / map rules of its ROM assembly) and writes one file for data slot 0:

    0x0000  header (4 KB): "G42P", the game's eight configuration bytes (the MRA's
            <rom index="1">, in two words, byte 0 first), the image length
            (32-bit big-endian words; see rtl/pocket/pocket_dl.sv)
    0x1000  the image (MRA <rom index="0">: the SDRAM layout of the MRAs' <romstruct>),
            padded to 4 bytes

Byte 0 of the configuration is the game id (0 Road Riot 4WD, 1 Danger Express, 2
Guardians of the 'Hood). It decides the Pocket core that runs the game (dist/games.json);
each core's bitstream checks the whole configuration against its own and runs only its
game's files.

Usage:
    pocket_rom_pack.py --mra "mra/Road Riot 4WD (04 Dec 1991, conversion kit).mra" --zips /path/to/roms -o roadriot.rom
    pocket_rom_pack.py --mra <mra> --zips <zips> --release release
        (writes release/Assets/<the game's platform>/common/<setname>.rom)

Every <rom> element's md5 attribute is checked against the data that went into it
(Main_MiSTer's check), so a wrong or incomplete zip is reported.

Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
"""

import argparse
import glob
import json
import hashlib
import os
import struct
import sys
import xml.etree.ElementTree as ET
import zipfile
import zlib

HDR_BYTES = 0x1000
MAGIC = 0x47343250          # "G42P"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


class RomZips:
    """Finds ROM files by CRC (then by name) in a list of zip files."""

    def __init__(self, paths):
        self.by_crc, self.by_name = {}, {}
        for p in paths:
            z = zipfile.ZipFile(p)
            for info in z.infolist():
                self.by_crc.setdefault('%08x' % info.CRC, (z, info))
                self.by_name.setdefault(info.filename.split('/')[-1], (z, info))

    def read(self, name, crc):
        hit = self.by_crc.get(crc) or self.by_name.get(name)
        if hit is None:
            raise FileNotFoundError('%s (crc %s) is not in the zips' % (name, crc))
        z, info = hit
        data = z.read(info)
        if crc and '%08x' % (zlib.crc32(data) & 0xffffffff) != crc:
            raise ValueError('%s: CRC mismatch' % name)
        return data


class Loader:
    """Main_MiSTer's ROM assembly for one <rom> element (interleave / map)."""

    def __init__(self):
        self.data = bytearray()
        self.romlen = [0] * 8
        self.unitlen = 1
        self.md5 = hashlib.md5()

    def rom_data(self, buf, mp):
        self.md5.update(buf)
        if not mp:
            mp = 1
        idx, reg = 0, mp
        for _ in range(self.unitlen):
            if reg & 0xF:
                break
            reg >>= 4
            idx += 1
        if idx >= self.unitlen:
            raise ValueError('illegal map')
        offsets, gaps, first, reg = [], 0, True, mp
        for _ in range(self.unitlen):
            if reg & 0xF:
                offsets.append(idx + (reg & 0xF) - 1 + gaps)
                first = False
            elif not first:
                gaps += 1
            reg >>= 4
        pos = 0
        need = self.romlen[idx] + (len(buf) // len(offsets)) * self.unitlen + self.unitlen
        if len(self.data) < need:
            self.data += bytes(need - len(self.data))
        while pos < len(buf):
            for o in offsets:
                self.data[self.romlen[idx] + o] = buf[pos]
                pos += 1
            self.romlen[idx] += self.unitlen

    def result(self):
        return bytes(self.data[:self.romlen[0]]), self.md5.hexdigest()


def load_part(ld, part, zips, mp):
    repeat = int(part.get('repeat', '1'), 0)
    if part.get('name'):
        data = zips.read(part.get('name'), part.get('crc'))
        start = int(part.get('offset', '0'), 0)
        length = int(part.get('length', '0'), 0)
        data = data[start:]
        if length > 0:
            data = data[:length]
    else:
        data = bytes.fromhex(''.join((part.text or '').split()))
    for _ in range(repeat):
        ld.rom_data(data, mp)


def load_rom(rom, zips):
    ld = Loader()
    for node in rom:
        if node.tag == 'interleave':
            out = int(node.get('output'))
            inp = int(node.get('input', '8'))
            ld.unitlen = out // inp
            for i in range(1, 8):
                ld.romlen[i] = ld.romlen[0]
            for part in node:
                load_part(ld, part, zips, int(part.get('map', '0'), 16))
            ld.unitlen = 1
        elif node.tag == 'part':
            load_part(ld, node, zips, 0)
            ld.unitlen = 1
    return ld.result()


def pad4(b):
    return b + bytes(-len(b) % 4)


def pack(mra_path, zip_paths):
    root = ET.parse(mra_path).getroot()
    zips = RomZips(zip_paths)
    streams = {}
    for rom in root.findall('rom'):
        idx = int(rom.get('index'))
        if idx == 1:
            data, _ = load_rom(rom, zips)
            streams[1] = data
        elif idx == 0:
            data, md5 = load_rom(rom, zips)
            want = rom.get('md5')
            if want and want.lower() != md5:
                raise ValueError('index %d: md5 %s, the MRA expects %s (wrong or incomplete zip?)' % (idx, md5, want))
            streams[idx] = data
    for need in (0, 1):
        if need not in streams:
            raise ValueError('the MRA has no <rom index="%d">' % need)
    cfg = streams[1]
    if len(cfg) < 8:
        raise ValueError('<rom index="1"> holds %d bytes, the configuration has 8' % len(cfg))
    img = pad4(streams[0])
    hdr = (struct.pack('>I', MAGIC) + cfg[:8] + struct.pack('>I', len(img))).ljust(HDR_BYTES, b'\0')
    return hdr + img, cfg[:8], len(img), root.findtext('setname')


def main():
    ap = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    ap.add_argument('--mra', required=True, help='the game\'s MRA')
    ap.add_argument('--zips', required=True, nargs='+', help='MAME zip files, or folders holding them')
    ap.add_argument('-o', '--out', help='output file (default: <setname>.rom)')
    ap.add_argument('--release', help="release folder: write Assets/<the game's platform>/common/<setname>.rom in it")
    a = ap.parse_args()

    zip_paths = []
    for z in a.zips:
        zip_paths += sorted(glob.glob(os.path.join(z, '*.zip'))) if os.path.isdir(z) else [z]
    try:
        image, cfg, n0, setname = pack(a.mra, zip_paths)
    except (ValueError, FileNotFoundError, zipfile.BadZipFile) as e:
        sys.exit('error: %s' % e)
    with open(os.path.join(ROOT, 'dist', 'games.json'), encoding='utf-8') as f:
        table = json.load(f)
    core = next((c for c in table['cores'] if cfg[0] in c['game_ids']), None)
    if a.release:
        if core is None:
            sys.exit('error: no core in dist/games.json runs game id %d' % cfg[0])
        folder = os.path.join(a.release, 'Assets', core['platform'], 'common')
        os.makedirs(folder, exist_ok=True)
        out = os.path.join(folder, os.path.basename(a.out) if a.out else '%s.rom' % setname)
    else:
        out = a.out or ('%s.rom' % setname)
    with open(out, 'wb') as f:
        f.write(image)
    print('%s: configuration %s, image %d bytes, file %d bytes' % (out, cfg.hex(' ').upper(), n0, len(image)))
    if core:
        print('runs on the %s core (%s.%s, bitstream %s)' % (core['name'], table['author'], core['shortname'],
                                                           table['bitstreams'][core['bitstream']]))


if __name__ == '__main__':
    main()
