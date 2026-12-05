# Phase 0: What you need and what you must do by hand

Status: open. Nothing in this file has been run on a Mac or a device yet.

## Why Phase 0 cannot run on the current host

The machine this repo was started on is an x86_64 Linux box (checked with `uname -m`). Phase 0 needs:

- Xcode, which only runs on macOS.
- An Apple Silicon Mac for the ios-linuxkit AOT lane (its `docs/NATIVE_AOT_IOS.md` says: "Use an Apple Silicon Mac with Xcode, command-line tools, Bun, Python3, Meson and Ninja").
- An AArch64 Linux host for ios-linuxkit's Linux-host regression build (`make build-arm64-linux`). x86_64 is not supported by that target.
- A physical iPhone or iPad. Memory limits, address-space limits, background behaviour and Safari-to-localhost cannot be judged in the Simulator.

## 1. Hardware

| Item | Requirement | Why |
|---|---|---|
| Mac | Apple Silicon (M1 or newer), 16 GB RAM recommended, 60 GB free disk | Xcode + device builds; AOT recording lane needs Apple Silicon |
| iPhone | A17 Pro or newer (iPhone 15 Pro and later), 8 GB RAM | PERF.md baseline device (section 5.2); Claude Code needs 4 GB+ RAM |
| iPad (recommended) | M-series iPad | iPad layout and higher memory ceiling; second data point for memory limits |
| Cable | USB-C | First device pairing, debugging, sysdiagnose |

## 2. Software on the Mac

| Tool | Version | Install |
|---|---|---|
| macOS | 26.x (current) | Software Update |
| Xcode | 26.x, current release (iOS 26 SDK is required for `BGContinuedProcessingTask`) | Mac App Store or developer.apple.com/download |
| Xcode command-line tools | matching Xcode | `xcode-select --install` |
| Homebrew | current | brew.sh |
| Meson, Ninja, pkg-config | current | `brew install meson ninja pkg-config` |
| libarchive, sqlite | current | `brew install libarchive sqlite` (needed for `fakefsify` on the Mac) |
| Python 3 | 3.12+ | `brew install python` |
| Bun | as pinned by ios-linuxkit AOT lane | only for the AOT bootstrap scheme, later |
| gh CLI | current | `brew install gh`, then `gh auth login` |

Exact versions used will be recorded in `docs/SPIKE.md` when the build runs. Upstream ios-linuxkit does not pin an Xcode version in CI (its only workflow is an artifact-prune job), so we pin ours.

## 3. Apple Developer account items

1. **Apple Developer Program membership** (paid, 99 USD/year). Individual is enough for TestFlight and App Store. Organization (needs a D-U-N-S number) only if the seller name should be a company. Decide this now; changing later means an app transfer.
2. **Team ID**: from developer.apple.com > Membership. Put it in `Config/Local.xcconfig` (not committed).
3. **Bundle IDs** (register in Certificates, Identifiers & Profiles), reverse-DNS under a domain you control:
   - `<prefix>.pocketbox` (app)
   - `<prefix>.pocketbox.fileprovider` (File Provider extension)
   - `<prefix>.pocketbox.widgets` (later)
4. **App Group**: `group.<prefix>.pocketbox`, enabled on app and File Provider extension.
5. **Capabilities to enable on the app ID** (each one is an entitlement: confirm before we add it, per section 10):
   - App Groups (needed by File Provider; upstream ios-linuxkit already uses it).
   - Increased Memory Limit (`com.apple.developer.kernel.increased-memory-limit`).
   - Extended Virtual Addressing (`com.apple.developer.kernel.extended-virtual-addressing`). Note: upstream ios-linuxkit's shipped entitlements do **not** include this; the spike must measure whether the 48-bit guest needs it on device.
   - Background Modes: Location updates (Session Journal, Phase 1). Not needed for the first spike run without keep-alive, needed for the backgrounded `http.server` check.
6. **Device registration**: add the test iPhone/iPad UDIDs (automatic with Xcode signing).
7. **App Store Connect**: create the app record early (name reservation). The name "Pocketbox" must be checked for availability; it is a working name.
8. **Agreements, Tax and Banking**: sign the Paid Applications agreement before Phase 4 (IAP will not work without it).

## 4. On the device

1. Enable **Developer Mode** (Settings > Privacy & Security > Developer Mode, reboot).
2. Trust the Mac when connecting by cable.
3. Install **TestFlight** (for later phases).
4. Keep at least 10 GB free: Alpine rootfs, Node, Python, git and Claude Code installs grow fast.
5. Have Safari signed in to your Claude account (Claude Code login step).

## 5. Things only you can do

- [ ] Pay and activate the Apple Developer Program.
- [ ] Give me the Team ID and the bundle ID prefix you want.
- [ ] Choose the licensing option in `docs/LICENSING.md` (A, B or C). No runtime code until then.
- [ ] Run the Phase 0 build on the Mac (steps in section 6) or give a Mac session access to this repo.
- [ ] On device: log in to Claude Code in Safari when `claude` prints the URL (OAuth with your account; we never touch the tokens).
- [ ] Record a screen capture of the spike run (reused later as App Review demo video).
- [ ] Approve the Location permission prompt during the background test.

## 6. Spike run order on the Mac (Phase 0 checklist)

```sh
git clone --recurse-submodules https://github.com/rcarmo/ios-linuxkit.git
cd ios-linuxkit
git rev-parse HEAD            # record in docs/PROVENANCE.md
open iSH.xcodeproj            # scheme: the iSH-ARM64 app target, set your team, run on device
```

Then inside the app terminal, run `scripts/phase0-guest-smoke.sh` from this repo (copy-paste or fetch it), and do the manual steps it prints. Paste the output and any crash logs (Xcode > Devices > View Device Logs) into `docs/SPIKE.md`.
