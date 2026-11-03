#!/bin/bash
# Install the MacBook top-bar menu - run as a REGULAR user (asks for sudo itself).
#   bash tools/panel/install.sh            install, then log out and back in once
#   bash tools/panel/install.sh remove     remove
# Installs:
#   ~/.local/share/gnome-shell/extensions/mbp115-panel@alexg-78   the menu ("MacBook Pro Control", with a preferences window)
#   /usr/local/libexec/mbp115/mbp115-ctl                       the few root actions (Radeon, Fn keys, fan profile)
#   /usr/local/libexec/mbp115/mbp115-bootgpu                   firmware GPU switch (asks for the admin password)
#   /usr/share/polkit-1/actions/io.github.alexg78.mbp115.policy   mbp115-ctl without a password for the active local user
#   /etc/systemd/system/mbp115-fnmode.service                  applies the chosen Fn key mode at boot
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
UUID=mbp115-panel@alexg-78
EXTDIR=$HOME/.local/share/gnome-shell/extensions/$UUID
OLDDIR=/usr/share/gnome-shell/extensions/$UUID     # before 2026-11: system-wide, hidden in Extension Manager's own list
[ "$(id -u)" -ne 0 ] || { echo "Run without sudo (the extension is enabled for your user)"; exit 1; }

ext_enable() {   # $1 enable|disable; also works before GNOME has seen the extension (needs a re-login then)
    gnome-extensions "$1" "$UUID" 2>/dev/null && return 0
    local cur; cur=$(gsettings get org.gnome.shell enabled-extensions)
    if [ "$1" = enable ]; then
        case $cur in *"'$UUID'"*) ;; "@as []"|"[]") gsettings set org.gnome.shell enabled-extensions "['$UUID']" ;;
            *) gsettings set org.gnome.shell enabled-extensions "${cur%]}, '$UUID']" ;; esac
    else
        gsettings set org.gnome.shell enabled-extensions "$(echo "$cur" | sed "s/, '$UUID'//;s/'$UUID', //;s/'$UUID'//")"
    fi
}

case ${1:-install} in
  install)
    sudo -v
    sudo rm -rf "$OLDDIR"
    rm -rf "$EXTDIR"
    mkdir -p "$EXTDIR"
    cp -r "$here/extension/$UUID/." "$EXTDIR/"
    sudo install -Dm755 "$here/mbp115-ctl" /usr/local/libexec/mbp115/mbp115-ctl
    sudo install -Dm755 "$here/mbp115-bootgpu" /usr/local/libexec/mbp115/mbp115-bootgpu
    sudo install -Dm644 "$here/io.github.alexg78.mbp115.policy" /usr/share/polkit-1/actions/io.github.alexg78.mbp115.policy
    sudo install -Dm644 "$here/mbp115-fnmode.service" /etc/systemd/system/mbp115-fnmode.service
    sudo systemctl daemon-reload
    grep -qs '^FNMODE=' /etc/mbp115/mbp115.conf && sudo systemctl enable mbp115-fnmode.service >/dev/null 2>&1
    gsettings set org.gnome.shell disable-user-extensions false
    ext_enable enable
    # Mission Control key (F3, XF86LaunchA) -> overview, Launchpad key (F4, XF86LaunchB) -> all apps,
    # unless Spotlight Search (tools/spotlight) is enabled: it opens its own app view on F4
    pairs="toggle-overview:XF86LaunchA"
    gsettings get org.gnome.shell enabled-extensions | grep -q "'mbp115-spotlight@alexg-78'" \
        || pairs="$pairs toggle-application-view:XF86LaunchB"
    for kv in $pairs; do
        key=${kv%%:*}; sym=${kv#*:}; cur=$(gsettings get org.gnome.shell.keybindings "$key")
        case $cur in *"'$sym'"*) ;;
            "@as []"|"[]") gsettings set org.gnome.shell.keybindings "$key" "['$sym']" ;;
            *) gsettings set org.gnome.shell.keybindings "$key" "${cur%]}, '$sym']" ;;
        esac
    done
    # GNOME 51 turns the display back on for every notification while locked (unlockDialog.js
    # _wakeUpScreenForSource); it plays no sound there anyway. Hidden there, they wait in the list until unlock.
    gsettings set org.gnome.desktop.notifications show-in-lock-screen false
    cat <<TXT

Done. Log out once and back in: a laptop icon appears in the top bar.
F3 (Mission Control) opens the overview, F4 (Launchpad) all apps - with "F1-F12 first": Fn + F3 / Fn + F4.
Radeon on/off and the Fn key mode work without a password for the user at the machine (polkit).
Notifications no longer turn on the locked screen; they wait in the notification list until you unlock.
TXT
    ;;
  remove)
    ext_enable disable || true
    sudo systemctl disable mbp115-fnmode.service >/dev/null 2>&1 || true
    rm -rf "$EXTDIR"; sudo rm -rf "$OLDDIR"
    sudo rm -f /usr/local/libexec/mbp115/mbp115-ctl /usr/local/libexec/mbp115/mbp115-bootgpu \
               /usr/share/polkit-1/actions/io.github.alexg78.mbp115.policy \
               /etc/systemd/system/mbp115-fnmode.service
    sudo systemctl daemon-reload
    for kv in toggle-overview:XF86LaunchA toggle-application-view:XF86LaunchB; do    # the F3/F4 bindings from install
        key=${kv%%:*}; sym=${kv#*:}; cur=$(gsettings get org.gnome.shell.keybindings "$key")
        gsettings set org.gnome.shell.keybindings "$key" "$(echo "$cur" | sed "s/, '$sym'//; s/'$sym', //; s/'$sym'//; s/^@as //")"
    done
    gsettings reset org.gnome.desktop.notifications show-in-lock-screen
    echo "removed (log out and back in to drop the icon)"
    ;;
  *) echo "Usage: $0 [install|remove]"; exit 2 ;;
esac
