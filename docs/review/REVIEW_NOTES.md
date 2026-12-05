# Notes for App Review

**What Pocketbox is.** A developer tool for writing, running and testing code on the device. It contains a Linux command-line environment (Alpine Linux) that runs entirely inside the app's sandbox, through an interpreter compiled into the signed binary. It does not use JIT, does not map executable memory and does not load native code. Comparable apps on the App Store: iSH, a-Shell.

**Guideline 2.5.2.** The base system ships inside the app bundle, and the app is fully usable offline. Everything the environment runs is visible and editable by the user:
- Setup recipes are plain shell scripts. The app shows the full script and a step list before running it, and lets the user edit it (Recipes > any recipe).
- Startup scripts, shell settings and helper commands are ordinary files the user can read in the terminal (`/opt/pocketbox/README`).

Packages the user downloads (for example with `apk add`) are run by the interpreter at the user's request, to write and test their own code. They never change Pocketbox's own features or UI. Pocketbox does not create, install or run apps for Apple platforms.

**Web pages.** Pages served by the user's own projects (localhost and local network addresses) always open in the Safari app, never inside Pocketbox. Other links, such as documentation and the sign-in pages of tools the user installs, open in `SFSafariViewController`. A setting (Settings > Links) sends those to the Safari app instead.

**Linux helper commands.** Like `open` and `pbcopy` on macOS, a few commands let programs in the terminal ask the app to open a web page, copy or paste text, or post a local notification. They do only what the user could do in the app. No location, contacts, photos, camera or microphone access is given to Linux.

**Local network.** Linux programs use the device's network like any app (SSH, ping, servers the user starts). The Dashboard can list devices on the user's Wi-Fi network (ping, TCP probes, Bonjour), only when the user taps Scan. When a Linux program asks for the same list (`pocketbox-lan-scan`, `pocketbox-discover`), Pocketbox shows an Allow / Don't Allow alert every time. Results stay on the device. The Bonjour service types in Info.plist are the ones this device list can show (printers, file shares, media and smart-home devices, computers).

**Third-party AI tools (5.1.2(i)).** Recipes can install AI coding tools (Claude Code, Codex CLI) from their makers' official packages. Pocketbox does not bundle them, proxy their traffic or see credentials. The user signs in with their own account. Before the first install, the app explains which company makes the tool and what it sends to that company, and asks the user to continue (also shown under "Your data" in the recipe).

**Background location (2.5.4, 5.1.5).** Location powers the optional **Session Journal**, which records roughly (about 100 m) where and when the user's terminal sessions, dev servers and setup recipes ran, as a list and on a map (Dashboard > Background > Open Journal). It is off by default and free, and it is never required: every feature works with location denied. Locations never leave the device. While the journal is on, the app uses low-accuracy updates and shows the blue background-location indicator, and by default it stops after 4 hours in the background (the user can choose 1 hour, 4 hours or never). To be clear: while the journal runs, iOS also keeps the user's terminal sessions running in the background. The location permission text and the setting both say so. The same approach is used by Blink Shell and Termius.

**Background processing.** On iOS 26, "Keep Running in Background" on a busy terminal tab submits a `BGContinuedProcessingTaskRequest` with the system progress UI, for user-started work such as a package install.

**Encryption.** The app uses Apple's networking for its own traffic. The bundled Linux system includes OpenSSL (standard algorithms), used by tools such as `apk`, `ssh` and `curl`.

**Data.** No account, no analytics, no ads, no tracking. App Privacy: Data Not Collected.

## Test path for the reviewer (about 5 minutes, needs internet for step 4)

1. Launch. On the welcome screens choose **Just Linux**, keep the machine name, tap **Not Now**.
2. The terminal opens. Type `ls /` and Return, then `echo hello > ~/projects/hello.txt`.
3. Open the **Files** tab: `hello.txt` is listed. It is also in the Files app under On My iPhone > Pocketbox > Projects.
4. Open **Recipes > Static website > Run in New Tab**. When the site is running at http://localhost:8080, a banner offers **Open**. Tap it, and the page opens in Safari.
5. Return to the app. **Dashboard > Servers** lists port 8080. Tap the key bar's **ctrl**, then **c**, to stop the server.
6. Optional: in the terminal, type `pocketbox-lan-scan`. Pocketbox asks before the scan runs (iOS also asks once for Local Network access).
7. Optional: **Recipes > Claude Code** shows "Your data", and **Run in New Tab** asks before installing. No account is needed to see this.
8. Optional: **Settings > Background > Session Journal** shows the location permission flow and the journal map.

Demo video: (add link before submission)
