#!/bin/bash
# Install the MacBook top-bar menu - run as a REGULAR user (asks for sudo itself).
#   bash tools/panel/install.sh            install, then log out and back in once
#   bash tools/panel/install.sh remove     remove
# Installs:
#   ~/.local/share/gnome-shell/extensions/mbp115-panel@alexg-78   the menu ("MacBook Pro Control", with a preferences window)
#   /usr/local/libexec/mbp115/mbp115-ctl                       the few root actions (Radeon, Fn keys, fan profile)
#   /usr/local/libexec/mbp115/mbp115-bootgpu                   firmware GPU switch (asks for the admin password)
#   /usr/local/share/polkit-1/actions/io.github.alexg78.mbp115.policy   mbp115-ctl without a password for the active local user
#   /etc/systemd/system/mbp115-fnmode.service                  applies the chosen Fn key mode at boot
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
UUID=mbp115-panel@alexg-78
EXTDIR=$HOME/.local/share/gnome-shell/extensions/$UUID
OLDDIR=/usr/share/gnome-shell/extensions/$UUID     # before 2026-11: system-wide, hidden in Extension Manager's own list
POLICY=io.github.alexg78.mbp115.policy
PK=/usr/local/share/polkit-1/actions                # polkit reads it too; /usr/share belongs to the packages (FHS)
OLDPK=/usr/share/polkit-1/actions                   # before 2026-11-07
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

case ${1:-install} in
  install)
    sudo -v
    sudo rm -rf "$OLDDIR"
    if ! diff -rq "$here/extension/$UUID" "$EXTDIR" >/dev/null 2>&1; then   # unchanged: no reason to log out (setup.sh looks at the file's time)
        rm -rf "$EXTDIR"
        mkdir -p "$EXTDIR"
        cp -r "$here/extension/$UUID/." "$EXTDIR/"
    fi
    sudo install -Dm755 "$here/mbp115-ctl" /usr/local/libexec/mbp115/mbp115-ctl
    sudo install -Dm755 "$here/mbp115-bootgpu" /usr/local/libexec/mbp115/mbp115-bootgpu
    sudo install -Dm644 "$here/$POLICY" "$PK/$POLICY"
    if [ -e "$OLDPK/$POLICY" ]; then   # an older kit's copy: drop it once polkit knows the actions from the new place
        sudo rm -f "$OLDPK/$POLICY"
        for _ in 1 2 3 4 5 6 7 8 9 10; do pkaction --action-id io.github.alexg78.mbp115.ctl >/dev/null 2>&1 && break; sleep 1; done
        pkaction --action-id io.github.alexg78.mbp115.ctl >/dev/null 2>&1 || {
            sudo install -Dm644 "$here/$POLICY" "$OLDPK/$POLICY"
            echo "polkit does not watch $PK yet: kept the old copy in $OLDPK; the next run after a restart moves it."; }
    fi
    sudo install -Dm644 "$here/mbp115-fnmode.service" /etc/systemd/system/mbp115-fnmode.service
    sudo systemctl daemon-reload
    grep -qs '^FNMODE=' /etc/mbp115/mbp115.conf && sudo systemctl enable mbp115-fnmode.service >/dev/null 2>&1
    if [ "$(gsettings get org.gnome.shell disable-user-extensions)" = true ]; then
        gsettings set org.gnome.shell disable-user-extensions false
        echo "GNOME's switch that turns off all extensions was on: switched it off, so the menu can show."
    fi
    ext_enable enable
    # mbp115 Desktop (desktop.sh, other computers) is a part of this menu: both would do it twice
    [ ! -d "$HOME/.local/share/gnome-shell/extensions/mbp115-desktop@alexg-78" ] || bash "$here/../desktop/install.sh" remove
    # F3/F4 as Mission Control and Launchpad, no banners on the lock screen: single changes (tools/ui/mbp115-ui),
    # each can be switched off in the settings window (page Changes); one switched off there stays off here
    bash "$here/../ui/install.sh"
    "$HOME/.local/bin/mbp115-ui" ensure f3f4 lock-notify || true
    cat <<TXT

Done. Log out once and back in: a laptop icon appears in the top bar.
F3 (Mission Control) opens the overview, F4 (Launchpad) all apps - with "F1-F12 first": Fn + F3 / Fn + F4.
Radeon on/off and the Fn key mode work without a password for the user at the machine (polkit).
Notifications no longer turn on the locked screen; they wait in the notification list until you unlock.
Every change the kit made to your desktop can be switched off one by one: Settings… in the menu, page Changes.
TXT
    ;;
  remove)
    [ -x "$HOME/.local/bin/mbp115-ui" ] && "$HOME/.local/bin/mbp115-ui" undo f3f4 lock-notify
    ext_enable disable || true
    sudo systemctl disable mbp115-fnmode.service >/dev/null 2>&1 || true
    rm -rf "$EXTDIR"; sudo rm -rf "$OLDDIR"
    [ -d "$HOME/.config/mbp115/theme.backup" ] || bash "$here/../ui/install.sh" remove   # the last of the two steps that use it
    if [ -e /etc/mbpfan.conf.mbp115-orig ]; then   # the fan profile chosen in the menu
        sudo mv /etc/mbpfan.conf.mbp115-orig /etc/mbpfan.conf
        sudo sed -i '/^FAN_PROFILE=/d' /etc/mbp115/mbp115.conf
        sudo systemctl restart mbpfan 2>/dev/null || true
    fi
    sudo rm -f /usr/local/libexec/mbp115/mbp115-ctl /usr/local/libexec/mbp115/mbp115-bootgpu \
               "$PK/$POLICY" "$OLDPK/$POLICY" \
               /etc/systemd/system/mbp115-fnmode.service
    sudo systemctl daemon-reload
    echo "removed (log out and back in to drop the icon)"
    ;;
  *) echo "Usage: $0 [install|remove]"; exit 2 ;;
esac
