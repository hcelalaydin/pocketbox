# Provenance

Every artifact the app ships or downloads, with its pin. "Verified by us" means we ran the hash check ourselves; "upstream pin" means the value is copied from an upstream source and not yet checked by us.

| Artifact | Version | Source | SHA-256 / signature | Status |
|---|---|---|---|---|
| Alpine minirootfs aarch64 | 3.24.2 | `dl-cdn.alpinelinux.org/alpine/v3.24/releases/aarch64/alpine-minirootfs-3.24.2-aarch64.tar.gz` | `9bf70a7f18ea44094cbb5f70c58f9af129c8214745743db0e68e5502cc2ce773` | Upstream pin (ios-linuxkit `app/GuestARM64.xcconfig`), not verified by us |
| Claude Code apk signing key | n/a | `https://downloads.claude.ai/keys/claude-code.rsa.pub` | `395759c1f7449ef4cdef305a42e820f3c766d6090d142634ebdb049f113168b6` | From official setup docs (code.claude.com/docs/en/setup, read 2026-12-05), not verified by us |
| Claude Code apk repo (stable) | n/a | `https://downloads.claude.ai/claude-code/apk/stable` | apk signature with the key above | From official setup docs |
| ios-linuxkit | [PLACEHOLDER: commit] | github.com/rcarmo/ios-linuxkit | git commit hash | Pending Phase 0 |
