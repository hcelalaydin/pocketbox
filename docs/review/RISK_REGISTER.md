# Risk register

Full analysis: [APP_STORE_AUDIT.md](APP_STORE_AUDIT.md). Guidelines checked: version of October 16, 2026.

| Guideline | Risk | Likelihood | Mitigation | Fallback |
|---|---|---|---|---|
| 2.5.2 executable code | Reviewer treats `apk`/`npm` installs as downloading code that changes the app | Medium | Base system bundled; interpreter only; recipes and scripts fully visible and editable; nothing changes app features; developer-tool positioning; iSH and a-Shell precedent | Ship a richer bundled rootfs; put every network install behind an explicit per-command confirmation sheet |
| 2.5.2 "vibe coding" (Replit, Vibecode, Anything, March 2026) | Generated apps previewed inside the app | Low in the App Store build | App Store build (`APP_STORE`) opens local and LAN pages only in the Safari app and has no preview pane. Personal builds keep both | Also send external links to Safari (`links.inApp` default off) |
| 2.5.19 honest review (October 2026) | Notes that do not match the app, hidden features | Low | REVIEW_NOTES.md lists every feature; differences between builds are compile-time, with no hidden switch | n/a |
| 2.5.4 background modes | Location used only to stay alive | Medium | Session Journal is a real feature (list + map), off by default, low accuracy, visible indicator, auto-stop; keep-alive disclosed in notes and UI; Blink Shell and Termius precedent | Remove the location mode from the App Store build; keep continued processing + Split View guidance |
| 4.7.2 / 4.7.3 software in the app | Linux programs using platform features | Low | Helper commands only do what the user could do in the app; network scans ask every time; no private-data API exposed | Remove `pocketbox-discover` / `pocketbox-lan-scan` bridge, keep the Dashboard scan |
| 5.1.2(i) third-party AI | Data sent to AI services without disclosure | Low | App sends nothing; AI recipes show the maker and what is sent, and ask before the first install | Remove AI recipes from the catalog, leave a guide |
| 5.1.1 / 5.1.2 / 5.1.5 | Feature depends on location | Low | Nothing requires location; nothing paid depends on it | n/a |
| Privacy manifest | Upload refused (ITMS-91053) | Fixed | `PrivacyInfo.xcprivacy` with reasons for UserDefaults, file timestamps, disk space, boot time | n/a |
| Export compliance | Wrong encryption answer | Fixed | `ITSAppUsesNonExemptEncryption = true`; answer "standard algorithms"; French declaration or exclude France | n/a |
| 4.2 / 4.3 | Seen as another terminal clone | Medium | Dashboard, server detection, recipes, Files integration, command tracking, snapshots, LAN tools | Lead screenshots and notes with these |
| 3.1.1 | Unlocks outside IAP | n/a now | No monetization in 0.x | StoreKit 2 only, Phase 4 |
| 5.2.1 trademarks | Names of third-party tools in UI | Low | Names used only to describe what a recipe installs; "made by X, not by Pocketbox"; disclaimer in Licenses; never in name, subtitle, keywords or icon | Rename recipes generically ("AI coding agent (Anthropic)") |
| GPL | Source not available at release | High if forgotten | `PBSourceCodeURL` in Info.plist, Settings > Licenses, public repo before TestFlight | Block release until published |
| 2.1 completeness / memory | Claude Code needs 4 GB+, iOS may kill the app on the reviewer's device | Medium | Memory gauge, low-memory warning, increased-memory-limit entitlement (paid account); review path uses only light recipes | Document minimum devices (8 GB RAM recommended) |
| 2.1 untested on device | Crash or stall on real hardware | **Open** | Test the Release build on iPhone and iPad via TestFlight before submitting | n/a |

Record exact rejection text here if a review fails, with the minimal change proposed.
