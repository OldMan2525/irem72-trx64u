#!/usr/bin/env python3
"""S9: vendors the M72 machine into cores/irem72/rtl of a TRX tree.
    python3 -I tools/vendor.py <upstream checkout Arcade-IremM72_MiSTer> <dest: .../cores/irem72/rtl>
The upstream checkout must be at the pinned commit e54dee5 (the former VHDL V30 comes from its history, 06fcfaf, fetched by prep_src.py when missing). Runs synth/prep_src.py --ddr into a temporary
directory and copies exactly the files of its files.lst (the list that was synthesised out of context), the *.svh includes and the licence files. Writes
  src/...            the prepared sources (pristine or edited copies of upstream, plus our v30_vhdl_bus.sv and lpf1.sv)
  stubs/...          our stand-ins (savestate off, behavioural altsyncram)
  files.tcl          irem_files (ordered), irem_inc, irem_read  (read by mono/build_mono.tcl and mono/synth_ooc.tcl; paths relative to host/)
  m72-trx.patch      pristine -> vendored, for every edited upstream file
  SHA256SUMS         the vendored files; SHA256SUMS.upstream the pristine files they come from
  NOTICE             provenance and licences
Idempotent: dest is rebuilt from scratch."""
import difflib, hashlib, os, shutil, subprocess, sys, tempfile

PIN = "e54dee5"
OLD = "06fcfaf1d0358cb380d492e6610ee65320263e8d"
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def die(m):
    sys.exit("vendor: " + m)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def git(up, *a):
    return subprocess.run(["git", "-C", up] + list(a), capture_output=True)


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    up, dst = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    head = git(up, "rev-parse", "HEAD").stdout.decode().strip()
    if not head.startswith(PIN):
        die("%s is at %s, pinned commit is %s (git -C %s checkout %s)" % (up, head[:7] or "?", PIN, up, PIN))
    dirty = git(up, "status", "--porcelain", "--", "rtl", "sys").stdout.decode().strip()
    if dirty:
        die("%s has local changes in rtl/ or sys/: the upstream checkout is never modified\n%s" % (up, dirty[:400]))
    tmp = tempfile.mkdtemp(prefix="irem72_vendor_")
    try:
        r = subprocess.run([sys.executable, os.path.join(HERE, "synth/prep_src.py"), up, tmp, "--ddr"], capture_output=True, text=True)
        if r.returncode != 0:
            die("prep_src.py failed:\n" + r.stdout[-800:] + r.stderr[-800:])
        lst = [l.split(None, 1) for l in open(os.path.join(tmp, "files.lst")).read().splitlines() if l.strip()]
        lst = [(k, p) for k, p in lst if p != "ddr/m72_ooc_top.sv"]          # the OOC top: irem_machine.sv (trx/) takes its place
        if os.path.exists(dst):
            shutil.rmtree(dst)
        files = []                                                             # (kind, vendored relative path)

        def put(rel, data):
            p = os.path.join(dst, rel)
            os.makedirs(os.path.dirname(p), exist_ok=True)
            open(p, "wb").write(data)

        for kind, path in lst:
            if kind == "stub":
                rel = "stubs/" + os.path.basename(path)
                put(rel, open(os.path.join(HERE, path), "rb").read())
                files.append(("sv", rel))
            else:
                rel = "src/" + path
                put(rel, open(os.path.join(tmp, path), "rb").read())
                files.append((kind, rel))
        extra = []
        for d, _, names in os.walk(os.path.join(tmp, "rtl")):
            for n in sorted(names):
                r_ = os.path.relpath(os.path.join(d, n), tmp)
                if n.endswith(".svh") and not r_.startswith("rtl/v30/"):
                    put("src/" + r_, open(os.path.join(d, n), "rb").read())
                    extra.append("src/" + r_)
        for src, rel in (("LICENSE", "LICENSE.upstream"), ("rtl/jt51/LICENSE", "LICENSE.jt51")):
            if not os.path.isfile(os.path.join(up, src)):
                die("upstream %s missing" % src)
            put(rel, open(os.path.join(up, src), "rb").read())
        # ---- checksums and the patch against the pristine files
        sums, usums, patch, ours = [], [], [], []
        for rel in sorted([f for _, f in files] + extra):
            data = open(os.path.join(dst, rel), "rb").read()
            sums.append("%s  %s" % (sha(data), rel))
            if not rel.startswith("src/"):
                ours.append(rel)
                continue
            path = rel[4:]
            if path.startswith("rtl/v30old/") and path.endswith(".vhd"):
                g = git(up, "show", "%s:rtl/v30/%s" % (OLD, os.path.basename(path)))
                if g.returncode != 0:
                    die("git show %s:rtl/v30/%s failed" % (OLD[:7], os.path.basename(path)))
                orig = g.stdout
                usums.append("%s  %s:rtl/v30/%s" % (sha(orig), OLD[:7], os.path.basename(path)))
                if orig != data:
                    die("%s differs from upstream %s" % (path, OLD[:7]))
                continue
            if not os.path.isfile(os.path.join(up, path)):
                ours.append(rel)
                continue
            orig = open(os.path.join(up, path), "rb").read()
            usums.append("%s  %s:%s" % (sha(orig), PIN, path))
            if orig != data:
                patch += difflib.unified_diff(orig.decode("latin-1").splitlines(True), data.decode("latin-1").splitlines(True), "a/" + path, "b/" + path)
        put("SHA256SUMS", ("\n".join(sums) + "\n").encode())
        put("SHA256SUMS.upstream", ("\n".join(usums) + "\n").encode())
        ptxt = "".join(l if l.endswith("\n") else l + "\n\\ No newline at end of file\n" for l in patch)
        put("m72-trx.patch", ptxt.encode("latin-1"))
        # ---- files.tcl
        t = ["# GENERATED by tools/vendor.py of irem72-trx64u-dev: do not edit. The order is the synthesised one (packages and interfaces first). Paths are relative to host/ (Vivado's working directory).",
             "set cr ../cores/irem72/rtl", "set irem_files [list \\"]
        t += ["  [list %s $cr/%s] \\" % f for f in files]
        t += ["]", "set irem_inc [list $cr/src/rtl $cr/src/rtl/nu8051]",
              "set irem_trx [lsort [glob ../cores/irem72/trx/*.v ../cores/irem72/trx/*.sv]]",
              "proc irem_read {} {",
              "  global irem_files",
              "  foreach e $irem_files {",
              "    lassign $e kind path",
              "    switch $kind {",
              "      sv   { read_verilog -sv $path }",
              "      v    { read_verilog $path }",
              "      vhdl { read_vhdl -vhdl2008 -library work $path }",
              "      default { error \"files.tcl: unknown kind $kind\" }",
              "    }",
              "  }",
              "}"]
        put("files.tcl", ("\n".join(t) + "\n").encode())
        work = subprocess.run(["git", "-C", HERE, "log", "-1", "--format=%h", "--", ".", "../rtl", "../synth"], capture_output=True, text=True).stdout.strip() or "?"
        notice = """cores/irem72/rtl: the Irem M72/M84 machine. Vendored by tools/vendor.py of the work repository irem72-trx64u-dev (%s). No game data, no ROM, no microcode table of the V30 ucore.

Upstream: https://github.com/MiSTer-devel/Arcade-IremM72_MiSTer commit %s (2026-12-12), author Martin Donlon (wickerwaka). LICENSE.upstream is its GPL version 2 text.
The CPU is the FORMER VHDL V30 of the same repository, commit %s (rtl/v30/{registerpackage,export,bus_savestates,reg_savestates,divider,cpu}.vhd, unchanged, under src/rtl/v30old/):
RobertPeip's WonderSwan v30mz. The newer SystemVerilog V30 (rtl/v30/ of the pinned commit) is NOT vendored and not in the build.

Licences (checked in the files; "none stated" = no notice in the file):
  board files (m72, board_b_d*, sprite, sound, pal, ...)   GPL-2.0-or-later (headers, Martin Donlon)
  src/rtl/jt51/                                             GPL-3.0-or-later (Jose Tejada; LICENSE.jt51)
  src/rtl/tv80/                                             MIT-style permission notice (Guy Hutchison; T80 by Daniel Wallner)
  src/sys/iir_filter.v                                      GPL-2.0-or-later (Sorgelig)
  src/rtl/nu8051/                                           none stated; read by the build, not instantiated (HAS_MCU = 0)
  src/rtl/v30old/*.vhd                                      none stated in the files; upstream LICENSE is GPL v2 (RobertPeip's WonderSwan_MiSTer: GPL v2 text too)
  src/rtl/v30old/v30_vhdl_bus.sv, src/rtl/fit/lpf1.sv, stubs/   written for this port
OPEN QUESTION (not settled; see NOTICE of the public repository OldMan2525/irem72-trx64u): no "or later" grant could be found for cpu.vhd and its five companion files. If they are GPL-2.0-only they cannot be
combined with the GPL-3.0-or-later parts (jt51, our GPL-3 glue in ../trx) in one distributed bitstream. The same is open for nu8051 (and for the V30 ucore, not included).

Changes against upstream: m72-trx.patch (portability for Vivado, block RAM and LUT trims as parameters, HAS_MCU, LPF_SIMPLE, the VHDL CPU swap, tile look-ahead hints, sample ROM
moved to DDR2). Checksums: SHA256SUMS (this directory), SHA256SUMS.upstream (the pristine originals).
""" % (work, PIN, OLD[:7])
        put("NOTICE", notice.encode())
        print("vendor: %d machine files + %d includes into %s; %d pristine sums, patch %d lines" % (len(files), len(extra), dst, len(usums), ptxt.count("\n")))
    finally:
        shutil.rmtree(tmp)


main()
