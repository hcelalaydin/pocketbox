# App Store audit

Checked against the App Review Guidelines as published on developer.apple.com ("Last Updated: October 16, 2026"), and against what happened to AI app-builder apps in 2026. Audit date: 2026-12-05. Re-check the guidelines before each submission.

## Verdict

Pocketbox can go through App Review, provided you ship the **Release (App Store) build** and do the submission steps below. No one can guarantee approval: reviewers judge developer tools case by case. The known causes of rejection for this kind of app are now handled in the code, or they are documented and supported by precedent:

| Risk | Status |
|---|---|
| Missing privacy manifest (refused at upload) | **Fixed**: `PrivacyInfo.xcprivacy` |
| Generated web apps shown inside the app (the 2026 Replit / Vibecode / Anything case, 2.5.2) | **Fixed in the App Store build**: they always open in the Safari app |
| Review notes that no longer matched the app (2.5.19, new in October 2026) | **Fixed**: notes rewritten to describe every feature |
| Linux programs using the app's network access without asking (4.7.3) | **Fixed**: per-request consent alert |
| Data sent to third-party AI without disclosure (5.1.2(i), new in November 2025) | **Fixed**: notice and explicit "Continue" before installing AI tools |
| Wrong export compliance answer (`ITSAppUsesNonExemptEncryption = false` while OpenSSL is bundled) | **Fixed**: set to `true`; answer in App Store Connect (below) |
| Unused camera purpose string ("does not use the camera") | **Removed** |
| Downloading and running code (2.5.2) | Residual, medium. Interpreter only; precedent iSH, a-Shell |
| Location used to keep sessions alive (2.5.4, 5.1.5) | Residual, medium. Real feature, disclosed; precedent Blink Shell, Termius |
| Not tested on a real device or on reviewer-class hardware (2.1) | **Open**: must be done before submitting |

## Two builds

`Pocketbox/Support/Distribution.swift`, decided at compile time:

| | Personal build (Debug, Xcode Run) | App Store build (Release / Archive, `APP_STORE`) |
|---|---|---|
| Your dev servers (localhost, LAN) | iPad preview pane, or the in-app Safari sheet | Safari app |
| Other links and sign-in pages | In-app Safari sheet (setting) | In-app Safari sheet (setting) |
| Network scan from Linux | Asks; "Ask before Linux scans" can be turned off | Always asks |
| Everything else | Same | Same |

There is no hidden switch in the App Store build that turns these back on, which 2.5.19 forbids. A personal build installed from Xcode keeps every convenience.

## Guideline by guideline

**2.1 Completeness.** Works offline from first launch, with no account. The reviewer path in REVIEW_NOTES.md takes about 5 minutes. Open: run the Release build on a real iPhone and iPad (memory, first boot time, Local Network prompt, background behaviour). Apple often reviews on iPad: test the iPad layout and multitasking.

**2.3.7 / 2.3.x Metadata.** No third-party trademarks in the name, subtitle or keywords. METADATA.md lists them. Screenshots must not suggest a partnership with Anthropic or OpenAI. Show Pocketbox's own UI, not their logos.

**2.5.1 Public APIs.** Checked on the Release device binary (`nm -u`): no private frameworks, no `ptrace`, `fork`, `posix_spawn`, `vm_protect`, `pthread_jit_write_protect_np` or `syscall`. The upstream JIT (`asbestos/guest-arm64/jit.c`) and debugger hooks (`app/hook.c`) are **not compiled in** (Meson builds only the threaded interpreter). `mprotect` is called only with read/write flags. One `dlsym` reference comes from the Swift toolchain at link time, not from our objects or the runtime libraries (checked every `.o` and `.a`). `sysctl(NET_RT_FLAGS)`, `sysctlbyname("hw.*", "kern.boottime", "vm.loadavg")`, `getifaddrs` and `os_proc_available_memory` are public.

**2.5.2 Executable code.** Our position, and the strongest available: the code that runs is inside the signed binary (an interpreter). Nothing the user downloads can change Pocketbox's own features or UI. Every script the app runs is visible and editable (recipes, `/opt/pocketbox`). The app does not build or install apps for Apple platforms. Precedent: iSH has been on the App Store since 2020 with `apk`, and a-Shell with `pkg`. The 2026 enforcement hit apps that **built and previewed apps inside themselves**. The publicly reported way back was to open generated apps in an external browser. The App Store build now does exactly that. Remaining risk: a reviewer may read 2.5.2's "educational" exception narrowly. Reply with the precedent and the developer-tool argument. Fallbacks are in RISK_REGISTER.md.

**2.5.4 Background.** `location` is the only background mode. It is used for the Session Journal, which is a real feature: a list and a map, off by default, with the blue indicator shown and auto-stop. The notes say plainly that it also keeps sessions alive, because hiding that would break 2.5.19. Continued processing (iOS 26) is user-started and uses the system UI. Precedent: Blink Shell (`geo track`), Termius (location keep-alive), iSH (`/dev/location`).

**2.5.6 Web engine.** Web pages are shown only with WebKit (`SFSafariViewController`; in personal builds also `WKWebView`). Programs inside Linux (Node, Bun) are not browsers.

**2.5.8 Alternate desktop.** A terminal, not a desktop environment. Do not add an X11 or VNC desktop to the App Store build.

**2.5.14 Recording activity.** The Session Journal is opt-in and visible. Terminal transcripts are saved only when the user shares them.

**2.5.19 Honest review (new).** Notes rewritten to list the in-app browser, the Linux/app bridge, network scanning, AI tool recipes and keep-alive. No hidden or server-switched features.

**4.2 / 4.3 Minimum functionality, spam.** Native app with Dashboard, recipes, Files integration, server detection, snapshots and LAN tools. Not a repackaged terminal.

**4.2.6 App generators.** Not applicable: Pocketbox does not make or submit apps for others.

**4.7 Mini apps / emulators.** Pocketbox does not offer a catalog of third-party software. Recipes are the user's own editable scripts. We still apply 4.7.2 and 4.7.3 in spirit:
- The Linux helper commands (`open`, `pbcopy`/`pbpaste`, `pocketbox-notify`) only do what the user could do in the app, the same way macOS's `open`/`pbcopy` work. Pasting shows the system's own paste banner.
- Reading the local network (`pocketbox-lan-scan`, `pocketbox-discover`) asks the user every time in the App Store build (4.7.3: "explicit user consent in each instance").
- No other platform API (location, photos, contacts, camera, microphone) is exposed to Linux.

**5.1.1 Privacy.** No data collected. App Privacy label: Data Not Collected. A privacy policy URL is required in App Store Connect **and** reachable in the app. Publish PRIVACY.md on the source repository's site, and link it from Settings > About (still to do; see the checklist). Purpose strings: location and Local Network only.

**5.1.2(i) Third-party AI.** The app itself sends nothing to any AI service. Recipes that install third-party AI tools show who makes the tool and what it sends, and require "Continue" before the first install (`# data:` recipe field).

**5.1.5 Location.** Only for the opt-in journal, with When In Use permission. The app works fully with location denied.

**5.2.1 Intellectual property.** Third-party names appear only to describe what a recipe installs ("made by Anthropic, not by Pocketbox"). The Settings > Licenses trademark notice stays. The icon and name have no third-party marks.

**Privacy manifest (required since 2024).** `PrivacyInfo.xcprivacy`: no tracking, no collected data. Reasons: UserDefaults `CA92.1`; file timestamps `C617.1`, `DDA9.1`, `3B52.1`; disk space `85F4.1`, `E174.1`; system boot time `35F9.1`, `8FFB.1`. SwiftTerm is not on Apple's list of SDKs that need their own manifest.

**Export compliance.** The bundled Alpine system contains OpenSSL (used by `apk`, `ssh`, `curl`), so the answer is not "no encryption". In App Store Connect choose **standard encryption algorithms** (not proprietary). For France, either upload the French encryption declaration or leave France out of the first release.

**Age rating.** Answer "Unrestricted Web Access: Yes" (curl, browsers in Linux, in-app Safari). Expect the highest rating, as iSH has (17+ under the old scheme).

**GPL.** Not something App Review checks, but required by our license: the full source must be public before anyone outside receives a build, TestFlight included. Fill in `PBSourceCodeURL`. ios-linuxkit's `LICENSE.IOS` covers App Store distribution of the runtime. Alpine packages are public; link their source (aports at the pinned release) in Settings > Licenses.

## "Written with AI"

App Review judges what the app does, how it treats data, and whether it is useful. It does not judge how the code was written. Nothing in the guidelines mentions it. Apple added AI coding agents to Xcode itself in 2026. The 2026 actions were against apps that **build and run other apps inside themselves** (2.5.2), not against apps written with AI help. So there is nothing to disguise. What does matter, and was checked:
- No placeholder text, TODOs, "lorem", debug menus or test screens in the UI (searched).
- No em dashes in user-facing copy (searched).
- Copy is specific, not generic marketing.
- Review notes tell the truth (2.5.19).

The commit history credits AI assistance (`Co-Authored-By`). That is not part of the binary, and Apple never sees it.

## Before submitting (checklist)

1. Paid Apple Developer Program account; App ID `dev.pocketbox.app` (or your own). Optionally enable Increased Memory Limit and Extended Virtual Addressing, then switch to `Pocketbox-ExtendedMemory.entitlements`.
2. Make the repository public; set `PBSourceCodeURL` in project.yml `info.properties`.
3. Host PRIVACY.md (for example on GitHub Pages) and add the URL to App Store Connect and to Settings > About.
4. Support URL (the repository's Issues page is enough).
5. Archive with the **Release** configuration (the scheme's default), so the App Store build is the one uploaded.
6. Test that build on a real iPhone and iPad with the TestFlight internal group: first launch, the reviewer path, memory with Node, background with the journal on and off.
7. Export compliance: standard algorithms; decide on France.
8. Age rating questionnaire: unrestricted web access.
9. Screenshots and a short screen recording for the reviewer (Dashboard, recipe detail with "What it does" and "Your data", Safari showing a dev server, the scan consent alert).
10. Paste REVIEW_NOTES.md into "Notes for review" and attach the video.
