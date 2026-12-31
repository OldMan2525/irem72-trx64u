# Irem M72 / M84 core for TRX64U-MultiCore

The Irem M72 / M84 arcade board (R-Type II and relatives: NEC V30, Z80, YM2151, two tile layers, sprites) for the
[TRX64U-MultiCore](https://github.com/Jondalar/TRX64U-MultiCore) host on the Commodore 64 Ultimate.
The machine is [wickerwaka's MiSTer core](https://github.com/MiSTer-devel/Arcade-IremM72_MiSTer) with RobertPeip's VHDL V30.
It is a large (flat) core: host and core are one bitstream. Credits: [CREDITS.md](CREDITS.md).

**Status: experimental, core id `irem72`.** Tested: **R-Type II** on a C64 Ultimate (XC7A50T) with TRX64U-MultiCore
(picture, sound and play; NTSC, including the A/V port on a Commodore 1702). Everything else is untested.
v0.4.0 is the same machine built for host **0.4.0**, with a new menu app; R-Type II runs on it (2026-12-30). The XC7A100T file runs on real hardware too (2026-12-31), the same as the other one.
Please report bugs in [Issues](../../issues).

## Games
| Game | Board | Status |
|---|---|---|
| R-Type II | M84 | tested |
| R-Type | M72 | loads are accepted, untested |
| Hammerin' Harry (US) | M84 | loads are accepted, untested |
| Daiku no Gensan (Japan, **M84** set) | M84 | loads are accepted, untested |

Every other M72 game (and the M72 version of Daiku no Gensan) needs the board's 8751 MCU, which this release does not have:
the app refuses such a `.rom` with a message.

## Known issues in this release
- **A/V port at 60 Hz:** the board's 256 lines are fitted into the 224 rows a TV shows, so the whole picture is visible (BEAM
  gauge included) but slightly softer than in v0.3.6. For the sharper look, with the top and bottom cropped, either stay on v0.3.6
  (it needs host 0.3.6), or set *Video system* to PAL and force NTSC colours (F5, settings 1 and 2): that is a 50 Hz picture, so it
  flickers more. HDMI is not affected.
- MCU games are not supported.
- Game timing is the board's own 55 Hz, or 50 Hz. There is no 57 / 60 Hz game timing; at 55 Hz on a 60 Hz output,
  scrolling is not perfectly even.
- Vertical games are not rotated (all of them need the MCU anyway in this release).
- The CPU is the older V30 implementation, which is not cycle exact.

## Install
Download the file for your FPGA from the [latest release](../../releases/latest): `irem72.cor` for the XC7A50T (C64 Ultimate) or `irem72_100T.cor` for the XC7A100T (the host refuses the other one), and put it as `irem72.cor` in the cores folder
of the host (`/Usb0/cores/`).

## Make a .rom (you supply the game)
No game data is included or distributed here. You need your own MAME-style ROM zip and the game's `.mra` file from
[Arcade-IremM72_MiSTer `releases/`](https://github.com/MiSTer-devel/Arcade-IremM72_MiSTer/tree/main/releases), then
MiSTer's `mra` tool ([mra-tools-c](https://github.com/sebdel/mra-tools-c)):

    mra -z /folder/with/the/zips "R-Type II (World).mra"

Copy the resulting `.rom` to the stick. Keep its name (the MAME set name, e.g. `rtype2.rom`): the app picks the game's
default DIP switches by it.

**R-Type II with mra-tools-c:** the MRA's second graphics block (`gfx2`, region `02`) puts two parts on each map lane of one
`<interleave>`. MiSTer itself reads that correctly, but the mra-tools-c build used here wrote a half-size region. Edit a copy of
the MRA and split that block in two (keep each part's attributes):

    <interleave output="32">  ic50 map="0001", ic56 map="0010", ic65 map="0100", ic63 map="1000"  </interleave>
    <interleave output="32">  ic51 map="0001", ic57 map="0010", ic66 map="0100", ic64 map="1000"  </interleave>

A correct R-Type II (World) `.rom` is 2,293,781 bytes. The other R-Type II MRAs have the same layout.

## Use
Start the core, open the Library (F3), pick the `.rom`, **Run**.

| Control | Player 1 | Player 2 |
|---|---|---|
| Stick | joystick port 1 | joystick port 2 |
| Button 1 (fire) | joystick fire | joystick fire |
| Button 2 | SPACE | right SHIFT |
| Buttons 3 / 4 | Z / X | / and , |
| Start | F1 | F7 |
| Coin | F5 | + |
| Service | F3 | = |

**USB pads (Xbox layout by default):** A = button 1, B = button 2, X = button 3, Y = button 4, Start = Start, Back = Coin.
Change it with "Map buttons, pad 1 / 2". "Joystick ports: Swapped" exchanges the two C64 ports.

**Settings:** *Video system* NTSC 60 Hz (default), PAL 50 Hz or PAL-60, for HDMI and the A/V port; *Game timing* 55 Hz (as the
board) or 50 Hz; DIP switches (game defaults or manual); game volume; audio filters; layer and sprite switches.

## Build
See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md). The registers are in [docs/regs.md](docs/regs.md).

## Versioning
A release `vX.Y.Z` is built against TRX64U-MultiCore host `X.Y.Z` and runs only on that host.

| Release | Host |
|---|---|
| v0.4.0 | 0.4.0 (app on SDK 0.10.0, first file for the XC7A100T; the machine is unchanged) |
| v0.3.10 | 0.3.10 (app on SDK 0.9.0, `Reset` and `Restart Core` in F1; the machine is unchanged) |
| v0.3.7 | 0.3.7 (whole picture on the A/V port at 60 Hz, twice the volume, new app base) |
| v0.3.6 | 0.3.6 (first release: R-Type II) |

## Licence
See [LICENSE](LICENSE) (GPL v3) and [NOTICE](NOTICE), which also states one **open licensing question** about the CPU files.
Provenance: [PROVENANCE.md](PROVENANCE.md).
