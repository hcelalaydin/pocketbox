# Phase 0 spike report

Date: 2026-12-05. Host: MacBook Pro (Apple M3 Pro), Xcode 26.6, iOS 26.5 Simulator (iPhone 17 Pro). **No physical device run yet**, see "Not verified" below.

## What worked (Simulator)

| Step | Result |
|---|---|
| Build ios-linuxkit 2.6.1 runtime (Meson + Ninja, arm64, optimised) | OK via `scripts/build-runtime.sh` |
| Link runtime into our SwiftUI app through `PBRuntime` | OK |
| First launch: unpack bundled Alpine 3.24.2 minirootfs into fakefs, boot, shell prompt | OK, "Linux is ready" in under 3 s |
| `uname -a` | `Linux pocketbox 4.20.69-linuxkit ... aarch64` |
| Files written in `~/projects` appear in the app's Documents/Projects on the iOS side | OK |
| `apk update` over HTTPS | OK, 28588 packages |
| `apk add busybox-extras`, `httpd` on 127.0.0.1:8080, fetched from the host with curl | OK |
| Claude Code recipe: bash, curl, git, ripgrep; key download + SHA-256 check; official apk repo; `apk add claude-code` | OK, claude-code 2.1.332-r1, about 2 min end to end |
| `claude --version` | `2.1.332 (Claude Code)` |
| `claude` TUI: welcome, theme picker with coloured diff preview, login method menu | Renders correctly in SwiftTerm |
| Claude login: `xdg-open` from Linux reaches the app, app asks "Open in Safari?" | OK. The OAuth redirect is `http://localhost:<port>/callback`, served by Claude Code inside Linux, so a Safari sign-in returns straight to it. The paste-code fallback is also shown. |
| Port detection (dashboard + toast) | OK after fix (see below) |
| Unit tests | 15/15 pass |

Measured in the Simulator (host CPU, not representative of a phone):
- `claude` cold start to the welcome screen: about 20 s at 100% of one core.
- App resident memory with Claude Code open: about 750 MB.

## Bugs found and fixed during the spike

1. Upstream app crashes when run unsigned (App Group container is nil). Our app keeps its data in Application Support/Documents and needs no App Group.
2. Referencing the upstream Xcode project built the runtime for `arm64 x86_64` on the Simulator, which Meson cannot do. Replaced by our build script (always arm64, always optimised).
3. Darwin does not implement `SO_ACCEPTCONN`, so no servers were detected. Now: TCP + local port + `getpeername` = `ENOTCONN`, confirmed on two consecutive scans.
4. `os_proc_available_memory()` returns 0 in the Simulator; the dashboard said "Zero KB left". Falls back to physical memory and hides the "left" figure.
5. Alpine's busybox has no `httpd` applet. The static-site recipe and snippet install `busybox-extras` when needed.
6. Recipe step counter showed `[2/1]` (PB_STEPS read before the recipe set it).
7. SwiftTerm cleared the recipe progress card after a timeout during long steps. Timeout disabled; recipes end the bar themselves.
8. The terminal kept keyboard focus on other tabs, so the key bar floated over Files and Settings.
9. The link prompt showed a 600-character OAuth URL. It now shows the domain, with Open, Copy Link and Cancel.

## Not verified yet (needs your device)

- Everything on a physical iPhone/iPad: interpreter speed, memory limits, `claude` with a real login and a real prompt that edits a file.
- Background survival with the Session Journal on, and the iOS 26 continued-processing task.
- Safari on the device reaching a guest server at `localhost` (works in the Simulator, where the app shares the Mac's network stack; on device it is the same process, so it is expected to work).
- `extended-virtual-addressing` / `increased-memory-limit` effect (needs a paid account).

## Exit criterion

"Claude Code completes a real edit on device" is **not yet met**: it needs a signed-in account and a device. Everything up to the sign-in prompt works in the Simulator. Next step: install on your iPhone (docs/SETUP.md), run the Claude Code recipe, sign in, ask for a one-file change, and record the timings in docs/PERF.md.
