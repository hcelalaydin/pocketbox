# Changelog

## 0.2.0 (unreleased)

- Network: `ip addr` works (route netlink on), `ip route` synthesised, gateway/DNS in `/run/pocketbox/network`, `pocketbox-net`, native `pocketbox-lan-scan` (about 7 s for a /24), `pocketbox-discover` (Bonjour), nmap in connect mode, Network tools and SSH server recipes, Dashboard network card and device list.
- Claude Code gets `/etc/claude-code/CLAUDE.md` describing the environment and its network tools.
- App/Linux bridge in `/run/pocketbox` that works without a terminal (open, notify, scan, discover).
- iPad: multiple windows, split panes, live dev-server preview pane, menu bar commands, optional key bar hiding with a hardware keyboard.
- In-app browser (Safari sheet) for links and sign-ins; links from programs open directly.
- App Store readiness (audit against the October 2026 guidelines): privacy manifest; App Store build opens your own servers in Safari and has no preview pane; Linux programs must ask before scanning the network; AI tool recipes explain what they send and ask before installing; correct encryption declaration; no unused camera purpose string; review notes rewritten.
- Fix: "Stop background running" defaulted to Never instead of 4 hours.
- Codex works: runtime now has `/proc/sys/kernel/random/boot_id`, real process start times, a Linux-format `/proc/stat` and `prctl(PR_SET_PDEATHSIG)`; Codex runs without its bubblewrap sandbox (`/etc/codex/config.toml`), since Linux is already inside the app sandbox.
- Security fixes from a code review (docs/review/SECURITY_REVIEW.md): bounded archive names on restore, reversible system restore, link-safe and size-limited Linux bridge, consent questions time out, Show in Files and links stay inside Projects, clipboard no longer rewritten by readers, journal records nothing while off, Swift packages pinned.
- Terminal: key bar is part of the layout above the keyboard; fixes the blank terminal on iOS 27 and the keyboard reopening by itself.

## 0.1.0

First working build (Simulator verified, device not yet).

- AArch64 Alpine Linux 3.24 in the app via ios-linuxkit, bundled and SHA-256 pinned, works offline.
- Native SwiftUI app: Terminal, Dashboard, Files, Recipes, Settings; sidebar on iPad.
- Terminal tabs with SwiftTerm, key bar, command palette, snippets, themes, fonts, pinch zoom, keyboard shortcuts.
- Command tracking (OSC 133), progress cards (OSC 9;4), notifications (OSC 9/777), working directory titles (OSC 7).
- `open` / `xdg-open` / `$BROWSER` inside Linux ask to open Safari (Claude and Codex sign-in).
- Automatic dev server detection with Open in Safari, Copy URL and QR code.
- `~/projects` shared with the iOS Files app; file browser with import, export, zip, edit, Quick Look.
- Nine recipes including Claude Code from its official apk repository with key verification.
- Session Journal background mode, iOS 26 continued processing, local notifications.
- Snapshots (export, import, restore), environment variables and Keychain secrets.
- Process list with stop and kill, system console, Doctor recipe.
