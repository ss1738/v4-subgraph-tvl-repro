#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Apply PR #88's swap rule (input side reduced by amount * fee / 1e6, exact rational arithmetic as
graph-ts BigDecimal would) to the #73 pool's events through a block. A port of the rule, not the handler.
usage: replay73_pr88rule.py <pool73-logs.json> [block]"""
import json
import sys
from fractions import Fraction as F
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import replay73 as r  # noqa: E402

L = json.load(open(sys.argv[1]))
END = int(sys.argv[2]) if len(sys.argv) > 2 else 24648748
tvl = [F(0), F(0)]
sqrtP = tick = None
for l in L:
    if int(l["blockNumber"], 16) > END:
        break
    t = l["topics"][0]
    w = r.words(l["data"])
    if t.startswith("0xdd46"):
        sqrtP, tick = int(w[3], 16), r.s256(w[4])
    elif t.startswith("0x40e9"):
        a = [-r.s256(w[0]), -r.s256(w[1])]
        fee = int(w[5], 16)
        for i in (0, 1):
            v = F(a[i])
            tvl[i] += v - v * fee / 10**6 if v > 0 else v
        sqrtP, tick = int(w[2], 16), r.s256(w[4])
    else:
        lo, hi, ld = r.s256(w[0]), r.s256(w[1]), r.s256(w[2])
        if ld:
            x, y = r.principal(lo, hi, abs(ld), sqrtP, tick, ld > 0)
            s = 1 if ld > 0 else -1
            tvl[0] += s * x
            tvl[1] += s * y
print("PR88 rule through %d: USDC %.6f crvUSD %.6f" % (END, float(tvl[0]) / 1e6, float(tvl[1]) / 1e18))
