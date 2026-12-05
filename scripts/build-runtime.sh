#!/bin/bash
# Builds the ios-linuxkit runtime libraries (libish, libish_emu, libfakefs) for
# the current SDK with Meson + Ninja. Always an optimised arm64-only build: the
# guest interpreter is unusably slow without optimisation, and the runtime has
# no x86_64 host backend we ship.
#
# Inputs come from the Xcode build environment (SDKROOT, PLATFORM_NAME, ...).
# Output: $RUNTIME_BUILD_DIR/meson/{libish.a,libish_emu.a,libfakefs.a}
set -euo pipefail

: "${SRCROOT:?}"
: "${PLATFORM_NAME:?}"
: "${RUNTIME_BUILD_DIR:?}"

vendor="$SRCROOT/Vendor/ios-linuxkit"
if [[ ! -f "$vendor/meson.build" ]]; then
    echo "error: Vendor/ios-linuxkit is missing. Run: git submodule update --init --recursive" >&2
    exit 1
fi
for tool in meson ninja; do
    if ! command -v "$tool" >/dev/null 2>&1 && [[ ! -x "/opt/homebrew/bin/$tool" ]]; then
        echo "error: $tool is not installed. Run: brew install meson ninja" >&2
        exit 1
    fi
done
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

# Our fixes to the runtime live in scripts/patches/ios-linuxkit and are applied
# to the submodule's working tree once (skipped when already applied).
for patch in "$SRCROOT/scripts/patches/ios-linuxkit/"*.patch; do
    [[ -e "$patch" ]] || continue
    if git -C "$vendor" apply --reverse --check "$patch" >/dev/null 2>&1; then
        continue
    fi
    if ! git -C "$vendor" apply "$patch"; then
        echo "error: could not apply $(basename "$patch") to Vendor/ios-linuxkit" >&2
        exit 1
    fi
    echo "Applied $(basename "$patch")"
done

export SRCROOT="$vendor"
export MESON_BUILD_DIR="$RUNTIME_BUILD_DIR/meson"
export ARCHS=arm64
export CONFIGURATION=Release
export GUEST_ARCH=arm64
export ISH_LOGGER=nslog
export ISH_LOG=""
export ISH_KERNEL=ish
unset ENABLE_ADDRESS_SANITIZER || true

mkdir -p "$MESON_BUILD_DIR"
"$vendor/app/xcode-meson.sh"
cd "$MESON_BUILD_DIR"
ninja libish.a libish_emu.a libfakefs.a
