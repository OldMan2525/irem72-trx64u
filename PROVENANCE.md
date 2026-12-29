# Provenance

Where every third-party or derived part comes from and what was changed. State: 2026-12-29 (v0.3.10; the sources of the machine are those of v0.3.7).

## Upstream (fetched at build time, not stored here)
| Upstream | Commit |
|---|---|
| https://github.com/MiSTer-devel/Arcade-IremM72_MiSTer | `e54dee5387f41d05ef1ed77040105b9c31d54af0` |
| the same repository, only `rtl/v30/{registerpackage,export,bus_savestates,reg_savestates,divider,cpu}.vhd` | `06fcfaf1d0358cb380d492e6610ee65320263e8d` |
| https://github.com/Jondalar/TRX64U-MultiCore (build environment) | tag `v0.3.10` (`2395b4d8`); host copy and layer 2 template from tag `v0.3.7` (`d33b827`) |

## Changes to upstream
There is no patch file in this repository: `synth/prep_src.py` makes the edits on a copy, each one required to match exactly once.
`tools/vendor.py` puts the result into the build tree together with the patch (`cores/irem72/rtl/m72-trx.patch`), checksums and a
NOTICE. The edits: portability for Vivado; smaller work RAM and MCU PROM; the MCU as a parameter (off); the audio filters as a
parameter (simple one-pole, `rtl/lpf1.sv`); the CPU swapped for the VHDL V30 behind `rtl/v30_vhdl_bus.sv`; a tile look-ahead
hint; tile RAM byte enables; the sample ROM and the ROM channels moved to DDR2 (`rtl/irem_mem.v`); savestates stubbed out.
`synth/stubs/` are our stand-ins (savestate off, behavioural altsyncram, the out-of-context top).

## Taken or adapted from TRX64U-MultiCore (Alex Damhuis, GPL-3.0-or-later)
| File here | Source |
|---|---|
| rtl/irem_audio.v, irem_pad.v, irem_regs.v, irem_raster.v, irem_pixw.v, irem_clk.v, irem_cfgsync.v | the Neo Geo core's modules, through the same author's CPS-1 port (each header says so) |
| rtl/irem_mem.v, irem_cache.v | the same author's CPS-1 port |
| app/lib/irem72.cc, app/*.toml | the shape of cores/neogeo/app |
| app/lib/hk_defaults.h | copy of the core apps' shared header |
| layer2_irem72.v, mono/ (not stored here) | generated in the build tree by tools/gen_layer2.py (from cores/neogeo/layer2_neogeo.v) and tools/gen_mono.py (from cores/snes/mono; its `av_rgb.v` gets the 256 line fit for the A/V port) |

The rest of this repository was written for this project by OldMan2525.

## Checks
`tools/check_no_roms.sh` (optionally `--against` a folder of your ROM files) looks for game data in the tracked files.
Comments that name `docs/S*.md` or `PLAN.md` refer to private work notes which are not part of this repository.
