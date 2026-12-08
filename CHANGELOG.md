# Changelog

## Unreleased

- Tap a terminal notification to open its tab at the latest output.
- Hidden tabs show an orange bell and a Show alert when a program needs attention. Claude Code and Codex can use the terminal bell.
- Long command alerts include failure exit codes, and failed commands leave a red dot on hidden tabs until viewed.
- The terminal uses a scrollable key bar with reliable sticky Ctrl and Alt, visible long-press alternatives, and larger touch targets.
- Clear Screen preserves running terminal apps, multiline paste avoids accidental execution, and closing a busy tab asks for confirmation.
- Subshells keep working-directory titles, and snippet save errors are shown without losing existing snippets.
- The command palette focuses search, runs the first match on Return, and closes before recipe consent appears.
- AI recipe consent works over sheets, and custom recipe editing and deletion are easier to navigate.
- Onboarding shows progress and offers retry after boot failure. Machine name changes apply to the running Linux system.
- The key bar adds shortcuts for coding agents, and Find in Output searches terminal scrollback.
- Attach photos or clipboard images and insert their Linux paths at the prompt.
- Automatic terminal themes follow Light and Dark Mode. App controls have stronger contrast and larger touch targets.
- Wi-Fi scans cancel cleanly, handle large networks more reliably, and use system DNS. Dev-server previews retry after failed loads.
- The file editor detects changes made by other programs, keeps the file open on ⌘S, and reports precise save errors.
- File imports, duplicates, and archives run off the main thread. Hidden-file and sort preferences carry across folders.
- Extracting and moving files asks before replacing existing items. File operations on a link leave its target intact.
- Snapshot imports and restores preserve the current Linux system if they fail. Snapshot deletion asks for confirmation.
- Process lists load without blocking the dashboard, and the system console keeps its text selection when output is unchanged.
- Settings preserve values when switching between plain variables and Keychain secrets, and show notification permission status.
- Background processing uses the correct iOS task registration, and Session Journal shows errors where they occur.
- Files opens with a Projects section: detected stack, git branch, and one-tap Open Terminal, Start Claude and Run Dev Server (static sites are served on 127.0.0.1 only, without dotfiles).
- If the Projects folder cannot be connected to Linux, the Dashboard and new terminals say so, and commands refuse to run in the unconnected folder.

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
