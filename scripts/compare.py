#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Join mapping output (matchstick log) with pinned-core measurements; print exact integer differences."""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# usage: compare.py <lifecycle-matchstick.log> <out.md>   (reads core/out-logs next to this package)
MLOG = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "lifecycle-matchstick.log"
OUTMD = Path(sys.argv[2]) if len(sys.argv) > 2 else ROOT / "results/lifecycle-table.md"


def kv(line):
    return dict(p.split("=", 1) for p in line.split("|") if "=" in p)


mapping = {}
for line in MLOG.read_text().splitlines():
    m = re.search(r"MAPPING\|(\w+)\|(\w+)\|(.*)", line)
    if m:
        mapping[(m.group(1), m.group(2))] = kv(m.group(3))

out = []
for tag in ("P0", "P1000"):
    out.append(f"\n### {tag} (protocol fee {'0' if tag == 'P0' else '1000 pips zeroForOne'})\n")
    out.append("| step | token | mapping TVL | principal (all positions) | lens coreAmount | uncollected LP fees | protocol fees | PoolManager balance | fees paid to LPs (cum.) | mapping − principal | mapping − (principal+uncollected+protocol) | mapping − PM balance |")
    out.append("|---|---|---|---|---|---|---|---|---|---|---|---|")
    for line in (ROOT / f"core/out-logs/steps-{tag}.log").read_text().splitlines():
        step = line.split("|")[2]
        s = kv(line)
        mp = mapping[(tag, step)]
        for t in ("0", "1"):
            mv = int(mp[f"tvl{t}wei"])
            pr, ln = int(s[f"principal{t}"]), int(s[f"lensCore{t}"])
            un, pf, bal, paid = int(s[f"uncollected{t}"]), int(s[f"protocol{t}"]), int(s[f"pmBal{t}"]), int(s[f"cumFeesPaid{t}"])
            out.append(f"| {step} | {t} | {mv} | {pr} | {ln} | {un} | {pf} | {bal} | {paid} | {mv-pr} | {mv-pr-un-pf} | {mv-bal} |")
text = "\n".join(out)
print(text)
OUTMD.parent.mkdir(parents=True, exist_ok=True)
OUTMD.write_text("# Mapping vs pinned-core quantities (raw wei, 18 decimals)\n" + text + "\n")
