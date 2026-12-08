# Overnight review and improvements (2026-12-08)

Branch `orch/overnight-ux-2026-12-08` (from `main` at `aed656f`), 17 commits. Not merged, not pushed.

## How it was done

Claude Code acted as manager; worker agents wrote the code:

- Audit: Codex gpt-6.2-sol (terminal, runtime/files), Gemini 4 Neon (app/network, UX audit), Claude Opus via Antigravity (feature proposals).
- Fixes and features: Codex gpt-6.2-sol (max/ultra) for most code, Gemini 4 Neon for visual polish and the Projects home.
- Every change was reviewed by a different model family than its author (Neon or Claude reviewed Codex code, Codex reviewed Neon code), and each review was followed by a fix round.
- Verification: `xcodebuild` build-for-testing and the unit tests on the iPhone 17 Pro simulator after every wave. Test count went from 20 to 162, all passing. The app was also opened in the simulator (light mode) to check the terminal, the key bar and the Dashboard.

## What changed

See `CHANGELOG.md` > Unreleased for the user-facing list. The main points:

- Data safety: rootfs restore keeps the old system until the new one boots, interrupted swaps recover, snapshot import/export are atomic, the editor detects files changed by other programs, secrets are not lost when toggling Keychain storage, extraction asks before replacing files, and a failed Projects mount is reported.
- Crashes and hangs: address-less network interfaces, NaN scan durations, file descriptor exhaustion in LAN scans, blocking work moved off the main actor (files, snapshots, process list, journal).
- Terminal: Clear Screen no longer types `clear`, multiline paste does not auto-run, sticky Ctrl/Alt are reliable, OSC 7/133 fixes, busy-tab close confirmation, restart does not replay the startup command.
- New features: notification tap opens its tab, "needs you" badge for agents waiting on input, exit status per command, coding-agent keys, attach image for AI CLIs, find in output, Projects home, automatic light/dark theme, accessible accent color, 44 pt rows and VoiceOver announcements.
- Tests: the unit test target is now hosted by the app (`project.yml`), so tests can `@testable import Pocketbox`.

## Please check on a real device

These need hardware or real system behaviour that the simulator and unit tests can't cover:

1. Notifications: run a long command, switch apps, tap the notification. A bell from Claude Code in a hidden tab should show the orange badge.
2. Key bar: horizontal scroll starting on a key, long-press alternates, the coding-agent keys in Claude Code (shift-tab, esc esc, newline).
3. Attach image from Photos and from the clipboard, then use the path in Claude Code.
4. Snapshot export, import and restore, plus Reset Linux System.
5. Keep Running in Background (BGContinuedProcessingTask) on iOS 26.
6. LAN scan on a real Wi-Fi network, and Local Network permission denied.
7. Projects home: Run Dev Server on a Node project and on a static site.
8. The machine name set in onboarding is applied live (`hostname`, prompt).

## Deferred (risky or needs device profiling)

- A1#4 shared terminal I/O queue can stall on a blocked large paste.
- A1#7 heavy output parsing on the main thread across windows.
- A1#8 non-blocking guest writes under back-pressure.
- A1#9 shell spawn waits on the kernel queue from the main actor.
- A1#11 iPad window restoration with stable tab metadata.
- A1#5 split-pane keyboard focus across windows.
- Toasts are not shown above presented sheets (Safari sheet, palette, guides).
- U2 #7 (restore tabs after iOS kills the app), #10 (diff viewer), #11 (Shortcuts/App Intents).

Details of every finding are in the audit and review notes kept outside the repo (`~/.claude/orchestrator-runs/IOS-Container-App/20261208-0116-pocketbox-overnight/`).
