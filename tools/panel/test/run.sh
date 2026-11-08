#!/bin/bash
# Headless test for the top-bar menu: a throwaway GNOME Shell 51 on a virtual monitor with its own config
# opens the menu in simple and advanced mode, checks that its width never changes, saves screenshots to out/.
# It borrows this desktop's shell theme, icons and font, so the screenshots look like the real menu.
# Reads the real sysfs of this Mac; changes nothing outside its temporary directories.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
ext=mbp115-panel@alexg-78 test_ext=mbp115-panel-test@alexg-78
out=$here/out
# short paths: the Wayland and ibus sockets live below these dirs and must stay under 108 bytes
tmp=$(mktemp -d "${TMPDIR:-/tmp}/p.XXXX")
trap 'rm -rf "$tmp" 2>/dev/null || true' EXIT
rm -rf "$out"; mkdir -p "$out" "$tmp/d/gnome-shell/extensions" "$tmp/c" "$tmp/k" "$tmp/r"; chmod 700 "$tmp/r"
cp -r "$here/../extension/$ext" "$here/$test_ext" "$tmp/d/gnome-shell/extensions/"
# the headless shell has no input, so the keyboard-light timer would switch off this Mac's real light (UPower)
mkdir -p "$tmp/c/mbp115"; echo kbd_idle=0 > "$tmp/c/mbp115/panel.conf"
# what a confirmed restart left behind: the shell must start this app and put its two windows back
mkdir -p "$tmp/s/mbp115" "$tmp/d/applications"
printf '[Desktop Entry]\nType=Application\nName=Test\nExec=gjs "%s"\n' "$here/reopen-window.js" > "$tmp/d/applications/org.mbp115.TestWindow.desktop"
place='"app":"org.mbp115.TestWindow.desktop","fullscreen":false,"minimized":false'
echo "[{$place,\"workspace\":1,\"x\":200,\"y\":120,\"width\":500,\"height\":400,\"maximized\":false},
      {$place,\"workspace\":0,\"x\":0,\"y\":0,\"width\":300,\"height\":200,\"maximized\":true}]" > "$tmp/s/mbp115/reopen.json"

exts="'$test_ext'"   # the test enables $ext itself, after the startup animation
theme=$(dconf read /org/gnome/shell/extensions/user-theme/name || true)
ut=$(find "$HOME/.local/share/gnome-shell/extensions" -maxdepth 1 -name 'user-theme@*' 2>/dev/null | head -1)
if [ -n "$theme" ] && [ -n "$ut" ]; then
    cp -r "$ut" "$tmp/d/gnome-shell/extensions/"
    exts="$exts, '${ut##*/}'"
fi
[ -d "$HOME/.local/share/icons" ] && ln -s "$HOME/.local/share/icons" "$tmp/d/icons"
look=""
for key in icon-theme font-name accent-color color-scheme; do
    look+="gsettings set org.gnome.desktop.interface $key \"$(gsettings get org.gnome.desktop.interface $key)\"; "
done

export XDG_DATA_HOME=$tmp/d XDG_CONFIG_HOME=$tmp/c XDG_CACHE_HOME=$tmp/k XDG_STATE_HOME=$tmp/s XDG_RUNTIME_DIR=$tmp/r PANEL_TEST_OUT=$out
# Ubuntu 26.10's uutils timeout aborts under a headless shell, so GNU's is preferred
dbus-run-session -- bash -c "
    gsettings set org.gnome.shell enabled-extensions \"[$exts]\"
    gsettings set org.gnome.shell disable-user-extensions false
    gsettings set org.gnome.desktop.screensaver ubuntu-lock-on-suspend false   # the test emits PrepareForSleep; a real lock would disable the menu
    gsettings set org.gnome.shell welcome-dialog-last-shown-version '999'
    $look
    ${theme:+dconf write /org/gnome/shell/extensions/user-theme/name \"$theme\"}
    $(command -v gnutimeout || echo timeout) 90 gnome-shell --headless --wayland --no-x11 --virtual-monitor 1440x900
" >"$out/shell.log" 2>&1 || true
bad='JS ERROR|JS WARNING|\(gnome-shell:[0-9]+\): [A-Za-z -]*CRITICAL|mbp115-panel.*(error|warning)'
grep -E "PANEL-TEST|$bad" "$out/shell.log" || true
if grep -qE "$bad" "$out/shell.log" || ! grep -q 'PANEL-TEST PASS' "$out/shell.log"; then
    echo "FAILED, full log: $out/shell.log"; exit 1
fi
echo "PASSED, screenshots in $out"
