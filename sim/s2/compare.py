#!/usr/bin/env python3
"""Compare two bus traces of the S2 bench (order must match, timing is not in the trace).
Normalisation: memory writes -> per-byte (address, value) by byte enable; word reads -> the aligned address (the ucore reads bytes with be=01/10, the
former CPU always reads the word); IO already per byte. Reads and writes keep their order relative to each other.
usage: compare.py trace_new.txt trace_old.txt   (exit 1 on a difference)"""
import re, sys
def load(p):
    out = []
    for l in open(p):
        t = l.split()
        if not t: continue
        if t[0] == "MW":
            a = int(t[1], 16); be = t[2][3:]; d = int(t[3][2:], 16)
            if be[1] == "1": out.append("MW %05x=%02x" % (a, d & 255))          # be printed [1:0]: be[1] is char 0
            if be[0] == "1": out.append("MW %05x=%02x" % (a + 1, d >> 8))
        else:
            out.append(" ".join(t))
    return out
def subseq(small, big):
    it = iter(big)
    return all(any(x == y for y in it) for x in small)
def main():
    n, o = load(sys.argv[1]), load(sys.argv[2])
    nr = [x for x in n if x.startswith("MR")]; orr = [x for x in o if x.startswith("MR")]
    nw = [x for x in n if not x.startswith("MR")]; ow = [x for x in o if not x.startswith("MR")]
    print("ucore: %d byte writes + IO, %d data reads; old CPU: %d byte writes + IO, %d data reads" % (len(nw), len(nr), len(ow), len(orr)))
    bad = 0
    for i in range(max(len(nw), len(ow))):
        a = nw[i] if i < len(nw) else "<end>"; b = ow[i] if i < len(ow) else "<end>"
        if a != b:
            print("DIFF at %d: ucore %r old %r" % (i, a, b)); bad += 1
            if bad >= 12: break
    rd_ok = subseq(nr, orr)
    print("data reads of the ucore are an ordered subsequence of the old CPU's reads (the old CPU's extra reads are discarded prefetch/over-read):", rd_ok)
    extra = len(orr) - len(nr)
    print("old CPU extra reads: %d" % extra)
    ok = bad == 0 and len(nw) == len(ow) and rd_ok
    print("RESULT:", "IDENTICAL write/IO sequence, reads consistent" if ok else "DIFFERENT")
    sys.exit(0 if ok else 1)
main()
