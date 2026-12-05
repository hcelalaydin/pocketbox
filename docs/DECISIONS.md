# Decisions log

One entry per non-obvious choice. Newest at the bottom.

## 2026-12-05: Repository is private until first external distribution
GPL source obligations start at distribution. Private while building; must be public (or source offered to every recipient) before external TestFlight or App Store. See `docs/LICENSING.md`.

## 2026-12-05: Licensing option A recommended, pending owner decision
Fork ios-linuxkit under GPLv3. Rationale in `docs/LICENSING.md`. Blocks all runtime code until decided.

## 2026-12-05: Podish code is off limits
Podish is dual-licensed (GPLv3 non-commercial, commercial license otherwise). Techniques only, from its public docs, each one logged here.

## 2026-12-05: Claude Code install uses the official apk repo, key checked by SHA-256
The official docs give a SHA-256 of the key file (not a GPG fingerprint) for the apk channel. The recipe refuses to continue on mismatch. npm fallback needs Node.js 22+.
