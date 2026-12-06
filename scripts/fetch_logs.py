#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Fetch PoolManager logs for one pool id (topic1) from a public, keyless Ethereum RPC. Read-only."""
import json, sys, time, urllib.request

RPC = "https://eth.drpc.org"
PM = "0x000000000004444c5dc75cB358380D2e3dE08A90"
POOL = "0x784c5d9a0971bc6397ba8ab77f55be3ee8498932a836c2551c4e3b504dcdc688"
TOPICS = [
    "0xdd466e674ea557f56295e2d0218a125ea4b4f0f6f3307b95f85e6110838d6438",  # Initialize
    "0xf208f4912782fd25c7f114ca3723a2d5dd6f3bcc3ac8db5af63baa85f711d5ec",  # ModifyLiquidity
    "0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f",  # Swap
    "0x29ef05caaff9404b7cb6d1c0e9bbae9eaa7ab2541feba1a9c4248594c08156cb",  # Donate
]


def rpc(method, params):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
    req = urllib.request.Request(RPC, body, {"Content-Type": "application/json", "User-Agent": "research-client/1.0"})
    for attempt in range(5):
        try:
            r = json.load(urllib.request.urlopen(req, timeout=60))
            if "error" in r:
                raise RuntimeError(r["error"])
            return r["result"]
        except Exception as e:
            print("retry", attempt, e, file=sys.stderr)
            time.sleep(3 + attempt * 3)
    raise SystemExit("rpc failed")


def main(start, end, out):
    logs = []
    step = 100
    b = start
    while b <= end:
        e = min(b + step - 1, end)
        res = rpc("eth_getLogs", [{"address": PM, "fromBlock": hex(b), "toBlock": hex(e), "topics": [TOPICS, POOL]}])
        logs.extend(res)
        print(f"{b}-{e}: {len(res)}", file=sys.stderr)
        b = e + 1
    logs.sort(key=lambda l: (int(l["blockNumber"], 16), int(l["logIndex"], 16)))
    json.dump(logs, open(out, "w"))
    print(f"total {len(logs)} -> {out}")


if __name__ == "__main__":
    main(int(sys.argv[1]), int(sys.argv[2]), sys.argv[3])
