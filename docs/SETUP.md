# Setup: what you need and what you do by hand

## On this Mac (already done in this workspace)

- Xcode 26.6 with the iOS 26.5 SDK and Simulator
- Homebrew with `meson`, `ninja`, `xcodegen`
- The runtime submodule at `Vendor/ios-linuxkit` (ios-linuxkit 2.6.1, commit `d23ae89c`)

On a fresh machine:

```sh
xcode-select --install          # if needed
brew install meson ninja xcodegen
git submodule update --init --recursive
xcodegen generate
```

## Install on your iPhone or iPad (personal use)

1. Connect the device with a cable (or pair it over Wi-Fi in Xcode > Window > Devices and Simulators).
2. On the device: Settings > Privacy & Security > Developer Mode > On (restart when asked).
3. Open `Pocketbox.xcodeproj`, select the **Pocketbox** target > Signing & Capabilities:
   - Team: your Apple ID (a free account works; builds then expire after 7 days).
   - If the bundle id `dev.pocketbox.app` is taken, change it to something unique, for example `com.yourname.pocketbox`.
4. Select your device as the run destination and press Run. The first time, trust the developer on the device: Settings > General > VPN & Device Management.

Run uses the Debug configuration: your personal build, with the iPad preview pane, the in-app sheet for your own servers and the option to stop asking before network scans. Archive uses Release, the App Store build (see docs/review/APP_STORE_AUDIT.md).

### More memory (recommended for Claude Code, needs a paid developer account)

Claude Code asks for 4 GB+ of RAM. iOS gives apps less by default. With a paid account:

1. In the Apple Developer portal, enable **Increased Memory Limit** and **Extended Virtual Addressing** for your App ID.
2. In `project.yml`, set `CODE_SIGN_ENTITLEMENTS: Pocketbox/Support/Pocketbox-ExtendedMemory.entitlements`, then `xcodegen generate`.

The Dashboard shows memory used and memory left, so you can see the difference.

## Before sharing a build with anyone (GPL)

1. Publish the full source (this repository, including the submodule reference).
2. Fill in `PBSourceCodeURL` (repository URL) and `PBPrivacyPolicyURL` in the `info.properties` in `project.yml`; they appear in Settings > Licenses and Settings > Privacy.
3. Replace the working name "Pocketbox" and the bundle id if you want your own brand. Do not use "Claude", "Anthropic" or other trademarks in the name, icon or subtitle.

## TestFlight / App Store (later)

Needs the paid Apple Developer Program. Start with the checklist at the end of `docs/review/APP_STORE_AUDIT.md`; `docs/review/` also has the review notes, privacy text, metadata and risk register.
