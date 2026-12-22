# Credits

## The machine
- **Arcade-IremM72_MiSTer** by **wickerwaka** (Martin Donlon), pin `e54dee5`: the Irem M72 / M84 board.
  https://github.com/MiSTer-devel/Arcade-IremM72_MiSTer
- **RobertPeip**: the VHDL V30 (v30mz, from his WonderSwan core), as upstream used it up to commit `06fcfaf`.
- **Jose Tejada (jotego)**: jt51 (YM2151).
- **Guy Hutchison**: tv80 (Z80), based on the T80 of **Daniel Wallner**.
- **Sorgelig**: `sys/iir_filter.v` (read by the build, replaced by a simpler filter in this core).

## The platform
- **Alex Damhuis / Jondalar**: [TRX64U-MultiCore](https://github.com/Jondalar/TRX64U-MultiCore), the host; the Neo Geo core's
  layer-2 shell, pad, register, raster and frame-writer patterns; the Super Nintendo core's flat host copy.

## This repository
- Glue (DDR2 bridge and caches, frame writer, video raster, audio, controls, registers, loader), the core app, build scripts
  and benches: **OldMan2525**, with Claude (Anthropic) as coding assistant. Parts continue the same author's CPS-1 port.
