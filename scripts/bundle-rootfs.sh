#!/bin/sh
# Copies a SHA-256 verified Alpine aarch64 minirootfs into the app bundle as
# root.tar.gz. The archive is downloaded once into Vendor/cache and verified on
# every build, so builds work offline after the first fetch and a tampered or
# truncated cache file can never reach the bundle.
set -eu

: "${ROOTFS_URL:?ROOTFS_URL is required}"
: "${ROOTFS_SHA256:?ROOTFS_SHA256 is required}"
: "${BUILT_PRODUCTS_DIR:?}"
: "${CONTENTS_FOLDER_PATH:?}"
: "${SRCROOT:?}"

cache_dir="$SRCROOT/Vendor/cache"
cached="$cache_dir/$(basename "$ROOTFS_URL")"
output="$BUILT_PRODUCTS_DIR/$CONTENTS_FOLDER_PATH/root.tar.gz"
expected="$(printf '%s' "$ROOTFS_SHA256" | tr 'A-F' 'a-f')"

sha() { shasum -a 256 "$1" | cut -d ' ' -f 1; }

mkdir -p "$cache_dir" "$(dirname "$output")"

if [ ! -f "$cached" ] || [ "$(sha "$cached")" != "$expected" ]; then
    echo "Downloading rootfs https://$ROOTFS_URL"
    tmp="$cached.partial"
    rm -f "$tmp"
    curl --fail --location --retry 2 "https://$ROOTFS_URL" --output "$tmp"
    actual="$(sha "$tmp")"
    if [ "$actual" != "$expected" ]; then
        rm -f "$tmp"
        echo "error: rootfs SHA-256 mismatch (expected $expected, got $actual)" >&2
        exit 1
    fi
    mv -f "$tmp" "$cached"
fi

if [ ! -f "$output" ] || [ "$(sha "$output")" != "$expected" ]; then
    cp -f "$cached" "$output"
fi
echo "Bundled rootfs $expected"
