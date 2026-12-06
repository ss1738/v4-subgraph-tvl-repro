# v4-subgraph TVL fee-retention reproduction

Supporting evidence for Uniswap/v4-subgraph#73. Start with `NOTE.md`: it covers findings, pinned revisions, adaptations, limitations and the relationship to #25, #88 and #89.

To reproduce, run `./reproduce.sh`. It needs git, forge, python3, npx and Docker. It fetches every dependency at its pinned commit and compares the results against `expected/`. `VERIFICATION.md` records a clean run.

This package contains no fix and makes no claim on the existing pull requests.
