# Notes for App Review

**What Pocketbox is.** A developer tool for writing, running and testing code on the device. It contains a Linux command-line environment (Alpine Linux) that runs entirely inside the app's sandbox through an interpreter compiled into the signed binary. It does not use JIT, does not map executable memory, and does not load native code.

**Guideline 2.5.2.** The base system ships inside the app bundle; the app is fully usable offline. Everything the environment runs is visible and editable by the user:
- Setup recipes are plain shell scripts. The app shows the full script before running it and lets the user edit it (Recipes tab > any recipe > The full script).
- Startup scripts, shell settings and helpers are ordinary files the user can read in the terminal (see `/opt/pocketbox/README`).
Downloaded packages (for example via `apk add`) are run by the interpreter on behalf of the user, at the user's explicit request, to write and test their own code. They never change the app's own features or UI. The app does not create, install or run apps for Apple platforms.

**User projects open in Safari, not in the app.** Dev servers the user starts are opened with `UIApplication.open` in the user's browser. The app has no in-app web view of user content.

**Background location (2.5.4, 5.1.1, 5.1.2, 5.1.5).** Location powers the optional **Session Journal**, which records roughly (about 100 m) where and when the user's terminal sessions, dev servers and setup recipes ran, shown as a list and on a map (Dashboard > Background > Open Journal). It is off by default, offered with equal-weight "Turn On Journal" and "Not Now" buttons, free, and never required: every feature works with location denied. Locations never leave the device. While the journal is on, the app uses low-accuracy updates and shows the blue background-location indicator. This follows the same pattern as Termius's location-based session history.

**Background processing.** On iOS 26, "Keep Running in Background" on a busy terminal tab submits a `BGContinuedProcessingTaskRequest` with system progress UI, for user-initiated work such as a package install.

**Third-party services.** Recipes for Claude Code and Codex install the vendors' official packages at the user's request; the user signs in with their own account in Safari. Pocketbox does not bundle these tools, does not proxy their traffic and never sees credentials.

## Test path for the reviewer (about 5 minutes, needs internet for step 4)

1. Launch. On the welcome screens choose **Just Linux**, keep the machine name, tap **Not Now**.
2. The terminal opens. Type `ls /` and Return, then `echo hello > ~/projects/hello.txt`.
3. Open the **Files** tab: `hello.txt` is listed. It is also in the Files app under On My iPhone > Pocketbox > Projects.
4. Open **Recipes > Static website > Run in New Tab**. When it says the site is at http://localhost:8080, a banner offers **Open in Safari**; tap it. The page opens in Safari.
5. Return to the app. **Dashboard > Servers** lists port 8080. Tap the terminal key bar's **^C** to stop the server.
6. Optional: **Settings > Background > Session Journal** to see the location permission flow and the journal map.

Demo video: (add link before submission)
