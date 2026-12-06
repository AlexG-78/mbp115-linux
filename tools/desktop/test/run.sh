#!/bin/bash
# Headless test for mbp115 Desktop: a throwaway GNOME Shell (50 or 51) on a virtual monitor with its own home,
# config and session bus. Checks the reopen check box and the restore at login, the eject warning, the top bar's
# size, the Apple menu, the pinch and the colour of Global Menu's popup beside Blur my Shell (stand-ins for both),
# opens the three settings pages (screenshots to out/), and switches a change on the page Changes with the kit's
# mbp115-ui, installed below the throwaway home. Borrows this desktop's shell theme, icons and font; changes
# nothing outside its temporary directories.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
kit=$(cd "$here/../../.." && pwd)
ext=mbp115-desktop@alexg-78 test_ext=mbp115-desktop-test@alexg-78
out=$here/out
# short paths: the Wayland and ibus sockets live below these dirs and must stay under 108 bytes
tmp=$(mktemp -d "${TMPDIR:-/tmp}/d.XXXX")
trap 'rm -rf "$tmp" 2>/dev/null || true' EXIT
rm -rf "$out"; mkdir -p "$out" "$tmp/h" "$tmp/d/gnome-shell/extensions" "$tmp/c" "$tmp/k" "$tmp/r"; chmod 700 "$tmp/r"
# as the step installs it: the kit's symlinks become copies
cp -rL "$here/../extension/$ext" "$here/$test_ext" "$tmp/d/gnome-shell/extensions/"
HOME=$tmp/h bash "$kit/tools/ui/install.sh"   # ~/.local/bin/mbp115-ui for the page Changes
# what a confirmed restart left behind: the shell must start this app and put its two windows back
mkdir -p "$tmp/s/mbp115" "$tmp/d/applications"
printf '[Desktop Entry]\nType=Application\nName=Test\nExec=gjs "%s"\n' "$kit/tools/panel/test/reopen-window.js" > "$tmp/d/applications/org.mbp115.TestWindow.desktop"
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
# read-only through XDG_DATA_HOME: mbp115-ui writes below ~/.themes, which stays empty in the throwaway home
[ -d "$HOME/.themes" ] && ln -s "$HOME/.themes" "$tmp/d/themes"
for d in icons fonts; do [ -d "$HOME/.local/share/$d" ] && ln -s "$HOME/.local/share/$d" "$tmp/d/$d"; done
look=""
for key in icon-theme font-name accent-color color-scheme; do
    look+="gsettings set org.gnome.desktop.interface $key \"$(gsettings get org.gnome.desktop.interface $key)\"; "
done

export HOME=$tmp/h XDG_DATA_HOME=$tmp/d XDG_CONFIG_HOME=$tmp/c XDG_CACHE_HOME=$tmp/k XDG_STATE_HOME=$tmp/s XDG_RUNTIME_DIR=$tmp/r
export DESKTOP_TEST_OUT=$out DESKTOP_TEST_DIR=$here
# Ubuntu 26.10's uutils timeout aborts under a headless shell, so GNU's is preferred
dbus-run-session -- bash -c "
    gsettings set org.gnome.shell enabled-extensions \"[$exts]\"
    gsettings set org.gnome.shell disable-user-extensions false
    gsettings set org.gnome.desktop.screensaver ubuntu-lock-on-suspend false   # the test emits PrepareForSleep; a real lock would disable it
    gsettings set org.gnome.shell welcome-dialog-last-shown-version '999'
    $look
    ${theme:+dconf write /org/gnome/shell/extensions/user-theme/name \"$theme\"}
    $(command -v gnutimeout || echo timeout) 150 gnome-shell --headless --wayland --no-x11 --virtual-monitor 1440x900
" >"$out/shell.log" 2>&1 || true
# also the settings window's process (org.gnome.Shell.Extensions) and changes-page.js; up to the result only:
# what follows is the shutdown, where a settings process still running loses its bus
bad='JS ERROR|JS WARNING|\((gnome-shell|org\.gnome\.Shell\.Extensions|gjs):[0-9]+\): [A-Za-z -]*CRITICAL|mbp115-(panel|desktop).*(error|warning)|mbp115: '
run=$(sed -E '/DESKTOP-TEST (PASS|FAIL)/q' "$out/shell.log")
grep -E "DESKTOP-TEST|$bad" <<<"$run" || true
if grep -qE "$bad" <<<"$run" || ! grep -q 'DESKTOP-TEST PASS' <<<"$run"; then
    echo "FAILED, full log: $out/shell.log"; exit 1
fi
echo "PASSED, screenshots in $out"
