#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Search for a single duplicated/missing event, or a contiguous run of events in log order, whose
TVL contribution equals the gap between issue #73's figures and the replayed mapping exactly.
usage: h2_search.py <pool73-logs.json>"""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import replay73 as r  # noqa: E402

L = json.load(open(sys.argv[1]))
D0 = 134400813858 - 117100540956
D1 = -1174282563619055290613 - 15926813617497451159905
print("gap raw:", D0, D1)
contrib = []
sqrtP = tick = None
for l in L:
    t = l["topics"][0]
    w = r.words(l["data"])
    b = int(l["blockNumber"], 16)
    li = int(l["logIndex"], 16)
    if t.startswith("0xdd46"):
        sqrtP, tick = int(w[3], 16), r.s256(w[4])
        continue
    if t.startswith("0x40e9"):
        a0, a1 = r.s256(w[0]), r.s256(w[1])
        contrib.append((b, li, "S", -a0, -a1))
        sqrtP, tick = int(w[2], 16), r.s256(w[4])
    else:
        lo, hi, ld = r.s256(w[0]), r.s256(w[1]), r.s256(w[2])
        a, bb = r.principal(lo, hi, abs(ld), sqrtP, tick, ld > 0) if ld else (0, 0)
        s = 1 if ld > 0 else -1
        contrib.append((b, li, "M", s * a, s * bb))
C = [c for c in contrib if c[0] <= 24648748]
print("events through block:", len(C))
for c in C:
    for sg in (1, -1):
        if sg * c[3] == D0 and sg * c[4] == D1:
            print("EXACT single", sg, c)
pre0, pre1 = [0], [0]
for c in C:
    pre0.append(pre0[-1] + c[3])
    pre1.append(pre1[-1] + c[4])
idx = {}
for j, (x, y) in enumerate(zip(pre0, pre1)):
    idx.setdefault((x, y), []).append(j)
hits = 0
for i, (x, y) in enumerate(zip(pre0, pre1)):
    for sg in (1, -1):
        for j in idx.get((x + sg * D0, y + sg * D1), []):
            if j > i:
                hits += 1
                print("EXACT run", "dup" if sg == 1 else "missing", C[i][:2], "->", C[j - 1][:2], j - i, "events")
print("contiguous-run exact hits:", hits)
best = sorted(C, key=lambda c: abs(abs(c[3]) - abs(D0)))[:3]
for c in best:
    print("nearest |c0|:", c, "%.6f USDC %.6f crvUSD" % (c[3] / 1e6, c[4] / 1e18))
