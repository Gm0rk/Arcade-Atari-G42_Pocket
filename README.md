# Atari G42 for the Analogue Pocket (openFPGA)

<img src="https://github.com/Gm0rk/arcade-atari-g42_pocket/blob/main/images/Atari_G42_Pocket.jpg" alt="Atari-G42 Logo">

> **AI disclosure:** this core was developed using AI, Gm0rk's Atari G42 MiSTer core, and MAME as a reference.
> (Claude, by Anthropic - Opus 5.5 & Sonnet 5.5).

A port of [Gm0rk's Atari-G42 MiSTer core](https://github.com/Gm0rk/Arcade-Atari-G42_MiSTer) to the Analogue Pocket.
**Guardians of the 'Hood** and **Danger Express**.

## Games

| Game | Pocket core | Sets | Title Screen | Gameplay |
|---|---|---|---|---|
| Danger Express (prototype) | `Gm0rk.DangerExpress` | dangerex | <img src="https://github.com/Gm0rk/arcade-atari-g42_pocket/blob/main/images/DangerExpress.png" width="300" alt="Danger Express title screen"> | <img src="https://github.com/Gm0rk/arcade-atari-g42_pocket/blob/main/images/DangerExpress2.png" width="300" alt="Danger Express gameplay"> |
| Guardians of the 'Hood | `Gm0rk.GuardiansOfTheHood` | guardian | <img src="https://github.com/Gm0rk/arcade-atari-g42_pocket/blob/main/images/Guardians.png" width="300" alt="Guardians title screen"> | <img src="https://github.com/Gm0rk/arcade-atari-g42_pocket/blob/main/images/Guardians2.png" width="300" alt="Guardians gameplay"> |

> **Note:** Road Riot 4WD is not supported.

The system core, `Gm0rk.AtariG42` (platform "Atari G42"), runs guardian and dangerex from its
own `Assets/atari_g42/common/` folder; a per-game core and the system core can both be installed.

## Layout

| | |
|---|---|
| `core.json`, `data.json`, `video.json`, `audio.json`, `input.json`, `interact.json`, `variants.json`, `info.txt` | openFPGA definition files (`make_release.py` fills in `core.json`, `input.json` and `interact.json` for each game) |
| `dist/` | `games.json` (one entry per core: name, platform, bitstream, button labels, Core Settings; the packager's profiles), platform images, the icon |
| `pocket_release.json`, `pocket_release_system.json` | the Pocket release packager's profiles, the per-game cores and the system core (made from `dist/games.json` by `make_release.py --profile`), with `tools/g42_rom_format.py` |
| `src/fpga/` | Quartus project `AtariG42.qpf`: revisions `GuardiansOfTheHood`, `DangerExpress`, `AtariG42` (system); `core/core_top.v`, the PLL, the SDC, Analogue's `apf/` framework, `clean.bat` |
| `rtl/` | the G42 core's RTL (MiSTer Build 8), with the Pocket build options |
| `rtl/pocket/` | the Pocket glue: the board wrapper, ROM loader, save slot, PSRAM and SRAM controllers, video and audio out |
| `tools/` | `make_release.py` (each core), `pocket_rom_pack.py` (MRA + MAME zip -> `.rom`), `g42_rom_format.py`, `pocket_rom_builder/` (the Pocket ROM Builder app and its readme), `rbf_reverse.py`, `make_images.py` |
| `sim_pocket/` | lint script, the Pocket board simulation, the memories against the MiSTer core's (Verilator) |
| `mra/` | the MRAs (used by the packer) |

## Build and install

1. Quartus Prime Lite 18.1: open `src/fpga/AtariG42.qpf` and compile the revisions you want
   (Project > Revisions): `GuardiansOfTheHood`, `DangerExpress`, `AtariG42`. Each
   writes `src/fpga/output_files/<revision>.rbf`.
2. `python tools/make_release.py --out release` lays out every core whose `.rbf` is there
   (`--cores GuardiansOfTheHood` for some only), or use the Pocket release packager with
   `pocket_release.json` (per-game cores) or `pocket_release_system.json` (system core).
3. A ROM file for each game, into the `Assets/<platform>/common/` of each laid-out core that runs
   it, for example
   `python tools/pocket_rom_pack.py --mra "mra/Guardians of the 'Hood.mra" --zips <MAME roms folder> --release release`.
4. Copy `Cores`, `Platforms` and `Assets` from `release/` onto the root of the Pocket's SD card.
5. On the Pocket: openFPGA, the game (or Atari G42), then its `.rom` file.

ROM zips are not included. The packer checks the image's md5 against the MRA. Given a folder
(your MAME roms folder), it reads only the zips the MRA names, as MiSTer does. Which files each
core needs: `docs/POCKET_PORT.md`, "Packaging".

## Building ROM files with "Pocket ROM Builder"

The `.rom` files can also be built with "Pocket ROM Builder",
[`pocket_rom_builder_gui.py`](tools/pocket_rom_builder/pocket_rom_builder_gui.py) in
`tools/pocket_rom_builder`: a window where you pick the MRA folder and your MAME zips, tick the
games and build. How to use it: [its readme](tools/pocket_rom_builder/README.md).

## Controls

D-pad = joystick, Select = coin, Start = start, L2 (held) = test switch. Controllers 1 to 3 on
the dock are players 1 to 3 (Guardians).

| Game | Buttons |
|---|---|
| Guardians of the 'Hood | Y Punch 1, B Kick 1, R Defend, X Punch 2, A Kick 2 |
| Danger Express | A Fire, B Jump, X Duck |

The system core maps the buttons for the game whose ROM file is loaded, as above; its labels name
both games' uses (A "Fire / Kick 2", B "Jump / Kick 1", X "Duck / Punch 2", Y "Punch 1", R
"Defend").

Core Settings > Service Mode is the test switch: ticked, the game shows its test menu; unticked,
it goes back to the game.
The EEPROM (operator settings, high scores) is saved per game when the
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
