#!/bin/bash
# Headless test of extension/: locks a headless GNOME Shell and starts one in the kit's GDM mode (GDM_GREETER_TEST, real
# user list from AccountsService). Scratch XDG dirs, nothing on the system changes. Picture of the login screen: test/out/.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); kit=${here%/test}
mkdir -p "$here/out"; rc=0
run() {   # run lock|gdm
    local t; t=$(mktemp -d "${TMPDIR:-/tmp}/lg.XXXX")   # short: the Wayland socket lives in XDG_RUNTIME_DIR (max 108 bytes)
    mkdir -p "$t"/{r,c,k,s,h,d/gnome-shell/modes,d/gnome-shell/extensions}; chmod 700 "$t/r"
    cp -r "$here/check" "$t/d/gnome-shell/extensions/check@t"; cp -r "$kit/extension" "$t/d/gnome-shell/extensions/mbp115-login@alexg-78"
    local mode=user list="['check@t','mbp115-login@alexg-78']"
    if [ "$1" = gdm ]; then
        mode=mbp115-gdm list=
        sed 's/\["/["check@t", "/' "$kit/mbp115-gdm.json" > "$t/d/gnome-shell/modes/mbp115-gdm.json"
    fi
    env $([ "$1" = gdm ] && echo DCONF_PROFILE=gdm GDM_GREETER_TEST=1) XDG_RUNTIME_DIR="$t/r" XDG_CONFIG_HOME="$t/c" XDG_CACHE_HOME="$t/k" XDG_STATE_HOME="$t/s" \
        XDG_DATA_HOME="$t/h" XDG_DATA_DIRS="$t/d:/usr/share" LOGIN_OUT="$here/out" timeout 40 dbus-run-session -- bash -c '
        [ -z "$1" ] || gsettings set org.gnome.shell enabled-extensions "$1"
        gnome-shell --headless --wayland --no-x11 --virtual-monitor 1440x900 --mode="$0" 2>&1 | while IFS= read -r l; do
            echo "$l"; case $l in *"LOGIN-TEST END"*) pkill -P $$ gnome-shell; break ;; esac; done' "$mode" "$list" > "$here/out/$1.log" 2>&1
    sed -n 's/.*LOGIN-TEST \(ok\|FAIL\)/\1/p' "$here/out/$1.log"
    grep -q 'LOGIN-TEST ok' "$here/out/$1.log" && ! grep -qE 'LOGIN-TEST FAIL|JS ERROR.*mbp115-login' "$here/out/$1.log" || { echo "FAIL $1 (see $here/out/$1.log)"; rc=1; }
    rm -rf "$t" 2>/dev/null
}
run lock; run gdm
exit $rc
