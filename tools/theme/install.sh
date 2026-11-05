#!/bin/bash
# macOS look for GNOME 51 - run as a REGULAR user (sudo only for the build tools and the Inter font).
#   bash tools/theme/install.sh            list the changes, ask, install
#   bash tools/theme/install.sh remove     restore the previous look, delete what install added
#   bash tools/theme/install.sh status     exit 0 if the theme is installed and active
# Installs, user level, from pinned upstream commits (nothing is bundled in this kit):
#   MacTahoe GTK 3 / libadwaita / shell theme  (vinceliuice, MIT)     ~/.themes, ~/.config/gtk-4.0
#   MacTahoe icons and cursors                 (vinceliuice, GPL-3.0) ~/.local/share/icons
#   elementary sound theme                     (elementary, Unlicense etc.) ~/.local/share/sounds/elementary
#   User Themes extension if missing; optional, each asked separately: Inter font, Magic Lamp, Blur my Shell
# The light or dark variant follows the GNOME style, also when it changes later (user service mbp115-appearance).
# Slim title bars (compact-gtk.css) and compact Quick Settings (compact-shell.css) go as a marked block at the end of
#   the GTK 3/4 user stylesheets and MacTahoe's gnome-shell.css; remove takes them out again.
# Also like macOS: window buttons on the left, Ubuntu Dock at the bottom, banners top right (Notification Configurator).
# Previous settings and ~/.config/gtk-4.0 are saved in ~/.config/mbp115/theme.backup/ on the first install.
set -uo pipefail
GTK_REPO=https://github.com/vinceliuice/MacTahoe-gtk-theme   GTK_REV=1e45e19f510edb8cde18fa84d6cd5319f60b086b   # 2026-09-28
ICON_REPO=https://github.com/vinceliuice/MacTahoe-icon-theme ICON_REV=839848b9a8a38a92a6936e30c4abe35cc6f2546d  # tag 2026-09-10
SOUND_REPO=https://github.com/elementary/sound-theme         SOUND_REV=88cb3a325995fcd5fe123f189062e3efb69972ca  # tag 1.1.0
UT=user-theme@gnome-shell-extensions.gcampax.github.com
LAMP=compiz-alike-magic-lamp-effect@hermes83.github.com
BLUR='blur-my-shell@aunetx'
BLUR_PATH=/org/gnome/shell/extensions/blur-my-shell/
LAMP_PATH=/org/gnome/shell/extensions/ncom/github/hermes83/compiz-alike-magic-lamp-effect/   # "ncom" is upstream's
DOCK=org.gnome.shell.extensions.dash-to-dock DOCK_PATH=/org/gnome/shell/extensions/dash-to-dock/   # Ubuntu Dock
NOTIF=notification-configurator@exposedcat NC=org.gnome.shell.extensions.notification-configurator
NOTIF_PATH=/org/gnome/shell/extensions/notification-configurator/
# top right, gone after 5 s also when you were idle; its rate limit would drop a second banner of an app, its colours
# would paint over MacTahoe
NC_GLOBAL='{"display":{"notificationPosition":"right","verticalPosition":"top"},"timeout":{"enabled":true,"notificationTimeout":5000,"ignoreIdle":true},"rateLimiting":{"enabled":false},"colors":{"enabled":false}}'
BUTTONS="'close,minimize,maximize:'"
MIXBUG='(color-mix\(in srgb, [a-z]+ [0-9.]+%) #'   # MacTahoe's GTK 4 css misses a comma here (upstream issue #151)
B=$HOME/.config/mbp115/theme.backup
IF=org.gnome.desktop.interface
[ "$(id -u)" -ne 0 ] || { echo "Run without sudo (the theme is installed for your user)"; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
FOLLOW=$HOME/.local/bin/mbp115-appearance FOLLOW_UNIT=$HOME/.config/systemd/user/mbp115-appearance.service

dark() { [ "$(gsettings get $IF color-scheme)" = "'prefer-dark'" ]; }
V=$(dark && echo Dark || echo Light)
ICONS=$(dark && echo MacTahoe-dark || echo MacTahoe)
targets() {   # every path install may create; remove deletes only those that did not exist before
    compgen -G "$HOME/.themes/MacTahoe-*"; compgen -G "$HOME/.local/share/icons/MacTahoe*"
    local p; for p in "$HOME/.local/share/sounds/elementary" "$HOME/.local/bin/gnome-theme-switcher" \
        "$HOME/.local/share/applications/org.gnome.GTK4ThemeSwitcher.desktop"; do [ -e "$p" ] && echo "$p"; done
}
ut_dir() { gnome-extensions info "$UT" 2>/dev/null | sed -n 's/^ *Path: //p'; }
ut() {   # ut get | ut set <name>: User Themes setting (its schema lives in the extension directory)
    local d; d=$(ut_dir); [ -n "$d" ] || return 1
    gsettings --schemadir "$d/schemas" "$1" org.gnome.shell.extensions.user-theme name ${2:+"$2"} 2>/dev/null
}
yes_no() { local a; read -r -p "   $1 [Y/n] " a; [[ ${a:-y} =~ ^[YyJj] ]]; }
fetch() {   # fetch <dir> <repo> <commit>: exactly that commit, shallow
    git init -q "$1" && git -C "$1" fetch -q --depth 1 "$2" "$3" && git -C "$1" checkout -q FETCH_HEAD
}
ext() {   # ext <uuid>: enable, installing from extensions.gnome.org first if needed (GNOME asks itself)
    if gnome-extensions info "$1" >/dev/null 2>&1; then
        gnome-extensions info "$1" | grep -qiE '(State|Zustand): *(ACTIVE|ENABLED|AKTIV)' && return 0
        gnome-extensions enable "$1" && echo "enabled $1" >> "$B/changes"; return
    fi
    local r; r=$(gdbus call --session --dest org.gnome.Shell.Extensions --object-path /org/gnome/Shell/Extensions \
        --method org.gnome.Shell.Extensions.InstallRemoteExtension "$1" 2>&1)
    # the reply often gets lost ("Remote peer disconnected") although the install worked: check instead
    gnome-extensions info "$1" >/dev/null 2>&1 || { echo "   $1 not installed ($r)"; return 1; }
    echo "installed $1" >> "$B/changes"
}
ext_set() {   # ext_set <uuid> <schema> <key> <value>: an extension's own setting (schema in its directory)
    local d; d=$(gnome-extensions info "$1" 2>/dev/null | sed -n 's/^ *Path: //p'); [ -n "$d" ] || return 1
    gsettings --schemadir "$d/schemas" set "$2" "$3" "$4"
}
ext_get() {   # ext_get <uuid> <schema> <key>
    local d; d=$(gnome-extensions info "$1" 2>/dev/null | sed -n 's/^ *Path: //p'); [ -n "$d" ] || return 1
    gsettings --schemadir "$d/schemas" get "$2" "$3"
}
preset() {   # preset <dconf path> <backup name>: keep the user's values once, before the kit changes them
    [ -e "$B/$2.dconf" ] || dconf dump "$1" > "$B/$2.dconf"
}
keep() {   # keep <schema> <key>: the user's value, saved once; remove sets it back
    grep -q "^$1 $2 " "$B/settings" 2>/dev/null || echo "$1 $2 $(gsettings get "$1" "$2")" >> "$B/settings"
}
compact_files() {   # kit stylesheet and the file it is appended to (MacTahoe owns the shell and GTK 4 ones)
    echo "$here/compact-gtk.css $HOME/.config/gtk-3.0/gtk.css"
    echo "$here/compact-gtk.css $(readlink -f "$HOME/.config/gtk-4.0/gtk.css")"
    local v; for v in Light Dark; do echo "$here/compact-shell.css $HOME/.themes/MacTahoe-$v/gnome-shell/gnome-shell.css"; done
}
BLOCK='\|^/\* mbp115-compact begin|,\|^/\* mbp115-compact end|'
compact() {   # compact add|del|ok: slim title bars and compact Quick Settings, a marked block at the end of each file
    local css f
    while read -r css f; do
        case $1 in
            ok)  [ "$(sed -n "${BLOCK}p" "$f" 2>/dev/null | sed '1d;$d')" = "$(cat "$css")" ] || return 1 ;;
            del) [ -f "$f" ] || continue; sed -i "${BLOCK}d" "$f"; [ -n "$(tr -d '[:space:]' < "$f")" ] || rm -f "$f" ;;
            add) [ -f "$f" ] && sed -i "${BLOCK}d" "$f"; mkdir -p "${f%/*}"
                 [ -s "$f" ] && [ -n "$(tail -c1 "$f")" ] && echo >> "$f"   # the marker must start a line
                 printf '/* mbp115-compact begin */\n%s\n/* mbp115-compact end */\n' "$(cat "$css")" >> "$f" ;;
        esac
    done < <(compact_files)
}
look_ok() {   # MacTahoe itself (download and build) is in place
    [ "$(gsettings get $IF gtk-theme)" = "'MacTahoe-$V'" ] && [[ $(gsettings get $IF icon-theme) == "'MacTahoe"* ]] \
        && [ "$(gsettings get $IF cursor-theme)" = "'MacTahoe-cursors'" ] \
        && [ ! -e "$HOME/.local/share/icons/$ICONS/places/16/folder.svg" ] \
        && [ "$(gsettings get $IF accent-color)" != "'orange'" ]
}
BMS=org.gnome.shell.extensions.blur-my-shell POPUP=org.gnome.shell.extensions.blur-my-shell.popup
SHARP=pipeline_mbp115_sharp   # a Blur my Shell pipeline without effects
tweaks_ok() {   # the cheap parts tweaks sets
    [ "$(ut get)" = "'MacTahoe-Dark'" ] \
        && [ "$(ext_get "$BLUR" $POPUP preserve-shell-theme || echo true)" = true ] \
        && [ "$(ext_get "$BLUR" $POPUP style-popup || echo 2)" = 2 ] \
        && [ "$(ext_get "$BLUR" $BMS.lockscreen pipeline || echo "'$SHARP'")" = "'$SHARP'" ] \
        && [ "$(ext_get "$BLUR" $BMS.dash-to-dock static-blur || echo false)" = false ] \
        && [ "$(gsettings get org.gnome.desktop.wm.preferences button-layout)" = "$BUTTONS" ] \
        && [ "$(gsettings get $DOCK dock-position 2>/dev/null || echo "'BOTTOM'")" = "'BOTTOM'" ] \
        && [ "$(ext_get "$NOTIF" $NC global || echo "'$NC_GLOBAL'")" = "'$NC_GLOBAL'" ] \
        && ! grep -qsE "$MIXBUG" "$HOME"/.config/gtk-4.0/gtk-*.css \
        && cmp -s "$here/mbp115-appearance" "$FOLLOW" && systemctl --user is-active -q mbp115-appearance \
        && compact ok
}
applied() { look_ok && tweaks_ok; }
tweaks() {
    # dark shell in both modes, like the dark menu bar: MacTahoe-Light's dark menu text is unreadable on dark glass
    ext "$UT" && ut set MacTahoe-Dark
    # Blur my Shell's popup blur (on by default) restyles quick settings, menus and dialogs GNOME-style in the
    # accent colour over the shell theme; keep only its glass, dark like the bar (its automatic style goes light)
    if gnome-extensions info "$BLUR" >/dev/null 2>&1; then
        preset "$BLUR_PATH" blur-my-shell
        ext_set "$BLUR" $POPUP preserve-shell-theme true; ext_set "$BLUR" $POPUP style-popup 2
        # lock screen: the desktop picture sharp, like the login screen and macOS 14+ (GNOME blurs and darkens it,
        # Blur my Shell takes that over with its own pipeline)
        local p; p=$(ext_get "$BLUR" $BMS pipelines)
        [[ $p == *"'$SHARP'"* ]] || ext_set "$BLUR" $BMS pipelines "${p%\}}, '$SHARP': {'name': <'Sharp'>, 'effects': <@av []>}}"
        ext_set "$BLUR" $BMS.lockscreen blur true; ext_set "$BLUR" $BMS.lockscreen pipeline $SHARP
        # the dock slides up over windows: blur what is behind it, not only the desktop picture (static blur)
        ext_set "$BLUR" $BMS.dash-to-dock static-blur false
    fi
    keep org.gnome.desktop.wm.preferences button-layout
    gsettings set org.gnome.desktop.wm.preferences button-layout "$BUTTONS"
    if gsettings list-keys $DOCK >/dev/null 2>&1; then   # Ubuntu Dock like the Dock: bottom, centred, out of the way
        preset "$DOCK_PATH" ubuntu-dock
        local kv; for kv in "dock-position 'BOTTOM'" "extend-height false" "dock-fixed false" "autohide true" \
            "intellihide true" "intellihide-mode 'ALL_WINDOWS'" "always-center-icons true" "show-mounts false" \
            "running-indicator-style 'DOTS'"; do gsettings set $DOCK "${kv%% *}" "${kv#* }"; done
    fi
    # GNOME shows banners top centre and keeps them while you are idle. A cancelled install (or no network) is
    # remembered so setup does not ask again; installed later by hand, it gets these settings on the next run
    if gnome-extensions info "$NOTIF" >/dev/null 2>&1 || [ ! -e "$B/no-banners" ]; then
        if ext "$NOTIF"; then preset "$NOTIF_PATH" notification-configurator; ext_set "$NOTIF" $NC global "'$NC_GLOBAL'"
        else touch "$B/no-banners"
            echo "   Banners stay as in GNOME. Later: install Notification Configurator (Extension Manager), run setup again."
        fi
    fi
    # GTK drops those rules and logs every app start (186 lines per session here)
    sed -i -E "s/$MIXBUG/\1, #/g" "$HOME"/.config/gtk-4.0/gtk-*.css 2>/dev/null
    # Quick Settings' Dark Style only sets color-scheme; MacTahoe's GTK 3 and icon themes are fixed variants
    install -Dm755 "$here/mbp115-appearance" "$FOLLOW" && install -Dm644 "$here/mbp115-appearance.service" "$FOLLOW_UNIT"
    systemctl --user daemon-reload && systemctl --user enable -q mbp115-appearance && systemctl --user restart mbp115-appearance
    compact_apply
}
compact_apply() {   # the User Themes extension reloads the shell theme when its name changes
    compact add
    local t; t=$(ut get | tr -d "'")
    [ -n "$t" ] || return 0   # no shell theme set: nothing to reload
    ut set "''"; sleep 1
    # never leave the name empty (seen 2026-11-04: the top bar fell back to the default theme)
    ut set "$t"; sleep 1; [ "$(ut get)" = "'$t'" ] || ut set "$t"
    [ "$(ut get)" = "'$t'" ]
}

case ${1:-install} in
  install)
    applied && { echo "The macOS theme is already installed."; exit 0; }
    if look_ok; then   # MacTahoe is in place, only the quick parts are missing or outdated: no download
        tweaks && echo "Updated the menu bar, menus, Dock, window buttons, banners and lock screen (apps pick up title bar changes after a restart)."
        exit 0
    fi
    cat <<TXT
This installs a macOS look (variant: $V, follows your light/dark style) for your user:
   GTK and libadwaita apps            MacTahoe-$V (also writes ~/.config/gtk-4.0)
   top bar, menus, Quick Settings     MacTahoe-Dark in both styles (dark glass, white text)
   icons / cursors                    $ICONS / MacTahoe-cursors
   system sounds                      elementary (unless you picked another sound theme)
   accent colour                      blue, like macOS (unless you picked another one)
   title bars, Quick Settings         slimmer and more compact, like macOS
   light/dark switch                  a small user service swaps the MacTahoe variant when the style changes
   shell themes                       User Themes extension (installed from extensions.gnome.org if missing)
   Blur my Shell, if present          dark glass behind menus and dialogs, the theme's look on top
   window buttons, Dock               buttons on the left; Ubuntu Dock at the bottom, hides when a window needs room
   notification banners               top right, gone after 5 s (Notification Configurator, extensions.gnome.org)
   build tools via apt (sudo)         sassc libglib2.0-dev-bin libxml2-utils git, if missing
Then three optional extras, each asked separately: Inter font, Magic Lamp, Blur my Shell.
Your current settings are saved first. Undo: bash tools/theme/install.sh remove
TXT
    [ -t 0 ] || { echo "Not asking without a terminal - nothing changed."; exit 3; }
    yes_no "Install the macOS theme?" || { echo "Nothing changed."; exit 3; }
    inter=no lamp=no blur=no
    yes_no "Also use the Inter font (free look-alike of SF Pro, apt package fonts-inter)?" && inter=yes
    yes_no "Also install Magic Lamp (minimize animation like macOS)?" && lamp=yes
    yes_no "Also install Blur my Shell (blurred top bar and overview, best seen on a bright, detailed wallpaper; costs some GPU)?" && blur=yes

    pkgs=(); for p in sassc libglib2.0-dev-bin libxml2-utils git; do dpkg -s "$p" >/dev/null 2>&1 || pkgs+=("$p"); done
    [ $inter = yes ] && ! dpkg -s fonts-inter >/dev/null 2>&1 && pkgs+=(fonts-inter)
    # installed up front: MacTahoe's own dependency fallback may run apt clean or set the clock with sudo
    [ ${#pkgs[@]} -eq 0 ] || sudo apt-get install -y -qq "${pkgs[@]}" >/dev/null || exit 1

    if [ ! -d "$B" ]; then    # only the first install saves: later runs must not overwrite the original look
        mkdir -p "$B"
        for k in "$IF gtk-theme" "$IF icon-theme" "$IF cursor-theme" "$IF font-name" "$IF document-font-name" \
                 "org.gnome.desktop.sound theme-name"; do echo "$k $(gsettings get $k)"; done > "$B/settings"
        ut get > "$B/user-theme" || true
        [ -d "$HOME/.config/gtk-4.0" ] && tar -C "$HOME/.config" -cf "$B/gtk-4.0.tar" gtk-4.0
        targets > "$B/existing"
        : > "$B/changes"
    fi
    # also for backups made before the kit set the accent colour
    grep -q ' accent-color ' "$B/settings" || echo "$IF accent-color $(gsettings get $IF accent-color)" >> "$B/settings"

    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    echo "== Downloading MacTahoe and the elementary sounds (pinned commits)"
    fetch "$tmp/gtk" "$GTK_REPO" "$GTK_REV" && fetch "$tmp/icons" "$ICON_REPO" "$ICON_REV" \
        && fetch "$tmp/sound" "$SOUND_REPO" "$SOUND_REV" || { echo "Download failed - nothing installed."; exit 1; }
    first=${V,,}; other=$([ "$first" = dark ] && echo light || echo dark)   # libadwaita (-l) takes the first color
    echo "== Installing (takes a few minutes)"
    (cd "$tmp/gtk" && ./install.sh -c "$first" -c "$other" -l) >/dev/null || { echo "MacTahoe GTK install failed"; exit 1; }
    # upstream bug: cursors/install.sh wipes the theme dir for every cursor, so only the last SVG survives;
    # drop that line and clear the old themes once here instead
    sed -i '/\[\[ -d "\$THEME_DIR" \]\] && rm -rf "\$THEME_DIR"/d' "$tmp/icons/cursors/install.sh"
    rm -rf "$HOME/.local/share/icons/MacTahoe-cursors" "$HOME/.local/share/icons/MacTahoe-dark-cursors"
    (cd "$tmp/icons" && ./install.sh) >/dev/null && (cd "$tmp/icons/cursors" && ./install.sh) >/dev/null \
        || { echo "MacTahoe icon/cursor install failed"; exit 1; }
    # Finder lists folders in colour; MacTahoe draws them as outlines below 32 px. Without those GTK scales
    # the colour folder down (sidebars keep their symbolic icons)
    for t in "$HOME"/.local/share/icons/MacTahoe{,-dark,-light}; do
        for s in 16 22 24; do rm -f "$t/places/$s/"{folder,user-}*.svg; find "$t/places/$s" -xtype l -delete; done
        gtk-update-icon-cache -f -q "$t"
    done
    mkdir -p "$HOME/.local/share/sounds" && rm -rf "$HOME/.local/share/sounds/elementary" \
        && cp -r "$tmp/sound/elementary" "$HOME/.local/share/sounds/"

    gsettings set $IF gtk-theme "MacTahoe-$V"
    gsettings set $IF icon-theme "$ICONS"
    gsettings set $IF cursor-theme MacTahoe-cursors
    # elementary instead of Ubuntu's or GNOME's default; a sound theme the user picked stays
    case $(gsettings get org.gnome.desktop.sound theme-name) in
        "'Yaru'"|"'freedesktop'") gsettings set org.gnome.desktop.sound theme-name elementary ;;
    esac
    # blue like macOS instead of Ubuntu's default orange; a colour the user picked stays
    [ "$(gsettings get $IF accent-color)" = "'orange'" ] && gsettings set $IF accent-color blue
    [ $inter = yes ] && { gsettings set $IF font-name 'Inter 11'; gsettings set $IF document-font-name 'Inter 11'; }
    if [ $lamp = yes ] && ext "$LAMP"; then   # finer mesh: a smoother genie curve, the GPU cost is negligible
        preset "$LAMP_PATH" magic-lamp
        L=org.gnome.shell.extensions.com.github.hermes83.compiz-alike-magic-lamp-effect
        ext_set "$LAMP" $L x-tiles 30; ext_set "$LAMP" $L y-tiles 40
    fi
    # frosted dark menu bar in light and dark mode (Blur my Shell style 2; MacTahoe's white text and icons stay
    # one colour, a light bar mixed them), glass dock, no blur behind app windows
    if [ $blur = yes ] && ext "$BLUR"; then
        preset "$BLUR_PATH" blur-my-shell
        S=org.gnome.shell.extensions.blur-my-shell
        ext_set "$BLUR" $S.panel blur true; ext_set "$BLUR" $S.panel static-blur true
        ext_set "$BLUR" $S.panel override-background true; ext_set "$BLUR" $S.panel style-panel 2
        ext_set "$BLUR" $S.panel brightness 1.0   # the dark style tints anyway; 0.6 (default) looked too dark
        ext_set "$BLUR" $S.dash-to-dock blur true
        ext_set "$BLUR" $S.dash-to-dock pipeline pipeline_liquid_glass
        ext_set "$BLUR" $S.applications blur false
    fi
    tweaks
    applied && echo "Done. Open apps pick up the new look after a restart; the top bar changes right away." \
        || { echo "Theme files are installed, but not all settings took effect (see above)."; exit 1; }
    ;;
  remove)
    [ -d "$B" ] || { echo "No backup ($B) - nothing to restore."; exit 0; }
    systemctl --user disable -q --now mbp115-appearance 2>/dev/null; rm -f "$FOLLOW" "$FOLLOW_UNIT"
    systemctl --user daemon-reload
    compact del
    while read -r s k v; do gsettings set "$s" "$k" "$v"; done < "$B/settings"
    [ -s "$B/user-theme" ] && ut set "$(tr -d "'" < "$B/user-theme")"
    rm -rf "$HOME/.config/gtk-4.0/"{gtk.css,gtk-dark.css,gtk-Light.css,gtk-Dark.css,assets,windows-assets}
    [ -e "$B/gtk-4.0.tar" ] && tar -C "$HOME/.config" -xf "$B/gtk-4.0.tar"
    for p in "$BLUR_PATH blur-my-shell" "$LAMP_PATH magic-lamp" "$DOCK_PATH ubuntu-dock" "$NOTIF_PATH notification-configurator"; do
        [ -e "$B/${p#* }.dconf" ] && dconf reset -f "${p% *}" && dconf load "${p% *}" < "$B/${p#* }.dconf"
    done
    while read -r what uuid; do
        case $what in installed) gnome-extensions uninstall "$uuid" ;; enabled) gnome-extensions disable "$uuid" ;; esac
    done < "$B/changes"
    targets | grep -vxF -f "$B/existing" | while read -r p; do
        case ${p#"$HOME"/} in .themes/MacTahoe-*|.local/share/icons/MacTahoe*|.local/share/sounds/elementary|.local/bin/gnome-theme-switcher|.local/share/applications/org.gnome.GTK4ThemeSwitcher.desktop)
            echo "   removing $p"; rm -rf "$p" ;; esac
    done
    rm -rf "$B"
    echo "Previous look restored (the Inter font package stays installed)."
    ;;
  status) applied ;;
  *) echo "Usage: $0 [install|remove|status]"; exit 2 ;;
esac
