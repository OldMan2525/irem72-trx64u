# Building the core

Needs: Linux, git, python3 (3.11+ only for registry tooling), g++, Verilator 5, Docker with a Vivado 2024.1 Artix-7 image
(`vivado-env:2024.1` of TRX64U-MultiCore), a `riscv32-unknown-elf-` toolchain image for the app, and about 30-60 minutes.
ghdl is optional (the lint then checks the VHDL CPU's ports only). One Vivado run at a time.

## One command

    git clone https://github.com/OldMan2525/irem72-trx64u ~/irem72-build
    export UP=https://github.com/Jondalar/TRX64U-MultiCore M72_URL=https://github.com/MiSTer-devel/Arcade-IremM72_MiSTer.git
    bash ~/irem72-build/scripts/v0400.sh tree

fetches Arcade-IremM72_MiSTer at its pin (`~/Arcade-IremM72_MiSTer`), makes `~/trx-irem72-040` = MultiCore `v0.4.0` on the branch `irem72-0.4.0`, vendors the machine into
`cores/irem72/rtl` (with the V30 files of `06fcfaf`), installs the glue, layer 2, the flat host copy (from the tag `v0.3.7`) and the app, checks, lints and commits.

`v0400.sh app` links the app from SDK 0.10.0 (downloaded, sha256 checked) with a `riscv32-unknown-elf-gcc` in the PATH or in
the Docker image `1541u-build:latest`, `v0400.sh build` makes the XC7A100T bitstream with the tree's own Vivado lane in the image `vivado-env:2024.1` (the XC7A50T's comes out of the released v0.3.10 file: its gateware is unchanged), and `v0400.sh pack` writes `~/trx64-artifacts/irem72-<commit>.cor` and `irem72_100T-<commit>.cor`. By hand the tree's own command makes the XC7A50T bitstream (`cores/irem72/mono/build.sh`):

    cd ~/trx-irem72-040
    docker run --rm -v "$PWD":/src -w /src vivado-env:2024.1 cores/irem72/mono/build.sh

The build fails when timing is not met.

## Benches
`scripts/s3.sh` (DDR2 bridge; `prep` first), `scripts/s4.sh all` (glue), `scripts/s4.sh avfit` (the A/V port's
60 Hz fit, after step 1), `sim/s2/run_bench.sh` (the two V30s against each
other), `app/tests/` (run by `scripts/v0400.sh test`). `scripts/s0.sh` and `synth/` also hold the out-of-context synthesis runs.
