# Licensing decision (section 4)

Status: **recommendation made, waiting for owner decision.** No runtime code will be written until an option is picked.

## Verified facts (checked 2026-12-05 via the GitHub API, upstream default branches)

| Upstream | License | `LICENSE.IOS` present | Notes |
|---|---|---|---|
| ish-app/ish | GPLv3 (`LICENSE.md`); contributions after commit `0e3a4144` also GPLv2 | Yes | Non-enforcement statement for the App Store terms conflict only. |
| OpenMinis/ish-arm64 | Same `LICENSE.md` as iSH | Yes, identical text | GitHub reports NOASSERTION because of the custom layout. |
| rcarmo/ios-linuxkit | Same `LICENSE.md` as iSH | Yes, identical text | Derives from iSH; same statement carried over. |
| meokit/podish | **Dual license**: GPLv3 "for individual, educational, and non-commercial open-source use", commercial license required otherwise (contact giantneko@icloud.com) | No | Treat as "ask first". Using its code in a paid app needs a commercial license or explicit written permission. |

What `LICENSE.IOS` says (summary): the iSH copyright holders will not pursue a violation that results **solely** from the GPL vs App Store terms conflict, "as long as you comply with the GPL in all other respects, including its requirements to provide users with source code and the text of the license".

Open point: `LICENSE.IOS` is signed by "the copyright holders of the iSH app". Code added later by OpenMinis and by rcarmo is copyrighted by them. Both repos ship the same file, which is good evidence they adopted it, but before App Store submission we should get a one-line written confirmation from rcarmo (and OpenMinis if we take any of their code) that the statement covers their contributions. Low effort, removes the risk.

## Options

| | A: GPLv3 open core (fork ios-linuxkit) | B: Proprietary clean-room runtime | C: Hybrid (GPL runtime framework + GPL app) |
|---|---|---|---|
| Time to Phase 0 exit | Days | Months (AArch64 decoder, ~200+ syscalls, fakefs, signals, futex, mmap 48-bit) | Days, same as A |
| Source public | Whole app | No | Whole app |
| Can sell Pro / show ads | Yes. GPL allows selling; IAP and ads are fine as long as source is available | Yes | Yes |
| Competitors can rebuild from our source | Yes (but not our App Store listing, brand, trademark or signing) | No | Yes |
| Runtime quality on day one | Proven: runs Node, Bun, Go, Python on device per upstream reports | Unknown, must reach parity first | Same as A |
| Legal risk | Low with `LICENSE.IOS` + written confirmation | Clean-room discipline required, no peeking at GPL code | Same as A |
| Can take upstream fixes | Yes, merge directly | No | Yes |

Why C does not give a closed UI: the GPL applies to the combined work. A Swift UI that links the GPL runtime in the same process is a derivative work, so the UI must also be GPL. Splitting into two repos only changes the folder layout, not the license. A separate-process design (runtime as its own executable talking over IPC) is not possible on iOS: apps cannot spawn processes. So C is A with a different repo layout.

## Recommendation: Option A

1. Speed to a working Claude Code on device is the product's whole bet; A gets there in days, B in months with no guarantee of parity.
2. ViSH, our closest competitor, charges for everything after a trial. Our differentiation is UX, a real free tier and the Dashboard. Those are app-layer work that does not need a closed runtime.
3. Brand, the App Store listing, signing identity, and a trademark on the final name are not covered by the GPL. They are the moat, not the source.
4. Performance work (section 5.2) on a GPL fork can still be upstreamed or kept in our public fork; either way we benefit from upstream fixes.

Structure under A: keep ios-linuxkit as a git submodule (or subtree) under `runtime/`, our Swift app under `app/`, all GPLv3, `LICENSE` + `LICENSE.IOS` at the root, and a "Source code" link in Settings pointing to the public repo.

Note on repo visibility: this repository is private for now. Under A, the GPL obligation to provide source starts when we **distribute** a binary (TestFlight external beta or App Store). Internal development and internal TestFlight builds to our own team can stay private. The repo must be public, or source must be offered to every recipient, before the first external distribution.

Podish: do not copy code. Reading its public docs for techniques (superopcodes, SoftTLB, lazy flags) is fine; record any technique taken in `docs/DECISIONS.md`.
