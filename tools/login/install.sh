#!/bin/bash
# macOS-like boot logo (Plymouth) and login screen (GDM) - run as a REGULAR user; it asks, then uses sudo.
#   bash tools/login/install.sh [--logo FILE.png] [--wallpaper FILE]   list the changes, ask, install
#   bash tools/login/install.sh remove     restore the previous boot splash and login screen
#   bash tools/login/install.sh status     exit 0 if both are installed and up to date
#   bash tools/login/install.sh preview    show the installed boot splash for a few seconds in a window
# Boot: the kit's two-step theme (mbp115.plymouth, black, logo, progress bar). Logo: --logo, else the one installed
# before, else the logo of a hand-installed "mac" theme, else the kit's neutral logo.png.
# Login: Yaru's GDM theme plus gdm.css: a sharp picture like macOS 14+ (--wallpaper, else the one installed before,
# else your desktop picture) and the lock screen's avatar, name and password field; gdm.dconf drops Ubuntu's logo.
# Both themes are switched with update-alternatives, so remove falls back cleanly; the previous choices are saved
# in /var/lib/mbp115/login/. The lock screen's sharp picture comes from the theme step (Blur my Shell).
# Apple's logo and wallpapers are never part of this kit, only copied from this machine.
set -uo pipefail
KIT=$(cd "$(dirname "$0")" && pwd)
THEME_DIR=/usr/share/plymouth/themes/mbp115
THEME=$THEME_DIR/mbp115.plymouth
GDM_RES=/usr/local/share/mbp115/gdm-theme.gresource
GDM_DCONF=/usr/share/gdm/dconf/95-mbp115-login   # compiled into GDM's defaults by /usr/share/gdm/generate-config
PIC=/org/gnome/shell/theme/mbp115-login     # the picture inside the gresource, plus its extension
SPINNER=/usr/share/plymouth/themes/spinner  # two-step needs its password dialog images
B=/var/lib/mbp115/login
MON_SRC=$HOME/.config/monitors.xml   # your display settings; GDM has none and picks 200 % on this screen
MON=$(getent passwd gdm | cut -d: -f6)/.config/monitors.xml
[ "$(id -u)" -ne 0 ] || { echo "Run without sudo (it asks first, then uses sudo itself)"; exit 1; }

LOGO="" PICTURE="" cmd=install
while [ $# -gt 0 ]; do
    case $1 in
        --logo) LOGO=${2:?}; shift ;;
        --wallpaper) PICTURE=${2:?}; shift ;;
        install|remove|status|preview) cmd=$1 ;;
        *) echo "Usage: $0 [install [--logo FILE.png] [--wallpaper FILE]|remove|status|preview]"; exit 2 ;;
    esac
    shift
done

alt() { update-alternatives --query "$1" 2>/dev/null | sed -n "s/^$2: //p"; }   # alt <group> Value|Status
gdm_base() { ls /usr/share/gnome-shell/theme/Yaru/gnome-shell-theme.gresource /usr/share/gnome-shell/gnome-shell-theme.gresource 2>/dev/null | head -1; }
base_sum() { local b; b=$(gdm_base) && [ -n "$b" ] && cat "$b" "$KIT/gdm.css" | sha256sum | cut -d' ' -f1; }
applied() {   # a Yaru update or newer kit files mean: install again
    [ "$(alt default.plymouth Value)" = "$THEME" ] && [ "$(alt gdm-theme.gresource Value)" = "$GDM_RES" ] \
        && cmp -s "$KIT/mbp115.plymouth" "$THEME" && cmp -s "$KIT/gdm.dconf" "$GDM_DCONF" \
        && [ "$(cat "$B/base.sha256" 2>/dev/null)" = "$(base_sum)" ] \
        && { [ ! -s "$MON_SRC" ] || cmp -s "$MON_SRC" "$MON"; }
}
first() { local f; for f; do [ -s "$f" ] && { echo "$f"; return; }; done; }
desktop_picture() {
    local k=picture-uri u
    [ "$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null)" = "'prefer-dark'" ] && k=picture-uri-dark
    u=$(gsettings get org.gnome.desktop.background $k 2>/dev/null | tr -d "'"); u=${u#file://}
    printf '%b' "${u//%/\\x}"
}
old_picture() {   # the picture inside the installed login theme, extracted to $tmp
    local r; r=$(gresource list "$GDM_RES" 2>/dev/null | grep -m1 "^$PIC\.") || return 0
    gresource extract "$GDM_RES" "$r" > "$tmp/old.${r##*.}" && echo "$tmp/old.${r##*.}"
}

case $cmd in
  install)
    [ -z "$LOGO$PICTURE" ] && applied && { echo "Boot logo and login screen are already installed."; exit 0; }
    for f in "$LOGO" "$PICTURE"; do [ -z "$f" ] || [ -s "$f" ] || { echo "Not found: $f"; exit 1; }; done
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    logo=$(first "$LOGO" "$THEME_DIR/watermark.png" /usr/share/plymouth/themes/mac/boot.png "$KIT/logo.png")
    pic=$(first "$PICTURE" "$(old_picture)" "$(desktop_picture)")
    [[ ${logo,,} == *.png ]] || { echo "The boot logo must be a PNG (Plymouth reads nothing else): $logo"; exit 1; }
    case ${pic,,} in *.jpg|*.jpeg|*.png) ;;
        *) echo "No JPEG or PNG picture for the login screen ('$pic'). Pass one: --wallpaper FILE"; exit 1 ;; esac
    base=$(gdm_base); [ -n "$base" ] || { echo "No GNOME Shell theme to build the login screen from."; exit 1; }
    cat <<TXT
This changes the boot splash and the login screen for all users (as root, via sudo):
   boot splash    now $(alt default.plymouth Value)
                  new: black, logo, thin progress bar (kit theme $THEME)
                  logo: $logo
                  rebuilds the initramfs of every installed kernel when the splash changes (a few minutes)
   login screen   now $(alt gdm-theme.gresource Value)
                  new: the same theme with a sharp picture, avatar and field as on the lock screen ($GDM_RES)
                  picture: $([[ $pic == "$tmp"/* ]] && echo "the one installed before" || echo "$pic")
                  no Ubuntu logo under the prompt ($GDM_DCONF)
   lock screen    unchanged here (the theme step makes its picture sharp)
   display scale  the login screen uses your display settings, so it is as big as the lock screen ($MON)
Shows at the next boot and the next login screen. Other files: --logo FILE.png, --wallpaper FILE
Undo: bash tools/login/install.sh remove
TXT
    [ -t 0 ] || { echo "Not asking without a terminal - nothing changed."; exit 3; }
    read -r -p "   Install the boot logo and login screen? [Y/n] " a
    [[ ${a:-y} =~ ^[YyJj] ]] || { echo "Nothing changed."; exit 3; }

    pkgs=(); command -v glib-compile-resources >/dev/null || pkgs+=(libglib2.0-dev-bin)
    [ -e $SPINNER/lock.png ] || pkgs+=(plymouth-theme-spinner)
    [ ${#pkgs[@]} -eq 0 ] || sudo apt-get install -y -qq "${pkgs[@]}" >/dev/null || exit 1

    mkdir "$tmp/ply" && cp "$KIT/mbp115.plymouth" "$tmp/ply/" && cp "$logo" "$tmp/ply/watermark.png" \
        && cp $SPINNER/{lock,entry,bullet,capslock,keyboard,keymap-render}.png "$tmp/ply/" || exit 1
    ext=${pic##*.}; ext=${ext,,}; r=$tmp/res
    {   echo '<gresources><gresource prefix="/">'
        for f in $(gresource list "$base"); do
            mkdir -p "$r${f%/*}" && gresource extract "$base" "$f" > "$r$f" && echo "<file>${f#/}</file>"
        done
        echo "<file>${PIC#/}.$ext</file></gresource></gresources>"
    } > "$tmp/res.xml"
    cp "$pic" "$r$PIC.$ext" || exit 1
    css=$(compgen -G "$r/org/gnome/shell/theme/gdm*.css") || { echo "No gdm.css in $base"; exit 1; }
    for c in $css; do sed "s|@PICTURE@|resource://$PIC.$ext|" "$KIT/gdm.css" >> "$c" || exit 1; done
    glib-compile-resources --sourcedir="$r" --target="$tmp/gdm-theme.gresource" "$tmp/res.xml" || exit 1
    # the initramfs rebuild takes minutes: skip it when the boot splash stays the same
    ply_same=no; [ "$(alt default.plymouth Value)" = "$THEME" ] && diff -rq "$tmp/ply" "$THEME_DIR" >/dev/null && ply_same=yes

    echo "== Installing (sudo)"
    sudo mkdir -p "$B" "$THEME_DIR" "${GDM_RES%/*}" || exit 1
    if [ ! -e "$B/alternatives" ]; then   # only the first install saves: later runs must not overwrite the original choice
        for g in default.plymouth gdm-theme.gresource; do echo "$g $(alt $g Status) $(alt $g Value)"; done \
            | sudo tee "$B/alternatives" >/dev/null || exit 1
    fi
    sudo cp "$tmp"/ply/* "$THEME_DIR/" && sudo install -m644 "$tmp/gdm-theme.gresource" "$GDM_RES" \
        && sudo update-alternatives --quiet --install /usr/share/plymouth/themes/default.plymouth default.plymouth "$THEME" 10 \
        && sudo update-alternatives --quiet --set default.plymouth "$THEME" \
        && sudo update-alternatives --quiet --install /usr/share/gnome-shell/gdm-theme.gresource gdm-theme.gresource "$GDM_RES" 10 \
        && sudo update-alternatives --quiet --set gdm-theme.gresource "$GDM_RES" \
        && sudo install -m644 "$KIT/gdm.dconf" "$GDM_DCONF" && sudo /usr/share/gdm/generate-config || exit 1
    base_sum | sudo tee "$B/base.sha256" >/dev/null
    if [ -s "$MON_SRC" ]; then   # the first copy keeps GDM's own file, if it had one
        [ -e "$B/monitors.saved" ] || { [ ! -e "$MON" ] || sudo cp -a "$MON" "$B/monitors.xml"; sudo touch "$B/monitors.saved"; }
        sudo install -D -o gdm -g gdm -m644 "$MON_SRC" "$MON" || exit 1
    fi
    if [ $ply_same = no ]; then
        echo "== Rebuilding the initramfs for the boot splash (a few minutes)"
        sudo update-initramfs -u -k all || exit 1
    fi
    applied && echo "Done. Preview the boot splash: bash tools/login/install.sh preview" \
        || { echo "Files are installed, but not everything took effect (see above)."; exit 1; }
    ;;
  remove)
    [ -e "$B/alternatives" ] || { echo "No backup ($B) - nothing to restore."; exit 0; }
    echo "Restoring the previous boot splash and login screen (sudo), then rebuilding the initramfs."
    sudo update-alternatives --quiet --remove default.plymouth "$THEME"
    sudo update-alternatives --quiet --remove gdm-theme.gresource "$GDM_RES"
    while read -r g mode value; do   # --remove went back to auto; a manual choice comes back if its file still exists
        [ "$mode" = manual ] && [ -e "$value" ] && sudo update-alternatives --quiet --set "$g" "$value"
    done < "$B/alternatives"
    if [ -e "$B/monitors.xml" ]; then sudo install -o gdm -g gdm -m644 "$B/monitors.xml" "$MON"
    elif [ -e "$B/monitors.saved" ]; then sudo rm -f "$MON"; fi
    sudo rm -rf "$THEME_DIR" "$GDM_RES" "$GDM_DCONF" "$B"
    sudo /usr/share/gdm/generate-config
    sudo update-initramfs -u -k all
    echo "Previous boot splash and login screen restored."
    ;;
  status) applied ;;
  preview)   # plymouthd needs root; with DISPLAY set and plymouth-x11 it draws into a window, not on the screen
    [ -e "$THEME" ] || { echo "Not installed yet."; exit 1; }
    [ -t 0 ] && [ -n "${DISPLAY:-}" ] || { echo "Run it in a terminal of your desktop session."; exit 1; }
    dpkg -s plymouth-x11 >/dev/null 2>&1 || { echo "Needs the X11 preview renderer: sudo apt install plymouth-x11"; exit 1; }
    xhost +si:localuser:root >/dev/null
    sudo env DISPLAY="$DISPLAY" plymouthd --tty="$(tty)" --graphical-boot --no-boot-log --pid-file=/run/mbp115-plymouth-preview.pid \
        --kernel-command-line="splash plymouth.splash=mbp115 plymouth.force-scale=${SCALE:-2}" \
        && sudo plymouth show-splash && sleep 8
    sudo plymouth quit; sudo rm -f /run/mbp115-plymouth-preview.pid
    xhost -si:localuser:root >/dev/null; stty sane 2>/dev/null
    ;;
esac
