# Build Prompt: On-Device Linux Workspace for iPhone and iPad

> Paste this whole file into Claude Code (or save it as `docs/BUILD_PROMPT.md` in an empty repo and tell Claude Code: "Read docs/BUILD_PROMPT.md and start with Phase 0."). Working name below is **Pocketbox**; replace it everywhere before submission. Do not use "Claude", "Anthropic" or any third-party trademark in the app name, icon or subtitle.

---

## 1. Role and mission

You are a senior iOS engineer and systems programmer. Build **Pocketbox**, an iOS/iPadOS app that gives the user a sandboxed, local ARM64 Linux workspace on their phone. The target user has a Claude Pro (or similar) subscription but no computer. Inside the app they can:

1. Open a terminal, run a one-tap setup recipe, install an AI coding CLI (e.g. Claude Code) with their own account, and log in.
2. Let that CLI write code, install npm/pip/apk packages and run dev servers, all inside the app's container.
3. Open those dev servers from Safari at `http://localhost:<port>`.
4. See, import and export every file they create through the iOS Files app and the share sheet.
5. Keep long-running sessions alive in the background (opt-in).

The environment must never touch anything outside the app sandbox. The app ships to the App Store; if review fails it still ships via TestFlight.

Work in phases (section 9). Do not skip Phase 0. After each phase, stop, summarize what works, what does not, and the measured numbers, then wait for my go-ahead.

---

## 2. Research findings you must respect (verified Dec 2026)

### 2.1 Prior art (study, benchmark, do not blindly copy)

| Project | What it is | Notes for us |
|---|---|---|
| **iSH** (ish-app/ish) | Usermode Linux on iOS, i386 guest, threaded-code "gadget" interpreter, no JIT | GPLv3 plus a `LICENSE.IOS` non-enforcement statement for App Store distribution. Modern Node crashes under its i386 emulation. Survived a 2.5.2 removal threat in Nov 2020 over its package manager. |
| **ish-arm64 / OpenMinis** (github.com/OpenMinis) | ARM64 fork of iSH booting Alpine minirootfs; SwiftUI app with share, widget and file-provider extensions | GPLv3. Live on App Store (id6759188481) and TestFlight. Rootfs downloads are not hash-pinned (fix this in ours). |
| **ios-linuxkit** (github.com/rcarmo/ios-linuxkit) | Developer-focused packaging of ish-arm64: AArch64 guest via "Asbestos" threaded-code interpreter, no RWX/MAP_JIT, **48-bit guest address space for V8, JavaScriptCore, Go, Rust, JVM** | Has npm CLI and Node/Bun perf test targets, experimental AOT bootstrap build with Bun bundled. Open issue: Bun crash on iPhone. Author does not plan an App Store release. Best technical starting point. |
| **Podish** (github.com/meokit/podish) | i686 guest, C++ interpreter (predecoded ops, tail-call chaining, MicroTLB/SoftTLB, lazy flags, ~256 superopcodes, block linking) plus C# Linux layer (~200 syscalls) | ~2x iSH on CoreMark, ~8.7x on a Python benchmark on A19. Node crashes occasionally. License unclear. Mine its **interpreter techniques**, not its code, unless the license allows. |
| **ViSH** (App Store id6769461838) | Commercial competitor: Alpine or Ubuntu ARM64 locally, Claude Code / Codex / Kimi installable, multiple rootfs (import/export tar.gz), SSH with Secure Enclave keys, 505 themes, file browser, one Files-app location, PiP to keep sessions visible | $5.99/mo, $59.99/yr, 7-day trial, everything paywalled after trial. **Our differentiation must be UX, speed, a real free tier, and a management dashboard.** |
| **Termius** | SSH client | Keeps sessions alive by offering an opt-in "location tracking" feature that has a genuine user-facing purpose (map of where each connection was made); background survival is a side effect. Copy this pattern. |

### 2.2 App Review rules that shape the design

- **2.5.2**: no downloading/executing code that changes app features. Exception for apps that teach, develop, or let users test code, if source is "completely viewable and editable by the user". Apple has an unwritten sub-rule against package managers (iSH 2020) but backed down. In 2026 Apple blocked vibe-coding apps (Replit, Vibecode, Anything) mainly for **previewing generated apps inside an in-app web view**; the accepted compromise was opening previews in the **external browser**.
- **2.5.4**: background modes only for their intended purpose.
- **5.1.1(ii)**: paid functionality must not depend on granting data access. **5.1.2(i)**: the app may not require location services to access functionality. **5.1.5**: use location only when directly relevant to a feature and explain the purpose.
- **2.5.18**: ads only in the main binary, appropriate to age rating, clear close buttons on interstitials, a way to report ads, no targeting on sensitive data.
- **3.1.1 / 3.1.2**: unlocks via IAP only, subscriptions ≥ 7 days, clear description of what the user gets, restore purchases.
- **4.2 / 4.3(b)**: must be clearly more than a clone of existing terminal apps.

### 2.3 Claude Code facts (from official setup docs)

- Supported: Alpine Linux 3.19+, ARM64, 4 GB+ RAM. Requires `bash` (or zsh); install script requires `bash` and `curl`.
- Official signed **apk repository** exists (stable and latest channels), plus npm package with `linux-arm64-musl` native binary. The native binary does not use Node at runtime (it is a self-contained Bun/JSC style executable), so **48-bit address space and large virtual reservations matter more than Node support**.
- Login: run `claude`, follow the browser prompt (copy URL, sign in in Safari, paste code back).
- Never bundle the Claude Code binary or touch the user's OAuth tokens. Recipes install the official package at the user's request.

---

## 3. Non-negotiable constraints

1. **No JIT, no RWX pages, no MAP_JIT, no dynamic native code loading.** Guest code runs through an interpreter shipped in the signed binary.
2. **Self-contained first boot.** The base Alpine rootfs ships inside the app bundle (or as an On-Demand Resource), verified by SHA-256. The app is fully usable offline with zero downloads.
3. **Sandbox only.** No access outside the app container and the App Group container. No private APIs.
4. **No in-app web view of user-created apps.** Dev servers open in Safari (or the user's default browser) via `UIApplication.open`. An in-app WKWebView is allowed only for our own docs/help.
5. **Background keep-alive is opt-in, free for everyone, and never required.** The app must remain fully functional with location denied.
6. **Everything the environment runs is visible and editable**: recipe scripts, rootfs files, startup scripts, dotfiles.
7. **No em dashes in any user-facing copy** (house style).
8. Swift 6, SwiftUI, iOS 18.2+ minimum (match ViSH), iPhone and iPad first-class, Mac Catalyst/Designed-for-iPad later.

---

## 4. Licensing decision gate (resolve in Phase 0)

Basing the runtime on iSH / ish-arm64 / ios-linuxkit means **the entire app must be GPLv3 and the full source must be public**. iSH's `LICENSE.IOS` only promises non-enforcement of the App Store terms conflict; all other GPL obligations stay. Check whether OpenMinis and ios-linuxkit carry the same statement; if a derivative does not, get written permission from its copyright holders before App Store submission.

Produce a short written comparison and recommend one:

- **Option A: GPLv3 open core.** Fork ios-linuxkit. Revenue comes from convenience (App Store build, Pro subscription, sync, themes), like many open-source apps. Fastest path.
- **Option B: Proprietary.** Write our own AArch64 user-mode interpreter and Linux syscall layer from scratch (clean-room, using Podish's published techniques and the ARM ARM), no GPL code. Months of work, but closed source and full control.
- **Option C: Hybrid.** GPL runtime as a separate open-source framework; app UI in the same repo but also GPL (GPL is viral through linking, so a truly closed UI is not possible in one process). Document why.

Do not write runtime code until I pick an option.

---

## 5. Architecture

```
Pocketbox.app (SwiftUI)
├── RuntimeKit (framework)        ← AArch64 interpreter + Linux syscall layer
│   ├── cpu/       threaded-code interpreter, superopcodes, block cache, soft TLB
│   ├── kernel/    processes, threads, signals, futex, mmap (48-bit), epoll, pty
│   ├── fs/        fakefs over SQLite + real files in container, overlay layers
│   └── net/       guest sockets → host BSD sockets (loopback works natively)
├── TerminalKit                   ← SwiftTerm or own Metal renderer, tabs, panes
├── Workspace                     ← rootfs manager, snapshots, recipes, ports
├── KeepAlive                     ← location / BGContinuedProcessingTask / PiP
├── Monetization                  ← StoreKit 2, Google Mobile Ads + UMP + ATT
├── FileProviderExtension         ← exposes /home/<user> to Files app
└── Widgets / Live Activity       ← running tasks, open ports
```

### 5.1 Runtime
- Start from ios-linuxkit's Asbestos gadget interpreter (Option A) and keep its 48-bit guest address space.
- Request entitlements: `com.apple.developer.kernel.increased-memory-limit` and `com.apple.developer.kernel.extended-virtual-addressing`. Read `os_proc_available_memory()` and show it in the dashboard.
- Guest `bind()` maps to host sockets, so `localhost:3000` in Safari reaches a guest server with no forwarding. Binding to `0.0.0.0` triggers the Local Network prompt: add `NSLocalNetworkUsageDescription`, default dev servers to `127.0.0.1`.
- Pin every rootfs and recipe download by SHA-256 and record provenance.

### 5.2 Speed work (performance is a headline feature)
Benchmark before and after each change on a real device (A17 Pro or newer) and keep a `docs/PERF.md` table:
- CoreMark, Python primes, `npm install` of a mid-size Vite+React template, `git clone` of a 50 MB repo, `claude --version` cold start, Claude Code first-response latency.
- Techniques to evaluate, in order: superopcodes for hot instruction pairs, block linking/chaining, soft TLB caching, lazy NZCV flags, faster syscall fast paths (read/write/futex/clock_gettime), fakefs metadata caching, ios-linuxkit's AOT bootstrap for hot binaries (busybox, bash, node, Claude Code binary) compiled at **our** build time and signed into the app.
- Target: at least 1.5x ios-linuxkit baseline on CoreMark and `npm install` before v1.0.

### 5.3 Files
- File Provider extension (`NSFileProviderReplicatedExtension`) exposing `/home/<user>` as a "Pocketbox" location in Files. Writes from Files reflect in the guest and vice versa.
- In-app file browser: tree view, preview (code, Markdown, images, PDF), rename, move, delete, zip/unzip, "Export" (share sheet: AirDrop, iCloud, Save to Files), "Import" (document picker, drag and drop on iPad), "Copy path to terminal".

### 5.4 Background keep-alive (three layers, user picks)
1. **Location mode (opt-in, Termius pattern).** Give it a genuine feature: a "Session journal" that records where and when each session or dev server ran, shown on a map. Background survival is the side effect. Use `CLLocationManager` with `allowsBackgroundLocationUpdates`, lowest useful accuracy, significant-change where possible. Purpose string must name the journal feature. Show battery impact clearly. Free for all users.
2. **Continued processing.** When the user taps "Run in background" on a task, start a `BGContinuedProcessingTask` (iOS 26+) with progress reporting. Checkpoint state; expect early expiry.
3. **Picture in Picture.** Optional PiP mirror of the active terminal (ViSH does this) so the user can watch output while in Safari.
On iPad, also promote Split View / Stage Manager in onboarding (both apps stay foreground).

---

## 6. UX spec (this is the differentiator)

### 6.1 First run (under 60 seconds to a working shell)
1. Welcome: what the app is, that everything stays on device.
2. Pick a starter: **"AI coding (Claude Code)"**, "AI coding (Codex)", "Web dev (Node + Vite)", "Python", "Bare Alpine".
3. Create a Linux username; optional SSH key generation in Secure Enclave.
4. Background mode explainer with "Enable session journal" and "Not now" buttons of equal weight.
5. Land in a terminal with the recipe already running and a progress card on top.

### 6.2 Main navigation (tab bar on iPhone, sidebar on iPad)
- **Terminal**: tabs, split panes on iPad, smart extra-key bar (Esc, Tab, Ctrl, arrows, `|`, `~`, `/`), long-press keys for alternates, hardware keyboard shortcuts, voice input, command palette, saved snippets, themes, font size pinch.
- **Dashboard** (management menu, the core differentiator):
  - Resources: memory used / available, storage per rootfs, CPU time.
  - Processes: list with kill / restart.
  - **Ports**: auto-detected listening ports with an "Open in Safari" button and a QR code for LAN access.
  - Background: current keep-alive mode, battery estimate, toggle.
  - Recipes: installed, available, update, re-run.
  - Snapshots: create, restore, export as `.tar.zst`, import.
- **Files**: the browser from 5.3.
- **Recipes**: catalog (section 6.3).
- **Settings**: account, purchases, appearance, environment variables and secrets (Keychain-backed, injected per session), DNS, privacy (ads consent, location), licenses, source code link (GPL).

### 6.3 Setup recipes
Recipes are plain shell scripts in `/opt/pocketbox/recipes/*.sh`, each with a YAML header (name, description, size estimate, commands it runs). The UI shows the full script before running and lets the user edit it. Ship at least:
- `claude-code.sh`: `apk add bash curl git ripgrep`, add the official Claude Code apk repo with key fingerprint check, `apk add claude-code`, create `~/projects`, print login instructions. Fallback path: npm with `linux-arm64-musl`.
- `codex.sh`, `node-lts.sh` (Node, pnpm, Vite template), `python.sh` (python3, pip, venv, FastAPI template), `git-setup.sh` (name/email, SSH key from Secure Enclave), `static-site.sh`.
- A "Doctor" recipe: checks memory, address space, DNS, TLS, `claude doctor`.

### 6.4 Help layer
- Inline "What is this?" cards for beginners (the target user may never have used a terminal).
- Built-in short guides: "Your first app with Claude Code", "Open your app in Safari", "Get your files out".

---

## 7. Monetization

- **Free tier (with ads)**: full Linux, all recipes, background keep-alive, 1 rootfs, 3 terminal tabs, 2 snapshots. Ads only on Dashboard, Recipes and Files screens. **Never inside the terminal** and never interrupting a running command.
- **Pro (no ads)**: unlimited rootfs, tabs, snapshots; premium themes and fonts; scheduled snapshot backups to iCloud Drive via document picker; iPad multi-window; priority recipes. Suggested: monthly, yearly with 7-day trial, and a lifetime option. Keep under ViSH ($5.99 / $59.99) to win on value.
- Do **not** put anything that requires location (or any data permission) behind Pro (5.1.1(ii)).
- StoreKit 2 with restore button, clear paywall copy listing exactly what Pro adds (3.1.2(c)), no dark patterns.
- Ads: Google Mobile Ads SDK with Google UMP for GDPR/KVKK consent, then ATT prompt only if consent allows personalized ads; non-personalized ads otherwise. Banner plus at most one interstitial per session on screen transitions with a visible close button; "Report this ad" entry (2.5.18). Privacy manifest and App Privacy labels must declare ad SDK data.

---

## 8. App Review compliance kit

Produce these files in `docs/review/`:
- `REVIEW_NOTES.md`: positions the app as a developer tool for writing, running and testing code on device; explains that the base system ships in the bundle, all scripts are user-visible and editable (2.5.2 education/development clause), that it does not create apps for Apple platforms, that user projects open in Safari (not in an in-app web view), and that location powers the opt-in Session Journal (Termius precedent). Include a demo video link and step-by-step reviewer test path.
- `PRIVACY.md`: data collected (ads only), location stays on device, no analytics on terminal content.
- `METADATA.md`: name, subtitle, keywords, description without trademark misuse; screenshots plan emphasizing Dashboard and UX (4.3 differentiation).
- `RISK_REGISTER.md`: each guideline risk, likelihood, mitigation, fallback (e.g., if package installs get flagged: ship a richer bundled rootfs and move downloads behind explicit per-command confirmation).

---

## 9. Phased plan with acceptance criteria

**Phase 0: Spike and decisions (no product UI)**
- Build ios-linuxkit for device. Run: Alpine shell, `apk add bash curl nodejs npm python3 git`, Claude Code via official apk repo, `claude --version`, `claude doctor`, a login, one real prompt that edits a file, and `python3 -m http.server` opened from Safari at localhost while the app is backgrounded with location keep-alive on.
- Deliver: `docs/SPIKE.md` (what worked, crashes with logs, memory peaks), `docs/PERF.md` baseline, licensing recommendation (section 4).
- Exit: Claude Code completes a real edit on device, or a precise list of runtime bugs blocking it.

**Phase 1: MVP (TestFlight internal)**
- Terminal with tabs, bundled rootfs, Claude Code recipe, Files provider, Ports panel with Open in Safari, location keep-alive with Session Journal.
- Exit: a non-technical tester goes from install to a Vite app open in Safari in under 10 minutes without help.

**Phase 2: Dashboard, snapshots, all recipes, BGContinuedProcessingTask, PiP, iPad layout.**

**Phase 3: Performance pass** (section 5.2 targets) with before/after table.

**Phase 4: Monetization** (StoreKit 2, ads, consent), compliance kit, TestFlight external beta (goes through beta review: treat it as a dry run for App Review).

**Phase 5: App Store submission.** If rejected, record the exact rejection text in `RISK_REGISTER.md`, propose the minimal change, and keep shipping via TestFlight meanwhile.

---

## 10. Engineering rules

- Tests: unit tests for runtime syscalls, a device smoke test suite (`make device-smoke`) covering the Phase 0 checklist, UI tests for onboarding and Ports.
- Crash and hang reporting through MetricKit only (no third-party analytics on terminal content).
- Every downloaded artifact verified by hash or signature; record versions in `docs/PROVENANCE.md`.
- Keep a `CHANGELOG.md` and a `docs/DECISIONS.md` log (one entry per non-obvious choice).
- Ask me before: adding any SDK, changing the license, adding any entitlement, or anything that touches App Review risk.

Start now with Phase 0. First, list the exact tools you need on my machine (Xcode version, Apple Developer account items, device requirements) and what I must do by hand.
