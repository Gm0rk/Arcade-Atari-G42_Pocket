# Pocket ROM Builder (Atari G42)

Builds the `.rom` files the Atari G42 Pocket cores load, from your MAME zips, using the MRA files in
this repo's `mra` folder.

An MRA describes how a game's ROM is laid out: which files, from which zips, in what order and
interleaved how. Pocket ROM Builder follows those instructions the way MiSTer does and writes each
game as one file: a 4 KB header holding the game's configuration (the MRA's `<rom index="1">`), then
its ROM image (`<rom index="0">`). It is the same file `tools/pocket_rom_pack.py` makes.

## Games

| Game | MAME zip | Pocket core | Folder on the SD card |
|---|---|---|---|
| Guardians of the 'Hood | `guardian.zip` | `Gm0rk.GuardiansOfTheHood` | `Assets/g42_guardian/common` |
| Danger Express (prototype) | `dangerex.zip` | `Gm0rk.DangerExpress` | `Assets/g42_dangerex/common` |
| either | | `Gm0rk.AtariG42` (system core) | `Assets/atari_g42/common` |

Road Riot 4WD is not supported. The tool lists its MRAs too (it reads every Atari G42 MRA); leave
them unticked.

## Requirements

- Python 3.9 or newer
- PyQt6

Everything else comes with Python.

```
pip install PyQt6
```

On Windows, if `pip` isn't on your PATH, use `py -m pip install PyQt6`.

## Running it

From the repo's root:

```
python tools/pocket_rom_builder/pocket_rom_builder_gui.py
```

Settings, including your folders and which games are ticked, are saved in
`pocket_rom_builder_settings.json` next to the script.

## How to use it

1. **MRA folder**: pick this repo's `mra` folder. MiSTer's `_Arcade` folder works too; only the
   Atari G42 MRAs are listed. **Subfolders** adds `_alternatives`, which holds only Road Riot 4WD's
   older sets, so it can stay off.
2. **ROM folders**: click **+ Add Folder…** for your MAME zip folder. A single zip can be added with
   **+ Add Zips…**.
3. **Tick the games**: Guardians of the 'Hood, Danger Express (prototype), or both.
4. **Check Zips** (optional): shows whether every file each game needs was found. Hover the **Zips**
   column, or click a game, to see what's missing and where each file was found.
5. **Output folder**: the root of the Pocket's SD card, or a folder you copy onto its root. With the
   default **Sub-folder**, `Assets/{platform}/common`, each game's file goes into its own core's
   folder (`Assets/g42_guardian/common`, `Assets/g42_dangerex/common`).
   For the system core, set **Sub-folder** to `Assets/atari_g42/common`. To use both the per-game
   cores and the system core, build twice, once with each sub-folder.
6. **Build ROMs**. The log lists each file written and anything that failed. Double-click a built
   game to open its folder.
7. On the Pocket: openFPGA, the game (or Atari G42), then its `.rom` file.

## Output options

| Option | What it does |
|---|---|
| Sub-folder | A folder inside the output folder for each game, built from MRA fields: `{platform}` (`g42_guardian`, `g42_dangerex`), `{game}`, `{core}`, `{setname}`, `{parent}`, `{name}`, `{year}`, `{manufacturer}`. The default is `Assets/{platform}/common`; for the system core, `Assets/atari_g42/common`. Leave it empty to write straight into the output folder. |
| File names | Game name (`Guardians of the 'Hood.rom`, the default), set name (`guardian.rom`) or the MRA's file name. Any name works: the core reads which game it is from the file's header. |
| Extension | `.rom`. Keep it: the cores' data slot only accepts `.rom` files. |
| Skip games already built | Leaves a game alone if its file is already in the output folder. |
| Build even if the MD5 differs | Writes the file even when its MD5 doesn't match the MRA's, with a warning in the log. The game may not run. |

## How ROM files are found

- Each file is looked for only in the zips its MRA names (`guardian.zip`, `dangerex.zip`), first by
  CRC and then by name, the same way MiSTer does.
- Only those zips are opened, so pointing at a full MAME set is fine.
- Merged, split and non-merged sets all work.
- If the same zip name is in more than one ROM folder, each is searched.
- **Deep search** handles zips that are renamed or packed differently from MAME: if a file isn't in
  the named zips, it's found by CRC in any zip. This is slow on a full set, because every zip is
  opened once.

## When a game won't build or start

| Message | Meaning |
|---|---|
| `missing 2 of 33 (no dangerex.zip)` | Those files aren't in your zips. Usually the zip is missing, or your set is too old or too new for the MRA (MAME 0.264). |
| `1 wrong version` | A file with the right name is there but its CRC differs, so it's a different version of the ROM. |
| `md5 … the MRA expects …` | The files were all found, but the assembled ROM doesn't match the MRA's MD5. |
| The game doesn't start on the Pocket (black screen) | The file is another game's: each core checks the file's header and won't start a game it doesn't run (a Danger Express file in the Guardians core's folder, say). Check the sub-folder. |
