# Building the core

Needs: Linux, git, python3 (3.11+ only for registry tooling), g++, Verilator 5, Docker with a Vivado 2024.1 Artix-7 image
(`vivado-env:2024.1` of TRX64U-MultiCore), a `riscv32-unknown-elf-` toolchain image for the app, and about 30-60 minutes.
ghdl is optional (the lint then checks the VHDL CPU's ports only). One Vivado run at a time.

The scripts expect these three checkouts (`TRX`, `UP` override the last two):

    git clone https://github.com/OldMan2525/irem72-trx64u ~/irem72-plan
    git clone https://github.com/Jondalar/TRX64U-MultiCore ~/TRX64U-MultiCore
    git -C ~/TRX64U-MultiCore checkout -q v0.3.7
    UP_URL=https://github.com/MiSTer-devel/Arcade-IremM72_MiSTer.git bash ~/irem72-plan/scripts/s0.sh fetch

## 1. The core into the MultiCore tree

    TRXUP=https://github.com/Jondalar/TRX64U-MultiCore.git bash ~/irem72-plan/scripts/s9.sh all

makes a separate checkout `~/trx-irem72` with branch `irem72-0.3.7` from `v0.3.7`, vendors the machine into `cores/irem72/rtl` (fetching the V30 files of `06fcfaf`),
installs the glue, layer 2 and flat host copy, checks and lints, and commits.

## 2. The app's files

    bash ~/irem72-plan/scripts/s10.sh install
    bash ~/irem72-plan/scripts/s10.sh check
    bash ~/irem72-plan/scripts/s10.sh commit

## 3. Gateware
The releases are built with the author's helper `build_core.sh irem72`, which runs the tree's flat build and app lane on a
committed checkout. Without it, the tree's own command is (see `cores/irem72/mono/build.sh`):

    cd ~/trx-irem72
    docker run --rm -v "$PWD":/src -w /src vivado-env:2024.1 cores/irem72/mono/build.sh

The output is `host/build_mono_irem72/irem72_mono.bit`; the build fails when timing is not met.

## 4. The core's own app and the .cor
The app is linked from the host's SDK package `trx64-sdk-*.tar.gz` (`SDKDIR`, default: where `build_core.sh` leaves it):

    bash ~/irem72-plan/scripts/s10.sh link
    bash ~/irem72-plan/scripts/s10.sh pack

`link` uses the Docker image `1541u-build:latest` (a `riscv32-unknown-elf-gcc` image). `pack` writes `~/irem72-cor/irem72.cor`;
set `BIT=$HOME/trx-irem72/host/build_mono_irem72/irem72_mono.bit` if you built without `build_core.sh`.
The released `.cor` is the one from `pack`.

## Benches
`scripts/s3.sh` (DDR2 bridge; `prep` first), `scripts/s4.sh all` (glue), `scripts/s4.sh avfit` (the A/V port's
60 Hz fit, after step 1), `sim/s2/run_bench.sh` (the two V30s against each
other), `app/tests/` (run by `s10.sh check`). `scripts/s0.sh` and `synth/` also hold the out-of-context synthesis runs.
