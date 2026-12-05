# Risk register

| Guideline | Risk | Likelihood | Mitigation | Fallback |
|---|---|---|---|---|
| 2.5.2 executable code | Reviewer treats `apk`/`npm` installs as downloading code that changes the app | Medium | Base system bundled; recipes and scripts fully visible and editable; nothing changes app features; developer-tool positioning in review notes; iSH precedent (2020) | Ship a richer bundled rootfs; put every network install behind an explicit per-command confirmation sheet |
| 2.5.2 "vibe coding" precedent | Generated apps previewed in-app | Medium (personal builds default to the in-app browser and iPad preview) | For App Store builds default Settings > Links to Safari (`links.inApp` = false) and hide the preview pane | Remove the preview pane from the App Store build |
| 2.5.4 background modes | Location used only to stay alive | Medium | Session Journal is a real feature (list + map), off by default, low accuracy, visible indicator, auto-stop | Remove the location mode from the App Store build; keep continued processing + Split View guidance |
| 5.1.1 / 5.1.2 / 5.1.5 | Feature depends on location | Low | Nothing requires location; nothing paid depends on it | n/a |
| 4.2 / 4.3 | Seen as another terminal clone | Medium | Dashboard, server detection, recipes, Files integration, command tracking, snapshots | Lead screenshots and notes with these |
| 3.1.1 | Unlocks outside IAP | n/a now | No monetization in 0.1 | StoreKit 2 only, Phase 4 |
| Trademarks | Names of third-party tools in UI | Low | Names used only to describe what a recipe installs; disclaimer in Licenses | Rename recipes generically ("AI coding agent (Anthropic)") |
| GPL | Source not available at release | High if forgotten | `PBSourceCodeURL` in Info.plist, Settings > Licenses, public repo before TestFlight | Block release until published |
| Local network | Reviewer questions network scanning | Low | Scans only run when the user asks; purpose string explains it; developer-tool positioning | Hide the scan UI, keep Linux tools |
| Memory | Claude Code needs 4 GB+, iOS may kill the app | Medium | Memory gauge, low-memory warning, increased-memory-limit entitlement (paid account) | Document minimum devices (8 GB RAM recommended) |

Record exact rejection text here if a review fails, with the minimal change proposed.
