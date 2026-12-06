#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compare a reproduction run (run/) against the recorded expected outputs (expected/).
usage: verify.py <package-dir> <run-dir>
Exit status 0 only if every check that has an output in run/ matches; missing outputs are reported as SKIPPED."""
import re
import sys
from pathlib import Path

PKG = Path(sys.argv[1]).resolve()
RUN = Path(sys.argv[2]).resolve()
EXP = PKG / "expected"
ANSI = re.compile(r"\x1b\[[0-9;]*m")


def grab(path, tag):
    out = []
    for line in ANSI.sub("", path.read_text()).splitlines():
        i = line.find(tag + "|")
        if i >= 0:
            out.append(line[i:].strip())
    return out


def lines(path):
    return [l.rstrip() for l in path.read_text().splitlines() if l.strip()]


checks = [
    ("core steps P0", lambda: lines(PKG / "core/out-logs/steps-P0.log"), EXP / "core-steps-P0.log"),
    ("core steps P1000", lambda: lines(PKG / "core/out-logs/steps-P1000.log"), EXP / "core-steps-P1000.log"),
    ("core events P0", lambda: lines(PKG / "core/out-logs/events-P0.log"), EXP / "core-events-P0.log"),
    ("core events P1000", lambda: lines(PKG / "core/out-logs/events-P1000.log"), EXP / "core-events-P1000.log"),
    ("generated lifecycle test == packaged copy",
     lambda: lines(RUN / "generated-lifecycle.test.ts"), PKG / "subgraph-tests/lifecycle/lifecycle.test.ts"),
    ("subgraph main: lifecycle MAPPING", lambda: grab(RUN / "lifecycle-main.log", "MAPPING"), EXP / "mapping-main.txt"),
    ("comparison table", lambda: lines(RUN / "lifecycle-table.md"), EXP / "lifecycle-table.md"),
    ("PR #88 head: lifecycle MAPPING", lambda: grab(RUN / "lifecycle-pr88.log", "MAPPING"), EXP / "mapping-pr88.txt"),
    ("PR #88 head: token TVL", lambda: grab(RUN / "lifecycle-pr88.log", "TOKENTVL"), EXP / "tokentvl-pr88.txt"),
    ("#73 replay, real handlers", lambda: grab(RUN / "replay73-main.log", "REPLAY73"), EXP / "replay73-handlers.txt"),
    ("#73 replay, python", lambda: lines(RUN / "replay73-python.out"), EXP / "replay73-python.out"),
    ("#73 replay, PR #88 rule (python)", lambda: lines(RUN / "replay73-pr88rule.out"), EXP / "replay73-pr88rule.out"),
    ("#73 gap search", lambda: lines(RUN / "h2-search.out"), EXP / "h2-search.out"),
]

failed = 0
for name, get, exp in checks:
    try:
        got = get()
    except FileNotFoundError:
        print(f"SKIPPED  {name} (no output)")
        continue
    want = lines(exp)
    if got == want:
        print(f"MATCH    {name} ({len(want)} lines)")
    else:
        failed += 1
        print(f"MISMATCH {name}")
        for g, w in zip(got, want):
            if g != w:
                print("   got :", g[:200])
                print("   want:", w[:200])
                break
        if len(got) != len(want):
            print(f"   line count got {len(got)} want {len(want)}")
sys.exit(1 if failed else 0)
