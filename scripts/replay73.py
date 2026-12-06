#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Replay the #73 pool's PoolManager events with exact integer arithmetic.

Two ledgers, both in raw token units:
  mapping   - the subgraph mapping's TVL rule: Swap adds -amount0/-amount1 (event sign inverted);
              ModifyLiquidity adds the principal for liquidityDelta at the last seen tick/sqrtPrice,
              rounded up for adds and down for removes (same branch rule as core Pool.modifyLiquidity
              and the mapping's liquidityAmounts.ts).
  opposite  - the same with Swap amounts NOT inverted (the other sign convention), for the H2 sign check.
Also tracks per-position liquidity so the principal still held at a block can be computed.

Usage: replay73.py data/pool73-logs.json [block ...]
"""
import json
import sys

Q96 = 1 << 96
MAX_U256 = (1 << 256) - 1
MAGIC = [
    (0x2, 0xFFF97272373D413259A46990580E213A), (0x4, 0xFFF2E50F5F656932EF12357CF3C7FDCC),
    (0x8, 0xFFE5CACA7E10E4E61C3624EAA0941CD0), (0x10, 0xFFCB9843D60F6159C9DB58835C926644),
    (0x20, 0xFF973B41FA98C081472E6896DFB254C0), (0x40, 0xFF2EA16466C96A3843EC78B326B52861),
    (0x80, 0xFE5DEE046A99A2A811C461F1969C3053), (0x100, 0xFCBE86C7900A88AEDCFFC83B479AA3A4),
    (0x200, 0xF987A7253AC413176F2B074CF7815E54), (0x400, 0xF3392B0822B70005940C7A398E4B70F3),
    (0x800, 0xE7159475A2C29B7443B29C7FA6E889D9), (0x1000, 0xD097F3BDFD2022B8845AD8F792AA5825),
    (0x2000, 0xA9F746462D870FDF8A65DC1F90E061E5), (0x4000, 0x70D869A156D2A1B890BB3DF62BAF32F7),
    (0x8000, 0x31BE135F97D08FD981231505542FCFA6), (0x10000, 0x9AA508B5B7A84E1C677DE54F3E99BC9),
    (0x20000, 0x5D6AF8DEDB81196699C329225EE604), (0x40000, 0x2216E584F5FA1EA926041BEDFE98),
    (0x80000, 0x48A170391F7DC42444E8FA2),
]


def sqrt_at_tick(tick):
    a = abs(tick)
    price = 0xFFFCB933BD6FAD37AA2D162D1A594001 if a & 1 else 1 << 128
    for bit, m in MAGIC:
        if a & bit:
            price = (price * m) >> 128
    if tick > 0:
        price = MAX_U256 // price
    return (price + (1 << 32) - 1) >> 32


def cdiv(a, b):
    return -(-a // b)


def amt0(pa, pb, L, up):
    if pa > pb:
        pa, pb = pb, pa
    num1, num2 = L << 96, pb - pa
    if up:
        return cdiv(cdiv(num1 * num2, pb), pa)
    return (num1 * num2 // pb) // pa


def amt1(pa, pb, L, up):
    if pa > pb:
        pa, pb = pb, pa
    return cdiv(L * (pb - pa), Q96) if up else L * (pb - pa) // Q96


def principal(lo, hi, L, sqrtP, tick, up):
    """core Pool.modifyLiquidity branch rule; returns unsigned amounts."""
    pa, pb = sqrt_at_tick(lo), sqrt_at_tick(hi)
    if tick < lo:
        return amt0(pa, pb, L, up), 0
    if tick < hi:
        return amt0(sqrtP, pb, L, up), amt1(pa, sqrtP, L, up)
    return 0, amt1(pa, pb, L, up)


def s256(h):
    v = int(h, 16)
    return v - (1 << 256) if v >> 255 else v


def words(data):
    d = data[2:]
    return [d[i:i + 64] for i in range(0, len(d), 64)]


def main():
    logs = json.load(open(sys.argv[1]))
    checkpoints = sorted(int(b) for b in sys.argv[2:])
    tvl = [0, 0]
    opp = [0, 0]
    sqrtP = tick = None
    positions = {}  # (sender, lo, hi, salt) -> L
    fee_seen = set()
    out = []
    ci = 0
    swaps = mods = 0

    def report(label, blk):
        p0 = p1 = 0
        for (_, lo, hi, _), L in positions.items():
            if L:
                a, b = principal(lo, hi, L, sqrtP, tick, False)
                p0 += a
                p1 += b
        out.append({
            "label": label, "block": blk, "swaps": swaps, "modifies": mods,
            "mapping_tvl0": tvl[0], "mapping_tvl1": tvl[1],
            "opposite_sign_tvl0": opp[0], "opposite_sign_tvl1": opp[1],
            "principal_held0": p0, "principal_held1": p1,
            "sqrtPriceX96": sqrtP, "tick": tick,
        })

    for l in logs:
        blk = int(l["blockNumber"], 16)
        while ci < len(checkpoints) and blk > checkpoints[ci]:
            report(f"through block {checkpoints[ci]}", checkpoints[ci])
            ci += 1
        t0 = l["topics"][0]
        w = words(l["data"])
        if t0.startswith("0xdd46"):
            sqrtP, tick = int(w[3], 16), s256(w[4])
            hooks = "0x" + w[2][24:]
            print(f"Initialize fee={int(w[0],16)} tickSpacing={s256(w[1])} hooks={hooks} sqrtP={sqrtP} tick={tick}")
        elif t0.startswith("0x40e9"):
            a0, a1 = s256(w[0]), s256(w[1])
            tvl[0] -= a0
            tvl[1] -= a1
            opp[0] += a0
            opp[1] += a1
            sqrtP, tick = int(w[2], 16), s256(w[4])
            fee_seen.add(int(w[5], 16))
            swaps += 1
        elif t0.startswith("0xf208"):
            lo, hi, ld, salt = s256(w[0]), s256(w[1]), s256(w[2]), w[3]
            key = (l["topics"][2], lo, hi, salt)
            positions[key] = positions.get(key, 0) + ld
            assert positions[key] >= 0, key
            if ld != 0:
                a, b = principal(lo, hi, abs(ld), sqrtP, tick, ld > 0)
                sgn = 1 if ld > 0 else -1
                for acc in (tvl, opp):
                    acc[0] += sgn * a
                    acc[1] += sgn * b
            mods += 1
        else:
            raise SystemExit("unexpected topic " + t0)
    while ci < len(checkpoints):
        report(f"through block {checkpoints[ci]}", checkpoints[ci])
        ci += 1
    report("end of logs", int(logs[-1]["blockNumber"], 16))
    print("swap fees seen (pips):", sorted(fee_seen))
    print("positions:", len(positions), "nonzero at end:", sum(1 for v in positions.values() if v))
    for r in out:
        print(json.dumps(r))


if __name__ == "__main__":
    main()
