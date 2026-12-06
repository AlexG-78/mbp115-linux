#!/bin/bash
# Install mbp115 Desktop: the parts of MacBook Pro Control that need no MacBook, for another computer with GNOME 50
# or 51 (desktop.sh, step desktop). Run as a REGULAR user; no sudo.
#   bash tools/desktop/install.sh            install, then log out and back in once
#   bash tools/desktop/install.sh remove     remove
#   bash tools/desktop/install.sh status     exit 0 when installed as in the kit and switched on
# Installs:
#   ~/.local/share/gnome-shell/extensions/mbp115-desktop@alexg-78   the extension (settings window: General, Changes)
#   ~/.local/bin/mbp115-ui                                          the desktop changes one by one (page Changes)
# Its lib/ and locale/ are MacBook Pro Control's own files: symlinks in the kit, copies once installed.
# Like the panel step: F3/F4 as Mission Control and Launchpad (Apple keyboards), no banners on the lock screen.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
UUID=mbp115-desktop@alexg-78
EXTS=$HOME/.local/share/gnome-shell/extensions
EXTDIR=$EXTS/$UUID
PANEL=$EXTS/mbp115-panel@alexg-78   # MacBook Pro Control: has all of this, the two together would do it twice
UI=$HOME/.local/bin/mbp115-ui
[ "$(id -u)" -ne 0 ] || { echo "Run without sudo (the extension is enabled for your user)"; exit 1; }

ext_enable() {   # $1 enable|disable; also works before GNOME has seen the extension (needs a re-login then)
    gnome-extensions "$1" "$UUID" 2>/dev/null && return 0
    local cur; cur=$(gsettings get org.gnome.shell enabled-extensions)
    if [ "$1" = enable ]; then
        case $cur in *"'$UUID'"*) ;; "@as []"|"[]") gsettings set org.gnome.shell enabled-extensions "['$UUID']" ;;
            *) gsettings set org.gnome.shell enabled-extensions "${cur%]}, '$UUID']" ;; esac
        # GNOME keeps an extension off while disabled-extensions lists it, also when enabled-extensions does
        cur=$(gsettings get org.gnome.shell disabled-extensions)
        case $cur in *"'$UUID'"*) gsettings set org.gnome.shell disabled-extensions "$(echo "$cur" | sed "s/, '$UUID'//;s/'$UUID', //;s/'$UUID'//")" ;; esac
    else
        gsettings set org.gnome.shell enabled-extensions "$(echo "$cur" | sed "s/, '$UUID'//;s/'$UUID', //;s/'$UUID'//")"
    fi
}
ext_on() {   # in enabled-extensions and not in disabled-extensions, which wins
    gsettings get org.gnome.shell enabled-extensions | grep -q "'$UUID'" && ! gsettings get org.gnome.shell disabled-extensions | grep -q "'$UUID'"
}
same() { diff -rq "$here/extension/$UUID" "$EXTDIR" >/dev/null 2>&1; }   # diff follows the kit's symlinks

case ${1:-install} in
  install)
    [ ! -d "$PANEL" ] || { echo "MacBook Pro Control is installed and has all of this already."; exit 1; }
    if ! same; then   # unchanged: no reason to log out
        rm -rf "$EXTDIR"
        mkdir -p "$EXTDIR"
        cp -rL "$here/extension/$UUID/." "$EXTDIR/"
    fi
    if [ "$(gsettings get org.gnome.shell disable-user-extensions)" = true ]; then
        gsettings set org.gnome.shell disable-user-extensions false
        echo "GNOME's switch that turns off all extensions was on: switched it off, so mbp115 Desktop can load."
    fi
    ext_enable enable
    bash "$here/../ui/install.sh"
    "$UI" ensure f3f4 lock-notify || true
    cat <<TXT

Done. Log out once and back in; then:
The Apple menu sits at the left end of the top bar, in place of Activities (the overview: Super or F3).
Log out, restart and power off ask whether to reopen your windows at the next login.
Pull out a disk without ejecting it and a warning says so, like macOS.
The top bar has larger icons and text, F3 and F4 of an Apple keyboard open the overview and all apps,
and notifications no longer turn on the locked screen.
Settings (Apple menu, look of the top bar, every change the kit made, each one switchable): Extensions app, mbp115 Desktop,
or: gnome-extensions prefs $UUID
TXT
    ;;
  remove)
    [ -x "$UI" ] && "$UI" undo f3f4 lock-notify
    ext_enable disable || true
    rm -rf "$EXTDIR"
    [ -d "$HOME/.config/mbp115/theme.backup" ] || bash "$here/../ui/install.sh" remove   # the theme step uses it too
    echo "removed (log out and back in to unload it)"
    ;;
  status)
    same && ext_on \
        && bash "$here/../ui/install.sh" status && "$UI" ok f3f4 lock-notify
    ;;
  *) echo "Usage: $0 [install|remove|status]"; exit 2 ;;
esac
