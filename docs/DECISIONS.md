# Decisions

One entry per non-obvious choice. Newest last.

## D1. License: GPLv3 open core (Option A)

**Decision.** Build on ios-linuxkit (rcarmo, v2.6.1, a fork of iSH via ish-arm64). The whole app is GPLv3 and its source must be public before anyone else receives a build (TestFlight included).

**Why.** It is the only path where an AArch64 Linux userland with a 48-bit guest address space (needed by V8/JSC/Bun-style binaries such as Claude Code) runs on iOS today, without JIT. A clean-room interpreter (Option B) is months of work before the first `apk add`. Option C (separate GPL framework + app in one process) is still GPL as a whole, because static linking makes one combined work, so it only changes repo layout.

**Consequences.**
- `LICENSE` is the upstream notice; the iSH `LICENSE.IOS` non-enforcement statement covers App Store distribution of derived apps. ios-linuxkit carries the same `LICENSE.IOS` file (checked at commit `d23ae89c`).
- Before shipping to anyone, put the public repository URL in `Info.plist` key `PBSourceCodeURL` (shown in Settings > Licenses).
- Revenue, if any, comes from convenience (Pro, App Store build), not from closed code.

## D2. Our own SwiftUI app, not a reskin of the upstream app

The upstream iOS app is Objective-C with an xterm.js terminal in a WKWebView. We reuse only the kernel, fakefs, the clipboard device and `tools/fakefs.c`, and write the app layer ourselves:
- `Pocketbox/Runtime/PBRuntime.{h,m}` is the only file that touches kernel headers. Swift sees a small, clean ObjC facade.
- Terminal rendering is native (SwiftTerm, MIT), so no web view anywhere in the product.

## D3. Runtime built by our own script, not an Xcode project reference

`scripts/build-runtime.sh` runs the upstream `xcode-meson.sh` + Ninja with a fixed environment: arm64 only, optimised (`debugoptimized`), guest arm64, NSLog logging. Referencing `iSH.xcodeproj` from our project broke on simulator builds (it inherited `ARCHS = arm64 x86_64`, which Meson cannot cross-compile) and tied the runtime's optimisation level to ours. The interpreter is unusable without optimisation, so it is always built optimised, even for Debug app builds.

## D4. Threading model in the bridge

- Kernel entry from the host (boot, spawn, guest file writes) runs on one serial queue and sets/clears the thread-local `current`.
- Terminal input, resize and teardown run on a separate serial queue. The main thread never takes a tty lock.
- Output is buffered per channel and delivered to the main thread in coalesced batches. Writers block (in 250 ms steps) above 1 MiB of undelivered output, so a chatty program cannot exhaust memory while the UI catches up, and the main thread can never deadlock against it.
- Each channel keeps its own reference to its tty from spawn until close, so input never races with the tty being freed.

## D5. ~/projects is a real iOS folder (realfs mount), not fakefs

`Documents/Projects` is mounted into Linux at `/root/projects` with the kernel's realfs. Consequences:
- It shows up in the Files app with no File Provider extension (`UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`). Writes from either side are immediately visible to the other. This replaced the planned `NSFileProviderReplicatedExtension` for v1: fewer moving parts, no extension memory limits, no sync state to corrupt.
- Files there are owned by the iOS user id (501), not root. `/etc/gitconfig` sets `safe.directory = *` so git does not refuse to work.
- The rest of the Linux filesystem (fakefs: files + SQLite metadata) is browsable read-only from the Files tab. Writing to it from the host would desynchronise the metadata, so changes go through Linux.

## D6. Run as root

There is one user, root. A separate account adds sudo/doas, password and permission problems for people who have never used Linux, and protects nothing: the iOS sandbox is the security boundary. Claude Code works as root (only its "skip permissions" mode refuses).

## D7. Private escape sequence for guest-to-app requests

Guest helpers (`open`, `xdg-open`, `$BROWSER`) print `OSC 6464 ; open ; <url> BEL` to `/dev/tty`. `TerminalStreamScanner` removes it from the stream before it reaches the emulator and the app asks the user before opening Safari. Prompt marks (OSC 133) and the working directory (OSC 7) are standard sequences and pass through. This gives "command finished" detection, tab titles, "Show in Files", and the Claude/Codex sign-in flow opening Safari, with no extra channel between Linux and the app.

## D8. Detecting dev servers

Guest sockets are host sockets in our process. `PBRuntime.listeningSockets` walks our own file descriptors: a TCP socket with a local port and no peer (`getpeername` gives `ENOTCONN`) is listening. Darwin does not implement `SO_ACCEPTCONN`, and `SO_LISTENQLIMIT` is not public. A connect in progress looks the same for a moment, so a port must be seen on two consecutive scans (2 s apart) before it is listed, and ports in the ephemeral range are listed without a toast.

## D9. Background keep-alive

- Session Journal: standard location updates at 3 km accuracy with the `location` background mode and When In Use permission (Termius pattern). The journal (where and when sessions, servers and recipes ran, rounded to ~100 m, on device only) is the feature; keep-alive is the side effect. Off by default, free, optional; nothing else depends on it. Auto-stop after 1 h / 4 h in the background (default 4 h).
- Continued processing (iOS 26+): "Keep Running in Background" on a busy tab submits a `BGContinuedProcessingTaskRequest`. Progress comes from OSC 9;4 when the program reports it, otherwise it creeps so the system does not treat the task as stalled. The task ends when the shell returns to its prompt.
- Picture in Picture: deferred (Phase 2).

## D10. Recipes are files, edits never overwrite the originals

Bundled recipes live in the app bundle; user edits and user-created recipes in Application Support. "Reset" deletes the edit. When run, the exact script shown is written to `/opt/pocketbox/recipes/<id>.sh` and executed, so what runs is what the user read (App Review 2.5.2: source viewable and editable).

The Claude Code recipe follows the official setup guide: the apk key is downloaded and checked against the published SHA-256 (`395759c1…68b6`) before the repository is added; the npm package is the fallback.

## D11. Dependencies

- SwiftTerm 1.99.5 (MIT), pinned exactly. Its build-info plugin needs "Trust & Enable" once in Xcode, or `-skipPackagePluginValidation` on the command line.
- No analytics, ads or other SDKs yet. Monetization (StoreKit 2, ads, consent) is Phase 4 and needs your approval before any SDK is added.

## D12. Entitlements

`Pocketbox.entitlements` is empty so the app installs with a free Apple ID. `Pocketbox-ExtendedMemory.entitlements` adds `increased-memory-limit` and `extended-virtual-addressing`; switch `CODE_SIGN_ENTITLEMENTS` to it once your (paid) App ID has those capabilities. Claude Code wants 4 GB+, so this matters on device.

## D13. Full network access, the iOS way

Goal: use the network from Linux the way you would on a computer (for example, ask Claude Code to map the home Wi-Fi).
- Guest sockets are host sockets, so outgoing TCP/UDP, DNS, SSH and servers on 0.0.0.0 already work. Raw ICMP is translated by the runtime to iOS's unprivileged ICMP datagram socket, so `ping` works.
- The runtime's read-only route netlink is switched on (`ISH_NETLINK_STUB=1`), so `ip addr` / `ip link` show the real interfaces.
- iOS hides the routing table and ARP from apps' Linux side. The app reads the default gateway through `sysctl(NET_RT_FLAGS)` and writes `/run/pocketbox/network` (shell variables) and `network.txt`. An `ip` wrapper synthesises `ip route` from it.
- Raw sockets, packet capture and ARP are impossible on iOS (no root, no BPF). So LAN discovery runs natively in the app (`LANScanner`: one ICMP echo per address, TCP connect probes for hosts that ignore ping, reverse DNS) and is exposed to Linux as `pocketbox-lan-scan`. A /24 takes about 7 s. Running 254 `ping` processes under the interpreter would be far slower.
- Multicast from Linux needs Apple's multicast entitlement (approval required). Bonjour browsing through `NetServiceBrowser` needs only the declared service types (`NSBonjourServices`), so `pocketbox-discover` asks the app.
- `NMAP_UNPRIVILEGED=1` makes nmap use connect scans instead of failing on raw sockets.
- `/etc/claude-code/CLAUDE.md` (Claude Code's managed memory location on Linux) tells Claude Code about these tools and limits, so it picks the right commands by itself.

## D14. App/Linux bridge without a terminal

`/run/pocketbox` is a host folder mounted with realfs. `pocketbox-request` writes `requests/<id>.req` (one argument per line); the app watches the folder (DispatchSource plus a 1 s timer), answers in `responses/<id>.out` (atomic rename). Used for open, notify, discover, scan and net. Needed because programs started by an AI agent have no controlling terminal, so the OSC escape route (D7) does not reach the app.

## D15. Windows, panes and the in-app browser

- Multiple windows on iPad (`UIApplicationSupportsMultipleScenes`). Linux and the tabs are shared; each window has its own `SceneState` (section, selected tab, split pane, preview, browser). "Open in New Window" on a tab uses a value-based `WindowGroup(for: UUID.self)`.
- A terminal view can only be in one window. If another window takes it, the first shows "Open in another window, tap to show it here", and takes it back when it becomes active.
- Split pane (⌘D) and a live preview pane for local dev servers (WKWebView, `NSAllowsLocalNetworking`) on regular-width layouts. Menu bar commands for all shortcuts.
- Links open in an `SFSafariViewController` sheet by default (user's request). It uses Safari's engine, so OAuth sign-ins (Claude, Google, GitHub) work, unlike a plain web view. Settings > Links switches back to the Safari app. The App Store build never shows the user's own servers in the app (D16).

## D16. App Store build vs personal build

Audit against the October 2026 guidelines: docs/review/APP_STORE_AUDIT.md.
- The Release configuration defines `APP_STORE` (`Pocketbox/Support/Distribution.swift`). In it, pages from the user's own servers (localhost, LAN) always open in the Safari app, and there is no preview pane. That is the change Apple asked of AI app builders in 2026 (2.5.2). Debug builds installed from Xcode keep the preview pane and the in-app sheet.
- The difference is compile-time only. 2.5.19 (October 2026) forbids hidden features, so there is no remote or secret switch.
- Linux programs that read the local network (`scan`, `discover` bridge requests) need an Allow each time (4.7.3). Personal builds can turn the question off.
- Recipes may carry `# data:` lines. The app shows them as "Your data" and asks before the first run (5.1.2(i), third-party AI).
- `PrivacyInfo.xcprivacy` declares the required-reason APIs used by the app and the runtime (stat family, statvfs, `kern.boottime`, UserDefaults). `ITSAppUsesNonExemptEncryption` is true because the bundled Alpine system includes OpenSSL.

## D17. Runtime fixes for Codex (and other modern CLIs)

Codex 0.1xx (December 2026) failed in three ways; all three were gaps in the runtime, not in Codex. Our changes to ios-linuxkit live in `scripts/patches/ios-linuxkit/*.patch`, which `build-runtime.sh` applies to the submodule's working tree when it is not applied yet.
- Its background app-server records its process by `/proc/sys/kernel/random/boot_id` plus the start time in `/proc/PID/stat`. The runtime had no `/proc/sys`, and reported every start time as 0, so Codex fell back to `ps -p`, which BusyBox lacks. Now `boot_id` is a UUID per runtime start (each app launch is a new boot), `uuid` and `pid_max` exist, and start times are real (clock ticks since host boot, consistent with `btime`).
- `/proc/stat` now has the 10-column Linux format, per-CPU lines and the usual counters; procps (`ps -o lstart`, `top`, `free`) rejected the old 4-column line.
- `prctl` accepted only two options. Codex sets `PR_SET_PDEATHSIG` before every command, so every command failed with EINVAL. Added PDEATHSIG (delivered when the parent exits), GET_PDEATHSIG, GET_NAME, NO_NEW_PRIVS, DUMPABLE and GET_KEEPCAPS.
- Codex's own command sandbox uses bubblewrap and Linux user namespaces, which cannot exist under iOS. `/etc/codex/config.toml` (Codex's lowest-priority, system layer) sets `sandbox_mode = "danger-full-access"`; the user's `~/.codex/config.toml` still overrides it. All of Linux is already confined to the app's sandbox (D6).
