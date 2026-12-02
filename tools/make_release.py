#!/usr/bin/env python3
"""
make_release.py - lay the cores out as they go on the Pocket's SD card

The cores of dist/games.json: one per game, each with its own bitstream (one Quartus
revision per game in src/fpga/AtariG42.qpf: RoadRiot4WD, GuardiansOfTheHood,
DangerExpress), and the system core AtariG42 (revision AtariG42: Guardians of the 'Hood
and Danger Express):

    make_release.py --out release
        (every core whose bitstream is in src/fpga/output_files: <revision>.rbf)
    make_release.py --rbf-dir path/to/rbfs --cores RoadRiot4WD,DangerExpress --out release
    make_release.py --profile
        (writes the Pocket release packager's profiles from dist/games.json: one file per
         entry of its "profiles", pocket_release.json for the per-game cores and
         pocket_release_system.json for the system core; run it after changing the table)

writes, for each core whose bitstream is found:
    release/Cores/Gm0rk.<shortname>/   core.json, input.json, interact.json made for the game
                                       (dist/games.json: name, platform, button names, settings),
                                       data.json video.json audio.json variants.json info.txt
                                       as they are, icon.bin, bitstream.rbf_r (bits reversed)
    release/Platforms/<platform>.json, release/Platforms/_images/<platform>.bin
    release/Assets/<platform>/common/   (the game's .rom files: pocket_rom_pack.py --release,
                                        which writes a game to every laid-out core that runs it)

Copy the three folders onto the SD card's root.

Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
"""
import argparse
import json
import os
import shutil
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHARED = ['data.json', 'video.json', 'audio.json', 'variants.json', 'info.txt']   # the same for every core
def button_maps(table, core):
    """input.json's mappings for a core: its buttons in the order dist/games.json lists them (the
    MRA's order), then the common ones."""
    names = dict(core['buttons'])
    for k, v in table.get('common_buttons', {}).items():
        names.setdefault(k, v)
    return [{'id': i, 'name': v, 'key': k} for i, (k, v) in enumerate(names.items())]
REVERSE = bytes(int('{:08b}'.format(i)[::-1], 2) for i in range(256))
RBF_DIR = os.path.join(ROOT, 'src', 'fpga', 'output_files')


def load_table(root=ROOT):
    with open(os.path.join(root, 'dist', 'games.json'), encoding='utf-8') as f:
        return json.load(f)


def core_dir_name(table, core):
    return '%s.%s' % (table['author'], core['shortname'])


def cores_for_game(table, game_id):
    """The cores (entries of the table) that run a game, by its game id (configuration byte 0):
    its per-game core, and the system core if it runs the game."""
    return [c for c in table['cores'] if game_id in c['game_ids']]


def bitstream_paths(table, rbf_dir=RBF_DIR):
    """{bitstream key: path of <revision>.rbf in rbf_dir, or '' if it is not there}."""
    out = {}
    for key, revision in table['bitstreams'].items():
        p = os.path.join(rbf_dir, revision + '.rbf')
        out[key] = p if os.path.isfile(p) else ''
    return out


def read_json(root, name):
    with open(os.path.join(root, name), encoding='utf-8') as f:
        return json.load(f)


def core_files(root, table, core):
    """{file name: JSON text} of the three files made for one core."""
    cj = read_json(root, 'core.json')
    md = cj['core']['metadata']
    md['shortname'] = core['shortname']
    md['description'] = core['description']
    md['author'] = table['author']
    md['platform_ids'] = [core['platform']]

    ij = read_json(root, 'input.json')
    ij['input']['controllers'] = [{'type': 'default', 'mappings': button_maps(table, core)}]

    xj = read_json(root, 'interact.json')
    want = core.get('interact')
    if want is not None:
        xj['interact']['variables'] = [v for v in xj['interact']['variables'] if v.get('name') in want]

    pj = {'platform': {'category': table['category'], 'name': core['name'], 'year': core['year'],
                       'manufacturer': table['manufacturer']}}
    dump = lambda d: json.dumps(d, indent=4) + '\n'
    return {'core.json': dump(cj), 'input.json': dump(ij), 'interact.json': dump(xj)}, dump(pj)


def platform_image(root, table, core):
    own = os.path.join(root, 'dist', 'platforms', '_images', core['platform'] + '.bin')
    return own if os.path.isfile(own) else os.path.join(root, 'dist', 'platforms', '_images', table['placeholder_image'])


def lay_out(root, table, bitstreams, out, only=None, log=print):
    """bitstreams: {bitstream key: rbf path or ''} (bitstream_paths). Lays out every core (or those
    in only) whose bitstream is given. Returns the list of cores laid out."""
    done = []
    for core in table['cores']:
        if only and core['shortname'] not in only:
            continue
        rbf = bitstreams.get(core['bitstream'])
        if not rbf:
            continue
        cdir = os.path.join(out, 'Cores', core_dir_name(table, core))
        os.makedirs(cdir, exist_ok=True)
        os.makedirs(os.path.join(out, 'Platforms', '_images'), exist_ok=True)
        os.makedirs(os.path.join(out, 'Assets', core['platform'], 'common'), exist_ok=True)
        made, plat = core_files(root, table, core)
        for name, text in made.items():
            with open(os.path.join(cdir, name), 'w', encoding='utf-8', newline='\n') as f:
                f.write(text)
        for name in SHARED:
            shutil.copy(os.path.join(root, name), cdir)
        shutil.copy(os.path.join(root, 'dist', 'icon.bin'), cdir)
        with open(os.path.join(out, 'Platforms', core['platform'] + '.json'), 'w', encoding='utf-8', newline='\n') as f:
            f.write(plat)
        shutil.copy(platform_image(root, table, core), os.path.join(out, 'Platforms', '_images', core['platform'] + '.bin'))
        with open(rbf, 'rb') as f:
            data = f.read()
        with open(os.path.join(cdir, 'bitstream.rbf_r'), 'wb') as f:
            f.write(data.translate(REVERSE))
        log('%s: %s, platform %s (bitstream %s, %d bytes)'
            % (core_dir_name(table, core), core['name'], core['platform'], os.path.basename(rbf), len(data)))
        done.append(core)
    return done


def profile(root, table, prof):
    """The Pocket release packager's profile for one entry of the table's "profiles": one entry
    per core of its bitstreams, with the patches of core.json, input.json and interact.json
    that core_files makes. The packager's ROM plug-in sends a game to the one core of the
    profile whose game_ids hold its id, so a profile never has two cores for one game."""
    cores = []
    for core in table['cores']:
        if core['bitstream'] not in prof['bitstreams']:
            continue
        maps = button_maps(table, core)
        entry = {
            'source': '.',
            'bitstream': 'src/fpga/output_files/%s.rbf' % table['bitstreams'][core['bitstream']],
            'game_ids': core['game_ids'],
            'patch': {
                'core.json': {'core': {'metadata': {'shortname': core['shortname'], 'description': core['description'],
                                                    'author': table['author'], 'platform_ids': [core['platform']]}}},
                'input.json': {'input': {'controllers': [{'type': 'default', 'mappings': maps}]}},
            },
            'platform': {'category': table['category'], 'name': core['name'], 'year': core['year'],
                         'manufacturer': table['manufacturer']},
        }
        if core.get('interact') is not None:
            entry['patch']['interact.json'] = {'interact': {'variables': {'$keep': {'name': core['interact']}}}}
        own = os.path.join('dist', 'platforms', '_images', core['platform'] + '.bin')
        if os.path.isfile(os.path.join(root, own)):
            entry['platform_image'] = own.replace(os.sep, '/')
        cores.append(entry)
    ids = [i for c in cores for i in c['game_ids']]
    if len(ids) != len(set(ids)):
        raise ValueError('%s: two cores run the same game' % prof['file'])
    return {
        'name': '%s.%s' % (table['author'], prof['name']),
        'zip_name': '{name}_{version}',
        'fallback_image': 'dist/platforms/_images/%s' % table['placeholder_image'],
        'cores': cores,
        'roms': {'plugin': 'tools/g42_rom_format.py'},
        'copy': ['dist/assets'],
    }


def main():
    table = load_table()
    names = [c['shortname'] for c in table['cores']]
    ap = argparse.ArgumentParser(description='Lay the cores out for the SD card.')
    ap.add_argument('--rbf-dir', default=RBF_DIR,
                    help='folder with the Quartus bitstreams, <revision>.rbf (default src/fpga/output_files)')
    ap.add_argument('--cores', help='only these cores, comma separated (%s)' % ','.join(names))
    ap.add_argument('--out', default='release')
    ap.add_argument('--profile', action='store_true',
                    help="write the packager's profiles (dist/games.json profiles) instead of laying out")
    a = ap.parse_args()
    if a.profile:
        for prof in table['profiles']:
            p = profile(ROOT, table, prof)
            with open(os.path.join(ROOT, prof['file']), 'w', encoding='utf-8', newline='\n') as f:
                f.write(json.dumps(p, indent=2) + '\n')
            print('wrote %s (%s, %d cores)' % (prof['file'], p['name'], len(p['cores'])))
        return
    only = set(a.cores.split(',')) if a.cores else None
    if only and only - set(names):
        ap.error('unknown core(s): %s' % ', '.join(sorted(only - set(names))))
    found = bitstream_paths(table, a.rbf_dir)
    done = lay_out(ROOT, table, found, a.out, only)
    if not done:
        sys.exit('no core laid out: none of %s is in %s'
                 % (', '.join(r + '.rbf' for r in table['bitstreams'].values()), a.rbf_dir))
    print('%d core(s) laid out in %s' % (len(done), a.out))


if __name__ == '__main__':
    main()
