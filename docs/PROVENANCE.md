# Provenance

Everything the app ships or downloads, with how it is verified.

| Artifact | Version | Source | Verification |
|---|---|---|---|
| Linux runtime | ios-linuxkit 2.6.1 (build 828), commit `d23ae89c` | github.com/rcarmo/ios-linuxkit (git submodule) | pinned commit |
| libarchive | submodule commit `fc6563f5` | github.com/libarchive/libarchive via ios-linuxkit | pinned commit |
| Alpine minirootfs (bundled as `root.tar.gz`) | 3.24.2 aarch64 | dl-cdn.alpinelinux.org/alpine/v3.24/releases/aarch64/alpine-minirootfs-3.24.2-aarch64.tar.gz | SHA-256 `9bf70a7f18ea44094cbb5f70c58f9af129c8214745743db0e68e5502cc2ce773`, checked on every build by `scripts/bundle-rootfs.sh` |
| SwiftTerm | 1.99.5 | github.com/migueldeicaza/SwiftTerm (SwiftPM, exact version) | Package.resolved |
| JetBrains Mono Nerd Font Mono | as vendored by ios-linuxkit | ryanoasis/nerd-fonts | copied from the pinned submodule |

Downloaded at the user's request by recipes (not bundled):

| Recipe | Source | Verification |
|---|---|---|
| Claude Code | apk repo `https://downloads.claude.ai/claude-code/apk/stable`, key `https://downloads.claude.ai/keys/claude-code.rsa.pub` | key SHA-256 `395759c1f7449ef4cdef305a42e820f3c766d6090d142634ebdb049f113168b6` (from the official setup guide) checked before the repo is added; packages then verified by apk signatures |
| Alpine packages | Alpine mirrors in /etc/apk/repositories | apk signatures (Alpine keys in the minirootfs) |
| Codex, pnpm, Vite starter, FastAPI | npm / PyPI | registry TLS + lockfiles; not pinned by Pocketbox |
