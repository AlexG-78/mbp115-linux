#!/bin/bash
# The login screen's style sheet as install.sh adds it (install.sh css): the avatar's size comes from the shell
# theme's lock screen. And GDM's settings as it writes them (install.sh dconf): your interface font goes along.
# Sample theme files and a settings database of its own in a temp dir, nothing on the system changes.
#   bash tools/login/test/css-test.sh
set -uo pipefail
I=$(cd "$(dirname "$0")/.." && pwd)/install.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0 bad=0
t() { n=$((n+1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; bad=$((bad+1)); fi; }
# sizes <theme css>: avatar, gap, padding and name size in the style sheet made for a lock screen with that theme
sizes() {
    MBP115_SHELL_CSS=$1 bash "$I" css | sed -n 's/^\.login-dialog \.user-widget\.vertical.*{ [a-z-]*: \([0-9.]*\)[a-z]*; }$/\1/p' | tr '\n' ' '
}

printf '.user-icon {\n  icon-size: 64px;\n}\n\n.user-widget.vertical .user-icon {\n  icon-size: 96px;\n}\n\n.user-widget.vertical .user-icon StIcon {\n  padding: 14px;\n  width: 88px;\n}\n' > "$T/mactahoe.css"
t "one rule per block (MacTahoe): 96 px, the rest to match" "$(sizes "$T/mactahoe.css")" "14 96 18 1.490 "

printf '.login-dialog .user-widget.vertical,\n.unlock-dialog .user-widget.vertical {\n  spacing: 24px; }\n  .login-dialog .user-widget.vertical .user-icon,\n  .unlock-dialog .user-widget.vertical .user-icon {\n    icon-size: 160px; }\n    .login-dialog .user-widget.vertical .user-icon StIcon,\n    .unlock-dialog .user-widget.vertical .user-icon StIcon {\n      padding: 30px; }\n' > "$T/yaru.css"
t "grouped selectors, brace on the value's line (Yaru): its own numbers" "$(sizes "$T/yaru.css")" "24 160 30 1.818 "

printf '.user-widget.vertical .user-icon { icon-size: 128px; }\n.unlock-dialog .user-widget.vertical .user-icon { icon-size: 80px; }\n' > "$T/two.css"
t "the last rule counts" "$(sizes "$T/two.css")" "12 80 15 1.409 "

printf '.user-widget.vertical .user-icon StIcon { icon-size: 40px; }\n.user-widget.horizontal .user-icon { icon-size: 72px; }\n.user-icon { icon-size: 64px; }\n' > "$T/other.css"
t "the icon inside, a list row and the plain avatar do not count" "$(sizes "$T/other.css")" "24 160 30 1.818 "

printf '.user-widget.vertical .user-icon { icon-size: 2000px; }\n' > "$T/huge.css"
t "an odd size: Yaru's" "$(sizes "$T/huge.css")" "24 160 30 1.818 "
printf '.user-widget.vertical .user-icon { icon-size: 12px; }\n' > "$T/tiny.css"
t "a tiny size: Yaru's" "$(sizes "$T/tiny.css")" "24 160 30 1.818 "
printf '.user-widget.vertical .user-icon { icon-size: 200px; }\n' > "$T/big.css"
t "bigger than Yaru's" "$(sizes "$T/big.css")" "30 200 37 2.022 "
t "no theme file" "$(sizes /dev/null)" "24 160 30 1.818 "
t "a theme that is not there" "$(sizes "$T/missing.css")" "24 160 30 1.818 "

css=$(MBP115_SHELL_CSS=/dev/null bash "$I" css)
t "nothing left to fill in" "$(grep -c '@' <<<"$css")" 0
t "no picture given: none in the style sheet" "$(grep -c 'url(' <<<"$css")" 0
printf 'x' > "$T/pic ture.png"
css=$(MBP115_SHELL_CSS=/dev/null bash "$I" css --wallpaper "$T/pic ture.png")
t "a picture: its file" "$(grep -c "background-image: url(\"file://$T/pic ture.png\");" <<<"$css")" 1
MBP115_SHELL_CSS=/dev/null bash "$I" css --wallpaper "$T/none.png" >/dev/null 2>&1; t "a picture that is not there stops" $? 1

# the picture of the installed theme stays: a gresource that lists it first and then a long list, as the real one does
mkdir -p "$T/bin"; cat > "$T/bin/gresource" <<'EOF'
#!/bin/bash
case $1 in
    list) [ -e "$T/installed" ] && echo /org/gnome/shell/theme/mbp115-login.jpg; for i in $(seq 1 20000); do echo "/org/gnome/shell/theme/icon-$i.svg"; done ;;
    extract) echo picture ;;
esac
EOF
chmod +x "$T/bin/gresource"; touch "$T/installed"
bad_runs=0; for i in 1 2 3 4 5 6 7 8; do
    [ "$(T=$T PATH=$T/bin:$PATH bash "$I" picture)" = "the one installed before" ] || bad_runs=$((bad_runs + 1)); done
t "the installed picture is found, 8 runs of 8" $bad_runs 0
t "--wallpaper comes before it"         "$(T=$T PATH=$T/bin:$PATH bash "$I" picture --wallpaper "$T/pic ture.png")" "$T/pic ture.png"
rm "$T/installed"
t "none installed: another picture"     "$(T=$T PATH=$T/bin:$PATH bash "$I" picture | grep -c 'the one installed before')" 0

# settings <font> <text scaling>: GDM's settings for a session with these (empty: left at the default)
settings() {
    rm -rf "$T/c" "$T/r"; mkdir -m700 "$T/r"; XDG_CONFIG_HOME=$T/c XDG_RUNTIME_DIR=$T/r dbus-run-session -- bash -c '
        [ -z "$1" ] || gsettings set org.gnome.desktop.interface font-name "$1"
        [ -z "$2" ] || gsettings set org.gnome.desktop.interface text-scaling-factor "$2"
        bash "$0" dconf' "$I" "$1" "$2" 2>/dev/null
}
s=$(settings "" "")
t "the kit's own settings come first"   "$(head -n "$(wc -l < "${I%/*}/gdm.dconf")" <<<"$s")" "$(cat "${I%/*}/gdm.dconf")"
t "the default font goes along as it is" "$(grep -c "^font-name='.* [0-9]*'$" <<<"$s")/$(grep -c text-scaling <<<"$s")" "1/0"
s=$(settings "Inter Display Semi-Bold 10" 1.25)
t "your font, with its style and size"  "$(grep '^font-name=' <<<"$s")" "font-name='Inter Display Semi-Bold 10'"
t "text scaling where it is used"       "$(grep '^text-scaling' <<<"$s")" "text-scaling-factor=1.25"
t "under the interface settings"        "$(grep -B1 '^font-name=' <<<"$s" | head -1)" "[org/gnome/desktop/interface]"
t "scaling 1.0 set by hand: no line"    "$(settings "Monospace 9" 1.0 | grep -c text-scaling)" 0
mkdir -p "$T/d" && printf '%s\n' "$s" > "$T/d/95-test" && dconf compile "$T/db" "$T/d" 2>/dev/null; t "GDM's compiler takes it" $? 0

echo "$n checks, $([ $bad -eq 0 ] && echo "all passed" || echo "$bad failed")"
[ $bad -eq 0 ]
