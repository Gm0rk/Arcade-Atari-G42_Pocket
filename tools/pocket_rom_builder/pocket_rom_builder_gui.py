#!/usr/bin/env python3
"""Pocket ROM Builder for the Atari G42 Pocket cores: .rom files made from MAME zips by the cores' MRA files.

An MRA says how a game's ROM is laid out: which files, from which zips, in what order, interleaved how. This
tool reads a folder of MRAs, finds each game's files in your zips the way MiSTer does (in the zips the MRA names,
by CRC, then by name), checks the MD5 the MRA gives, and writes one .rom per game in the layout the Atari G42
cores load: a 4 KB "G42P" header holding the game's configuration (<rom index="1">), then its ROM image
(<rom index="0">). Only Atari G42 MRAs are listed. Each game has its own Pocket core, so by default the files
go to Assets/<platform>/common under the output folder (the SD card's root): g42_roadriot for Road Riot 4WD,
g42_guardian for Guardians of the 'Hood, g42_dangerex for Danger Express.

Needs Python 3.9+ and PyQt6 (pip install PyQt6). Settings are kept in pocket_rom_builder_settings.json beside
this file.
"""
import hashlib
import html
import json
import os
import re
import struct
import sys
import threading
import traceback
import xml.etree.ElementTree as ET
import zipfile
import zlib

from PyQt6.QtCore import QByteArray, Qt, QThread, QTimer, QUrl, pyqtSignal
from PyQt6.QtGui import QColor, QDesktopServices, QFont
from PyQt6.QtWidgets import (QAbstractItemView, QApplication, QCheckBox, QComboBox, QFileDialog,
                             QGridLayout, QGroupBox, QHBoxLayout, QHeaderView, QLabel, QLineEdit, QListWidget,
                             QMainWindow, QMessageBox, QPlainTextEdit, QProgressBar, QPushButton, QSplitter,
                             QTreeWidget, QTreeWidgetItem, QVBoxLayout, QWidget)

APP = 'Pocket ROM Builder (Atari G42)'
VERSION = '1.0'
SETTINGS = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'pocket_rom_builder_settings.json')
BAD_CHARS = '<>:"/\\|?*'
GREEN, RED, ORANGE, GREY, BLUE = '#2e7d32', '#e53935', '#ef6c00', '#888888', '#1565c0'
NAMINGS = (('name', 'Game name', "Guardians of the 'Hood.rom"), ('set', 'Set name', 'guardian.rom'),
           ('mra', 'MRA file name', "Guardians of the 'Hood.rom"))
FIELDS = ('platform', 'game', 'core', 'setname', 'parent', 'name', 'year', 'manufacturer')
DEFAULT_PATTERN = 'Assets/{platform}/common'

# ---- the Atari G42 cores' file (rtl/pocket/pocket_dl.sv; the same bytes as tools/g42_rom_format.py and
#      tools/pocket_rom_pack.py): all words 32-bit big-endian
#   0x0000  header, 4 KB: "G42P", the MRA's eight configuration bytes (<rom index="1">, byte 0 first), the
#           image's length, zeros
#   0x1000  the image (<rom index="0">), padded to 4 bytes
# Configuration byte 0 is the game id: it decides the core (and its Assets folder). Each core's bitstream checks
# the whole configuration against its own and won't start another game's file (a red screen).
INDEXES = (0, 1)
G42_MAGIC, G42_HEADER, G42_CFG = 0x47343250, 0x1000, 8      # "G42P", 4 KB, g42_cfg_t
G42_GAMES = {0: ('Road Riot 4WD', 'g42_roadriot'), 1: ('Danger Express', 'g42_dangerex'),
             2: ("Guardians of the 'Hood", 'g42_guardian')}     # game id -> (game, platform), as dist/games.json


def g42_config(mra):
    """The eight configuration bytes of an Atari G42 MRA's <rom index="1"> (written in the MRA), or None: not an
    Atari G42 MRA (its <rbf> names another core, or it has no such configuration)."""
    rbf = re.sub(r'[^a-z0-9]', '', (mra.findtext('rbf') or '').lower())
    if rbf and 'g42' not in rbf:
        return None             # e.g. Atari G1 MRAs: their nine bytes also start with a game id
    for rom in mra.findall('rom'):
        if rom.get('index') == '1':
            try:
                b = mra_hex(''.join(p.text or '' for p in rom.iter('part')))
            except ValueError:
                return None
            return b[:G42_CFG] if len(b) >= G42_CFG and b[0] in G42_GAMES else None
    return None


def g42_file(streams):
    """The file the Atari G42 cores load: the 4 KB header, then the image padded to 4 bytes."""
    cfg, img = streams.get(1), bytes(streams[0])
    if cfg is None or len(cfg) < G42_CFG:
        raise ValueError('<rom index="1"> holds no configuration (8 bytes): not an Atari G42 MRA')
    img += bytes(-len(img) % 4)
    return (struct.pack('>I', G42_MAGIC) + bytes(cfg[:G42_CFG]) + struct.pack('>I', len(img))).ljust(
        G42_HEADER, b'\0') + img


def g42_describe(cfg):
    """'Guardians of the 'Hood, SLOOP 2, 4750 objects' from the configuration bytes."""
    if not cfg or len(cfg) < G42_CFG:
        return ''
    return '%s, SLOOP %d, %d objects' % (G42_GAMES.get(cfg[0], ('game id %d' % cfg[0],))[0], cfg[1],
                                         cfg[6] << 8 | cfg[7])


# ================================================================ the engine (no Qt)

def clean_name(s):
    return ''.join('-' if c in BAD_CHARS else c for c in (s or '')).strip().rstrip('.')


def same_path(a, b):
    return os.path.normcase(os.path.normpath(a)) == os.path.normcase(os.path.normpath(b))


def pkey(path):
    return os.path.normcase(os.path.normpath(path)) if path else ''


def zip_key(name):
    """A zip's name as the MRA gives it -> the file name looked up: 'roms/GUARDIAN' -> 'guardian.zip'."""
    n = (name or '').strip().replace('\\', '/').split('/')[-1].lower()
    return '' if not n else n if n.endswith('.zip') else n + '.zip'


def zip_list(text):
    """The zips an MRA's zip="a.zip|b.zip" names, in order."""
    out = []
    for z in (text or '').split('|'):
        k = zip_key(z)
        if k and k not in out:
            out.append(k)
    return out


class MissingRom(Exception):
    def __init__(self, part, crc, zips, found):
        where = ', '.join(zips) or 'the zips'
        why = '' if found else ' (no %s in the ROM folders)' % ' or '.join(zips) if zips else ''
        super().__init__('%s (crc %s) is not in %s%s' % (part, crc or '?', where, why))


class ZipSource:
    """The zip files in the ROM folders, found by name. A zip's contents are read the first time a game needs
    it, so a full MAME set is fine. Parts are looked up as MiSTer does: in the zips the MRA names, by CRC, then
    by file name. A name found in several folders (MAME and HBMAME) is searched in each."""

    def __init__(self, inputs, subfolders=True, log=None, deep=False):
        self.paths, self.lists, self.open, self.log = {}, {}, {}, log
        self.deep, self.all_crcs = deep, None   # deep: look in every zip by CRC when the named ones lack a file
        for p in inputs:
            if os.path.isdir(p):
                for dp, dirs, fs in os.walk(p):
                    dirs.sort(key=str.lower)
                    for f in sorted(fs, key=str.lower):
                        if f.lower().endswith('.zip'):
                            self.paths.setdefault(f.lower(), []).append(os.path.join(dp, f))
                    if not subfolders:
                        break
            elif os.path.isfile(p) and p.lower().endswith('.zip'):
                self.paths.setdefault(os.path.basename(p).lower(), []).append(p)

    def count(self):
        return sum(len(v) for v in self.paths.values())

    def contents(self, path):
        """({crc: info}, {file name (lower case): info}) of a zip, or None when it can't be read."""
        if path not in self.lists:
            try:
                with zipfile.ZipFile(path) as z:
                    infos = [i for i in z.infolist() if not i.is_dir()]
                self.lists[path] = ({'%08x' % i.CRC: i for i in infos},
                                    {i.filename.replace('\\', '/').split('/')[-1].lower(): i for i in infos})
            except (zipfile.BadZipFile, OSError) as e:
                self.lists[path] = None
                if self.log:
                    self.log('warning: can\'t read %s (%s)' % (path, e))
        return self.lists[path]

    def find(self, zips, part, crc):
        """(zip path, info) of a ROM file in the named zips (by CRC, then by name), or None."""
        found = [(p, c) for n in zips for p in self.paths.get(n, ()) for c in (self.contents(p),) if c]
        crc = (crc or '').lower()
        if crc:
            for p, c in found:
                if crc in c[0]:
                    return p, c[0][crc]
        name = (part or '').replace('\\', '/').split('/')[-1].lower()
        for p, c in found:
            if name in c[1]:
                return p, c[1][name]
        if self.deep and crc:
            if self.all_crcs is None:           # every zip's contents, once
                if self.log:
                    self.log('deep search: reading every zip (%d)...' % self.count())
                self.all_crcs = {}
                for ps in self.paths.values():
                    for p in ps:
                        c = self.contents(p)
                        for k, info in (c[0].items() if c else ()):
                            self.all_crcs.setdefault(k, (p, info))
            return self.all_crcs.get(crc)
        return None

    def read(self, zips, part, crc):
        hit = self.find(zips, part, crc)
        if hit is None:
            raise MissingRom(part, crc, zips, any(n in self.paths for n in zips))
        p, info = hit
        z = self.open.get(p)
        if z is None:
            z = self.open[p] = zipfile.ZipFile(p)
        data = z.read(info)
        got = '%08x' % (zlib.crc32(data) & 0xffffffff)
        if crc and got != crc.lower():
            raise ValueError('%s in %s has crc %s, the MRA wants %s (a different version of the ROM)'
                             % (part, os.path.basename(p), got, crc.lower()))
        return data

    def close(self):
        for z in self.open.values():
            z.close()
        self.open.clear()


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


def rom_index(rom):
    try:
        return int(rom.get('index', '0'))
    except (TypeError, ValueError):
        return None


def fallback_zips(mra):
    """The zips to search when the MRA names none: <setname>.zip, then <parent>.zip."""
    return zip_list('|'.join(x for x in ((mra.findtext('setname') or '').strip(),
                                         (mra.findtext('parent') or '').strip()) if x))


def mra_hex(text):
    """Inline hex data as Main_MiSTer reads it: spaces, tabs, new lines and commas between bytes; an odd last
    digit is a byte of its own."""
    digits = ''.join(ch for ch in (text or '') if ch not in ' \t\r\n,')
    try:
        out = bytes.fromhex(digits[:len(digits) // 2 * 2])
        return out + (bytes([int(digits[-1], 16)]) if len(digits) % 2 else b'')
    except ValueError:
        raise ValueError('inline data isn\'t hex: %r' % (text or '').strip()[:40])


def load_part(ld, part, src, zips, mp):
    repeat = int(part.get('repeat', '1'), 0)
    if part.get('name'):
        data = src.read(zip_list(part.get('zip')) or zips, part.get('name'), part.get('crc'))
        start = int(part.get('offset', '0'), 0)
        length = int(part.get('length', '0'), 0)
        data = data[start:]
        if length > 0:
            data = data[:length]
    else:
        data = mra_hex(part.text)
    for _ in range(repeat):
        ld.rom_data(data, mp)


def load_rom(rom, src, zips):
    """(data, md5) of one <rom>, as Main_MiSTer assembles it: parts, interleaves, a part's own map outside an
    interleave, and <patch offset=... operation="xor"> applied where it stands (not in the md5; one that runs
    past the end is skipped, as MiSTer does)."""
    zips = zip_list(rom.get('zip')) or zips
    ld = Loader()
    for node in rom:
        if node.tag == 'interleave':
            out = int(node.get('output'))
            inp = int(node.get('input', '8'))
            ld.unitlen = out // inp
            for i in range(1, 8):
                ld.romlen[i] = ld.romlen[0]
            for part in node:
                if part.tag == 'part':
                    load_part(ld, part, src, zips, int(part.get('map', '0'), 16))
            ld.unitlen = 1
        elif node.tag == 'part':
            mp_text = (node.get('map') or '').strip()
            mp = int(mp_text, 16) if mp_text else 0
            if mp:                          # a map outside an interleave: as many lanes as it has digits
                ld.unitlen = min(len(mp_text), 8)
                for i in range(1, 8):
                    ld.romlen[i] = ld.romlen[0]
            load_part(ld, node, src, zips, mp)
            ld.unitlen = 1
        elif node.tag == 'patch':
            data = mra_hex(node.text)
            at = int(node.get('offset', '0'), 0)
            if data and at + len(data) <= ld.romlen[0]:
                if (node.get('operation') or '').lower() == 'xor':
                    for k, b in enumerate(data):
                        ld.data[at + k] ^= b
                else:
                    ld.data[at:at + len(data)] = data
    return ld.result()


def assemble(mra, src, indexes, strict=True):
    """({index: bytes}, [warnings]) for the wanted <rom index> streams. strict: an MD5 that doesn't match the
    MRA's is an error (else a warning)."""
    streams, warns = {}, []
    fb = fallback_zips(mra)
    roms = [r for r in mra.findall('rom') if rom_index(r) in indexes]
    good0, errs0, first0 = False, [], None
    for k, rom in enumerate(roms):
        i = rom_index(rom)
        if i == 0 and good0:                # MiSTer keeps the first index 0 whose md5 is right (merged sets)
            continue
        more0 = i == 0 and any(rom_index(r) == 0 for r in roms[k + 1:])
        want = (rom.get('md5') or '').strip().lower()
        try:
            data, md5 = load_rom(rom, src, fb)
        except (MissingRom, OSError, ValueError) as e:
            if more0:                       # another <rom index="0"> follows: MiSTer tries that one
                errs0.append(str(e))
                continue
            raise
        if want and want != 'none' and rom.get('zip') and want != md5:
            msg = 'index %d: md5 %s, the MRA expects %s (a different version of a ROM file?)' % (i, md5, want)
            if more0:
                errs0.append(msg)
                first0 = first0 or (data, msg)
                continue
            if strict:
                raise ValueError(msg + ('; the other index 0 before it: ' + '; '.join(errs0) if errs0 else ''))
            if i == 0 and first0:           # none matched: the first one read, as before
                data, msg = first0
            warns.append(msg)
        elif i == 0 and want and want != 'none':
            good0 = True
        streams[i] = data
    miss = [i for i in indexes if i not in streams]
    if miss:
        raise ValueError('the MRA has no <rom index="%s">' % '", "'.join(map(str, miss)))
    return streams, warns


def check_game(mra, src, indexes):
    """What a game needs from the zips and what was found: ([part rows], [zips not in the ROM folders],
    [indexes the MRA lacks]). A row: dict(index, name, crc, zips, zip (path or None), state found|wrong|missing)."""
    rows, have, zero = [], set(), []
    fb = fallback_zips(mra)
    for rom in mra.findall('rom'):
        i = rom_index(rom)
        if i not in indexes:
            continue
        have.add(i)
        zips = zip_list(rom.get('zip')) or fb
        got = []
        for p in rom.iter('part'):
            name = p.get('name')
            if not name:
                continue
            names = zip_list(p.get('zip')) or zips
            crc = (p.get('crc') or '').lower()
            hit = src.find(names, name, crc)
            state = 'missing' if hit is None else 'wrong' if crc and '%08x' % hit[1].CRC != crc else 'found'
            got.append({'index': i, 'name': name, 'crc': crc, 'zips': names, 'zip': hit[0] if hit else None,
                        'state': state})
        if i == 0:
            zero.append(got)
        else:
            rows += got
    if zero:        # several <rom index="0"> (merged sets): MiSTer loads the first that works
        rows = next((z for z in zero if all(r['state'] == 'found' for r in z)), zero[0]) + rows
    gone = sorted({n for r in rows for n in r['zips'] if n not in src.paths})
    return rows, gone, [i for i in indexes if i not in have]


_mra_cache = {}


def read_mra(path):
    """A dict of the MRA's name, setname, parent, core (<rbf>), year, manufacturer and parsed root (None when it
    can't be read, with error set). Cached by modification time."""
    try:
        mt = os.path.getmtime(path)
    except OSError as e:
        return {'name': os.path.splitext(os.path.basename(path))[0], 'root': None, 'error': str(e)}
    hit = _mra_cache.get(path)
    if hit and hit[0] == mt:
        return hit[1]
    info = {'name': '', 'setname': '', 'parent': '', 'core': '', 'year': '', 'manufacturer': '', 'root': None,
            'error': '', 'cfg': None, 'game': '', 'platform': ''}
    try:
        root = ET.parse(path).getroot()
        if root.tag != 'misterromdescription':
            raise ValueError('not an MRA (<%s>)' % root.tag)
        for k, tag in (('name', 'name'), ('setname', 'setname'), ('parent', 'parent'), ('core', 'rbf'),
                       ('year', 'year'), ('manufacturer', 'manufacturer')):
            info[k] = ' '.join((root.findtext(tag) or '').split())
        info['root'] = root
        info['cfg'] = g42_config(root)
        if info['cfg'] is not None:
            info['game'], info['platform'] = G42_GAMES[info['cfg'][0]]
    except (ET.ParseError, ValueError, OSError) as e:
        info['error'] = str(e)
    info['name'] = info['name'] or os.path.splitext(os.path.basename(path))[0]
    _mra_cache[path] = (mt, info)
    return info


def find_mras(folder, subfolders):
    out = []
    for dp, dirs, fs in os.walk(folder):
        dirs.sort(key=str.lower)
        out += [os.path.join(dp, f) for f in sorted(fs, key=str.lower) if f.lower().endswith('.mra')]
        if not subfolders:
            break
    return out


def sub_folder(pattern, info):
    """The sub-folder pattern filled in for one game: 'Assets/{core}/common' -> 'Assets/jtcps1/common'."""
    vals = {k: clean_name(info.get(k) or '') or 'unknown' for k in FIELDS}
    try:
        s = (pattern or '').format(**vals)
    except (KeyError, IndexError, ValueError) as e:
        raise ValueError('sub-folder: %s is not a field; use %s' % (e, ', '.join('{%s}' % f for f in FIELDS)))
    parts = [clean_name(p) for p in s.replace('\\', '/').split('/')]
    return os.path.join(*[p for p in parts if p and p not in ('.', '..')]) if any(parts) else ''


def out_files(path, info, opts):
    """[(file path, [indexes it holds])] a game builds into: one file."""
    naming = opts['naming']
    stem = os.path.splitext(os.path.basename(path))[0]
    base = clean_name(info.get('setname') if naming == 'set' else info.get('name') if naming == 'name' else stem)
    base = base or clean_name(stem)
    folder = os.path.join(opts['out'], sub_folder(opts['pattern'], info))
    return [(os.path.join(folder, base + opts['ext']), list(INDEXES))]


def write_file(path, data):
    os.makedirs(os.path.dirname(path) or '.', exist_ok=True)
    tmp = path + '.part'
    with open(tmp, 'wb') as f:
        f.write(data)
    os.replace(tmp, path)


def scan_task(folder, subfolders, log, progress, cancel):
    """{mra path: info} of every MRA in the folder."""
    if not os.path.isdir(folder):
        raise ValueError('the MRA folder %s does not exist' % folder)
    paths = find_mras(folder, subfolders)
    log('reading %d MRA file%s in %s' % (len(paths), 's' * (len(paths) != 1), folder))
    out, bad, other = {}, 0, 0
    for n, p in enumerate(paths):
        if cancel.is_set():
            log('stopped')
            break
        if n % 50 == 0:
            progress(n, len(paths))
        info = read_mra(p)
        if info['root'] is None:
            bad += 1
            log('warning: %s: %s' % (os.path.relpath(p, folder), info['error']))
        elif info['cfg'] is None:
            other += 1                  # another core's MRA
            continue
        out[p] = info
    progress(len(paths), len(paths))
    log('%d Atari G42 game%s%s%s' % (len(out), 's' * (len(out) != 1), ', %d unreadable' % bad if bad else '',
                                    ', %d MRA%s for other cores left out' % (other, 's' * (other != 1)) if other else ''))
    return out


def check_task(mras, inputs, subfolders, deep, indexes, log, progress, cancel):
    """{mra path: (state, text, tip)}: whether each game's ROM files are all in the zips."""
    src = ZipSource(inputs, subfolders, log, deep)
    log('checking %d game%s against %d zip file%s' % (len(mras), 's' * (len(mras) != 1), src.count(),
                                                       's' * (src.count() != 1)))
    out, ready = {}, 0
    for n, p in enumerate(mras):
        if cancel.is_set():
            log('stopped')
            break
        progress(n, len(mras))
        info = read_mra(p)
        if info['root'] is None:
            out[p] = ('error', 'unreadable MRA', info['error'])
            continue
        rows, gone, lacks = check_game(info['root'], src, indexes)
        out[p] = check_state(rows, gone, lacks)
        if out[p][0] == 'ready':
            ready += 1
        else:
            log('%s: %s' % (info['name'], out[p][2].replace('\n', '; ')))
    progress(len(mras), len(mras))
    log('%d of %d ready to build' % (ready, len(out)))
    return out


def check_state(rows, gone, lacks):
    """(state, text, tip) from check_game's result."""
    if lacks:
        return 'error', 'no rom index %s' % ', '.join(map(str, lacks)), \
            'The MRA has no <rom index="%s">: not an Atari G42 MRA.' % '", "'.join(map(str, lacks))
    miss = [r for r in rows if r['state'] != 'found']
    if not miss:
        n = len(rows)
        return 'ready', 'ready' if n else 'ready (no zip files needed)', \
            'All %d ROM file%s found.' % (n, 's' * (n != 1))
    lines = ['%s (crc %s)%s' % (r['name'], r['crc'] or '?', ': a different version is in %s' % os.path.basename(r['zip'])
                                if r['state'] == 'wrong' else '') for r in miss[:12]]
    if len(miss) > 12:
        lines.append('…')
    tip = '%d of %d ROM files missing:\n%s' % (len(miss), len(rows), '\n'.join(lines))
    if gone:
        tip += '\nNot in the ROM folders: %s' % ', '.join(gone)
    wrong = sum(r['state'] == 'wrong' for r in miss)
    text = ('%d wrong version%s' % (wrong, 's' * (wrong != 1)) if wrong == len(miss) else
            'missing %d of %d' % (len(miss), len(rows)) + (', %d wrong version' % wrong if wrong else ''))
    return 'missing', text + (' (no %s)' % gone[0] if len(gone) == 1 else ''), tip


def build_task(mras, inputs, subfolders, deep, opts, log, progress, cancel):
    """Build each game's .rom file(s). {mra path: (state, text, tip)}."""
    if not opts['out']:
        raise ValueError('pick an output folder')
    src = ZipSource(inputs, subfolders, log, deep)
    log('building %d game%s from %d zip file%s into %s' % (len(mras), 's' * (len(mras) != 1), src.count(),
                                                          's' * (src.count() != 1), opts['out']))
    out, built, skipped, failed = {}, 0, 0, 0
    for n, p in enumerate(mras):
        if cancel.is_set():
            log('stopped')
            break
        progress(n, len(mras))
        info = read_mra(p)
        try:
            if info['root'] is None:
                raise ValueError('unreadable MRA: %s' % info['error'])
            files = out_files(p, info, opts)
            if opts['skip'] and all(os.path.isfile(f) for f, _ in files):
                out[p] = ('skipped', 'already built', 'Skipped: %s exists.' % ', '.join(os.path.basename(f) for f, _ in files))
                skipped += 1
                continue
            streams, warns = assemble(info['root'], src, INDEXES, strict=not opts['force_md5'])
            for w in warns:
                log('warning: %s: %s' % (info['name'], w))
            for f, idx in files:
                data = g42_file(streams)
                write_file(f, data)
                log('%s: %d bytes (%s)' % (os.path.relpath(f, opts['out']), len(data), g42_describe(streams[1])))
            out[p] = ('built', 'built' + (' (md5 differs)' if warns else ''),
                      '\n'.join([os.path.relpath(f, opts['out']) for f, _ in files] + warns))
            built += 1
        except Exception as e:
            out[p] = ('error', 'error', str(e))
            failed += 1
            log('error: %s: %s' % (info['name'], e))
        finally:
            src.close()
    progress(len(mras), len(mras))
    log('%d built, %d failed%s -> %s' % (built, failed, ', %d skipped (already built)' % skipped if skipped else '',
                                         opts['out']))
    return out


# ================================================================ GUI helpers

def esc(s):
    return html.escape(str(s)).replace('\n', '<br>')


def hint(w, title, body=''):
    """The hover hint box: a bold title, then what the box or control is for."""
    w.setToolTip('<b>%s</b>%s' % (esc(title), ('<br>' + esc(body)) if body else ''))
    return w


def button(text, slot, title, body=''):
    b = QPushButton(text)
    b.clicked.connect(slot)
    return hint(b, title, body)


def toolbar(left=(), right=()):
    """[actions] stretch [Select All] [Select None]."""
    row = QHBoxLayout()
    for w in left:
        row.addWidget(w)
    row.addStretch(1)
    for w in right:
        row.addWidget(w)
    return row


def bold(item, col=0):
    f = item.font(col)
    f.setBold(True)
    item.setFont(col, f)


def set_color(label, color):
    label.setStyleSheet('color: %s' % color if color else '')


def setup_columns(tree, widths):
    """Every column resizable (drag its edge; double-click the edge to fit), long text shortened in the middle."""
    hdr = tree.header()
    hdr.setStretchLastSection(True)
    hdr.setMinimumSectionSize(36)
    for i, w in enumerate(widths):
        hdr.setSectionResizeMode(i, QHeaderView.ResizeMode.Interactive)
        hdr.resizeSection(i, w)
    tree.setTextElideMode(Qt.TextElideMode.ElideMiddle)
    tree.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAsNeeded)
    hint(hdr, 'Columns', 'Drag a column\'s edge to resize it; double-click the edge to fit its text. '
                         'Hover a shortened cell to read all of it.')


def open_path(path):
    QDesktopServices.openUrl(QUrl.fromLocalFile(path))


class Worker(QThread):
    line = pyqtSignal(str)
    step = pyqtSignal(int, int)
    finished_with = pyqtSignal(object)

    def __init__(self, fn, *args):
        super().__init__()
        self.fn, self.args, self.cancel = fn, args, threading.Event()

    def run(self):
        try:
            result = self.fn(*self.args, log=self.line.emit, progress=self.step.emit, cancel=self.cancel)
        except (ValueError, OSError) as e:
            self.line.emit('error: %s' % e)
            result = None
        except Exception:
            self.line.emit('error: ' + traceback.format_exc().rstrip())
            result = None
        self.finished_with.emit(result)


class PathField(QWidget):
    """Line edit + Browse."""
    changed = pyqtSignal(str)

    def __init__(self, mode, caption, filt='', placeholder=''):
        super().__init__()
        self.mode, self.caption, self.filt = mode, caption, filt
        self.edit = QLineEdit()
        self.edit.setPlaceholderText(placeholder)
        btn = QPushButton('Browse…')
        btn.clicked.connect(self.browse)
        lay = QHBoxLayout(self)
        lay.setContentsMargins(0, 0, 0, 0)
        lay.addWidget(self.edit, 1)
        lay.addWidget(btn)
        self.edit.editingFinished.connect(lambda: self.changed.emit(self.text()))

    def text(self):
        return self.edit.text().strip()

    def set(self, path, quiet=False):
        self.edit.setText(os.path.normpath(path) if path else '')
        if not quiet:
            self.changed.emit(self.text())

    def browse(self):
        cur = self.text()
        start = cur if os.path.isdir(cur) else os.path.dirname(cur) if cur else ''
        p = QFileDialog.getExistingDirectory(self, self.caption, start) if self.mode == 'dir' else \
            QFileDialog.getOpenFileName(self, self.caption, start, self.filt)[0]
        if p:
            self.set(p)


HELP = """<h3>How it works</h3>
<p>An <b>MRA</b> file (from MiSTer) describes one game: its name, its set name, and how its ROM is laid out —
which files from which MAME zips, in what order, interleaved how. This tool follows those instructions to build
the game's ROM as one file, the way MiSTer does when it loads the game.</p>
<ol>
<li><b>MRA folder</b>: the Atari G42 cores' <i>mra</i> folder, or MiSTer's whole <i>_Arcade</i> folder (tick
<i>Subfolders</i> to include <i>_alternatives</i>: Road Riot 4WD's other versions). Only Atari G42 MRAs are
listed (Road Riot 4WD, Guardians of the 'Hood, Danger Express).</li>
<li><b>ROM folders</b>: your MAME and HBMAME zip folders (or single zips). Each game's files are looked for in the
zips its MRA names (<i>guardian.zip</i>), by CRC, then by name, as MiSTer does. Merged, split and non-merged
sets all work, as long as the MRA names the parent zip (they do). Only the zips a game names are opened, so
pointing at a full MAME set is fine.</li>
<li>Tick the games, then <b>Check Zips</b> to see which have every file (hover a status for what is missing),
and <b>Build</b>. The MD5 the MRA gives is checked: a mismatch means a different version of a ROM file.</li>
</ol>
<p><b>The file</b>: the layout the Atari G42 cores load: a 4 KB header (<i>G42P</i>, the game's eight
configuration bytes from the MRA's &lt;rom index="1"&gt; and the image's length), then the ROM image
(&lt;rom index="0"&gt;). Each game has its own core, whose bitstream checks the configuration and won't start
another game's file (a red screen). Any file name works.</p>
<p><b>Where the files go</b>: each core reads its games from its own folder on the SD card:
<i>Assets/g42_roadriot/common</i> (Road Riot 4WD, all three versions), <i>Assets/g42_guardian/common</i>
(Guardians of the 'Hood) and <i>Assets/g42_dangerex/common</i> (Danger Express). With the default
<i>Sub-folder</i>, <i>Assets/{platform}/common</i>, point <i>Output folder</i> at the SD card's root (or a folder
you copy from); with <i>Sub-folder</i> empty, at a game's folder itself.</p>
"""


# ================================================================ the window

class MainWindow(QMainWindow):
    COL_GAME, COL_SET, COL_YEAR, COL_MAKER, COL_ZIPS, COL_OUT = range(6)

    def __init__(self):
        super().__init__()
        self.setWindowTitle('%s %s' % (APP, VERSION))
        self.games = {}             # mra path -> info
        self.items = {}             # mra path -> tree item
        self.state = {}             # mra path -> (state, text, tip) from Check Zips (ready / missing / error)
        self.built = {}             # mra path -> (state, text, tip) from Build (built / skipped / error)
        self.ticks = {}             # MRA folder key -> set of ticked MRA paths (relative, normcase)
        self.worker, self.src, self.loading = None, None, False

        # ---- sources
        self.mra_dir = hint(PathField('dir', 'Folder of MRA files', placeholder='a core\'s mra folder, or MiSTer\'s '
                                                                                '_Arcade folder'),
                            'MRA folder', 'The .mra files describing the games: a core\'s own mra folder, or MiSTer\'s '
                                          '_Arcade folder for every arcade game.')
        self.mra_dir.changed.connect(lambda _: self.scan())
        self.mra_subdirs = hint(QCheckBox('Subfolders'), 'Subfolders',
                                'Also read the MRAs in the folder\'s subfolders (e.g. _Arcade/_alternatives).')
        self.mra_subdirs.setChecked(True)
        self.mra_subdirs.toggled.connect(lambda _: self.scan())
        rescan = button('Rescan', self.scan, 'Rescan', 'Read the MRA folder again (after adding or changing MRAs).')
        self.zips = hint(QListWidget(), 'ROM folders',
                         'Your MAME / HBMAME zip folders, or single zip files. A game\'s files are looked for in the '
                         'zips its MRA names, in every folder here.')
        self.zips.setSelectionMode(QAbstractItemView.SelectionMode.ExtendedSelection)
        self.zips.setMaximumHeight(84)
        self.zip_subdirs = hint(QCheckBox('Search subfolders'), 'Search subfolders',
                                'Also find zips in the ROM folders\' subfolders.')
        self.zip_subdirs.setChecked(True)
        self.zip_subdirs.toggled.connect(lambda _: self.zips_changed())
        self.deep = hint(QCheckBox('Deep search'), 'Deep search',
                         'When a file isn\'t in the zips the MRA names, look for it by CRC in every zip. For renamed '
                         'or oddly packed zips; slow on a full MAME set (every zip is opened once).')
        self.deep.toggled.connect(lambda _: self.zips_changed())
        self.zip_count = QLabel()
        set_color(self.zip_count, GREY)
        g_src = QGroupBox('Sources')
        grid = QGridLayout(g_src)
        grid.addWidget(QLabel('MRA folder:'), 0, 0)
        row = QHBoxLayout()
        row.addWidget(self.mra_dir, 1)
        row.addWidget(self.mra_subdirs)
        row.addWidget(rescan)
        grid.addLayout(row, 0, 1)
        grid.addWidget(QLabel('ROM folders:'), 1, 0, Qt.AlignmentFlag.AlignTop)
        v = QVBoxLayout()
        v.addWidget(self.zips)
        v.addLayout(toolbar([button('+ Add Folder…', self.add_zip_folder, 'Add a ROM folder',
                                    'A folder of MAME or HBMAME zips.'),
                             button('+ Add Zips…', self.add_zip_files, 'Add zip files', 'Single zip files.'),
                             button('✕ Remove', self.remove_zips, 'Remove', 'Take the selected folders or zips off '
                                                                            'the list.'),
                             self.zip_count],
                            [self.zip_subdirs, self.deep]))
        grid.addLayout(v, 1, 1)
        grid.setColumnStretch(1, 1)

        # ---- games
        self.filter = hint(QLineEdit(), 'Filter', 'Show the games whose name, set name, core or MRA file name '
                                                  'contains this.')
        self.filter.setPlaceholderText('Filter: name, set, core or file')
        self.filter.setClearButtonEnabled(True)
        self.filter.textChanged.connect(lambda _: self.filter_timer.start())
        self.filter_timer = QTimer(self)
        self.filter_timer.setSingleShot(True)
        self.filter_timer.setInterval(200)
        self.filter_timer.timeout.connect(self.apply_filter)
        self.show_box = hint(QComboBox(), 'Show', 'Which games to list.')
        for key, text in (('all', 'All games'), ('ticked', 'Ticked'), ('unticked', 'Not ticked'),
                          ('ready', 'Ready (all files found)'), ('missing', 'Missing files'),
                          ('built', 'Built'), ('unbuilt', 'Not built'), ('error', 'Errors')):
            self.show_box.addItem(text, key)
        self.show_box.currentIndexChanged.connect(lambda _: self.apply_filter())
        self.tree = QTreeWidget()
        self.tree.setHeaderLabels(['Game', 'Set', 'Year', 'Manufacturer', 'Zips', 'Output'])
        setup_columns(self.tree, [320, 90, 50, 140, 200, 100])
        self.tree.setUniformRowHeights(True)
        hint(self.tree, 'Games', 'The games in the MRA folder, by core. Tick the ones to build. Zips: what Check '
                                 'Zips found. Output: whether the .rom is in the output folder.')
        self.tree.itemChanged.connect(self.item_ticked)
        self.tree.currentItemChanged.connect(lambda *_: self.show_details())
        self.tree.itemDoubleClicked.connect(self.double_clicked)
        self.count = QLabel()
        g_games = QGroupBox('Games')
        v = QVBoxLayout(g_games)
        row = QHBoxLayout()
        row.addWidget(self.filter, 1)
        row.addWidget(self.show_box)
        v.addLayout(row)
        v.addWidget(self.tree, 1)
        v.addLayout(toolbar([self.count],
                            [button('Select All', lambda: self.tick_shown(True), 'Select all',
                                    'Tick every game listed (with the filter applied).'),
                             button('Select None', lambda: self.tick_shown(False), 'Select none',
                                    'Untick every game listed (with the filter applied).')]))

        # ---- details
        self.d_head = QLabel()
        self.d_head.setWordWrap(True)
        self.d_head.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        self.d_head.setAlignment(Qt.AlignmentFlag.AlignTop)
        self.parts = QTreeWidget()
        self.parts.setHeaderLabels(['ROM file', 'Found in', 'CRC', 'Index'])
        setup_columns(self.parts, [120, 130, 70, 40])
        self.parts.setRootIsDecorated(False)
        hint(self.parts, 'ROM files', 'Every file the selected game reads from the zips, and where it was found. '
                                      'Red: missing; orange: the zip has a different version (another CRC).')
        g_det = QGroupBox('Selected game')
        v = QVBoxLayout(g_det)
        v.addWidget(self.d_head)
        v.addWidget(self.parts, 1)

        # ---- output
        self.out = hint(PathField('dir', 'Output folder'), 'Output folder',
                        'Where the .rom files go: the SD card\'s root (or a folder you copy from), with the files '
                        'in Assets/{platform}/common under it by the default Sub-folder.')
        self.out.changed.connect(lambda _: self.options_changed())
        self.pattern = hint(QLineEdit(), 'Sub-folder',
                            'A folder inside the output folder for each game, from its MRA: %s. The default, '
                            '%s, is the game\'s core folder on the SD card ({platform}: g42_roadriot, '
                            'g42_guardian or g42_dangerex). Empty: straight into the output folder.'
                            % (', '.join('{%s}' % f for f in FIELDS), DEFAULT_PATTERN))
        self.pattern.setPlaceholderText('none: straight into the output folder')
        self.naming = hint(QComboBox(), 'File names', 'What each .rom file is named after.')
        for key, text, eg in NAMINGS:
            self.naming.addItem('%s (%s)' % (text, eg), key)
        self.ext = hint(QLineEdit('.rom'), 'Extension', 'The files\' extension (the core\'s data slot lists the ones it '
                                                        'accepts; most use .rom or .bin).')
        self.ext.setMaximumWidth(70)
        self.skip = hint(QCheckBox('Skip games already built'), 'Skip games already built',
                         'Leave a game alone when its .rom is already in the output folder.')
        self.force = hint(QCheckBox('Build even if the MD5 differs'), 'Build even if the MD5 differs',
                          'An MD5 that doesn\'t match the MRA\'s means a different version of a ROM file, and the game '
                          'may not run. Tick to write those anyway (with a warning).')
        self.example = QLabel()
        self.example.setWordWrap(True)
        self.example.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        for w in (self.pattern, self.ext):
            w.textChanged.connect(lambda _: self.opts_timer.start())
        self.naming.currentIndexChanged.connect(lambda _: self.options_changed())
        self.opts_timer = QTimer(self)
        self.opts_timer.setSingleShot(True)
        self.opts_timer.setInterval(400)
        self.opts_timer.timeout.connect(self.options_changed)
        g_out = QGroupBox('Output')
        f = QGridLayout(g_out)
        f.addWidget(QLabel('Output folder:'), 0, 0)
        f.addWidget(self.out, 0, 1, 1, 7)
        f.addWidget(QLabel('Sub-folder:'), 1, 0)
        f.addWidget(self.pattern, 1, 1)
        f.addWidget(QLabel('File names:'), 1, 2)
        f.addWidget(self.naming, 1, 3)
        f.addWidget(QLabel('Extension:'), 1, 4)
        f.addWidget(self.ext, 1, 5)
        row = QHBoxLayout()
        row.addWidget(self.skip)
        row.addWidget(self.force)
        row.addStretch(1)
        f.addLayout(row, 2, 1, 1, 7)
        f.addWidget(self.example, 3, 0, 1, 8)
        f.setColumnStretch(1, 1)

        # ---- actions
        self.check_btn = button('Check Zips', self.check, 'Check Zips',
                                'See which ticked games have every ROM file in the ROM folders.')
        self.build_btn = button('Build ROMs', self.build, 'Build ROMs', 'Build the ticked games\' .rom files.')
        bf = self.build_btn.font()
        bf.setBold(True)
        self.build_btn.setFont(bf)
        self.stop_btn = button('Stop', self.stop, 'Stop', 'Stop after the game being worked on.')
        self.stop_btn.setEnabled(False)
        self.progress = QProgressBar()
        self.progress.setMaximumWidth(260)
        self.progress.setVisible(False)
        open_btn = button('Open Output Folder', self.open_out, 'Open the output folder')
        actions = toolbar([self.check_btn, self.build_btn, self.stop_btn, self.progress], [open_btn])

        # ---- log
        self.log_view = QPlainTextEdit()
        self.log_view.setReadOnly(True)
        self.log_view.setMaximumBlockCount(50000)
        self.log_view.setFont(QFont('Consolas' if sys.platform == 'win32' else 'Monospace', 9))
        hint(self.log_view, 'Log', 'What the tool did, and anything that went wrong.')
        g_log = QGroupBox('Log')
        v = QVBoxLayout(g_log)
        v.setContentsMargins(6, 4, 6, 6)
        v.addWidget(self.log_view)
        v.addLayout(toolbar([], [button('Clear Log', self.log_view.clear, 'Clear the log')]))

        # ---- layout
        self.hsplit = QSplitter(Qt.Orientation.Horizontal)
        self.hsplit.addWidget(g_games)
        self.hsplit.addWidget(g_det)
        self.hsplit.setStretchFactor(0, 3)
        self.hsplit.setStretchFactor(1, 1)
        top = QWidget()
        v = QVBoxLayout(top)
        v.setContentsMargins(0, 0, 0, 0)
        v.addWidget(g_src)
        v.addWidget(self.hsplit, 1)
        v.addWidget(g_out)
        v.addLayout(actions)
        self.vsplit = QSplitter(Qt.Orientation.Vertical)
        self.vsplit.addWidget(top)
        self.vsplit.addWidget(g_log)
        self.vsplit.setStretchFactor(0, 4)
        self.vsplit.setStretchFactor(1, 1)
        central = QWidget()
        v = QVBoxLayout(central)
        v.addWidget(self.vsplit)
        self.setCentralWidget(central)

        m = self.menuBar().addMenu('&File')
        a = m.addAction('E&xit')
        a.setShortcut('Ctrl+Q')
        a.triggered.connect(self.close)
        m = self.menuBar().addMenu('&Help')
        m.addAction('How It Works…').triggered.connect(
            lambda: QMessageBox.information(self, 'How it works — ' + APP, HELP))

        self.resize(1300, 900)
        self.load()

    # ------------------------------------------------------------ helpers
    def log(self, text):
        self.log_view.appendPlainText(text)

    def warn(self, text):
        QMessageBox.warning(self, APP, text)

    def zip_inputs(self):
        return [self.zips.item(i).text() for i in range(self.zips.count())]

    def source(self):
        """The ROM folders' zips, for the selected game's details (built when first needed)."""
        if self.src is None:
            QApplication.setOverrideCursor(Qt.CursorShape.WaitCursor)
            try:
                self.src = ZipSource(self.zip_inputs(), self.zip_subdirs.isChecked(), deep=self.deep.isChecked())
            finally:
                QApplication.restoreOverrideCursor()
            n = self.src.count()
            self.zip_count.setText('%d zip file%s' % (n, 's' * (n != 1)))
        return self.src

    def opts(self):
        """The output options; raises ValueError when one is wrong."""
        ext = self.ext.text().strip()
        if ext and not ext.startswith('.'):
            ext = '.' + ext
        return {'out': self.out.text(), 'pattern': self.pattern.text().strip(), 'naming': self.naming.currentData(),
                'ext': ext, 'skip': self.skip.isChecked(), 'force_md5': self.force.isChecked()}

    def folder_key(self):
        return pkey(self.mra_dir.text())

    def rel_key(self, path):
        try:
            return os.path.normcase(os.path.relpath(path, self.mra_dir.text()))
        except ValueError:
            return os.path.normcase(path)

    def ticked_set(self):
        return self.ticks.setdefault(self.folder_key(), set())

    def ticked_paths(self):
        t = self.ticked_set()
        return [p for p in self.games if self.rel_key(p) in t]

    # ------------------------------------------------------------ sources
    def add_zip_folder(self):
        start = self.zip_inputs()[-1] if self.zips.count() else ''
        d = QFileDialog.getExistingDirectory(self, 'Folder of MAME / HBMAME zips', start)
        if d:
            self.add_zips([d])

    def add_zip_files(self):
        start = self.zip_inputs()[-1] if self.zips.count() else ''
        fs = QFileDialog.getOpenFileNames(self, 'ROM zips', start, 'Zip files (*.zip);;All files (*)')[0]
        if fs:
            self.add_zips(fs)

    def add_zips(self, paths):
        have = {pkey(p) for p in self.zip_inputs()}
        for p in paths:
            if p and pkey(p) not in have:
                self.zips.addItem(os.path.normpath(p))
                have.add(pkey(p))
        self.zips_changed()

    def remove_zips(self):
        for it in self.zips.selectedItems():
            self.zips.takeItem(self.zips.row(it))
        self.zips_changed()

    def zips_changed(self):
        self.src = None
        for p, s in list(self.state.items()):
            if s[0] in ('ready', 'missing'):
                del self.state[p]                   # checked against other zips
        if self.zips.count():
            self.source()
        else:
            self.zip_count.setText('add your MAME / HBMAME zip folders')
        self.refresh_states()
        self.show_details()

    # ------------------------------------------------------------ games
    def scan(self):
        folder = self.mra_dir.text()
        if self.worker is not None:
            self.pending_scan = True
            self.worker.cancel.set()
            return
        self.pending_scan = False
        self.games, self.items, self.state, self.built = {}, {}, {}, {}
        self.tree.clear()
        if not folder:
            self.count.setText('Pick the MRA folder.')
            self.show_details()
            return
        if not os.path.isdir(folder):
            self.count.setText('%s isn\'t there.' % folder)
            set_color(self.count, ORANGE)
            return
        self.start('Reading MRAs', scan_task, folder, self.mra_subdirs.isChecked(), on_done=self.scanned)

    def scanned(self, games):
        if not games:
            self.count.setText('No MRA files in this folder.' if games is not None else 'Couldn\'t read the folder.')
            set_color(self.count, ORANGE)
            return
        self.games = games
        self.fill_tree()

    def fill_tree(self):
        t = self.ticked_set()
        groups = {}
        for p, info in self.games.items():
            groups.setdefault(info.get('core') or '', []).append(p)
        self.loading = True
        self.tree.setUpdatesEnabled(False)
        self.tree.blockSignals(True)
        self.tree.clear()
        self.items = {}
        for core in sorted(groups, key=lambda c: (not c, c.lower())):
            g = QTreeWidgetItem([core or '(no core named)'])
            g.setFlags(g.flags() | Qt.ItemFlag.ItemIsUserCheckable)
            g.setData(0, Qt.ItemDataRole.UserRole, None)
            g.setToolTip(0, 'Games for the core %s (the MRAs\' <rbf>).' % core if core else
                         'MRAs that name no core (<rbf>).')
            bold(g)
            self.tree.addTopLevelItem(g)
            for p in sorted(groups[core], key=lambda p: (self.games[p]['name'].lower(), p.lower())):
                info = self.games[p]
                it = QTreeWidgetItem([info['name'], info.get('setname', ''), info.get('year', ''),
                                      info.get('manufacturer', '')])
                it.setData(0, Qt.ItemDataRole.UserRole, p)
                it.setFlags(it.flags() | Qt.ItemFlag.ItemIsUserCheckable)
                it.setCheckState(0, Qt.CheckState.Checked if self.rel_key(p) in t else Qt.CheckState.Unchecked)
                it.setToolTip(0, '%s\n%s' % (info['name'], os.path.relpath(p, self.mra_dir.text())))
                for c in (self.COL_SET, self.COL_MAKER):
                    it.setToolTip(c, it.text(c))
                if info['root'] is None:
                    for c in range(self.tree.columnCount()):
                        it.setForeground(c, QColor(RED))
                g.addChild(it)
                self.items[p] = it
            self.group_state(g)
        self.tree.blockSignals(False)
        self.tree.setUpdatesEnabled(True)
        self.loading = False
        self.refresh_states()
        if self.tree.topLevelItemCount() == 1:
            self.tree.topLevelItem(0).setExpanded(True)

    def children(self, g, shown_only=False):
        return [g.child(j) for j in range(g.childCount()) if not (shown_only and g.child(j).isHidden())]

    def group_state(self, g):
        kids = self.children(g)
        n = sum(k.checkState(0) == Qt.CheckState.Checked for k in kids)
        g.setCheckState(0, Qt.CheckState.Checked if kids and n == len(kids) else
                        Qt.CheckState.PartiallyChecked if n else Qt.CheckState.Unchecked)
        shown = len(self.children(g, True))
        g.setText(0, '%s  (%d game%s%s%s)' % (g.text(0).split('  (')[0], len(kids), 's' * (len(kids) != 1),
                                            ', %d ticked' % n if n else '',
                                            ', %d shown' % shown if shown != len(kids) else ''))

    def item_ticked(self, it, col):
        if col != 0 or self.loading:
            return
        t = self.ticked_set()
        self.tree.blockSignals(True)
        if it.parent() is None:                     # a core: its games that are shown
            on = it.checkState(0) != Qt.CheckState.Unchecked
            for k in self.children(it, True):
                k.setCheckState(0, Qt.CheckState.Checked if on else Qt.CheckState.Unchecked)
            g = it
        else:
            g = it.parent()
        for k in self.children(g):
            key = self.rel_key(k.data(0, Qt.ItemDataRole.UserRole))
            (t.add if k.checkState(0) == Qt.CheckState.Checked else t.discard)(key)
        self.group_state(g)
        self.tree.blockSignals(False)
        self.update_count()
        if self.show_box.currentData() in ('ticked', 'unticked'):
            self.filter_timer.start()

    def tick_shown(self, on):
        t = self.ticked_set()
        self.tree.blockSignals(True)
        for i in range(self.tree.topLevelItemCount()):
            g = self.tree.topLevelItem(i)
            if g.isHidden():
                continue
            for k in self.children(g, True):
                k.setCheckState(0, Qt.CheckState.Checked if on else Qt.CheckState.Unchecked)
                (t.add if on else t.discard)(self.rel_key(k.data(0, Qt.ItemDataRole.UserRole)))
            self.group_state(g)
        self.tree.blockSignals(False)
        self.update_count()
        self.apply_filter()

    def refresh_states(self):
        """The Zips and Output columns of every game."""
        try:
            opts = self.opts()
        except ValueError:
            opts = None
        self.tree.setUpdatesEnabled(False)
        self.tree.blockSignals(True)
        for p, it in self.items.items():
            st = self.state.get(p)
            if st:
                col = GREEN if st[0] == 'ready' else RED
                it.setText(self.COL_ZIPS, st[1])
                it.setToolTip(self.COL_ZIPS, st[2])
                it.setForeground(self.COL_ZIPS, QColor(col))
            else:
                it.setText(self.COL_ZIPS, '')
                it.setToolTip(self.COL_ZIPS, 'Not checked yet: Check Zips.')
            built = False
            if opts and opts['out']:
                try:
                    built = all(os.path.isfile(f) for f, _ in out_files(p, self.games[p], opts))
                except ValueError:
                    built = False
            it.setData(self.COL_OUT, Qt.ItemDataRole.UserRole, built)
            st = self.built.get(p)
            if st and st[0] == 'built':
                it.setText(self.COL_OUT, st[1])
                it.setForeground(self.COL_OUT, QColor(ORANGE if 'md5' in st[1] else GREEN))
                it.setToolTip(self.COL_OUT, st[2])
            elif st and st[0] == 'error' and st[1] == 'error':
                it.setText(self.COL_OUT, 'build failed')
                it.setForeground(self.COL_OUT, QColor(RED))
                it.setToolTip(self.COL_OUT, st[2])
            else:
                it.setText(self.COL_OUT, 'built' if built else '')
                it.setForeground(self.COL_OUT, QColor(GREEN))
                it.setToolTip(self.COL_OUT, 'Its .rom is in the output folder.' if built else
                              'Not in the output folder yet.')
        self.tree.blockSignals(False)
        self.tree.setUpdatesEnabled(True)
        self.apply_filter()

    def matches(self, p, it, text, show):
        info = self.games[p]
        if text and not any(text in (s or '').lower() for s in (info['name'], info.get('setname'), info.get('core'),
                                                                 os.path.basename(p))):
            return False
        st = self.state.get(p, ('',))[0]
        bst = self.built.get(p, ('',))[0]
        on = it.checkState(0) == Qt.CheckState.Checked
        built = bool(it.data(self.COL_OUT, Qt.ItemDataRole.UserRole)) or bst == 'built'
        return {'all': True, 'ticked': on, 'unticked': not on, 'ready': st == 'ready', 'missing': st == 'missing',
                'built': built, 'unbuilt': not built,
                'error': 'error' in (st, bst) or info['root'] is None}[show]

    def apply_filter(self):
        text, show = self.filter.text().strip().lower(), self.show_box.currentData()
        self.tree.setUpdatesEnabled(False)
        self.tree.blockSignals(True)
        for i in range(self.tree.topLevelItemCount()):
            g = self.tree.topLevelItem(i)
            any_shown = False
            for k in self.children(g):
                vis = self.matches(k.data(0, Qt.ItemDataRole.UserRole), k, text, show)
                k.setHidden(not vis)
                any_shown |= vis
            g.setHidden(not any_shown)
            if text and any_shown:
                g.setExpanded(True)
            self.group_state(g)
        self.tree.blockSignals(False)
        self.tree.setUpdatesEnabled(True)
        self.update_count()

    def update_count(self):
        total = len(self.games)
        ticked = len(self.ticked_paths())
        shown = sum(1 for it in self.items.values() if not it.isHidden())
        if not total:
            return
        self.count.setText('%d of %d ticked%s' % (ticked, total, ' · %d shown' % shown if shown != total else ''))
        set_color(self.count, '')
        self.build_btn.setText('Build %d ROM%s' % (ticked, 's' * (ticked != 1)) if ticked else 'Build ROMs')
        self.check_btn.setText('Check Zips (%d)' % ticked if ticked else 'Check Zips')

    def double_clicked(self, it, _col):
        p = it.data(0, Qt.ItemDataRole.UserRole)
        if p and self.out.text():
            try:
                f = out_files(p, self.games[p], self.opts())[0][0]
            except ValueError:
                return
            if os.path.isfile(f):
                open_path(os.path.dirname(f))

    # ------------------------------------------------------------ details
    def current_path(self):
        it = self.tree.currentItem()
        return it.data(0, Qt.ItemDataRole.UserRole) if it is not None else None

    def show_details(self):
        p = self.current_path()
        self.parts.clear()
        if not p:
            self.d_head.setText('<span style="color:%s">Pick a game on the left to see its ROM files and where they '
                                'were found.</span>' % GREY)
            self.update_example(None)
            return
        info = self.games[p]
        lines = ['<b>%s</b>' % esc(info['name'])]
        meta = ', '.join(x for x in (info.get('year'), info.get('manufacturer')) if x)
        if meta:
            lines.append(esc(meta))
        lines.append('Set <b>%s</b>%s · %s' % (esc(info.get('setname') or '?'),
                                                ' (parent %s)' % esc(info['parent']) if info.get('parent') else '',
                                                esc(g42_describe(info.get('cfg')))))
        lines.append('<span style="color:%s">%s</span>' % (GREY, esc(os.path.relpath(p, self.mra_dir.text()))))
        if info['root'] is None:
            lines.append('<span style="color:%s">Can\'t read this MRA: %s</span>' % (RED, esc(info['error'])))
            self.d_head.setText('<br>'.join(lines))
            self.update_example(p)
            return
        idx = INDEXES
        zips = []
        for rom in info['root'].findall('rom'):
            if rom_index(rom) in idx:
                zips += [z for z in zip_list(rom.get('zip')) or fallback_zips(info['root']) if z not in zips]
        lines.append('Zips: %s' % esc(', '.join(zips) or 'none'))
        if self.zips.count():
            src = self.source()
            rows, gone, lacks = check_game(info['root'], src, idx)
            st = check_state(rows, gone, lacks)
            self.state[p] = st
            col = GREEN if st[0] == 'ready' else RED
            lines.append('<span style="color:%s"><b>%s</b></span>%s' % (
                col, esc(st[1]), (' — %s' % esc('not in the ROM folders: ' + ', '.join(gone)))
                if gone and st[0] != 'ready' else ''))
            for r in rows:
                where = os.path.basename(r['zip']) if r['zip'] else 'missing'
                it = QTreeWidgetItem([r['name'], where if r['state'] == 'found' else
                                      '%s (crc %08x)' % (where, src.find(r['zips'], r['name'], '')[1].CRC)
                                      if r['state'] == 'wrong' else 'missing', r['crc'], str(r['index'])])
                c = {'found': '', 'wrong': ORANGE, 'missing': RED}[r['state']]
                if c:
                    it.setForeground(1, QColor(c))
                it.setToolTip(1, r['zip'] or 'Looked for in: %s' % ', '.join(r['zips']))
                it.setToolTip(0, r['name'])
                self.parts.addTopLevelItem(it)
            self.refresh_item(p)
        else:
            lines.append('<span style="color:%s">Add your ROM folders to see what\'s found.</span>' % ORANGE)
        self.d_head.setText('<br>'.join(lines))
        self.update_example(p)

    def refresh_item(self, p):
        it = self.items.get(p)
        st = self.state.get(p)
        if it is None or not st:
            return
        self.tree.blockSignals(True)
        it.setText(self.COL_ZIPS, st[1])
        it.setToolTip(self.COL_ZIPS, st[2])
        it.setForeground(self.COL_ZIPS, QColor(GREEN if st[0] == 'ready' else RED))
        self.tree.blockSignals(False)

    # ------------------------------------------------------------ output
    def options_changed(self):
        self.built = {}                         # the output changed: the Output column comes from the files
        self.refresh_states()
        self.show_details()

    def update_example(self, p):
        try:
            opts = self.opts()
        except ValueError as e:
            self.example.setText(str(e))
            set_color(self.example, RED)
            return
        if p is None and self.games:
            p = next((q for q, i in self.games.items() if i['root'] is not None), None)
        info = self.games.get(p) if p else None
        if info is None:
            info, p = {'name': "Guardians of the 'Hood", 'setname': 'guardian', 'parent': '',
                       'core': 'Arcade-Atari-G42', 'year': '1992', 'manufacturer': 'Atari Games',
                       'game': "Guardians of the 'Hood", 'platform': 'g42_guardian'}, "Guardians of the 'Hood.mra"
        try:
            files = out_files(p, info, dict(opts, out=opts['out'] or '<output folder>'))
        except ValueError as e:
            self.example.setText(str(e))
            set_color(self.example, RED)
            return
        self.example.setText('Builds: ' + '   '.join(os.path.normpath(f) for f, _ in files))
        set_color(self.example, GREY if opts['out'] else ORANGE)

    def open_out(self):
        d = self.out.text()
        if d and os.path.isdir(d):
            open_path(d)
        else:
            self.warn('The output folder isn\'t there yet (it is made by the first build).')

    # ------------------------------------------------------------ check / build
    def start(self, title, fn, *args, on_done=None):
        self.log('— %s —' % title)
        self.worker = Worker(fn, *args)
        self.worker.line.connect(self.log)
        self.worker.step.connect(lambda i, n: (self.progress.setMaximum(max(n, 1)), self.progress.setValue(i)))

        def finished(result):
            self.worker = None
            for b in (self.check_btn, self.build_btn):
                b.setEnabled(True)
            self.stop_btn.setEnabled(False)
            self.progress.setVisible(False)
            if on_done:
                on_done(result)
            if getattr(self, 'pending_scan', False):
                self.scan()
        self.worker.finished_with.connect(finished)
        for b in (self.check_btn, self.build_btn):
            b.setEnabled(False)
        self.stop_btn.setEnabled(True)
        self.progress.setValue(0)
        self.progress.setVisible(True)
        self.worker.start()

    def stop(self):
        if self.worker is not None:
            self.worker.cancel.set()
            self.stop_btn.setEnabled(False)

    def ready_to_run(self):
        if self.worker is not None:
            return None
        mras = self.ticked_paths()
        if not mras:
            self.warn('Tick the games to work on first.')
            return None
        if not self.zips.count():
            self.warn('Add your MAME / HBMAME zip folders under Sources first.')
            return None
        try:
            opts = self.opts()
        except ValueError as e:
            self.warn(str(e))
            return None
        return mras, opts

    def check(self):
        got = self.ready_to_run()
        if got:
            mras, opts = got
            self.start('Check Zips (%d game%s)' % (len(mras), 's' * (len(mras) != 1)), check_task, mras,
                       self.zip_inputs(), self.zip_subdirs.isChecked(), self.deep.isChecked(), INDEXES,
                       on_done=lambda r: self.done(r, self.state))

    def build(self):
        got = self.ready_to_run()
        if not got:
            return
        mras, opts = got
        if not opts['out']:
            return self.warn('Pick the output folder first.')
        clash = {}
        for p in mras:
            try:
                for f, _ in out_files(p, self.games[p], opts):
                    clash.setdefault(pkey(f), []).append(self.games[p]['name'])
            except ValueError as e:
                return self.warn(str(e))
        clash = [v for v in clash.values() if len(v) > 1]
        if clash:
            if QMessageBox.question(
                    self, APP, 'These games would be written to the same file, the last one winning:\n\n%s\n\n'
                               'Name the files by game name or MRA file name to keep them apart. Build anyway?'
                    % '\n'.join(', '.join(v) for v in clash[:12])) != QMessageBox.StandardButton.Yes:
                return
        self.start('Build (%d game%s)' % (len(mras), 's' * (len(mras) != 1)), build_task, mras, self.zip_inputs(),
                   self.zip_subdirs.isChecked(), self.deep.isChecked(), opts, on_done=lambda r: self.done(r, self.built))

    def done(self, result, into):
        if result:
            into.update(result)
        self.refresh_states()
        self.show_details()
        self.save()

    # ------------------------------------------------------------ settings
    def load(self):
        try:
            with open(SETTINGS, encoding='utf-8') as f:
                s = json.load(f)
        except (OSError, ValueError):
            s = {}
        self.ticks = {k: set(v) for k, v in (s.get('ticks') or {}).items()}
        self.mra_subdirs.blockSignals(True)
        self.mra_subdirs.setChecked(s.get('mra_subdirs', True))
        self.mra_subdirs.blockSignals(False)
        self.zip_subdirs.blockSignals(True)
        self.zip_subdirs.setChecked(s.get('zip_subdirs', True))
        self.zip_subdirs.blockSignals(False)
        self.deep.blockSignals(True)
        self.deep.setChecked(s.get('deep', False))
        self.deep.blockSignals(False)
        for p in s.get('zips') or []:
            self.zips.addItem(p)
        self.out.set(s.get('out', ''), quiet=True)
        for w, k, default in ((self.pattern, 'pattern', DEFAULT_PATTERN), (self.ext, 'ext', '.rom')):
            w.blockSignals(True)
            w.setText(s.get(k, default))
            w.blockSignals(False)
        self.naming.blockSignals(True)
        self.naming.setCurrentIndex(max(self.naming.findData(s.get('naming', 'name')), 0))
        self.naming.blockSignals(False)
        self.skip.setChecked(s.get('skip', False))
        self.force.setChecked(s.get('force_md5', False))
        for key, sp in (('hsplit', self.hsplit), ('vsplit', self.vsplit), ('columns', self.tree.header()),
                        ('geometry', self)):
            if s.get(key):
                data = QByteArray.fromBase64(s[key].encode('ascii'))
                (sp.restoreGeometry if key == 'geometry' else sp.restoreState)(data)
        self.zip_count.setText('add your MAME / HBMAME zip folders' if not self.zips.count() else '')
        self.mra_dir.set(s.get('mra_dir', ''), quiet=True)
        self.update_example(None)
        QTimer.singleShot(0, self.scan)
        if self.zips.count():
            QTimer.singleShot(0, self.source)

    def save(self):
        b64 = lambda q: bytes(q.toBase64()).decode('ascii')
        s = {'mra_dir': self.mra_dir.text(), 'mra_subdirs': self.mra_subdirs.isChecked(), 'zips': self.zip_inputs(),
             'zip_subdirs': self.zip_subdirs.isChecked(), 'deep': self.deep.isChecked(), 'out': self.out.text(), 'pattern': self.pattern.text(),
             'naming': self.naming.currentData(), 'ext': self.ext.text(), 'skip': self.skip.isChecked(),
             'force_md5': self.force.isChecked(), 'ticks': {k: sorted(v) for k, v in self.ticks.items() if v},
             'hsplit': b64(self.hsplit.saveState()), 'vsplit': b64(self.vsplit.saveState()),
             'columns': b64(self.tree.header().saveState()), 'geometry': b64(self.saveGeometry())}
        try:
            with open(SETTINGS, 'w', encoding='utf-8') as f:
                json.dump(s, f, indent=1)
        except OSError as e:
            self.log('warning: can\'t save the settings: %s' % e)

    def closeEvent(self, ev):
        if self.worker is not None:
            self.worker.cancel.set()
            self.worker.wait(5000)
        self.save()
        super().closeEvent(ev)


def main():
    app = QApplication(sys.argv)
    app.setApplicationName(APP)
    w = MainWindow()
    w.show()
    sys.exit(app.exec())


if __name__ == '__main__':
    main()
