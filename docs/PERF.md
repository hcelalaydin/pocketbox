# Performance table

Status: **no measurements yet.** Rows are filled only from real device runs. Device for the baseline: A17 Pro or newer.

| Benchmark | ios-linuxkit baseline | Pocketbox | Change | Device | Date | Commit |
|---|---|---|---|---|---|---|
| CoreMark | [PLACEHOLDER] | | | | | |
| Python primes | [PLACEHOLDER] | | | | | |
| `npm install` (Vite + React template) | [PLACEHOLDER] | | | | | |
| `git clone` 50 MB repo | [PLACEHOLDER] | | | | | |
| `claude --version` cold start | [PLACEHOLDER] | | | | | |
| Claude Code first-response latency | [PLACEHOLDER] | | | | | |

v1.0 target: at least 1.5x the ios-linuxkit baseline on CoreMark and `npm install`.

Method notes: 3 runs per row, report the median, device on power, Low Power Mode off, app in foreground, thermal state recorded (`ProcessInfo.thermalState`).
