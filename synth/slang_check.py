# Strict SV elaboration of <prepped src>/files.lst (written by prep_src.py; for --fit run lint_local.sh first: it leaves cpu_ghdl.v, the VHDL V30 as Verilog) with slang (pip install pyslang): catches what Vivado rejects and Verilator lets through
# (nets assigned in procedural code). Usage: python3 synth/slang_check.py <prepped src dir> <this repo> m72_ooc_top
import sys
from pyslang.driver import Driver
up,repo,top=sys.argv[1],sys.argv[2],sys.argv[3]
files=[]
import os
for l in open(up+'/files.lst'):
  l=l.split('#')[0].split()
  if len(l)<2 or l[0]=='vhdl': continue
  files.append((repo if l[0]=='stub' else up)+'/'+l[1])
if os.path.exists(up+'/cpu_ghdl.v'): files.append(up+'/cpu_ghdl.v')
d=Driver(); d.addStandardArgs()
args='slang --top '+top+' -DSYNTHESIS --ignore-unknown-modules --error-limit=2000 --timescale 1ns/1ps --allow-use-before-declare -Wno-everything '+' '.join(files)
assert d.parseCommandLine(args, __import__('pyslang.driver',fromlist=['CommandLineOptions']).CommandLineOptions())
assert d.processOptions()
ok=d.parseAllSources()
comp=d.createCompilation()
d.reportCompilation(comp,False)
print("RESULT", d.reportDiagnostics(False))
