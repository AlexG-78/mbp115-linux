#!/bin/bash
# apply.sh - apply a look & feel profile (counterpart of export.sh). Run as your normal user in the
# GNOME session; it asks for sudo only to install packages.
#   bash tools/lookfeel/apply.sh [profile-dir]        default: tools/lookfeel/profile
#
# Profile layout (every part is optional):
#   dconf/<name>.ini + dconf/<name>.path   'dconf dump' of one path (.path holds e.g. /org/gnome/desktop/interface/)
#   shell.txt          enabled-extensions=[...] / favorite-apps=[...] (gsettings values)
#   extensions.txt     one extension UUID per line (installed from extensions.gnome.org for this GNOME version)
#   packages.txt       apt packages, one per line (# comments allowed)
#   flatpaks.txt       Flathub app IDs, one per line
#   fonts/ icons/ themes/    copied to ~/.local/share/{fonts,icons,themes}
#   gtk-3.0/ gtk-4.0/        copied to ~/.config/
#   background.*       wallpaper, copied to ~/.local/share/backgrounds and set for light and dark mode
#   monitors.xml       display layout and scale (asks before replacing yours)
set -uo pipefail
[ "$(id -u)" -ne 0 ] || { echo "Run as your normal user, not with sudo"; exit 1; }
P=${1:-$(cd "$(dirname "$0")" && pwd)/profile}
[ -d "$P" ] || { echo "No profile directory: $P"; exit 1; }
step() { printf '== %s\n' "$*"; }
nonblank() { sed 's/#.*//; s/[[:space:]]*$//' "$1" | grep -v '^$'; }

if [ -s "$P/packages.txt" ]; then
    step "apt packages"
    mapfile -t pk < <(nonblank "$P/packages.txt")
    [ ${#pk[@]} -gt 0 ] && sudo apt-get install -y "${pk[@]}"
fi
if [ -s "$P/flatpaks.txt" ] && command -v flatpak >/dev/null; then
    step "Flatpaks"
    flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    nonblank "$P/flatpaks.txt" | while read -r app; do flatpak install --user -y --noninteractive flathub "$app"; done
fi

for d in fonts icons themes; do
    [ -d "$P/$d" ] || continue
    step "$d"; mkdir -p "$HOME/.local/share/$d"; cp -a "$P/$d/." "$HOME/.local/share/$d/"
done
[ -d "$P/fonts" ] && fc-cache -f >/dev/null
for d in gtk-3.0 gtk-4.0; do [ -d "$P/$d" ] && { mkdir -p "$HOME/.config/$d"; cp -a "$P/$d/." "$HOME/.config/$d/"; }; done

if [ -s "$P/extensions.txt" ]; then
    step "GNOME extensions"
    sv=$(gnome-shell --version | grep -oE '[0-9]+' | head -1)
    nonblank "$P/extensions.txt" | while read -r uuid; do
        if gnome-extensions info "$uuid" >/dev/null 2>&1; then echo "   $uuid: installed"; continue; fi
        url=$(curl -fsS "https://extensions.gnome.org/extension-info/?uuid=$uuid&shell_version=$sv" 2>/dev/null \
              | python3 -c 'import json,sys; print(json.load(sys.stdin).get("download_url",""))' 2>/dev/null)
        if [ -z "$url" ]; then echo "   $uuid: no build for GNOME $sv on extensions.gnome.org - skipped"; continue; fi
        tmp=$(mktemp --suffix=.zip)
        curl -fsSL -o "$tmp" "https://extensions.gnome.org$url" && gnome-extensions install --force "$tmp" && echo "   $uuid: installed"
        rm -f "$tmp"
    done
fi

if [ -d "$P/dconf" ]; then
    step "settings (dconf)"
    for f in "$P"/dconf/*.ini; do
        [ -e "$f" ] || continue
        if [ -s "${f%.ini}.path" ]; then path=$(cat "${f%.ini}.path")
        else path=/$(basename "$f" .ini | tr '_' '/')/; fi      # older exports: path encoded in the name
        dconf load "$path" < "$f" && echo "   $path"
    done
fi
if [ -s "$P/shell.txt" ]; then
    while IFS='=' read -r key val; do
        case $key in enabled-extensions|favorite-apps) gsettings set org.gnome.shell "$key" "$val" ;; esac
    done < "$P/shell.txt"
fi

bg=$(find "$P" -maxdepth 1 -name 'background.*' | head -1)
if [ -n "$bg" ]; then
    step "wallpaper"
    mkdir -p "$HOME/.local/share/backgrounds"; cp "$bg" "$HOME/.local/share/backgrounds/"
    uri="file://$HOME/.local/share/backgrounds/$(basename "$bg")"
    gsettings set org.gnome.desktop.background picture-uri "$uri"
    gsettings set org.gnome.desktop.background picture-uri-dark "$uri"
fi
if [ -s "$P/monitors.xml" ]; then
    read -r -p "Replace your display layout/scale with the profile's monitors.xml? [y/N] " a
    [[ $a =~ ^[Yy]$ ]] && { cp "$HOME/.config/monitors.xml" "$HOME/.config/monitors.xml.bak" 2>/dev/null; cp "$P/monitors.xml" "$HOME/.config/monitors.xml"; echo "   applied at next login"; }
fi
echo
echo "Done. Log out and back in so new extensions, fonts and the display layout take effect."
