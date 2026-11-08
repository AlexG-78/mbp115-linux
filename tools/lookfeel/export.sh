#!/bin/bash
# Export look & feel - basis for the repo (the master script restores it on new machines).
#   bash tools/lookfeel/export.sh          (without sudo) -> ~/mbp115-lookfeel-<date>.tar.gz
# Read-only, nothing is changed. Contains: settings (selected dconf branches), extensions,
# fonts, icon/cursor/GTK themes, scaling, wallpaper path, package lists.
# Does NOT contain: passwords, keys, browser profiles, recently opened files, the wallpaper image itself.
set -uo pipefail
[ "$(id -u)" -ne 0 ] || { echo "Run without sudo"; exit 1; }
out=$HOME/mbp115-lookfeel-$(date +%Y%m%d-%H%M); mkdir -p "$out/dconf"
step() { printf '== %s\n' "$1"; }

step "Settings (dconf)"
for p in /org/gnome/desktop/interface/ /org/gnome/desktop/background/ /org/gnome/desktop/screensaver/ \
         /org/gnome/desktop/wm/preferences/ /org/gnome/desktop/wm/keybindings/ /org/gnome/desktop/peripherals/ \
         /org/gnome/desktop/input-sources/ /org/gnome/desktop/sound/ /org/gnome/desktop/session/ \
         /org/gnome/settings-daemon/plugins/media-keys/ /org/gnome/settings-daemon/plugins/power/ \
         /org/gnome/settings-daemon/plugins/color/ /org/gnome/mutter/ /org/gnome/shell/extensions/ \
         /org/gnome/nautilus/ /org/gnome/Ptyxis/ /org/gnome/terminal/legacy/ /org/gnome/TextEditor/ /org/gtk/settings/ \
         /org/gtk/gtk4/settings/; do
    f=$out/dconf/$(echo "$p" | tr '/' '_' | sed 's/^_//;s/_$//').ini
    dconf dump "$p" > "$f" 2>/dev/null
    if [ -s "$f" ]; then echo "$p" > "${f%.ini}.path"; else rm -f "$f"; fi   # .path: exact dconf path for apply.sh
done
for k in enabled-extensions disabled-extensions favorite-apps; do
    printf '%s=%s\n' "$k" "$(gsettings get org.gnome.shell $k)"
done > "$out/dconf/shell.txt"

step "Extensions"
# "Zustand" matches the German-locale output of gnome-extensions
LC_ALL=C gnome-extensions list --details 2>/dev/null | grep -E '^[^ ]|Version|Path|State|URL' > "$out/extensions.txt"

step "Fonts"
{
    for k in font-name document-font-name monospace-font-name; do printf '%s=%s\n' "$k" "$(gsettings get org.gnome.desktop.interface $k)"; done
    printf 'titlebar-font=%s\n' "$(gsettings get org.gnome.desktop.wm.preferences titlebar-font)"
    for k in font-antialiasing font-hinting font-rgba-order text-scaling-factor; do printf '%s=%s\n' "$k" "$(gsettings get org.gnome.desktop.interface $k 2>/dev/null)"; done
    echo "--- User fonts (~/.local/share/fonts, ~/.fonts):"
    find ~/.local/share/fonts ~/.fonts -type f 2>/dev/null | sed "s|$HOME|~|" | sort
    echo "--- Font families from /usr/local/share/fonts:"
    fc-list : family file 2>/dev/null | grep /usr/local/share/fonts | cut -d: -f2 | sort -u
} > "$out/fonts.txt"
cp -a ~/.config/fontconfig "$out/" 2>/dev/null

step "Themes, icons, cursors"
{
    for k in gtk-theme icon-theme cursor-theme cursor-size color-scheme accent-color; do
        v=$(gsettings get org.gnome.desktop.interface $k 2>/dev/null); printf '%s=%s' "$k" "$v"
        n=$(echo "$v" | tr -d "'")
        for d in ~/.local/share/icons ~/.icons ~/.local/share/themes ~/.themes /usr/share/icons /usr/share/themes; do
            [ -n "$n" ] && [ -d "$d/$n" ] && { printf '  -> %s' "${d/#$HOME/~}/$n"; pkg=$(dpkg -S "$d/$n" 2>/dev/null | cut -d: -f1 | head -1); [ -n "$pkg" ] && printf ' (package %s)' "$pkg"; break; }
        done
        echo
    done
    echo "--- User themes/icons:"; ls -1 ~/.local/share/icons ~/.icons ~/.local/share/themes ~/.themes 2>/dev/null
} > "$out/themes.txt"
for f in ~/.config/gtk-3.0/settings.ini ~/.config/gtk-3.0/gtk.css ~/.config/gtk-4.0/settings.ini ~/.config/gtk-4.0/gtk.css; do
    [ -f "$f" ] && install -Dm644 "$f" "$out/${f#$HOME/.config/}"
done

step "Display and wallpaper"
cp ~/.config/monitors.xml "$out/" 2>/dev/null
{
    printf 'background=%s\n' "$(gsettings get org.gnome.desktop.background picture-uri)"
    printf 'background-dark=%s\n' "$(gsettings get org.gnome.desktop.background picture-uri-dark)"
    for u in $(gsettings get org.gnome.desktop.background picture-uri) $(gsettings get org.gnome.desktop.background picture-uri-dark); do
        f=$(echo "$u" | tr -d "'" | sed 's|^file://||'); [ -f "$f" ] && ls -l "$f"
    done
} > "$out/background.txt"

step "Packages and apps"
apt-mark showmanual > "$out/apt-manual.txt" 2>/dev/null
command -v flatpak >/dev/null && flatpak list --app --columns=application,origin > "$out/flatpak.txt" 2>/dev/null
command -v snap >/dev/null && snap list > "$out/snap.txt" 2>/dev/null
ls /etc/apt/sources.list.d/ > "$out/apt-sources.txt" 2>/dev/null

step "System"
{ . /etc/os-release; echo "$PRETTY_NAME"; uname -r; gnome-shell --version; cat /sys/class/dmi/id/product_name; } > "$out/system.txt" 2>/dev/null

tar -czf "$out.tar.gz" -C "${out%/*}" "${out##*/}" && rm -rf "$out"
echo
echo "Done: $out.tar.gz ($(du -h "$out.tar.gz" | cut -f1))"
echo "Please review before sharing (tar -tzf $out.tar.gz)."
