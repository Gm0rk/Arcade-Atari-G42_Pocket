# Atari G42 for the Analogue Pocket (openFPGA)

> **AI disclosure:** this core was developed using AI and MAME as a reference.
> (Claude, by Anthropic - Opus 5.5 & Sonnet 5.5).

A port of the [Arcade-Atari-G42 MiSTer core](https://github.com/Gm0rk/Arcade-Atari-G42_MiSTer) to the Analogue Pocket.

> **Status: Build 3, not yet compiled through in Quartus or run on a Pocket.** Build 2's Guardians
> compile did not fit (31,756 of 18,480 ALMs: four memories built from registers); Build 3 makes
> them block RAM. The three bitstreams lint clean, a Verilator simulation of the Pocket board
> (loader, SDRAM, PSRAM, SRAM, save slot, video output) passes, and the changed memories match the
> MiSTer core's clock for clock. Expected: about 277 of 308 M10K, 7,000 to 8,000 ALMs. Read
> [`docs/POCKET_PORT.md`](docs/POCKET_PORT.md) first.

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

ROMs are not included.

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