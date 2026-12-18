#!/bin/bash
# Tests mbp115-ui in a sandbox: own D-Bus session, dconf database and HOME, stubbed gnome-extensions and gdbus.
# Your own settings are not touched.   bash tools/ui/test.sh
set -uo pipefail
kit=$(cd "$(dirname "$0")/../.." && pwd)
if [ -z "${MBP115_UI_SANDBOX:-}" ]; then
    T=$(mktemp -d "${TMPDIR:-/tmp}/ui.XXXX"); trap 'rm -rf "$T"' EXIT
    mkdir -p "$T/h" "$T/r" "$T/bin" "$T/ext"; chmod 700 "$T/r"
    cat > "$T/bin/gnome-extensions" <<'EOF'
#!/bin/bash
f=$T/ext/$2
case $1 in
    info) [ -f "$f" ] || exit 1; echo "$2"
          if [ "${LC_ALL:-}" = C ]; then echo "  Path: $T/ext"; echo "  State: $(cat "$f")"; else echo "  Pfad: $T/ext"; echo "  Status: $(cat "$f")"; fi ;;   # GNOME translates the labels
    uninstall) rm -f "$f" ;;
    enable) [ -f "$f" ] && echo ACTIVE > "$f" ;;
    disable) [ -f "$f" ] && echo INACTIVE > "$f" ;;
esac
EOF
    cat > "$T/bin/gdbus" <<'EOF'
#!/bin/bash
[ "${@: -1}" = touchpad-gesture-customization@coooolapps.com ] &&   # what it finds when it starts
    dconf read /org/gnome/shell/extensions/touchpad-gesture-customization/pinch-4-finger-gesture > "$T/tgc-pinch"
[ -e "$T/late" ] && { sleep 2; echo ACTIVE > "$T/ext/${@: -1}"; echo "('successful',)"; exit 0; }   # the shell answers when the dialog closes
if [ -e "$T/accept" ]; then echo ACTIVE > "$T/ext/${@: -1}"; echo "('successful',)"; else echo "('cancelled',)"; fi
EOF
    chmod +x "$T/bin/"*
    exec env -i PATH="$T/bin:/usr/bin:/bin" HOME="$T/h" XDG_RUNTIME_DIR="$T/r" T="$T" MBP115_UI_SANDBOX=1 MBP115_ROOT="$T/root" \
        MBP115_UI_SHARE="$kit/tools/ui" dbus-run-session -- bash "$0"
fi

UI=$kit/tools/ui/mbp115-ui fail=0 n=0
export MBP115_UI_WAIT=0   # a cancelled install dialog: do not wait for a click
t() { n=$((n + 1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }
st() { "$UI" list | awk -F'\t' -v i="$1" '$1 == i { print $3 "/" $4 }'; }
r() { dconf read "$1"; }
E=/org/gnome/shell/extensions BMS=$E/blur-my-shell DOCK=$E/dash-to-dock

# --- the maintainer's machine as of 2026-11-05: an older kit applied everything and saved theme.backup
TB=$HOME/.config/mbp115/theme.backup; mkdir -p "$TB"
printf '%s\n' "org.gnome.desktop.sound theme-name 'MacOS Sounds'" "org.gnome.desktop.interface accent-color 'orange'" \
    "org.gnome.desktop.wm.preferences button-layout ':minimize,maximize,close'" > "$TB/settings"
echo "'WhiteSur-Dark'" > "$TB/user-theme"
printf '[/]\ndock-position='"'BOTTOM'"'\nintellihide-mode='"'ALL_WINDOWS'"'\n' > "$TB/ubuntu-dock.dconf"
printf '[dash-to-dock]\nblur=true\nstatic-blur=true\n\n[lockscreen]\npipeline='"'pipeline_default'"'\n' > "$TB/blur-my-shell.dconf"
for u in user-theme@gnome-shell-extensions.gcampax.github.com blur-my-shell@aunetx notification-configurator@exposedcat \
    ubuntu-dock@ubuntu.com compiz-alike-magic-lamp-effect@hermes83.github.com ding@rastersoft.com global-menu@unmade.space; do
    echo ACTIVE > "$T/ext/$u"; done
for v in Light Dark; do
    mkdir -p "$HOME/.themes/MacTahoe-$v/gnome-shell"
    printf 'stage {}\n/* mbp115-compact begin */\nold {}\n/* mbp115-compact end */\n' > "$HOME/.themes/MacTahoe-$v/gnome-shell/gnome-shell.css"
done
mkdir -p "$HOME/.config/gtk-3.0" "$HOME/.config/gtk-4.0"
printf '/* mbp115-compact begin */\nold {}\n/* mbp115-compact end */\n' > "$HOME/.config/gtk-3.0/gtk.css"
cp "$HOME/.config/gtk-3.0/gtk.css" "$HOME/.config/gtk-4.0/gtk-auto.css"; ln -s gtk-auto.css "$HOME/.config/gtk-4.0/gtk.css"
"$UI" list | cut -f1 | while read -r id; do   # every settings change at the kit value, except accent and sound
    case $id in accent|sound) continue ;; esac
    "$UI" apply "$id" >/dev/null 2>&1; done
rm -f "$HOME/.config/mbp115/"ui-*                        # older kits had no records
for v in Light Dark; do printf 'stage {}\n/* mbp115-compact begin */\nold {}\n/* mbp115-compact end */\n' \
    > "$HOME/.themes/MacTahoe-$v/gnome-shell/gnome-shell.css"; done
printf '/* mbp115-compact begin */\nold {}\n/* mbp115-compact end */\n' | tee "$HOME/.config/gtk-3.0/gtk.css" > "$HOME/.config/gtk-4.0/gtk-auto.css"
gsettings set org.gnome.desktop.interface accent-color red
gsettings set org.gnome.desktop.sound theme-name 'MacOS Sounds'
dock=$(gsettings list-keys org.gnome.shell.extensions.dash-to-dock >/dev/null 2>&1 && echo kit || echo na)

t "after an older kit: dock"            "$(st dock)" "$dock/on"
t "after an older kit: picked accent"   "$(st accent)" "original/on"
t "after an older kit: sounds"          "$(st sound)" "original/on"
t "after an older kit: Quick Settings"  "$(st quick-settings)" "original/on"
"$UI" ok shell-dark buttons banners accent sound; t "ok without CSS work" $? 0
"$UI" ok quick-settings; t "old CSS block needs an update" $? 1
"$UI" ensure --all >/dev/null 2>&1   # gestures: not installed, GNOME's dialog cancelled
"$UI" ok --all; t "ensure leaves nothing to do" $? 0
t "gestures: cancelled dialog remembered" "$(st gestures)" "missing/off"
t "disks on the desktop"                "$(r $E/ding/show-volumes)/$(st desk-disks)" "true/kit/on"
s=$HOME/.themes/MacTahoe-Dark/gnome-shell/gnome-shell.css
t "old compact block gone"              "$(grep -c mbp115-compact "$s")" 0
t "Quick Settings and badges blocks"    "$(grep -c 'mbp115-.* begin' "$s")" 2
t "title bars in GTK 4 target"          "$(grep -c 'mbp115-titlebars begin' "$HOME/.config/gtk-4.0/gtk-auto.css")" 1
t "picked accent kept"                  "$(r /org/gnome/desktop/interface/accent-color)" "'red'"
t "picked sounds kept"                  "$(r /org/gnome/desktop/sound/theme-name)" "'MacOS Sounds'"

"$UI" revert badges; t "revert badges: Quick Settings stay" "$(grep -c 'mbp115-quick-settings begin' "$s")" 1
t "revert badges: block gone"           "$(grep -c 'mbp115-badges' "$s")" 0
"$UI" ensure badges; t "switched off: ensure leaves it" "$(st badges)" "original/off"

# --- dark menus off: MacTahoe's shell theme follows the style, the dark glass stays behind Quick Settings only;
# the theme from before the kit (here one of 2024, not made for this shell) comes back with undo
SK=$E/user-theme/name P=$BMS/popup IF=org.gnome.desktop.interface
"$UI" follow; t "dark menus on: the style changes nothing" "$(r $SK)/$(r $P/blur-menus)" "'MacTahoe-Dark'/"
"$UI" revert shell-dark
t "dark menus off: MacTahoe's light theme"  "$(r $SK)/$(st shell-dark)" "'MacTahoe-Light'/original/off"
t "light theme: no dark glass behind menus" "$(r $P/blur-menus)$(r $P/blur-calendar)$(r $P/blur-notifications)$(r $P/blur-dialogs)$(r $P/blur-osds)" "falsefalsefalsefalsefalse"
t "light theme: Quick Settings keep it"     "$(r $P/blur-quick-settings)/$(r $P/style-popup)/$(st menus-glass)" "/2/kit/on"
gsettings set $IF color-scheme prefer-dark; "$UI" follow
t "dark style: the dark theme, still off"   "$(r $SK)/$(st shell-dark)" "'MacTahoe-Dark'/original/off"
t "dark theme: glass behind menus again"    "$(r $P/blur-menus)$(r $P/blur-osds)" ""
"$UI" ensure shell-dark >/dev/null; "$UI" ok shell-dark
t "switched off: ensure has nothing to do"  "$?/$(st shell-dark)" "0/original/off"
gsettings set $IF color-scheme default; "$UI" follow
t "light style again"                       "$(r $SK)/$(r $P/blur-menus)" "'MacTahoe-Light'/false"
dconf write $P/blur-osds true; gsettings set $IF color-scheme prefer-dark; "$UI" follow
gsettings set $IF color-scheme default; "$UI" follow
t "glass the user switched on stays"        "$(r $P/blur-osds)/$(r $P/blur-menus)" "true/false"
dconf reset $P/blur-osds
"$UI" revert menus-glass; t "glass off: its switches back too" "$(r $P/blur-menus)|$(r $P/style-popup)|$(r $SK)" "||'MacTahoe-Light'"
"$UI" apply menus-glass;  t "glass on with the light theme"    "$(r $P/blur-menus)|$(r $P/style-popup)" "false|2"
"$UI" apply shell-dark
t "dark menus on again"                     "$(r $SK)/$(st shell-dark)/$(r $P/blur-menus)" "'MacTahoe-Dark'/kit/on/"
"$UI" revert shell-dark; dconf write $SK "'Yaru-dark'"; "$UI" follow; "$UI" revert shell-dark
t "off: a theme picked since stays"         "$(r $SK)/$(st shell-dark)/$(r $P/blur-menus)" "'Yaru-dark'/original/off/"
"$UI" apply shell-dark; t "on: it still stays" "$(r $SK)/$(st shell-dark)" "'Yaru-dark'/changed/on"
"$UI" reset shell-dark; t "reset: the kit's theme" "$(r $SK)/$(st shell-dark)" "'MacTahoe-Dark'/kit/on"
"$UI" revert shell-dark; "$UI" undo shell-dark
t "undo: the theme from before the kit"     "$(r $SK)/$(r $P/blur-menus)/$(st shell-dark)" "'WhiteSur-Dark'//original/on"
"$UI" choose shell-dark off   # as an older kit left it: switched off, the old theme back, no record
"$UI" revert shell-dark; t "switched off by an older kit: off again follows" "$(r $SK)/$(r $P/blur-menus)" "'MacTahoe-Light'/false"
"$UI" apply shell-dark; "$UI" undo shell-dark
t "the theme from before the kit is kept"   "$(r $SK)" "'WhiteSur-Dark'"
mv "$HOME/.themes/MacTahoe-Light" "$HOME/.themes/away"; "$UI" apply shell-dark; "$UI" revert shell-dark
t "no light MacTahoe theme: the saved one"  "$(r $SK)/$(st shell-dark)" "'WhiteSur-Dark'/original/off"
mv "$HOME/.themes/away" "$HOME/.themes/MacTahoe-Light"
"$UI" apply shell-dark; t "and on again"     "$(st shell-dark)/$(r $P/blur-menus)" "kit/on/"

"$UI" revert buttons; t "buttons: saved value back" "$(r /org/gnome/desktop/wm/preferences/button-layout)" "':minimize,maximize,close'"
"$UI" apply buttons
gsettings set org.gnome.desktop.wm.preferences button-layout 'appmenu:close'
t "changed by the user"                 "$(st buttons)" "changed/on"
"$UI" ensure buttons >/dev/null; "$UI" revert buttons
t "user's own value never overwritten"  "$(r /org/gnome/desktop/wm/preferences/button-layout)" "'appmenu:close'"
t "switched off counts as off"          "$(st buttons)" "original/off"
"$UI" apply buttons; t "on again: own value kept" "$(r /org/gnome/desktop/wm/preferences/button-layout)" "'appmenu:close'"
t "on again: still the user's"          "$(st buttons)" "changed/on"
t "diff: lists the user's value"        "$("$UI" diff buttons)" "desktop/wm/preferences/button-layout	'appmenu:close'	'close,minimize,maximize:'"
"$UI" reset buttons; t "reset: kit value" "$(r /org/gnome/desktop/wm/preferences/button-layout)" "'close,minimize,maximize:'"
t "reset: state kit"                    "$(st buttons)" "kit/on"
t "diff: nothing left"                  "$("$UI" diff buttons)" ""
# --- a value set while the change is off is what the next switch-off brings back
"$UI" revert buttons; gsettings set org.gnome.desktop.wm.preferences button-layout 'mine:close'; "$UI" apply buttons; "$UI" revert buttons
t "off, own value, on, off: the own value"  "$(gsettings get org.gnome.desktop.wm.preferences button-layout)" "'mine:close'"
gsettings reset org.gnome.desktop.wm.preferences button-layout; "$UI" apply buttons
# --- switches clicked in quick succession: each starts its own process
for i in 1 2 3 4 5 6; do "$UI" choose "$(sed -n ${i}p <<< $'shell-dark\nmenus-glass\nbuttons\ntitlebars\naccent\nsound')" off & done; wait
t "parallel choices: none lost"             "$(grep -cE '^(shell-dark|menus-glass|buttons|titlebars|accent|sound) off$' "$HOME/.config/mbp115/ui-choices")" 6
for i in shell-dark menus-glass buttons titlebars accent sound; do "$UI" choose "$i" on; done

if [ "$dock" = kit ]; then
    "$UI" revert dock; t "dock: same as saved, so default" "$(r $DOCK/dock-position)" ""
    t "dock: saved value where it differed" "$(r $DOCK/autohide)" ""
fi
"$UI" revert lock-sharp; t "lock screen pipeline from the backup" "$(r $BMS/lockscreen/pipeline)" "'pipeline_default'"
t "lock screen blur was not set"        "$(r $BMS/lockscreen/blur)" ""

"$UI" revert banners; t "banners off: extension disabled" "$(cat "$T/ext/notification-configurator@exposedcat")" INACTIVE
"$UI" apply banners; t "banners on: enabled again" "$(st banners)" "kit/on"

"$UI" revert f3f4; t "F3 key removed" "$(gsettings get org.gnome.shell.keybindings toggle-overview | grep -c XF86LaunchA)" 0
"$UI" apply f3f4; t "F3 key back"     "$(st f3f4)" "kit/on"

# an older kit value: ensure renews it
dconf write $BMS/panel/brightness 0.5; a=$HOME/.config/mbp115/ui-applied
grep -v "^$BMS/panel/brightness	" "$a" > "$a.t"; printf '%s\t%s\n' "$BMS/panel/brightness" 0.5 >> "$a.t"; mv "$a.t" "$a"
t "older kit value"                     "$(st menubar-glass)" "update/on"
"$UI" ensure menubar-glass >/dev/null; t "renewed" "$(r $BMS/panel/brightness)" "1.0"

# --- a fresh user: defaults, no backups
rm -rf "$HOME/.config/mbp115"; dconf reset -f /org/gnome/desktop/
"$UI" ensure accent sound >/dev/null
t "fresh: blue instead of orange"       "$(r /org/gnome/desktop/interface/accent-color)" "'blue'"
t "fresh: elementary instead of Yaru"   "$(r /org/gnome/desktop/sound/theme-name)" "'elementary'"
"$UI" revert accent sound; t "fresh: accent back to the default" "$(r /org/gnome/desktop/interface/accent-color)" ""

# --- Notification Configurator missing, GNOME's dialog cancelled
rm -f "$T/ext/notification-configurator@exposedcat"
out=$("$UI" ensure banners); t "cancelled: hint"  "$(grep -c 'Banners stay' <<< "$out")" 1
t "cancelled: remembered"               "$(st banners)" "missing/off"
"$UI" ok banners; t "cancelled: setup does not ask again" $? 0
touch "$T/accept"; "$UI" apply banners; t "switched on later: installed" "$(st banners)" "kit/on"

# --- Blur my Shell switched off by the user: setup leaves it off; switching a change on turns it on
echo INACTIVE > "$T/ext/blur-my-shell@aunetx"
t "extension off: shown as missing"     "$(st menus-glass)" "missing/on"
"$UI" ensure menus-glass >/dev/null; t "setup leaves it off" "$(cat "$T/ext/blur-my-shell@aunetx")" INACTIVE
"$UI" apply menus-glass; t "switched on: extension on" "$(cat "$T/ext/blur-my-shell@aunetx")" ACTIVE
t "menu glass dark, Blur my Shell before settings version 12" "$(r $BMS/popup/style-popup)" 2
dconf write $BMS/settings-version 15; t "after its renumbering: update" "$(st menus-glass)" "update/on"
"$UI" ensure menus-glass >/dev/null; t "dark is 1 from settings version 12 on" "$(r $BMS/popup/style-popup)" 1
dconf reset $BMS/settings-version; "$UI" apply menus-glass >/dev/null
# --- not installed: setup never installs it, the switch does (GNOME asks; accepted here)
rm -f "$T/ext/blur-my-shell@aunetx"
"$UI" ensure menubar-glass >/dev/null
t "setup never installs it"             "$([ -e "$T/ext/blur-my-shell@aunetx" ] && echo installed || echo no)" no
"$UI" apply menubar-glass; t "switch installs it" "$(st menubar-glass)" "kit/on"
# --- Dhruva replaces Ubuntu Dock; Ubuntu Dock's changes wait until it is back
"$UI" apply dhruva; t "Dhruva installed and set" "$(st dhruva)" "kit/on"
t "Ubuntu Dock switched off"            "$(cat "$T/ext/ubuntu-dock@ubuntu.com")" INACTIVE
t "Ubuntu Dock's changes not available" "$(st dock-glass | cut -d/ -f1)" na
t "Magic Lamp off: Dhruva's own effect" "$(cat "$T/ext/compiz-alike-magic-lamp-effect@hermes83.github.com")" INACTIVE
gsettings set org.gnome.desktop.interface color-scheme prefer-dark
t "dark glass in both styles"           "$(r $E/dhruva/dock-theme)/$(st dhruva)" "'carbon'/kit/on"
LAMPF=$T/ext/compiz-alike-magic-lamp-effect@hermes83.github.com
dconf write $E/dhruva/icon-size 40; "$UI" ok dhruva; t "own Dock size, Magic Lamp off: ok" "$?/$(st dhruva)" "0/changed/on"
echo ACTIVE > "$LAMPF"; "$UI" ok dhruva; t "Magic Lamp on again beside Dhruva: not ok" "$?" 1
"$UI" ensure dhruva >/dev/null; t "ensure: Magic Lamp off, own Dock size stays" "$?/$(cat "$LAMPF")/$(r $E/dhruva/icon-size)" "0/INACTIVE/40"
"$UI" ok dhruva; t "then ok" "$?" 0
dconf write $E/dhruva/icon-size 48
"$UI" revert dhruva; t "Ubuntu Dock back, Dhruva off" "$(cat "$T/ext/ubuntu-dock@ubuntu.com" "$T/ext/dhruva@narkagni" | xargs)" "ACTIVE INACTIVE"
t "Magic Lamp back on"                  "$(cat "$T/ext/compiz-alike-magic-lamp-effect@hermes83.github.com")" ACTIVE
t "Dhruva's settings reset"             "$(r $E/dhruva/icon-spacing)$(r $E/dhruva/dock-theme)" ""
t "Blur my Shell blurs docks again"      "$(r $BMS/dash-to-dock/blur)" true
gsettings reset org.gnome.desktop.interface color-scheme
rm -f "$T/ext/dhruva@narkagni"; touch "$T/late"
MBP115_UI_WAIT=5 "$UI" apply dhruva 2>/dev/null; t "clicked late in GNOME's dialog: installed" "$(st dhruva)" "kit/on"
rm -f "$T/late"; "$UI" revert dhruva
# --- Global Menu: its extension, text size taken from the top bar
"$UI" revert global-menu; t "app menus off: extension disabled" "$(cat "$T/ext/global-menu@unmade.space") $(st global-menu)" "INACTIVE missing/off"
"$UI" apply global-menu; t "app menus on: enabled again"      "$(st global-menu)" "kit/on"
t "app menus: top bar's text size"      "$(r $E/global-menu/menu-font-size)" 0
# --- trackpad gestures: four fingers only, set before the extension starts (its defaults close windows on a pinch)
G=$E/touchpad-gesture-customization TGC=touchpad-gesture-customization@coooolapps.com
rm -f "$T/ext/$TGC"; dconf reset -f $G/; sed -i "\|^$G/|d" "$HOME/.config/mbp115/ui-applied" "$HOME/.config/mbp115/ui-original"
"$UI" apply gestures 2>/dev/null; t "gestures: installed and set" "$(st gestures)" "kit/on"
t "gestures: set before it starts"      "$(cat "$T/tgc-pinch")" "'SHOW_DESKTOP'"
t "gestures: no three-finger pinch"     "$(r $G/pinch-3-finger-gesture)" "'NONE'"
"$UI" revert gestures; t "gestures off: extension off, its defaults" "$(r $G/pinch-4-finger-gesture)|$(cat "$T/ext/$TGC")|$(st gestures)" "|INACTIVE|missing/off"
# --- the clock: a setting only, off until switched on, through Move Clock or Top Bar Organizer's lists
"$UI" ensure global-menu; t "clock: not installed, not applied" "$(st clock-right)" "missing/on"
"$UI" apply clock-right; t "clock right: Move Clock on" "$(st clock-right)" "kit/on"
"$UI" revert clock-right; t "clock back: Move Clock off" "$(cat "$T/ext/moveclock@kuvaus.org") $(st clock-right)" "INACTIVE missing/off"
TBO=top-bar-organizer-plus@shibasishpaul.github.com K=org.gnome.shell.extensions.top-bar-organizer-plus
mkdir -p "$T/ext/schemas"; cat > "$T/ext/schemas/tbo.gschema.xml" <<XML
<schemalist><schema id="$K" path="/tbo/"><key name="center-box-order" type="as"><default>[]</default></key><key name="right-box-order" type="as"><default>[]</default></key></schema></schemalist>
XML
glib-compile-schemas "$T/ext/schemas"; echo ACTIVE > "$T/ext/$TBO"
tg() { gsettings --schemadir "$T/ext/schemas" get "$K" "$1"; }
gsettings --schemadir "$T/ext/schemas" set "$K" center-box-order "['dateMenu']"; gsettings --schemadir "$T/ext/schemas" set "$K" right-box-order "['a', 'quickSettings']"
t "Top Bar Organizer: clock in the centre is off" "$(st clock-right)" "original/off"
gsettings --schemadir "$T/ext/schemas" monitor "$K" > "$T/mon" & m=$!; sleep 0.5
"$UI" apply clock-right; sleep 0.5; kill $m
t "Top Bar Organizer: never in no list" "$(head -1 "$T/mon" | cut -d: -f1)" "right-box-order"
t "Top Bar Organizer: last in the right box" "$(tg right-box-order) $(tg center-box-order) $(st clock-right)" "['a', 'quickSettings', 'dateMenu'] @as [] kit/on"
gsettings --schemadir "$T/ext/schemas" set "$K" center-box-order "['dateMenu']"
"$UI" apply clock-right; t "Top Bar Organizer: in both lists gets repaired" "$(tg right-box-order) $(tg center-box-order)" "['a', 'quickSettings', 'dateMenu'] @as []"
"$UI" apply clock-right; t "Top Bar Organizer: only once" "$(tg right-box-order)" "['a', 'quickSettings', 'dateMenu']"
"$UI" revert clock-right; t "Top Bar Organizer: back in the centre" "$(tg right-box-order) $(tg center-box-order)" "['a', 'quickSettings'] ['dateMenu']"
rm -f "$T/ext/$TBO"
rm -f "$T/accept" "$T/ext/blur-my-shell@aunetx"
"$UI" apply dock-glass 2>/dev/null; t "cancelled: apply fails" $? 1

# --- admin changes: state from the system files (MBP115_ROOT), the steps run in a terminal (script gives one)
R=$T/root; export MBP115_ROOT=$R
t "lock prompt: needs the login step"   "$(st lock-prompt)" "na/on"
mkdir -p "$R/usr/share/gnome-shell/extensions/mbp115-login@alexg-78"
t "lock prompt: installed, not on"      "$(st lock-prompt)" "original/on"
"$UI" apply lock-prompt; t "lock prompt: on by name" "$(st lock-prompt)" "kit/on"
t "lock prompt: in the extension list"  "$(gsettings get org.gnome.shell enabled-extensions | grep -c mbp115-login)" 1
t "lock prompt: no fingerprint check"   "$(r /org/gnome/login-screen/enable-fingerprint-authentication)" false
"$UI" revert lock-prompt; t "lock prompt: off" "$(st lock-prompt)" "original/off"
t "lock prompt: out of the list"        "$(gsettings get org.gnome.shell enabled-extensions | grep -c mbp115-login)" 0
t "lock prompt: fingerprint check back" "$(r /org/gnome/login-screen/enable-fingerprint-authentication)" ""
# disabled-extensions wins over enabled-extensions: an old entry there keeps the extension off
gsettings set org.gnome.shell disabled-extensions "['other@x', 'mbp115-login@alexg-78']"
"$UI" apply lock-prompt; t "lock prompt: on despite the old entry" "$(st lock-prompt)" "kit/on"
t "lock prompt: out of disabled list"   "$(gsettings get org.gnome.shell disabled-extensions)" "['other@x']"
gsettings set org.gnome.shell disabled-extensions "['mbp115-login@alexg-78']"
t "lock prompt: disabled counts as off" "$(st lock-prompt)" "original/on"
"$UI" revert lock-prompt; gsettings reset org.gnome.shell disabled-extensions
hid=$R/sys/bus/hid/devices/0003:05AC:0274.0001
mkdir -p "$R/etc/alternatives" "$hid"; echo 0d > "$hid/country"
ln -s /usr/share/plymouth/themes/mbp115/mbp115.plymouth "$R/etc/alternatives/default.plymouth"
ln -s /usr/share/gnome-shell/theme/Yaru/gnome-shell-theme.gresource "$R/etc/alternatives/gdm-theme.gresource"
t "boot logo set"                       "$(st boot-logo)" "kit/on"
t "login screen not set"                "$(st login-screen)" "original/on"
t "ISO keyboard, fix not set"           "$(st iso-keys)" "original/on"
echo 21 > "$hid/country"; t "ANSI keyboard: no ISO fix" "$(st iso-keys)" "na/on"; echo 0d > "$hid/country"
K=$T/kit; mkdir -p "$K/tools/login" "$K/tools/keys" "$K/guard"; export MBP115_UI_KIT=$K
for f in tools/login/install.sh tools/keys/install.sh guard/install.sh; do
    printf '#!/bin/bash\necho "%s $*" >> "%s"\n' "$f" "$T/calls" > "$K/$f"; done
printf '#!/bin/bash\n"$@"\n' > "$T/bin/sudo"; chmod +x "$T/bin/sudo"; : > "$T/calls"
"$UI" revert boot-logo </dev/null 2>/dev/null; t "no terminal: refused" $? 1
script -qec "$UI revert boot-logo" /dev/null >/dev/null
t "revert runs the step's remove"       "$(tail -1 "$T/calls")" "tools/login/install.sh remove boot"
t "and remembers off"                   "$(st boot-logo)" "kit/off"
script -qec "$UI apply boot-logo" /dev/null >/dev/null
t "apply: on again, then the step"      "$(st boot-logo) $(tail -1 "$T/calls")" "kit/on tools/login/install.sh "
script -qec "$UI revert iso-keys" /dev/null >/dev/null
t "ISO fix off with sudo"               "$(tail -1 "$T/calls")" "guard/install.sh iso off"
"$UI" ok boot-logo login-screen mac-keyboard iso-keys; t "setup's ensure skips them" $? 0
"$UI" revert --all >/dev/null 2>&1; t "restore all leaves them alone" "$(wc -l < "$T/calls")" 3
# the step change mail: Thunderbird's profile, a terminal without sudo; status 4 = no Thunderbird profile
mkdir -p "$K/tools/mail"
printf '#!/bin/bash\n[ "$1" = status ] && exit "$(cat "%s")"\necho "tools/mail/install.sh $*" >> "%s"\n' "$T/mailst" "$T/calls" \
    > "$K/tools/mail/install.sh"
echo 1 > "$T/mailst"; t "mail: not applied"   "$(st mail)" "original/on"
echo 4 > "$T/mailst"; t "mail: no Thunderbird" "$(st mail)" "na/on"
echo 0 > "$T/mailst"; t "mail: applied, a step without sudo" "$(st mail) $("$UI" list | awk -F'\t' '$1 == "mail" { print $6 }')" "kit/on step"
script -qec "$UI revert mail" /dev/null >/dev/null
t "mail: revert runs remove, then off"  "$(tail -1 "$T/calls") $(st mail)" "tools/mail/install.sh remove original/off"
script -qec "$UI apply mail" /dev/null >/dev/null
t "mail: apply runs the installer"      "$(tail -1 "$T/calls") $(st mail)" "tools/mail/install.sh  kit/on"
# the steps leave a switched-off part alone
mkdir -p "$HOME/.config/mbp115"; echo "mac-keyboard off" >> "$HOME/.config/mbp115/ui-choices"
bash "$kit/tools/keys/install.sh" status; t "keys: switched off counts as done" $? 0
out=$(bash "$kit/tools/keys/install.sh" </dev/null); t "keys: install skips it" "${out%% (*}" "The Mac keyboard is switched off in MacBook Pro Control's settings"

echo "$n checks, $([ $fail = 0 ] && echo all passed || echo FAILURES)"
exit $fail
