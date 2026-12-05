# Changelog

## 0.1.0 (unreleased)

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
