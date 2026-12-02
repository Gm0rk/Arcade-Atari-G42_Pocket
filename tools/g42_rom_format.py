"""G42P header + image (Atari G42)

ROM format plug-in for pocket_packager.py: the .rom for the Atari G42 cores' data slot 0
(see rtl/pocket/pocket_dl.sv).

    0x0000  header (4 KB): "G42P", the game's eight configuration bytes (the MRA's
            <rom index="1">, in two words, byte 0 first), the image length
            (32-bit big-endian words)
    0x1000  the image (MRA <rom index="0">), padded to 4 bytes

Byte 0 of the configuration is the game id (0 Road Riot 4WD, 1 Danger Express, 2 Guardians
of the 'Hood). The core that runs a game is the profile entry whose "game_ids" holds its id.
The per-game cores (pocket_release.json) run only files of their own game; the system core
(pocket_release_system.json, its own profile) runs Guardians of the 'Hood and Danger Express
and refuses Road Riot 4WD, which raises here as no core of that profile runs it.

Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
"""
import struct

INDEXES = (0, 1)
MAGIC = 0x47343250          # "G42P"
HDR_BYTES = 0x1000


def _pad4(b):
    return b + bytes(-len(b) % 4)


def config(streams):
    t = streams.get(1)
    return bytes(t[:8]) if t is not None and len(t) >= 8 else None


def build(streams, mra):
    cfg = config(streams)
    if cfg is None:
        raise ValueError('<rom index="1"> holds no configuration (8 bytes)')
    img = _pad4(streams[0])
    return (struct.pack('>I', MAGIC) + cfg + struct.pack('>I', len(img))).ljust(HDR_BYTES, b'\0') + img


def platform(streams, mra, cores):
    cfg = config(streams)
    if cfg is None:
        return None             # index 1 needs the zips: decided when packing
    for c in cores:
        if cfg[0] in c.get('game_ids', ()):
            return c['platform']
    raise ValueError('game id %d: no core in the profile runs it' % cfg[0])


def describe(streams, mra):
    cfg = config(streams)
    return 'configuration %s' % cfg.hex(' ').upper() if cfg is not None else ''
