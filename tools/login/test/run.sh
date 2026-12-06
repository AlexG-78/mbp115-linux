#!/bin/bash
# Headless test of extension/: locks a headless GNOME Shell and starts one in the kit's GDM mode (GDM_GREETER_TEST, real
# user list from AccountsService). Scratch XDG dirs, nothing on the system changes. Picture of the login screen: test/out/.
# A third shell gets the kit's style sheet for a lock screen with a 72 px avatar and measures the login screen's; it
# reads GDM's settings as install.sh writes them for a session with another font, compiled as GDM compiles its own.
#   bash tools/login/test/run.sh                    the test
#   bash tools/login/test/run.sh look [PICTURE]     only pictures: the login screen as an install here would make it
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); kit=${here%/test}
mkdir -p "$here/out"; rc=0
settings() {   # settings <file>: GDM's defaults with <file> in place of the installed kit file, as a dconf profile
    local d=$here/out/gdm.d; rm -rf "$d"; mkdir -p "$d"
    cp -r /usr/share/gdm/dconf/. "$d/" 2>/dev/null; rm -f "$d/95-mbp115-login"; cp "$1" "$d/95-mbp115-login"
    dconf compile "$here/out/gdm.db" "$d" && printf 'user-db:user\nfile-db:%s\n' "$here/out/gdm.db" > "$here/out/gdm.profile"
}
run() {   # run lock|gdm [name]; LOGIN_CSS, LOGIN_AVATAR, LOGIN_FONT, LOGIN_SHOTS: see check/extension.js; LOGIN_PROFILE: a dconf profile
    local t name=${2:-$1}; t=$(mktemp -d "${TMPDIR:-/tmp}/lg.XXXX")   # short: the Wayland socket lives in XDG_RUNTIME_DIR (max 108 bytes)
    mkdir -p "$t"/{r,c,k,s,h,d/gnome-shell/modes,d/gnome-shell/extensions}; chmod 700 "$t/r"
    cp -r "$here/check" "$t/d/gnome-shell/extensions/check@t"; cp -r "$kit/extension" "$t/d/gnome-shell/extensions/mbp115-login@alexg-78"
    local mode=user list="['check@t','mbp115-login@alexg-78']"
    if [ "$1" = gdm ]; then
        mode=mbp115-gdm list=
        sed 's/\["/["check@t", "/' "$kit/mbp115-gdm.json" > "$t/d/gnome-shell/modes/mbp115-gdm.json"
    fi
    env $([ "$1" = gdm ] && echo "DCONF_PROFILE=${LOGIN_PROFILE:-gdm}" GDM_GREETER_TEST=1) LOGIN_CSS="${LOGIN_CSS:-}" LOGIN_AVATAR="${LOGIN_AVATAR:-}" LOGIN_FONT="${LOGIN_FONT:-}" LOGIN_SHOTS="${LOGIN_SHOTS:-}" XDG_RUNTIME_DIR="$t/r" XDG_CONFIG_HOME="$t/c" XDG_CACHE_HOME="$t/k" XDG_STATE_HOME="$t/s" \
        XDG_DATA_HOME="$t/h" XDG_DATA_DIRS="$t/d:/usr/share" LOGIN_OUT="$here/out" timeout 40 dbus-run-session -- bash -c '
        [ -z "$1" ] || gsettings set org.gnome.shell enabled-extensions "$1"
        gnome-shell --headless --wayland --no-x11 --virtual-monitor 1440x900 --mode="$0" 2>&1 | while IFS= read -r l; do
            echo "$l"; case $l in *"LOGIN-TEST END"*) pkill -P $$ gnome-shell; break ;; esac; done' "$mode" "$list" > "$here/out/$name.log" 2>&1
    sed -n 's/.*LOGIN-TEST \(ok\|FAIL\)/\1/p' "$here/out/$name.log"
    grep -q 'LOGIN-TEST ok' "$here/out/$name.log" && ! grep -qE 'LOGIN-TEST FAIL|JS ERROR.*mbp115-login' "$here/out/$name.log" || { echo "FAIL $name (see $here/out/$name.log)"; rc=1; }
    rm -rf "$t" 2>/dev/null
}
if [ "${1:-}" = look ]; then   # the installed theme, then the kit's style sheet as it would be now on top of it
    bash "$kit/install.sh" css ${2:+--wallpaper "$2"} > "$here/out/look.css" || exit 1
    bash "$kit/install.sh" dconf > "$here/out/look.dconf" && settings "$here/out/look.dconf" || exit 1
    LOGIN_PROFILE=$here/out/gdm.profile LOGIN_CSS=$here/out/look.css LOGIN_SHOTS=look- run gdm look
    echo "Pictures: $here/out/look-list.png and look-login.png"
    exit $rc
fi
run lock; run gdm
printf '.user-widget.vertical .user-icon {\n  icon-size: 72px;\n}\n' > "$here/out/shell-72.css"
MBP115_SHELL_CSS=$here/out/shell-72.css bash "$kit/install.sh" css > "$here/out/avatar-72.css"
s=$(mktemp -d); mkdir -m700 "$s/r"   # a session of its own with another font: what install.sh writes for it
XDG_CONFIG_HOME=$s/c XDG_RUNTIME_DIR=$s/r dbus-run-session -- bash -c 'gsettings set org.gnome.desktop.interface font-name "Monospace 9" && bash "$0" dconf' \
    "$kit/install.sh" > "$here/out/font.dconf" 2>/dev/null; rm -rf "$s"
settings "$here/out/font.dconf" || { echo "FAIL GDM's settings do not compile (see $here/out/font.dconf)"; rc=1; }
LOGIN_PROFILE=$here/out/gdm.profile LOGIN_FONT='Monospace 9' LOGIN_CSS=$here/out/avatar-72.css LOGIN_AVATAR=72 LOGIN_SHOTS=avatar-72- run gdm avatar-72
exit $rc
