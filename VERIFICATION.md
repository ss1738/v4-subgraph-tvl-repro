# Reproduction check

On 2026-12-06 this package was copied into an empty directory and `./reproduce.sh` was run with all steps. Nothing else was changed between the copy and the run.

**Host and tools:** macOS 27 on arm64, forge 1.7.1, Docker 28.3.3 (matchstick under linux/amd64 emulation), Node 22.19, Python 3.15, git 2.54.

**Results:**

| Check | Result |
|---|---|
| `forge test` | 2 of 2 passed |
| matchstick lifecycle on `main` | 2 of 2 passed |
| matchstick lifecycle on #88 head (log-only) | 2 of 2 passed |
| matchstick #73 replay | 1 of 1 passed |
| `scripts/verify.py` | 13 of 13 checks `MATCH` |

**One correction made during the check.** On the first verify, the four core-log checks mismatched with "got 7 lines, want 14". The recorded expected core logs held two identical copies of one run, because the test appends with `vm.writeLine` and an earlier run had not cleared the files. The fresh run was byte-identical to each copy. The expected files were reduced to a single copy and only the verifier was re-run on the same outputs: 13 of 13 `MATCH`. `reproduce.sh` clears `core/out-logs` before running `forge test`, so a new run does not hit this.

**Caveat:** the directory was clean, but the Docker layer cache and the npm cache on the host were warm. The whole run took 4 min 34 s.
