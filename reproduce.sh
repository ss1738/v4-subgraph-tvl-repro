#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Reproduce every number in NOTE.md from pinned sources, then compare with expected/.
# Requires: git, forge (Foundry 1.7.1 used), python3, node + npx, docker (running).
# Network: GitHub and the npm registry. Nothing is published or pushed.
# usage: ./reproduce.sh            (all steps)
#        STEPS="core main" ./reproduce.sh   (subset: core main pr88 replay)
set -euo pipefail

PKG="$(cd "$(dirname "$0")" && pwd)"
WORK="${WORK:-$PKG/work}"
RUN="$PKG/run"
STEPS="${STEPS:-core main pr88 replay}"
YARN="npx -y yarn@1.22.22"

SUBGRAPH_SHA=4e7432b74268bc2d538db06f015d1134cde18fbe
PR88_SHA=4808158fc1c0716111598031519ca2aff5ebf7af
CORE_SHA=bea7f6d1c11cd5dc4f0d5151ffa37a1c239feee6
PERIPHERY_SHA=c6e4754dab11bd38c6f08ac51c3c868569e93d64
DATA_SHA256=723dc2d5ce29ad280751f919bc5119698f1b56b415f6d352c2484da089c208f7
IMAGE=v4-subgraph-matchstick:${SUBGRAPH_SHA:0:7}

mkdir -p "$WORK" "$RUN"
has() { [[ " $STEPS " == *" $1 "* ]]; }

fetch_at() { # <url> <dir> <sha>
  if [ ! -d "$2/.git" ]; then
    git init -q "$2" && git -C "$2" remote add origin "$1"
  fi
  git -C "$2" fetch -q --depth 1 origin "$3" && git -C "$2" checkout -q FETCH_HEAD
  test "$(git -C "$2" rev-parse HEAD)" = "$3"
}

matchstick() { # <subgraph dir> <test folder> <log>
  docker run -i --rm --platform linux/amd64 -e ARGS="$2" \
    --mount type=bind,source="$1",target=/matchstick "$IMAGE" > "$3" 2>&1
}

if has core; then
  echo "== core: v4-core $CORE_SHA, lens from v4-periphery $PERIPHERY_SHA"
  fetch_at https://github.com/Uniswap/v4-core "$PKG/core/lib/v4-core" "$CORE_SHA"
  git -C "$PKG/core/lib/v4-core" submodule update -q --init --depth 1 lib/forge-std lib/solmate lib/openzeppelin-contracts
  fetch_at https://github.com/Uniswap/v4-periphery "$WORK/v4-periphery" "$PERIPHERY_SHA"
  for f in lens/ReservesLens.sol interfaces/IReservesLens.sol interfaces/external/IHookStats.sol; do
    mkdir -p "$PKG/core/src/periphery/$(dirname "$f")"
    cp "$WORK/v4-periphery/src/$f" "$PKG/core/src/periphery/$f"
  done
  rm -rf "$PKG/core/out-logs" && mkdir -p "$PKG/core/out-logs"
  (cd "$PKG/core" && forge test -vv) > "$RUN/core-forge.log" 2>&1
  grep -E "passed|failed" "$RUN/core-forge.log" | tail -1
fi

if has main || has pr88 || has replay; then
  echo "== subgraph main $SUBGRAPH_SHA: install, codegen, matchstick image"
  fetch_at https://github.com/Uniswap/v4-subgraph "$WORK/v4-subgraph" "$SUBGRAPH_SHA"
  (cd "$WORK/v4-subgraph" && $YARN install --frozen-lockfile && $YARN codegen) > "$RUN/subgraph-setup.log" 2>&1
  docker build -q --platform linux/amd64 -t "$IMAGE" "$WORK/v4-subgraph" >> "$RUN/subgraph-setup.log" 2>&1
fi

if has main; then
  echo "== H1 lifecycle through handlers on main"
  python3 -I "$PKG/scripts/gen_lifecycle_test.py" "$WORK/v4-subgraph"
  cp "$WORK/v4-subgraph/tests/lifecycle/lifecycle.test.ts" "$RUN/generated-lifecycle.test.ts"
  matchstick "$WORK/v4-subgraph" lifecycle "$RUN/lifecycle-main.log"
  python3 -I "$PKG/scripts/compare.py" "$RUN/lifecycle-main.log" "$RUN/lifecycle-table.md" > /dev/null
fi

if has pr88; then
  echo "== PR #88 head $PR88_SHA (log-only lifecycle)"
  rm -rf "$WORK/v4-subgraph-pr88"
  cp -R "$WORK/v4-subgraph" "$WORK/v4-subgraph-pr88"
  rm -rf "$WORK/v4-subgraph-pr88/tests/lifecycle" "$WORK/v4-subgraph-pr88/tests/replay73"
  git -C "$WORK/v4-subgraph-pr88" fetch -q --depth 1 origin pull/88/head
  git -C "$WORK/v4-subgraph-pr88" checkout -q FETCH_HEAD
  test "$(git -C "$WORK/v4-subgraph-pr88" rev-parse HEAD)" = "$PR88_SHA"
  python3 -I "$PKG/scripts/gen_lifecycle_test.py" "$WORK/v4-subgraph-pr88" --log-only
  matchstick "$WORK/v4-subgraph-pr88" lifecycle "$RUN/lifecycle-pr88.log"
fi

if has replay; then
  echo "== #73 pool replay"
  gzip -dc "$PKG/data/pool73-logs.json.gz" > "$WORK/pool73-logs.json"
  echo "$DATA_SHA256  $WORK/pool73-logs.json" | shasum -a 256 -c -
  python3 -I "$PKG/scripts/replay73.py" "$WORK/pool73-logs.json" 24648748 > "$RUN/replay73-python.out"
  python3 -I "$PKG/scripts/replay73_pr88rule.py" "$WORK/pool73-logs.json" 24648748 > "$RUN/replay73-pr88rule.out"
  python3 -I "$PKG/scripts/h2_search.py" "$WORK/pool73-logs.json" > "$RUN/h2-search.out"
  python3 -I "$PKG/scripts/gen_replay73_test.py" "$WORK/v4-subgraph" "$WORK/pool73-logs.json"
  matchstick "$WORK/v4-subgraph" replay73 "$RUN/replay73-main.log"
fi

echo "== verify against expected/"
python3 -I "$PKG/scripts/verify.py" "$PKG" "$RUN"
