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
