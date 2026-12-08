# Pocketbox

A local Alpine Linux workspace for iPhone and iPad. Install an AI coding CLI (Claude Code, Codex) with your own account, let it write code, install packages and run dev servers, and open those servers in Safari. Everything runs inside the app's sandbox, on the device, with no JIT.

Pocketbox is a SwiftUI app on top of the [ios-linuxkit](https://github.com/rcarmo/ios-linuxkit) AArch64 user-mode Linux runtime (a fork of iSH). It is free software under the GPLv3; see [LICENSE](LICENSE) and [docs/DECISIONS.md](docs/DECISIONS.md).

## What it does

- **Terminal**: native renderer (SwiftTerm), tabs, a key bar with Esc, Tab, sticky Ctrl/Alt, arrows and long-press alternates, a ⌘K command palette, snippets, pinch-to-zoom, hardware keyboard shortcuts (⌘T, ⌘W, ⌘1 to ⌘9, ⌘+/⌘-), six themes, JetBrains Mono Nerd Font.
- **Command status** shows a spinner while a command runs and a progress card for programs that report progress (OSC 9;4). Long command alerts include the exit code on failure. A red dot marks a failed command in a hidden tab until you view it. Tab titles follow the working directory.
- **Agent alerts** show an orange bell on hidden tabs and offer Show when a terminal program rings the bell. Tap a background notification to open its tab at the latest output.
- **Dev servers**: listening ports are detected automatically. A toast offers "Open in Safari"; the Dashboard lists them with Copy URL and a QR code for Wi-Fi access.
- **Sign-in flows work**: `open`, `xdg-open` and `$BROWSER` inside Linux ask to open Safari, so `claude` and `codex` logins open the right page.
- **Files**: `~/projects` is a real folder visible in the iOS Files app. The Files tab can import, export, zip, rename, edit code with a plain-text editor, Quick Look, drag and drop on iPad, and "Open Terminal Here".
- **Recipes**: one-tap, fully visible and editable shell scripts: Claude Code (official apk repo, key checked by SHA-256), Codex, Node + Vite, Python + FastAPI, static site, network tools, SSH server (log in from your computer), essentials, git identity + SSH key, update everything, Doctor.
- **Dashboard**: status, servers, memory and storage, process list with stop/kill, background mode, snapshots, system console.
- **Network like a computer**: `ssh`, `curl`, `ping`, `nmap -sT`, servers reachable from your Wi-Fi. `pocketbox-lan-scan` maps the local network in seconds (ping sweep, TCP probes, names), `pocketbox-discover` lists Bonjour devices, `pocketbox-net` shows IP, gateway and DNS. Claude Code is told about all of this through `/etc/claude-code/CLAUDE.md`.
- **iPad**: multiple windows, split panes (⌘D), a live preview of your dev server next to the terminal, menu bar commands and shortcuts, sidebar.
- **In-app browser**: links and sign-in pages open in a Safari sheet inside the app (or in Safari, your choice). In the App Store build, your own dev servers always open in Safari.
- **App Store ready**: privacy manifest, honest review notes, consent before Linux programs scan the network. See [docs/review/APP_STORE_AUDIT.md](docs/review/APP_STORE_AUDIT.md).
- **Background**: optional Session Journal (low-accuracy location keeps Linux alive while you use Safari; it records where sessions ran, on device only), and on iOS 26 "Keep Running in Background" for a busy tab.
- **Snapshots**: export the whole Linux system as `.tar.gz` (also visible in Files), import, restore on next launch.
- **Environment and secrets**: variables for every new tab; secret values live in the Keychain.
- **Stability**: back-pressure on terminal output, the main thread never waits on a kernel lock, crash-safe rootfs import (staging folder, atomic move), last kernel failure reported on the next launch, rootfs pinned by SHA-256.

## Build

Requirements: Xcode 26 or newer, Homebrew, and `brew install meson ninja xcodegen`.

```sh
git clone --recurse-submodules https://github.com/hcelalaydin/pocketbox.git
cd IOS-Container-App
xcodegen generate
open Pocketbox.xcodeproj
```

The first build compiles the Linux runtime (Meson + Ninja, about 2 minutes) and downloads the Alpine minirootfs once into `Vendor/cache/` (verified by SHA-256 on every build). In Xcode, accept "Trust & Enable" for the SwiftTerm package plugin once.

Command-line build for the Simulator:

```sh
xcodebuild -project Pocketbox.xcodeproj -scheme Pocketbox \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -skipPackagePluginValidation build
```

To install on your own iPhone, see [docs/SETUP.md](docs/SETUP.md).

## Layout

```
Pocketbox/
  App/          entry point, AppModel (state + session callbacks), tabs
  Runtime/      PBRuntime.{h,m}: the only code that touches the kernel; boot, guest files
  Terminal/     sessions, stream scanner, key bar, palette, snippets, themes
  Dashboard/    status, ports, processes, journal, snapshots
  Files/        browser and editor
  Recipes/      manifest parser, store, catalog UI
  KeepAlive/    Session Journal, continued processing, notifications
  Onboarding/  Settings/  Help/  Support/
  Resources/Recipes/   bundled recipe scripts
scripts/        build-runtime.sh, bundle-rootfs.sh, make-icon.swift
Vendor/ios-linuxkit    runtime (git submodule, GPLv3)
docs/           decisions, spike report, setup, App Review kit
```

## Tests

```sh
xcodebuild test -project Pocketbox.xcodeproj -scheme Pocketbox \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -skipPackagePluginValidation
```

Unit tests cover the terminal stream scanner (OSC parsing across chunk boundaries), shell activity tracking, the recipe header parser and formatting helpers.
