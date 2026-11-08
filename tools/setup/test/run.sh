#!/bin/bash
# Headless test of MacBook Pro Setup: runs the app against test/fake-kit in a headless GNOME Shell (Wayland) with
# scratch XDG dirs (the real ~/.config/mbp115 and ~/.local/state/mbp115 stay untouched) and saves one PNG per
# page/state in test/out/ (log in out/log.txt). Exit code 0 = every check passed.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=$here/out
mkdir -p "$out" && rm -f "$out"/*.png "$out"/log.txt
tmp=$(mktemp -d "${TMPDIR:-/tmp}/su.XXXX")   # short: the Wayland socket lives in XDG_RUNTIME_DIR (max 108 bytes)
trap 'sleep 1; rm -rf "$tmp" 2>/dev/null' EXIT
mkdir -p "$tmp"/r "$tmp"/c "$tmp"/s "$tmp"/d "$tmp"/k && chmod 700 "$tmp"/r
export XDG_RUNTIME_DIR=$tmp/r XDG_CONFIG_HOME=$tmp/c XDG_STATE_HOME=$tmp/s XDG_DATA_HOME=$tmp/d XDG_CACHE_HOME=$tmp/k
export GDK_BACKEND=wayland GTK_A11Y=none GDK_DEBUG=no-portals GIO_USE_VFS=local
export MBP115_SETUP_KIT=$here/fake-kit MBP115_SETUP_TERMINAL=none FAKE=fresh
dbus-run-session -- bash -c '
    gnome-shell --headless --wayland --no-x11 --virtual-monitor 1440x900 > "$0/shell.log" 2>&1 &
    shell=$!
    for _ in $(seq 100); do sock=$(ls "$XDG_RUNTIME_DIR" | grep -m1 "^wayland-[0-9]*$") && break; sleep 0.2; done
    [ -n "$sock" ] || { echo "FAIL no headless GNOME Shell (see shell.log)"; kill $shell; exit 1; }
    WAYLAND_DISPLAY=$sock gjs -m "$1/shots.js" "$2"
    rc=$?
    kill $shell
    exit $rc' "$tmp" "$here" "$out" > "$out/log.txt" 2>&1
rc=$?
grep -E '^(ok|FAIL|all ok|[0-9]+ failed)|JS ERROR|CRITICAL|Gjs-WARNING|TypeError|ReferenceError' "$out/log.txt"
exit $rc
