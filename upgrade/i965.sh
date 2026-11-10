#!/bin/bash
# Video decoding on the Intel GPU in Chromium-based browsers (Brave, Chrome) and apps: Intel's i965 VA-API driver 2.4.1
# (its last release; Intel's newer iHD driver has no Haswell support) plus the kit patch, installed beside Ubuntu's copy.
#   sudo bash upgrade/i965.sh          build and install; the desktop session uses it after the next log-out
#   bash upgrade/i965.sh status        exit 0 when this build is installed
#   sudo bash upgrade/i965.sh remove
# Chromium exports each video surface before the first decode; i965 only allocates it at the first decode and answered
# "invalid VASurfaceID", so the browser decoded on the CPU instead (2026-11-10: 10-15 points of a core per 720p video).
# Ubuntu's package stays untouched; environment.d puts the patched copy first on libva's search path.
set -euo pipefail
KIT=$(cd "$(dirname "$0")/.." && pwd)
R=${MBP115_ROOT:-}   # tests: build and install below this directory, no apt
V=2.4.1-mbp1         # raise the suffix when the patch changes, so installs rebuild
DIR=/usr/local/lib/mbp115/dri
ENV=/etc/environment.d/60-mbp115-vaapi.conf
if [ "${1:-}" = status ]; then
    [ "$(cat "$R$DIR/i965.version" 2>/dev/null)" = "$V" ] && [ -s "$R$DIR/i965_drv_video.so" ] && [ -f "$R$ENV" ]; exit
fi
[ "$(id -u)" -eq 0 ] || [ -n "$R" ] || { echo "Run with sudo"; exit 1; }
if [ "${1:-}" = remove ]; then
    rm -f "$R$ENV" && rm -rf "$R$DIR"
    echo "   removed; Ubuntu's own driver is used again after the next log-out"
    exit 0
fi

[ -n "$R" ] || apt-get install -y --no-install-recommends git gcc meson ninja-build pkgconf libva-dev libdrm-dev >/dev/null \
    || { echo "WARNING: build tools for the i965 driver not installed, Ubuntu's driver stays in use"; exit 1; }
src=$(mktemp -d)
trap 'rm -rf "$src"' EXIT
# release 2.4.1, pinned
git init -q "$src" && git -C "$src" fetch -q --depth 1 https://github.com/intel/intel-vaapi-driver.git \
    9a1f0c64174f970a26380d4957583c71372fbb7c && git -C "$src" checkout -q FETCH_HEAD
git -C "$src" apply "$KIT/upgrade/i965-export-surface.patch"
# without X11 output (vaPutSurface): browsers and GStreamer use DRM; libx11-dev cannot be installed after a 26.04 upgrade (libx11-6 newer than 26.10's)
meson setup "$src/build" "$src" --buildtype=release -Dwith_x11=no >"$src/log" 2>&1 && ninja -C "$src/build" >>"$src/log" 2>&1 \
    || { tail -15 "$src/log"; echo "WARNING: i965 build failed, Ubuntu's driver stays in use"; exit 1; }
install -Dm644 "$src/build/src/i965_drv_video.so" "$R$DIR/i965_drv_video.so"
echo "$V" > "$R$DIR/i965.version"
mkdir -p "$R${ENV%/*}"
printf '# MacBook Pro kit: patched i965 first (upgrade/i965.sh), then the system drivers\nLIBVA_DRIVERS_PATH=%s:/usr/lib/x86_64-linux-gnu/dri\n' \
    "$DIR" > "$R$ENV"
echo "   i965 $V installed; Brave and Chrome decode video on the GPU after the next log-out"
