# Performance

Fill in device rows on a real iPhone (A17 Pro or newer). Simulator numbers run on the Mac's CPU and only show relative changes.

| Benchmark | Simulator, M3 Pro (2026-12-05) | iPhone (baseline) | iPhone (after) |
|---|---|---|---|
| First launch to "Linux is ready" (unpack + boot) | < 3 s | | |
| Later launches to shell prompt | < 1 s | | |
| Claude Code recipe, end to end (network included) | ~2 min | | |
| `claude --version` cold | a few seconds | | |
| `claude` cold start to welcome screen | ~20 s | | |
| App memory with `claude` open | ~750 MB RSS | | |
| CoreMark | not run | | |
| Python primes | not run | | |
| `npm install` (Vite + React template) | not run | | |
| `git clone` of a 50 MB repo | not run | | |
| Claude Code first-response latency | needs sign-in | | |

## How to measure

- CoreMark: `apk add build-base git && git clone https://github.com/eembc/coremark && cd coremark && make`.
- Python primes: `python3 -c "import time;t=time.time();print(sum(1 for n in range(2,200000) if all(n%d for d in range(2,int(n**.5)+1))), time.time()-t)"`.
- npm: run the "Web dev (Node + Vite)" recipe and time `npm install` in `~/projects/vite-app`.
- Memory: Dashboard > Resources, or Xcode's memory gauge.

## Candidate speed work (Phase 3)

In order of expected payoff, all keeping the no-JIT rule:
1. ios-linuxkit's AOT bootstrap images (musl, BusyBox, Bun) compiled at build time and signed into the app.
2. Faster syscall paths for read/write/futex/clock_gettime.
3. fakefs metadata caching (npm installs are metadata heavy).
4. Interpreter work upstream (superoperators, block chaining), contributed back to ios-linuxkit.
