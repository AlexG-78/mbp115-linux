#!/bin/bash
# macOS-like boot logo (Plymouth) and login screen (GDM) - run as a REGULAR user; it asks, then uses sudo.
#   bash tools/login/install.sh [--logo FILE.png|theme] [--wallpaper FILE]   list the changes, ask, install
#   bash tools/login/install.sh remove [boot|login]   restore the previous boot splash and/or login screen
#   bash tools/login/install.sh status     exit 0 if both are installed and up to date
#   bash tools/login/install.sh preview    show the installed boot splash for a few seconds in a window
#   bash tools/login/install.sh css [--wallpaper FILE]   print the login screen's style sheet as install adds it (tests)
#   bash tools/login/install.sh dconf      print GDM's settings as install writes them (tests)
#   bash tools/login/install.sh picture [--wallpaper FILE]   print which picture install would take (tests)
#   bash tools/login/install.sh logo [--logo FILE.png|theme]   print which boot logo install would take (tests)
# Boot: the kit's two-step theme (mbp115.plymouth, black, logo, progress bar). Logo: --logo, else the one installed
# before, else the logo of a hand-installed "mac" theme, else your shell theme's own logo, the one the Apple menu
# shows (MacTahoe and WhiteSur draw Apple's there; logo.js makes the white PNG), else the kit's neutral logo.png.
# The kit's logo does not count as installed before: with it in place and a shell theme that has a logo, status says
# "not up to date" and the next install takes the theme's. --logo theme takes the theme's again, after a change of theme.
# Login: Yaru's GDM theme plus gdm.css: a sharp picture like macOS 14+ (--wallpaper, else the one installed before,
# else your desktop picture) and the lock screen's avatar, name and password field; gdm.dconf drops Ubuntu's logo.
# The avatar is as big as on the lock screen: the size your shell theme gives it there (MacTahoe 96 px, Yaru 160 px).
# So is the text: your interface font goes into GDM's settings (the login screen has its own, Ubuntu Sans 11).
# Both themes are switched with update-alternatives, so remove falls back cleanly; the previous choices are saved
# in /var/lib/mbp115/login/. The lock screen's sharp picture comes from the theme step (Blur my Shell).
# greeter.sh + extension/: the user selection is laid out like the lock screen, and the lock screen opens on the
# password field (mbp115-ui lock-prompt).
# Each part can be switched off in MacBook Pro Control's settings (page Changes, mbp115-ui boot-logo/login-screen):
# install and status then leave that part alone.
# Apple's logo and wallpapers are never part of this kit, only copied from this machine.
set -uo pipefail
KIT=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=../answer.sh
. "$KIT/../answer.sh"
THEME_DIR=/usr/share/plymouth/themes/mbp115
THEME=$THEME_DIR/mbp115.plymouth
GDM_RES=/usr/local/share/mbp115/gdm-theme.gresource
GDM_DCONF=/usr/share/gdm/dconf/95-mbp115-login   # compiled into GDM's defaults by /usr/share/gdm/generate-config
PIC=/org/gnome/shell/theme/mbp115-login     # the picture inside the gresource, plus its extension
SPINNER=/usr/share/plymouth/themes/spinner  # two-step needs its password dialog images
LOGO_H=100   # px: how tall a logo from the shell theme is drawn (the kit's own logo.png: 79 px)
R=${MBP115_ROOT:-}   # tests: the installed boot logos are looked up below this directory
WATERMARK=$R$THEME_DIR/watermark.png   # the installed boot logo
MAC_LOGO=$R/usr/share/plymouth/themes/mac/boot.png
B=/var/lib/mbp115/login
MON_SRC=$HOME/.config/monitors.xml   # your display settings; GDM has none and picks 200 % on this screen
MON=$(getent passwd gdm | cut -d: -f6)/.config/monitors.xml
[ "$(id -u)" -ne 0 ] || { echo "Run without sudo (it asks first, then uses sudo itself)"; exit 1; }

LOGO="" PICTURE="" cmd=install part=""
while [ $# -gt 0 ]; do
    case $1 in
        --logo) LOGO=${2:?}; shift ;;
        --wallpaper) PICTURE=${2:?}; shift ;;
        install|remove|status|preview|css|dconf|picture|logo) cmd=$1 ;;
        boot|login) part=$1 ;;
        *) echo "Usage: $0 [install [--logo FILE.png|theme] [--wallpaper FILE]|remove [boot|login]|status|preview]"; exit 2 ;;
    esac
    shift
done

off() { grep -qx "$1 off" "${XDG_CONFIG_HOME:-$HOME/.config}/mbp115/ui-choices" 2>/dev/null; }
boot=yes login=yes lock=yes; off boot-logo && boot=no; off login-screen && login=no; off lock-prompt && lock=no
alt() { update-alternatives --query "$1" 2>/dev/null | sed -n "s/^$2: //p"; }   # alt <group> Value|Status
gdm_base() { ls /usr/share/gnome-shell/theme/Yaru/gnome-shell-theme.gresource /usr/share/gnome-shell/gnome-shell-theme.gresource 2>/dev/null | head -1; }
# The shell theme in use: its name and its style sheet. None while User Themes is off: the lock screen then shows
# the session's own theme. MBP115_SHELL_CSS names another file (tests).
shell_theme() {
    gsettings get org.gnome.shell enabled-extensions 2>/dev/null | grep -q "'user-theme@" || return 0
    dconf read /org/gnome/shell/extensions/user-theme/name 2>/dev/null | tr -d "'"
}
shell_css() {
    local t d; [ -z "${MBP115_SHELL_CSS:-}" ] || { echo "$MBP115_SHELL_CSS"; return; }
    t=$(shell_theme); [ -n "$t" ] || return 0
    for d in "$HOME/.themes" "${XDG_DATA_HOME:-$HOME/.local/share}/themes" /usr/share/themes; do
        [ -s "$d/$t/gnome-shell/gnome-shell.css" ] && { echo "$d/$t/gnome-shell/gnome-shell.css"; return; }
    done
}
# The shell theme's own logo: assets/activities.svg beside its style sheet, where the Apple menu takes its logo
# from (tools/panel/.../lib/applemenu.js). Nothing when the theme has none or the file is no picture.
theme_logo() {
    local c f; c=$(shell_css); [ -n "$c" ] || return 0
    f=${c%/*}/assets/activities.svg
    [ -s "$f" ] && command -v gjs >/dev/null && gjs -m "$KIT/logo.js" --check "$f" 2>/dev/null && echo "$f"
    return 0
}
kit_logo_installed() { cmp -s "$WATERMARK" "$KIT/logo.png"; }
# The boot logo install takes, as "<kind> <file>": file (--logo or the "mac" theme's), kept (installed before),
# theme (<file> is the theme's SVG, still to be drawn), kit, none (--logo theme without a logo in the theme)
boot_logo() {
    local f
    if [ "$LOGO" = theme ]; then f=$(theme_logo); [ -n "$f" ] && echo "theme $f" || echo none; return; fi
    [ -z "$LOGO" ] || { echo "file $LOGO"; return; }
    [ ! -s "$WATERMARK" ] || kit_logo_installed || { echo "kept $WATERMARK"; return; }
    [ ! -s "$MAC_LOGO" ] || { echo "file $MAC_LOGO"; return; }
    f=$(theme_logo); [ -n "$f" ] && echo "theme $f" || echo "kit $KIT/logo.png"
}
# The avatar's size on the lock screen in px: the last icon-size the theme gives ".user-widget.vertical .user-icon"
# (the avatar, not the icon inside it). No theme, no such rule or an odd number: Yaru's 160.
lock_avatar() {
    local css n=""; css=$(shell_css)
    [ -z "$css" ] || n=$(awk '
        /user-widget\.vertical \.user-icon[ \t]*([,{]|$)/ { sel = 1 }
        /\{/ { inb = sel; sel = 0 }
        inb && match($0, /icon-size:[ \t]*[0-9]+px/) { s = substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", s); size = s }
        /\}/ { inb = 0 }
        END { print size }' "$css" 2>/dev/null)
    case $n in ''|*[!0-9]*) n=160 ;; esac
    [ "$n" -ge 48 ] && [ "$n" -le 256 ] || n=160
    echo "$n"
}
css() {   # css <picture url>: gdm.css with the picture and the avatar's sizes filled in; Yaru's are 160, 24, 30, 1.818
    local a m u=${1//\\/\\\\}; a=$(lock_avatar); m=$((1000 + 818 * a / 160))
    u=${u//&/\\&}; u=${u//|/\\|}   # sed's own characters in a file name
    sed -e "s|@PICTURE@|$u|" -e "s|@AVATAR@|$a|" -e "s|@AVATAR_GAP@|$((a * 3 / 20))|" -e "s|@AVATAR_PAD@|$((a * 3 / 16))|" \
        -e "s|@NAME_EM@|$((m / 1000)).$(printf '%03d' $((m % 1000)))|" "$KIT/gdm.css"
}
# GDM's settings: gdm.dconf plus your interface font. The login screen runs as GDM's own user with its own settings,
# so names, the clock and the top bar came out in Ubuntu Sans 11 whatever the lock screen showed. GNOME Shell takes
# its base font from this key there as in your session (measured in a headless shell: with 'Inter 10' the name is
# 19.9 px instead of 21.9 px, the clock 13.3 px instead of 14.7 px). A font only your user has falls back to GDM's
# default typeface in your size. Text scaling goes along where you use it.
gdm_dconf() {
    local f s; cat "$KIT/gdm.dconf"
    f=$(gsettings get org.gnome.desktop.interface font-name 2>/dev/null)
    s=$(gsettings get org.gnome.desktop.interface text-scaling-factor 2>/dev/null)
    [ -n "$f" ] || return 0
    printf '\n# your interface font, so the text is as big as on the lock screen\n[org/gnome/desktop/interface]\nfont-name=%s\n' "$f"
    case $s in ''|1|1.0) ;; *) echo "text-scaling-factor=$s" ;; esac
}
# a Yaru update, newer kit files or another avatar size on the lock screen mean: install again
base_sum() { local b; b=$(gdm_base) && [ -n "$b" ] && { cat "$b" "$KIT/gdm.css"; lock_avatar; } | sha256sum | cut -d' ' -f1; }
# the kit's logo in place while the shell theme has one of its own: install again takes the theme's
boot_ok() {
    [ "$(alt default.plymouth Value)" = "$THEME" ] && cmp -s "$KIT/mbp115.plymouth" "$THEME" \
        && ! { kit_logo_installed && [ -n "$(theme_logo)" ]; }
}
login_ok() {
    [ "$(alt gdm-theme.gresource Value)" = "$GDM_RES" ] && gdm_dconf | cmp -s - "$GDM_DCONF" \
        && [ "$(cat "$B/base.sha256" 2>/dev/null)" = "$(base_sum)" ] \
        && { [ ! -s "$MON_SRC" ] || cmp -s "$MON_SRC" "$MON"; } && bash "$KIT/greeter.sh" mode-ok
}
lock_ok() {
    [ $login$lock = nono ] || bash "$KIT/greeter.sh" ext-ok || return 1
    [ $lock = no ] || bash "$KIT/../ui/mbp115-ui" ok lock-prompt
}
applied() { { [ $boot = no ] || boot_ok; } && { [ $login = no ] || login_ok; } && lock_ok; }
first() { local f; for f; do [ -s "$f" ] && { echo "$f"; return; }; done; }
desktop_picture() {
    local k=picture-uri u
    [ "$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null)" = "'prefer-dark'" ] && k=picture-uri-dark
    u=$(gsettings get org.gnome.desktop.background $k 2>/dev/null | tr -d "'"); u=${u#file://}
    u=$(printf '%b' "${u//%/\\x}")
    case ${u,,} in *.jpg|*.jpeg|*.png|*.webp) echo "$u" ;; esac   # not a slideshow's .xml
}
old_picture() {   # the picture inside the installed login theme, extracted to $tmp
    # awk reads the whole list: grep -m1 left at the first match, gresource then died writing the rest (SIGPIPE), and
    # pipefail took that for "no picture" in one run of ten here. The desktop picture then replaced the chosen one
    local r; r=$(gresource list "$GDM_RES" 2>/dev/null | awk -v p="$PIC." 'index($0, p) == 1 && !r { r = $0 } END { print r }')
    [ -n "$r" ] || return 0
    gresource extract "$GDM_RES" "$r" > "$tmp/old.${r##*.}" && echo "$tmp/old.${r##*.}"
}
picture() {   # --wallpaper, else the one installed before, else your desktop picture, else Ubuntu's
    first "$PICTURE" "$(old_picture)" "$(desktop_picture)" /usr/share/backgrounds/warty-final-ubuntu.png
}

case $cmd in
  install)
    [ $boot$login$lock = nonono ] && { echo "Boot logo, login screen and lock screen are switched off in MacBook Pro Control's settings (page Changes)."; exit 0; }
    [ -z "$LOGO$PICTURE" ] && applied && { echo "Boot logo and login screen are already installed."; exit 0; }
    [ -z "$LOGO" ] || [ "$LOGO" = theme ] || [ -s "$LOGO" ] || { echo "Not found: $LOGO"; exit 1; }
    [ -z "$PICTURE" ] || [ -s "$PICTURE" ] || { echo "Not found: $PICTURE"; exit 1; }
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    read -r kind logo <<<"$(boot_logo)"
    case $kind in
        none) echo "Your shell theme has no logo of its own (assets/activities.svg beside its style sheet). Pass a file: --logo FILE.png"; exit 1 ;;
        kept) logo_text="the one installed before" ;;
        kit) logo_text="the kit's own (your shell theme has none; another: --logo FILE.png)" ;;
        theme)
            if [ $boot = no ] || gjs -m "$KIT/logo.js" "$logo" "$tmp/theme-logo.png" $LOGO_H; then
                logo_text="your shell theme's, the one in the Apple menu ($logo)"; logo=$tmp/theme-logo.png
            else
                logo_text="the kit's own (your shell theme's could not be drawn, see above)"; logo=$KIT/logo.png
            fi ;;
        *) logo_text=$logo ;;
    esac
    pic=$(picture)
    [ $boot = no ] || [[ ${logo,,} == *.png ]] || { echo "The boot logo must be a PNG (Plymouth reads nothing else): $logo"; exit 1; }
    if [ $login = yes ]; then
        case ${pic,,} in *.jpg|*.jpeg|*.png|*.webp) ;;
            *) echo "No JPEG or PNG picture for the login screen ('$pic'). Pass one: --wallpaper FILE"; exit 1 ;; esac
        base=$(gdm_base); [ -n "$base" ] || { echo "No GNOME Shell theme to build the login screen from."; exit 1; }
    fi
    echo "This changes the boot splash and the login screen for all users (as root, via sudo):"
    [ $boot = yes ] && cat <<TXT
   boot splash    now $(alt default.plymouth Value)
                  new: black, logo, thin progress bar (kit theme $THEME)
                  logo: $logo_text
                  rebuilds the initramfs of every installed kernel when the splash changes (a few minutes)
TXT
    [ $login = yes ] && cat <<TXT
   login screen   now $(alt gdm-theme.gresource Value)
                  new: the same theme with a sharp picture, avatar and field as on the lock screen ($GDM_RES)
                  picture: $([[ $pic == "$tmp"/* ]] && echo "the one installed before" || echo "$pic")
                  avatar: $(lock_avatar) px, as on the lock screen$(t=$(shell_theme); [ -z "$(shell_css)" ] || echo " (shell theme ${t:-given})")
                  font: $(gsettings get org.gnome.desktop.interface font-name 2>/dev/null | tr -d "'"), your interface font, so text is as big as on the lock screen
                  no Ubuntu logo under the prompt ($GDM_DCONF)
   display scale  the login screen uses your display settings, so it is as big as the lock screen ($MON)
   user list      laid out like the lock screen, password field after a click (GDM starts in the shell mode mbp115-gdm)
TXT
    [ $boot = no ] && echo "   boot splash    switched off in MacBook Pro Control's settings: unchanged"
    [ $login = no ] && echo "   login screen   switched off in MacBook Pro Control's settings: unchanged"
    [ $lock = yes ] && echo "   lock screen    opens on the password field, also after waking up (after the next login)"
    cat <<TXT
Shows at the next boot and the next login screen. Other files: --logo FILE.png (theme: your shell theme's logo), --wallpaper FILE
Undo: bash tools/login/install.sh remove [boot|login], or switch it off in MacBook Pro Control's settings (Changes)
TXT
    if ! answered; then   # with --answers the user chose it in MacBook Pro Setup
        [ -t 0 ] || { echo "Not asking without a terminal - nothing changed."; exit 3; }
        read -r -p "   Install the boot logo and login screen? [Y/n] " a
        [[ ${a:-y} =~ ^[YyJj] ]] || { echo "Nothing changed."; exit 3; }
    fi

    pkgs=(); [ $login = no ] || command -v glib-compile-resources >/dev/null || pkgs+=(libglib2.0-dev-bin)
    [ $boot = no ] || [ -e $SPINNER/lock.png ] || pkgs+=(plymouth-theme-spinner)
    [ ${#pkgs[@]} -eq 0 ] || sudo apt-get install -y -qq "${pkgs[@]}" >/dev/null || exit 1

    if [ $boot = yes ]; then
        mkdir "$tmp/ply" && cp "$KIT/mbp115.plymouth" "$tmp/ply/" && cp "$logo" "$tmp/ply/watermark.png" \
            && cp $SPINNER/{lock,entry,bullet,capslock,keyboard,keymap-render}.png "$tmp/ply/" || exit 1
    fi
    if [ $login = yes ]; then
        ext=${pic##*.}; ext=${ext,,}; r=$tmp/res
        if [ "$ext" = webp ]; then   # some of Ubuntu's own wallpapers; GNOME Shell's CSS loader wants a JPEG or PNG
            gjs -c "imports.gi.GdkPixbuf.Pixbuf.new_from_file(ARGV[0]).savev(ARGV[1], 'jpeg', ['quality'], ['95'])" "$pic" "$tmp/pic.jpg" || exit 1
            pic=$tmp/pic.jpg ext=jpg
        fi
        {   echo '<gresources><gresource prefix="/">'
            for f in $(gresource list "$base"); do
                mkdir -p "$r${f%/*}" && gresource extract "$base" "$f" > "$r$f" && echo "<file>${f#/}</file>"
            done
            echo "<file>${PIC#/}.$ext</file></gresource></gresources>"
        } > "$tmp/res.xml"
        cp "$pic" "$r$PIC.$ext" || exit 1
        css=$(compgen -G "$r/org/gnome/shell/theme/gdm*.css") || { echo "No gdm.css in $base"; exit 1; }
        for c in $css; do css "resource://$PIC.$ext" >> "$c" || exit 1; done
        glib-compile-resources --sourcedir="$r" --target="$tmp/gdm-theme.gresource" "$tmp/res.xml" || exit 1
        gdm_dconf > "$tmp/gdm.dconf" || exit 1
    fi
    # the initramfs rebuild takes minutes: skip it when the boot splash stays the same
    ply_same=yes
    [ $boot = no ] || { [ "$(alt default.plymouth Value)" = "$THEME" ] && diff -rq "$tmp/ply" "$THEME_DIR" >/dev/null; } || ply_same=no

    echo "== Installing (sudo)"
    sudo mkdir -p "$B" "$THEME_DIR" "${GDM_RES%/*}" || exit 1   # THEME_DIR also when the splash is off: harmless
    if [ ! -e "$B/alternatives" ]; then   # only the first install saves: later runs must not overwrite the original choice
        for g in default.plymouth gdm-theme.gresource; do echo "$g $(alt $g Status) $(alt $g Value)"; done \
            | sudo tee "$B/alternatives" >/dev/null || exit 1
    fi
    if [ $boot = yes ]; then
        sudo cp "$tmp"/ply/* "$THEME_DIR/" \
            && sudo update-alternatives --quiet --install /usr/share/plymouth/themes/default.plymouth default.plymouth "$THEME" 10 \
            && sudo update-alternatives --quiet --set default.plymouth "$THEME" || exit 1
    fi
    if [ $login = yes ]; then
        sudo install -m644 "$tmp/gdm-theme.gresource" "$GDM_RES" \
            && sudo update-alternatives --quiet --install /usr/share/gnome-shell/gdm-theme.gresource gdm-theme.gresource "$GDM_RES" 10 \
            && sudo update-alternatives --quiet --set gdm-theme.gresource "$GDM_RES" \
            && sudo install -m644 "$tmp/gdm.dconf" "$GDM_DCONF" && sudo /usr/share/gdm/generate-config || exit 1
        base_sum | sudo tee "$B/base.sha256" >/dev/null
        if [ -s "$MON_SRC" ]; then   # the first copy keeps GDM's own file, if it had one
            [ -e "$B/monitors.saved" ] || { [ ! -e "$MON" ] || sudo cp -a "$MON" "$B/monitors.xml"; sudo touch "$B/monitors.saved"; }
            sudo install -D -o gdm -g gdm -m644 "$MON_SRC" "$MON" || exit 1
        fi
    fi
    if [ $login = yes ] || [ $lock = yes ]; then sudo bash "$KIT/greeter.sh" ext || exit 1; fi
    if [ $login = yes ]; then sudo bash "$KIT/greeter.sh" mode || exit 1; fi
    if [ $lock = yes ]; then bash "$KIT/../ui/mbp115-ui" apply lock-prompt || exit 1; fi
    if [ $ply_same = no ]; then
        echo "== Rebuilding the initramfs for the boot splash (a few minutes)"
        sudo update-initramfs -u -k all || exit 1
    fi
    applied && echo "Done. Preview the boot splash: bash tools/login/install.sh preview" \
        || { echo "Files are installed, but not everything took effect (see above)."; exit 1; }
    ;;
  remove)   # remove [boot|login]: one part, or both
    [ -e "$B/alternatives" ] || { echo "No backup ($B) - nothing to restore."; exit 0; }
    restore() {   # --remove went back to auto; a manual choice comes back if its file still exists
        local g mode value
        while read -r g mode value; do
            [ "$g" = "$1" ] && [ "$mode" = manual ] && [ -e "$value" ] && sudo update-alternatives --quiet --set "$g" "$value"
        done < "$B/alternatives"; return 0
    }
    if [ "$part" != login ]; then
        echo "Restoring the previous boot splash (sudo), then rebuilding the initramfs."
        sudo update-alternatives --quiet --remove default.plymouth "$THEME"; restore default.plymouth
        sudo rm -rf "$THEME_DIR"
    fi
    if [ "$part" != boot ]; then
        echo "Restoring the previous login screen (sudo)."
        sudo bash "$KIT/greeter.sh" remove-mode
        sudo update-alternatives --quiet --remove gdm-theme.gresource "$GDM_RES"; restore gdm-theme.gresource
        if [ -e "$B/monitors.xml" ]; then sudo install -o gdm -g gdm -m644 "$B/monitors.xml" "$MON"
        elif [ -e "$B/monitors.saved" ]; then sudo rm -f "$MON"; fi
        sudo rm -f "$GDM_RES" "$GDM_DCONF" "$B/base.sha256" "$B/monitors.xml" "$B/monitors.saved"
        sudo /usr/share/gdm/generate-config
    fi
    if [ -z "$part" ]; then   # the extension stays while only one part goes: the lock screen uses it too
        bash "$KIT/../ui/mbp115-ui" undo lock-prompt
        sudo bash "$KIT/greeter.sh" remove-ext
        sudo rm -rf "$B"          # one part: the saved choices stay for the other
    fi
    [ "$part" = login ] || sudo update-initramfs -u -k all
    echo "Restored."
    ;;
  status) applied ;;
  logo) boot_logo ;;
  dconf) gdm_dconf ;;
  picture)
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    pic=$(picture); [[ $pic == "$tmp"/* ]] && echo "the one installed before" || echo "$pic"
    ;;
  css)   # the picture as a file, since nothing is built here
    [ -z "$PICTURE" ] || [ -s "$PICTURE" ] || { echo "Not found: $PICTURE" >&2; exit 1; }
    if [ -n "$PICTURE" ]; then css "file://$(realpath "$PICTURE")"; else css "" | grep -v 'url("")'; fi
    ;;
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
