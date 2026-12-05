# Security review (December 2026)

Source: a static review of revision `56cd425` by Codex (findings PB-01 to PB-07 plus design risks). Every finding was checked against the code before changing anything. Runtime changes are in `scripts/patches/ios-linuxkit/0001-pocketbox-runtime-fixes.patch`.

| Finding | Verdict | What changed | How it was checked |
|---|---|---|---|
| PB-01 Archive names overflow a stack buffer in `fakefs_import` | Confirmed | `path_normalize` takes the buffer size and rejects names that do not fit | AddressSanitizer harness: exact fit, one byte over, 100 KB name |
| Restore deletes the old system before the new one is in place | Confirmed | Old root moved aside, new root moved in, old root restored on failure, deleted only on success | Code review |
| PB-02 `/run/pocketbox` follows links Linux plants | Confirmed (worse than reported: start-up cleanup could empty `~/projects`) | `BridgeFiles`: real directories only, links removed never followed, `O_NOFOLLOW` reads, temp file + `rename` writes, safe request ids | 5 unit tests; in the simulator Linux replaced `requests` with a link to Projects; the app swapped it back within a second and the canary file survived |
| PB-07 Bridge resources | Confirmed | Requests capped at 64 KB, 16 at a time ("busy" beyond), unanswered questions become "Don't Allow" after 2 minutes | Unit tests, simulator |
| PB-03 "Show in Files" and links in Projects | Confirmed | Guest paths with `.`/`..` are rejected; links that resolve outside Projects are not opened, edited or shared | Code review |
| PB-05 Clipboard: a reader writes old text back on close | Confirmed (upstream bug) | Clipboard is published only after a write or `O_TRUNC` | `pbcopy`/`pbpaste` in the simulator |
| PB-06 Journal records while off; stale location | Confirmed | Nothing is recorded while the journal is off; location cache cleared when location stops; saves are serialised | Code review |
| Swift dependencies not pinned | Confirmed | `Package.resolved` kept at the repo root and copied in by `xcodegen` | `cmp` after generate |
| Network consent scope | Clarified | Settings text says the question covers Pocketbox's scan commands; other tools use the network like any app | n/a |

## Accepted, by design

- **PB-04 Programs can open web pages without a question.** The user asked for links to open directly. Sign-in flows (`claude`, `codex`) depend on it, the page opens in a visible Safari sheet with its address shown, and a program inside Linux could reach the same site with `curl` anyway. Revisit if the App Store build ever gets a complaint.
- **OSC 52 copy from terminal output.** Standard terminal behaviour (vim, tmux, AI CLIs use it to copy). Reading the clipboard from terminal output stays blocked.
- **Secrets in every tab.** The user adds them for this purpose and Settings says so. Per-tool scoping is a possible future feature.
- **Codex recipe installs the latest Codex.** Pinning would freeze users on old versions; Codex updates itself anyway.
