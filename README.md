# Atari G42 for the Analogue Pocket (openFPGA)

> **AI disclosure:** this core was developed using AI and MAME as a reference.
> (Claude, by Anthropic - Opus 5.5 & Sonnet 5.5).

A port of the [Arcade-Atari-G42 MiSTer core](https://github.com/Gm0rk/Arcade-Atari-G42_MiSTer)
(Build 8) to the Analogue Pocket, built on the openFPGA core template. One Pocket core per game,
each with its own bitstream, name, button labels and folders: **Road Riot 4WD** (three sets),
**Guardians of the 'Hood** and **Danger Express**. One Quartus project builds them, one revision
per game.

> **Status: Build 3, not yet compiled through in Quartus or run on a Pocket.** Build 2's Guardians
> compile did not fit (31,756 of 18,480 ALMs: four memories built from registers); Build 3 makes
> them block RAM. The three bitstreams lint clean, a Verilator simulation of the Pocket board
> (loader, SDRAM, PSRAM, SRAM, save slot, video output) passes, and the changed memories match the
> MiSTer core's clock for clock. Expected: about 277 of 308 M10K, 7,000 to 8,000 ALMs. Read
> [`docs/POCKET_PORT.md`](docs/POCKET_PORT.md) first.

## Games

| Game | Pocket core | Sets | Title Screen | Gameplay |
|---|---|---|---|---|
| Danger Express (prototype) | `Gm0rk.DangerExpress` | dangerex | | |
| Guardians of the 'Hood | `Gm0rk.GuardiansOfTheHood` | guardian | | |
| Road Riot 4WD | `Gm0rk.RoadRiot4WD` | roadriot, roadriota, roadriotb | | |

## Layout

| | |
|---|---|
| `core.json`, `data.json`, `video.json`, `audio.json`, `input.json`, `interact.json`, `variants.json`, `info.txt` | openFPGA definition files (`make_release.py` fills in `core.json`, `input.json` and `interact.json` for each game) |
| `dist/` | `games.json` (one entry per game core: name, platform, bitstream, button labels, Core Settings), platform images, the icon |
| `pocket_release.json` | the Pocket release packager's profile (made from `dist/games.json` by `make_release.py --profile`), with `tools/g42_rom_format.py` |
| `src/fpga/` | Quartus project `AtariG42.qpf`: revisions `RoadRiot4WD`, `GuardiansOfTheHood`, `DangerExpress`; `core/core_top.v`, the PLL, the SDC, Analogue's `apf/` framework, `clean.bat` |
| `rtl/` | the G42 core's RTL (MiSTer Build 8), with the Pocket build options |
| `rtl/pocket/` | the Pocket glue: the board wrapper, ROM loader, save slot, PSRAM and SRAM controllers, video and audio out |
| `tools/` | `make_release.py` (each game's core), `pocket_rom_pack.py` (MRA + MAME zip -> `.rom`), `g42_rom_format.py`, `rbf_reverse.py`, `make_images.py` |
| `sim_pocket/` | lint script, the Pocket board simulation, the memories against the MiSTer core's (Verilator) |
| `mra/` | the MRAs (used by the packer) |

## Build and install

1. Quartus Prime Lite 18.1: open `src/fpga/AtariG42.qpf` and compile each game's revision
   (Project > Revisions): `RoadRiot4WD`, `GuardiansOfTheHood`, `DangerExpress`. Each writes
   `src/fpga/output_files/<revision>.rbf`.
2. `python tools/make_release.py --out release` lays out every core whose `.rbf` is there
   (`--cores RoadRiot4WD` for some only), or use the Pocket release packager with
   `pocket_release.json`.
3. A ROM file for each game, into its own `Assets/<platform>/common/`, for example
   `python tools/pocket_rom_pack.py --mra "mra/Road Riot 4WD (04 Dec 1991, conversion kit).mra" --zips <MAME roms folder> --release release`.
4. Copy `Cores`, `Platforms` and `Assets` from `release/` onto the root of the Pocket's SD card.
5. On the Pocket: openFPGA, the game, then its `.rom` file.

ROM zips are not included. The packer checks the image's md5 against the MRA. Which files each
core needs: `docs/POCKET_PORT.md`, "Packaging".

## Controls

D-pad = joystick, Select = coin, Start = start, L2 (held) = test switch. Controllers 1 to 3 on
the dock are players 1 to 3 (Guardians).

| Game | Buttons |
|---|---|
| Road Riot 4WD | A Left Trigger, B Right Trigger, R Pedal; a docked analog controller's left stick steers, its right stick pushed up is the pedal |
| Guardians of the 'Hood | Y Punch 1, B Kick 1, R Defend, X Punch 2, A Kick 2 |
| Danger Express | A Fire, B Jump, X Duck |

Core Settings > Service Mode is the test switch: ticked, the game shows its test menu; unticked,
it goes back to the game. Core Settings > Wheel Sensitivity (Road Riot 4WD): Medium, High, Low.
The EEPROM (operator settings, high scores, Road Riot's calibration) is saved per game when the
core is quit; the file is the same as the MiSTer core's `.nvm`.

## Credits and licence

- [MAME](https://www.mamedev.org/), the reference for the hardware's behaviour (`atarig42.cpp`
  and the files the MiSTer core lists). No MAME code is compiled into the core.
- [fx68k](https://github.com/ijor/fx68k): Jorge Cwik (the 68000)
- T65: Daniel Wallner, Mike Johnson, Wolfgang Scherr and Morten Leikvoll (the JSA III's 6502)
- [JT51 and JT6295](https://github.com/jotego): Jose Tejada (jotego) (the YM2151 and OKI6295)
- [openFPGA core template](https://github.com/open-fpga/core-template): Analogue
- agg23's [analogue-pocket-utils](https://github.com/agg23/analogue-pocket-utils), the I2S
  output's form

The core is released under the GNU General Public License v3.0 (`LICENSE`). fx68k, T65, JT51 and
JT6295 keep their own licences and authorship. `src/fpga/apf/` is Analogue's openFPGA framework
from the core template and stays under the licence in its own file headers.

No ROM data is included or distributed.
