# Phase 0 spike report

Status: **not run yet.** Every result below is a placeholder until the checklist runs on a physical device. Do not read anything here as a measurement.

## Environment (fill in)

| Item | Value |
|---|---|
| Mac model / macOS | [PLACEHOLDER] |
| Xcode version | [PLACEHOLDER] |
| ios-linuxkit commit | [PLACEHOLDER] |
| Device / iOS | [PLACEHOLDER] |
| Entitlements on the build | [PLACEHOLDER] |
| `os_proc_available_memory()` at launch | [PLACEHOLDER] |

## Checklist

| # | Step | Result | Notes / log |
|---|---|---|---|
| 1 | Alpine shell boots | [PLACEHOLDER] | |
| 2 | `apk add bash curl nodejs npm python3 git` | [PLACEHOLDER] | |
| 3 | Claude Code apk repo added, key sha256 matches | [PLACEHOLDER] | |
| 4 | `apk add claude-code` | [PLACEHOLDER] | |
| 5 | `claude --version` | [PLACEHOLDER] | |
| 6 | `claude doctor` | [PLACEHOLDER] | |
| 7 | Login via Safari, code pasted back | [PLACEHOLDER] | |
| 8 | One real prompt edits a file | [PLACEHOLDER] | |
| 9 | `python3 -m http.server --bind 127.0.0.1 8000` opened in Safari | [PLACEHOLDER] | |
| 10 | Same as 9 with app backgrounded, location keep-alive on | [PLACEHOLDER] | Needs a location keep-alive patch on top of upstream, not present in ios-linuxkit |

## Known risks going in (from upstream docs, not observed by us)

- ios-linuxkit README: "the reported Bun/Pi iPhone crash is still under investigation". The Claude Code native binary is Bun-based, so this is the most likely blocker for steps 5 to 8.
- Upstream entitlements do not include extended virtual addressing. If Claude Code's large virtual reservations fail, adding it is the first thing to try (needs owner approval, it is an entitlement).
- npm fallback needs Node.js 22 or later in the guest (official setup docs).

## Crashes and memory peaks

[PLACEHOLDER: paste crash logs and peak memory per step]

## Exit verdict

[PLACEHOLDER: "Claude Code completed a real edit on device" or the list of blocking runtime bugs]
