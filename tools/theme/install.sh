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
# The single changes on top (dark shell, slim title bars, Quick Settings, Dock, window buttons, banners, lock screen,
#   accent, sounds) go through mbp115-ui (tools/ui): each can be switched off in MacBook Pro Control's settings
#   (page Changes), and a change switched off there or changed by the user since is left alone here.
# Previous settings and ~/.config/gtk-4.0 are saved in ~/.config/mbp115/theme.backup/ on the first install.
set -uo pipefail
GTK_REPO=https://github.com/vinceliuice/MacTahoe-gtk-theme   GTK_REV=1e45e19f510edb8cde18fa84d6cd5319f60b086b   # 2026-09-28
ICON_REPO=https://github.com/vinceliuice/MacTahoe-icon-theme ICON_REV=839848b9a8a38a92a6936e30c4abe35cc6f2546d  # tag 2026-09-10
SOUND_REPO=https://github.com/elementary/sound-theme         SOUND_REV=88cb3a325995fcd5fe123f189062e3efb69972ca  # tag 1.1.0
UT=user-theme@gnome-shell-extensions.gcampax.github.com
LAMP=compiz-alike-magic-lamp-effect@hermes83.github.com
BLUR='blur-my-shell@aunetx'
LAMP_PATH=/org/gnome/shell/extensions/ncom/github/hermes83/compiz-alike-magic-lamp-effect/   # "ncom" is upstream's
MIXBUG='(color-mix\(in srgb, [a-z]+ [0-9.]+%) #'   # MacTahoe's GTK 4 css misses a comma here (upstream issue #151)
B=$HOME/.config/mbp115/theme.backup
IF=org.gnome.desktop.interface
[ "$(id -u)" -ne 0 ] || { echo "Run without sudo (the theme is installed for your user)"; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=../answer.sh
. "$here/../answer.sh"
FOLLOW=$HOME/.local/bin/mbp115-appearance FOLLOW_UNIT=$HOME/.config/systemd/user/mbp115-appearance.service

dark() { [ "$(gsettings get $IF color-scheme)" = "'prefer-dark'" ]; }
V=$(dark && echo Dark || echo Light)
ICONS=$(dark && echo MacTahoe-dark || echo MacTahoe)
targets() {   # every path install may create; remove deletes only those that did not exist before
    compgen -G "$HOME/.themes/MacTahoe-*"; compgen -G "$HOME/.local/share/icons/MacTahoe*"
    compgen -G "$HOME/.local/share/icons/mbp115-macos*"   # settings window, Trackpad: made when first chosen
    local p; for p in "$HOME/.local/share/sounds/elementary" "$HOME/.local/bin/gnome-theme-switcher" \
        "$HOME/.local/share/applications/org.gnome.GTK4ThemeSwitcher.desktop"; do [ -e "$p" ] && echo "$p"; done
}
ut_dir() { LC_ALL=C gnome-extensions info "$UT" 2>/dev/null | sed -n 's/^ *Path: //p'; }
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
        LC_ALL=C gnome-extensions info "$1" | grep -qE 'State: *(ACTIVE|ENABLED)' && return 0
        gnome-extensions enable "$1" && echo "enabled $1" >> "$B/changes"; return
    fi
    # the shell itself answers when its dialog closes; its helper org.gnome.Shell.Extensions quits after 2 s and loses that
    local r; r=$(gdbus call --session --timeout "${MBP115_UI_WAIT:-60}" --dest org.gnome.Shell --object-path /org/gnome/Shell \
        --method org.gnome.Shell.Extensions.InstallRemoteExtension "$1" 2>&1)
    gnome-extensions info "$1" >/dev/null 2>&1 || { echo "   $1 not installed ($r)"; return 1; }
    echo "installed $1" >> "$B/changes"
}
ext_set() {   # ext_set <uuid> <schema> <key> <value>: an extension's own setting (schema in its directory)
    local d; d=$(LC_ALL=C gnome-extensions info "$1" 2>/dev/null | sed -n 's/^ *Path: //p'); [ -n "$d" ] || return 1
    gsettings --schemadir "$d/schemas" set "$2" "$3" "$4"
}
preset() {   # preset <dconf path> <backup name>: keep the user's values once, before the kit changes them
    [ -e "$B/$2.dconf" ] || dconf dump "$1" > "$B/$2.dconf"
}
ui() { "$HOME/.local/bin/mbp115-ui" "$@"; }
# the single changes this step makes (tools/ui/mbp115-ui); the Blur my Shell look only if the user chose that extra
ids() {
    echo shell-dark menus-glass global-menu bar-spacing quick-settings titlebars buttons dhruva dock badges desk-disks banners gestures accent sound
    { [ -e "$B/blur-look" ] || grep -qs "installed $BLUR" "$B/changes"; } && echo menubar-glass dock-glass lock-sharp
}
look_ok() {   # MacTahoe itself (download and build) is in place
    [ "$(gsettings get $IF gtk-theme)" = "'MacTahoe-$V'" ] && [[ $(gsettings get $IF icon-theme) == "'MacTahoe"* ]] \
        && [ ! -e "$HOME/.local/share/icons/$ICONS/places/16/folder.svg" ]
}
tweaks_ok() {   # the cheap parts tweaks sets
    # shellcheck disable=SC2046   # one word per change
    bash "$here/../ui/install.sh" status && ui ok $(ids) \
        && ! grep -qsE "$MIXBUG" "$HOME"/.config/gtk-4.0/gtk-*.css \
        && cmp -s "$here/mbp115-appearance" "$FOLLOW" && cmp -s "$here/mbp115-appearance.service" "$FOLLOW_UNIT" && systemctl --user is-active -q mbp115-appearance
}
applied() { look_ok && tweaks_ok && cursors check; }
# MacTahoe's SVG cursors (cursors_scalable) partly lack width/height. GNOME Shell 51 sizes SVG cursors by them
# (StCursor: rsvg's intrinsic size), so zoom-in (shrunk pictures in mails, image viewers), progress, not-allowed and
# others were 0 x 0 px: invisible. cursors fix gives them the size of their viewBox; check fails while any lacks it.
cursors() {
    python3 -I - "$1" "$HOME"/.local/share/icons/MacTahoe*-cursors/cursors_scalable <<'PY'
import pathlib, re, sys
mode, bad = sys.argv[1], 0
for root in sys.argv[2:]:
    for p in pathlib.Path(root).glob('*/*.svg'):
        s = p.read_text()
        tag = re.search(r'<svg\b[^>]*>', s)
        size = tag and not re.search(r'\swidth=', tag[0]) \
            and re.search(r'viewBox="[-\d.]+[ ,]+[-\d.]+[ ,]+([\d.]+)[ ,]+([\d.]+)"', tag[0])
        if size:
            bad += 1
            if mode == 'fix':
                tag2 = tag[0].replace('<svg', f'<svg width="{size[1]}" height="{size[2]}"', 1)
                p.write_text(s[:tag.start()] + tag2 + s[tag.end():])
sys.exit(1 if mode == 'check' and bad else 0)
PY
}
cursors_fix() {   # the running shell loads its cursors again when the theme name changes
    cursors check && return 0
    cursors fix || return 1
    local c; c=$(gsettings get $IF cursor-theme)
    [[ $c == "'MacTahoe"*"-cursors'" ]] && gsettings set $IF cursor-theme Adwaita && sleep 1 && gsettings set $IF cursor-theme "$c"
    cursors check
}
tweaks() {
    bash "$here/../ui/install.sh" || return 1
    # GTK drops those rules and logs every app start (186 lines per session here)
    sed -i -E "s/$MIXBUG/\1, #/g" "$HOME"/.config/gtk-4.0/gtk-*.css 2>/dev/null
    # Quick Settings' Dark Style only sets color-scheme; MacTahoe's GTK 3 and icon themes are fixed variants
    install -Dm755 "$here/mbp115-appearance" "$FOLLOW" && install -Dm644 "$here/mbp115-appearance.service" "$FOLLOW_UNIT"
    systemctl --user daemon-reload && systemctl --user enable -q mbp115-appearance && systemctl --user restart mbp115-appearance
    # shellcheck disable=SC2046   # one word per change
    ui ensure $(ids)
}

case ${1:-install} in
  install)
    applied && { echo "The macOS theme is already installed."; exit 0; }
    if look_ok; then   # MacTahoe is in place, only the quick parts are missing or outdated: no download
        cursors check || { cursors_fix && echo "MacTahoe's cursors fixed: the magnifier, busy and others were invisible."; }
        tweaks_ok && cursors check && exit 0
        tweaks && echo "Updated (apps pick up title bar changes after a restart). Each change can be switched off in MacBook Pro Control's settings, page Changes."
        exit 0
    fi
    cat <<TXT
This installs a macOS look (variant: $V, follows your light/dark style) for your user:
   GTK and libadwaita apps            MacTahoe-$V (also writes ~/.config/gtk-4.0)
   top bar, menus, Quick Settings     MacTahoe-Dark in both styles (dark glass, white text); switched off, the
                                      menus follow the style (light menus in the light style)
   app menus                          File, Edit, View... of the active app in the menu bar (Global Menu,
                                      extensions.gnome.org; most apps get a menu of their keyboard shortcuts)
   icons / cursors                    $ICONS / MacTahoe-cursors
   system sounds                      elementary (unless you picked another sound theme)
   accent colour                      blue, like macOS (unless you picked another one)
   title bars, Quick Settings         slimmer title bars; Quick Settings like the Control Center
   status icons in the menu bar       closer together, 16 px apart (MacTahoe: about 32 px)
   light/dark switch                  a small user service swaps the MacTahoe variant when the style changes
   shell themes                       User Themes extension (installed from extensions.gnome.org if missing)
   Blur my Shell, if present          dark glass behind menus and dialogs, the theme's look on top
   window buttons, Dock               buttons on the left; Dhruva (extensions.gnome.org) instead of Ubuntu Dock: like the
                                      macOS Dock, icons close together, hides when a window needs room
   notification banners               top right, gone after 5 s (Notification Configurator, extensions.gnome.org)
   memory cards, USB disks            on the desktop like in the Finder (Desktop Icons); right-click to eject
   trackpad gestures                  four fingers: spread for the desktop, pinch for apps, tap for notifications
                                      (Touchpad Gesture Customization, extensions.gnome.org)
   build tools via apt (sudo)         sassc libglib2.0-dev-bin libxml2-utils git, if missing
Then three optional extras, each asked separately: Inter font, Magic Lamp, Blur my Shell (with it also: frosted
dark menu bar, glass Dock, sharp desktop picture on the lock screen).
Your current settings are saved first. Each change can be switched off later, one by one: MacBook Pro Control's
settings, page Changes. Undo everything: bash tools/theme/install.sh remove
TXT
    inter=no lamp=no blur=no
    if answered; then   # chosen in MacBook Pro Setup (setup.sh --answers); a missing key: yes only on the first install
        d=$([ -d "$B" ] && echo no || echo yes)
        inter=$(answer theme.inter) lamp=$(answer theme.lamp) blur=$(answer theme.blur)
        inter=${inter:-$d} lamp=${lamp:-$d} blur=${blur:-$d}
        echo "   Extras: Inter $inter, Magic Lamp $lamp, Blur my Shell $blur"
    else
        [ -t 0 ] || { echo "Not asking without a terminal - nothing changed."; exit 3; }
        yes_no "Install the macOS theme?" || { echo "Nothing changed."; exit 3; }
        yes_no "Also use the Inter font (free look-alike of SF Pro, apt package fonts-inter)?" && inter=yes
        yes_no "Also install Magic Lamp (minimize animation like macOS; only for Ubuntu Dock, Dhruva has its own)?" && lamp=yes
        yes_no "Also install Blur my Shell (blurred top bar and overview, best seen on a bright, detailed wallpaper; costs some GPU)?" && blur=yes
    fi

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
    # only while it is the pointer saved before the first install: one picked since stays
    [ "$(gsettings get $IF cursor-theme)" != "$(sed -n "s/^$IF cursor-theme //p" "$B/settings")" ] || gsettings set $IF cursor-theme MacTahoe-cursors
    # sounds and accent colour: tweaks (mbp115-ui) only replaces the defaults, never a picked one
    [ $inter = yes ] && { gsettings set $IF font-name 'Inter 11'; gsettings set $IF document-font-name 'Inter 11'; }
    if [ $lamp = yes ] && ext "$LAMP"; then   # finer mesh: a smoother genie curve, the GPU cost is negligible
        preset "$LAMP_PATH" magic-lamp
        L=org.gnome.shell.extensions.com.github.hermes83.compiz-alike-magic-lamp-effect
        ext_set "$LAMP" $L x-tiles 30; ext_set "$LAMP" $L y-tiles 40
    fi
    # frosted dark menu bar in light and dark mode (Blur my Shell style 2; MacTahoe's white text and icons stay
    # one colour, a light bar mixed them), glass dock, sharp lock screen: tweaks (mbp115-ui)
    [ $blur = yes ] && ext "$BLUR" && touch "$B/blur-look"
    ext "$UT"   # shell themes; the dark one in both modes, like the dark menu bar (shell-dark)
    cursors_fix
    tweaks
    applied && echo "Done. Open apps pick up the new look after a restart; the top bar changes right away." \
        || { echo "Theme files are installed, but not all settings took effect (see above)."; exit 1; }
    ;;
  remove)
    [ -d "$B" ] || { echo "No backup ($B) - nothing to restore."; exit 0; }
    systemctl --user disable -q --now mbp115-appearance 2>/dev/null; rm -f "$FOLLOW" "$FOLLOW_UNIT"
    systemctl --user daemon-reload
    # the single changes first (they read the older backups in $B); values the user changed since stay
    # shellcheck disable=SC2046   # one word per change
    [ -x "$HOME/.local/bin/mbp115-ui" ] && ui undo $(ids) menubar-glass dock-glass lock-sharp clock-right
    while read -r s k v; do
        case "$s $k" in "$IF accent-color"|"org.gnome.desktop.sound theme-name"|"org.gnome.desktop.wm.preferences button-layout") continue ;; esac
        gsettings set "$s" "$k" "$v"
    done < "$B/settings"
    rm -rf "$HOME/.config/gtk-4.0/"{gtk.css,gtk-dark.css,gtk-Light.css,gtk-Dark.css,assets,windows-assets}
    [ -e "$B/gtk-4.0.tar" ] && tar -C "$HOME/.config" -xf "$B/gtk-4.0.tar"
    [ -e "$B/magic-lamp.dconf" ] && dconf reset -f "$LAMP_PATH" && dconf load "$LAMP_PATH" < "$B/magic-lamp.dconf"
    while read -r what uuid; do
        case $what in installed) gnome-extensions uninstall "$uuid" ;; enabled) gnome-extensions disable "$uuid" ;; esac
    done < "$B/changes"
    targets | grep -vxF -f "$B/existing" | while read -r p; do
        case ${p#"$HOME"/} in .themes/MacTahoe-*|.local/share/icons/MacTahoe*|.local/share/icons/mbp115-macos*|.local/share/sounds/elementary|.local/bin/gnome-theme-switcher|.local/share/applications/org.gnome.GTK4ThemeSwitcher.desktop)
            echo "   removing $p"; rm -rf "$p" ;; esac
    done
    rm -rf "$B"
    # the last of the steps that use it (panel; desktop on other computers)
    [ -d "$HOME/.local/share/gnome-shell/extensions/mbp115-panel@alexg-78" ] || [ -d "$HOME/.local/share/gnome-shell/extensions/mbp115-desktop@alexg-78" ] \
        || bash "$here/../ui/install.sh" remove
    echo "Previous look restored (the Inter font package stays installed)."
    ;;
  status) applied ;;
  *) echo "Usage: $0 [install|remove|status]"; exit 2 ;;
esac
