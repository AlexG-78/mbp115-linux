#!/bin/bash
# macOS keyboard for GNOME - run as a REGULAR user (sudo only for keyd).
#   bash tools/keys/install.sh            show the planned changes, ask, then apply
#   bash tools/keys/install.sh remove     restore the shortcuts saved before the first install, switch keyd off again
#   bash tools/keys/install.sh status     exit 0 if everything is applied
# Modes:
#   keyd     (offered first) the key remapper keyd (keyd.conf here) makes ⌘ work as Ctrl in apps with Mac copy/paste
#            that also works in terminals, keeps ⌃ a real Ctrl and sends window-manager shortcuts as Super combinations,
#            which this step binds in GNOME.
#   Super    (keyd declined) ⌘ is Super (hid_apple swap_opt_cmd=0), Option is Alt; only window-manager shortcuts change.
#   Control  (keyd declined, xkb option altwin:ctrl_win from GNOME Tweaks) ⌘ sends Ctrl and ⌃ becomes Super
#            (ctrl:swap_lwin_lctl + altwin:ctrl_rwin), so ⌃⌘Q, ⌃⌘F and ⌃←/→/↑ work like on a Mac.
# Previous values are saved in ~/.config/mbp115/keys.backup. Switched off in MacBook Pro Control's settings (page
# Changes, mbp115-ui mac-keyboard), install and status leave the keyboard alone.
# keyd changes the MacBook's internal keyboard only; on another computer desktop.sh writes the Apple keyboards it
# finds to ~/.config/mbp115/keyd-ids (vendor:product, one per line), and keyd changes those instead.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=../answer.sh
. "$here/../answer.sh"
BACKUP=$HOME/.config/mbp115/keys.backup IDS=$HOME/.config/mbp115/keyd-ids
R=${MBP115_ROOT:-}    # test prefix, like the panel's
KEYD_CONF=$R/etc/keyd/mbp115.conf QUIRKS=$R/etc/libinput/local-overrides.quirks
XKB=org.gnome.desktop.input-sources TILE=org.gnome.shell.extensions.tiling-assistant
[ "$(id -u)" -ne 0 ] || { echo "Run without sudo (these are your user settings)"; exit 1; }

# op schema key value|mac shortcut and what it does (drops of absent values are not listed)
SHOTS=(
    "add org.gnome.shell.keybindings screenshot <Shift><Super>3|⇧⌘3  screenshot of the whole screen"
    "add org.gnome.shell.keybindings show-screenshot-ui <Shift><Super>4|⇧⌘4  screenshot of an area (screenshot tool)"
    "add org.gnome.shell.keybindings show-screenshot-ui <Shift><Super>5|⇧⌘5  screenshot tool (screen recording too)"
    "drop org.gnome.shell.extensions.dash-to-dock app-shift-hotkey-3 <Shift><Super>3|     (Ubuntu Dock: frees ⇧⌘3)"
    "drop org.gnome.shell.extensions.dash-to-dock app-shift-hotkey-4 <Shift><Super>4|     (Ubuntu Dock: frees ⇧⌘4)"
    "drop org.gnome.shell.extensions.dash-to-dock app-shift-hotkey-5 <Shift><Super>5|     (Ubuntu Dock: frees ⇧⌘5)"
    "add org.gnome.shell.keybindings toggle-overview <Super>space|⌘Space  search (overview, just type)"
)
LOCK=(
    "add org.gnome.desktop.wm.keybindings toggle-fullscreen <Control><Super>f|⌃⌘F  full screen on/off"
    "add org.gnome.settings-daemon.plugins.media-keys screensaver <Control><Super>q|⌃⌘Q  lock the screen"
)
SPACES=(    # ⌃ arrives as Super in the keyd and Control modes
    "add org.gnome.desktop.wm.keybindings switch-to-workspace-left <Super>Left|⌃←  desktop to the left (Spaces)"
    "drop $TILE tile-left-half <Super>Left|     (Ubuntu tiling: frees ⌃←)"
    "drop org.gnome.mutter.keybindings toggle-tiled-left <Super>Left|     (frees ⌃← from half-screen tiling)"
    "add org.gnome.desktop.wm.keybindings switch-to-workspace-right <Super>Right|⌃→  desktop to the right"
    "drop $TILE tile-right-half <Super>Right|     (Ubuntu tiling: frees ⌃→)"
    "drop org.gnome.mutter.keybindings toggle-tiled-right <Super>Right|     (frees ⌃→ from half-screen tiling)"
    "add org.gnome.shell.keybindings toggle-overview <Super>Up|⌃↑  Mission Control"
    "drop $TILE tile-maximize <Super>Up|     (Ubuntu tiling: frees ⌃↑)"
    "drop org.gnome.desktop.wm.keybindings maximize <Super>Up|     (frees ⌃↑ from maximize)"
)
make_plan() {    # keyd if its config is installed or $1 = keyd, otherwise Control or Super from the xkb options
    CMD=Super MODE=super
    if [ -e "$KEYD_CONF" ] || [ "${1:-}" = keyd ]; then MODE=keyd
    elif gsettings get $XKB xkb-options | grep -qE 'altwin:ctrl_win|ctrl:swap_lwin_lctl'; then CMD=Control MODE=control; fi
    case $MODE in
      keyd) PLAN=(
        "drop $XKB xkb-options altwin:ctrl_win|     (keyboard option altwin:ctrl_win removed, keyd handles ⌘ now)"
        "drop $XKB xkb-options ctrl:swap_lwin_lctl|     (keyboard option ctrl:swap_lwin_lctl removed, keyd handles ⌘ and ⌃ now)"
        "drop $XKB xkb-options altwin:ctrl_rwin|     (keyboard option altwin:ctrl_rwin removed)"
        "${SHOTS[@]}"
        "drop org.gnome.desktop.wm.keybindings switch-input-source <Super>space|     (frees ⌘Space from switching the keyboard layout)"
        "${LOCK[@]}" "${SPACES[@]}"
        "set org.gnome.Ptyxis.Shortcuts paste-clipboard <ctrl><shift>v|<shift>Insert|⌘V  paste in the terminal (Ptyxis)"
      ) ;;
      super) PLAN=(
        "${SHOTS[@]}"
        "add org.gnome.desktop.wm.keybindings close <Super>q|⌘Q  close the window"
        "drop org.gnome.shell.extensions.dash-to-dock shortcut <Super>q|     (Ubuntu Dock: frees ⌘Q)"
        "add org.gnome.desktop.wm.keybindings minimize <Super>m|⌘M  minimize (⌘H already hides)"
        "drop org.gnome.shell.keybindings toggle-message-tray <Super>m|     (notifications stay on ⌘V)"
        "${LOCK[@]}"
      ) ;;
      control) PLAN=(   # ⌘ is Ctrl: ⌘Q/⌘M/⌘W are the apps' own Ctrl shortcuts; ⌃ becomes Super, so ⌃⌘ is Ctrl+Super
        "drop $XKB xkb-options altwin:ctrl_win|⌃  becomes the Super key, ⌘ stays Ctrl (both ⌘ keys)"
        "add $XKB xkb-options ctrl:swap_lwin_lctl|     (keyboard option: left ⌘ and ⌃ swapped)"
        "add $XKB xkb-options altwin:ctrl_rwin|     (keyboard option: right ⌘ as Ctrl)"
        "add org.gnome.shell.keybindings screenshot <Shift><Control>3|⇧⌘3  screenshot of the whole screen"
        "drop org.gnome.shell.keybindings show-screenshot-ui <Shift><Control>3|     (frees ⇧⌘3 from the screenshot tool)"
        "add org.gnome.shell.keybindings show-screenshot-ui <Shift><Control>4|⇧⌘4  screenshot of an area (screenshot tool)"
        "drop org.gnome.shell.keybindings screenshot-window <Shift><Control>4|     (frees ⇧⌘4 from the instant window screenshot)"
        "add org.gnome.shell.keybindings show-screenshot-ui <Shift><Control>5|⇧⌘5  screenshot tool (screen recording too)"
        "drop org.gnome.shell.keybindings show-screen-recording-ui <Shift><Control>5|     (frees ⇧⌘5 from the recording-only tool)"
        "add org.gnome.shell.keybindings toggle-overview <Control>space|⌘Space  search (overview, just type)"
        "${LOCK[@]}" "${SPACES[@]}"
      ) ;;
    esac
    # ⌘Space belongs to Spotlight Search (tools/spotlight) while that extension is enabled
    if spotlight_on; then
        for i in "${!PLAN[@]}"; do [[ ${PLAN[$i]} == *"toggle-overview <$CMD>space"* ]] && unset 'PLAN[i]'; done
    fi
}

has_key() { gsettings writable "$1" "$2" >/dev/null 2>&1; }      # schema missing (e.g. no Ubuntu Dock) -> skip
has() { gsettings get "$1" "$2" | grep -qF "'$3'"; }
spotlight_on() {   # enabled; GNOME keeps it off while disabled-extensions lists it, also when enabled-extensions does
    has org.gnome.shell enabled-extensions mbp115-spotlight@alexg-78 && ! has org.gnome.shell disabled-extensions mbp115-spotlight@alexg-78
}
plan_lines() {   # what the plan changes, as the step lists it: op<TAB>text (no drop of a value that is not there)
    local p op s k a
    for p in "${PLAN[@]}"; do
        read -r op s k a <<<"${p%|*}"; has_key "$s" "$k" && [ -n "${p##*|}" ] || continue
        [ "$op" = drop ] && ! has "$s" "$k" "$a" && continue
        printf '%s\t%s\n' "$op" "${p##*|}"
    done
}
strv_add() {
    local cur; cur=$(gsettings get "$1" "$2")
    case $cur in *"'$3'"*) ;; "@as []"|"[]") gsettings set "$1" "$2" "['$3']" ;; *) gsettings set "$1" "$2" "${cur%]}, '$3']" ;; esac
}
strv_drop() {
    local cur; cur=$(gsettings get "$1" "$2")
    gsettings set "$1" "$2" "$(echo "$cur" | sed "s/, '$3'//; s/'$3', //; s/'$3'//; s/^@as //")"
}
apply() {     # values may contain '|' (Ptyxis trigger alternatives): the description starts after the last one
    local p op s k a
    for p in "${PLAN[@]}"; do
        read -r op s k a <<<"${p%|*}"; has_key "$s" "$k" || continue
        case $op in add) strv_add "$s" "$k" "$a" ;; drop) strv_drop "$s" "$k" "$a" ;; set) gsettings set "$s" "$k" "'$a'" ;; esac
    done
}
keyd_ok() {
    cmp -s <(keyd_conf) "$KEYD_CONF" && grep -qs 'mbp115-keyd' "$QUIRKS" && systemctl is-active -q keyd
}
other_ids() { grep -sxE '[0-9a-f]{4}:[0-9a-f]{4}' "$IDS" | sed 's/^/k:/'; }   # the keyboards of desktop.sh, as keyd ids
keyd_conf() {   # keyd.conf here; with $IDS its [ids] name those keyboards instead of the internal one
    local ids; ids=$(other_ids)
    [ -n "$ids" ] || { cat "$here/keyd.conf"; return; }
    IDS_LINES=$ids awk '/^\[ids\]$/ { print; print "# the Apple keyboards desktop.sh found (~/.config/mbp115/keyd-ids)"
                                       print ENVIRON["IDS_LINES"]; skip = 1; next }
        skip && /^\[/ { skip = 0; print "" } !skip' "$here/keyd.conf"
}
applied() {    # 0 if every planned change is in place
    local p op s k a
    for p in "${PLAN[@]}"; do
        read -r op s k a <<<"${p%|*}"; has_key "$s" "$k" || continue
        case $op in add) has "$s" "$k" "$a" || return 1 ;; drop) has "$s" "$k" "$a" && return 1 ;;
            set) [ "$(gsettings get "$s" "$k")" = "'$a'" ] || return 1 ;; esac
    done
    [ $MODE != keyd ] || keyd_ok
}
keyd_install() {    # sudo: package, config for the internal keyboard (or desktop.sh's), libinput rule
    dpkg -s keyd >/dev/null 2>&1 || sudo apt-get install -y -qq keyd >/dev/null || return 1
    local t; t=$(mktemp) && keyd_conf > "$t" && sudo install -Dm644 "$t" "$KEYD_CONF"; local rc=$?
    rm -f "$t"; [ $rc -eq 0 ] || return 1
    # keyd types through a virtual keyboard; libinput pauses the trackpad while typing only for internal keyboards
    grep -qs 'mbp115-keyd' "$QUIRKS" || printf '%s\n' '# mbp115-keyd begin' '[mbp115 keyd virtual keyboard]' \
        'MatchUdevType=keyboard' 'MatchName=keyd virtual keyboard' 'AttrKeyboardIntegration=internal' '# mbp115-keyd end' \
        | sudo sh -c "mkdir -p ${QUIRKS%/*} && cat >> $QUIRKS" || return 1
    sudo systemctl enable -q keyd && sudo systemctl restart keyd
}

off() { grep -qx "mac-keyboard off" "${XDG_CONFIG_HOME:-$HOME/.config}/mbp115/ui-choices" 2>/dev/null; }

make_plan
case ${1:-install} in
  install)
    off && { echo "The Mac keyboard is switched off in MacBook Pro Control's settings (page Changes)."; exit 0; }
    if [ $MODE != keyd ] && answered; then   # chosen in MacBook Pro Setup (setup.sh --answers)
        [ "$(answer keys.mode)" = keyd ] && make_plan keyd
    elif [ $MODE != keyd ] && [ -t 0 ]; then
        echo "Mac keyboard: ⌘ for app shortcuts (⌘C/⌘V/⌘X also in terminals), ⌃ stays Control (⌃C stops a command),"
        echo "   ⌘←/→ line start/end, ⌥←/→ jump words. Needs the key remapper keyd, a system service (sudo)."
        read -r -p "   Use the Mac keyboard? [Y/n] " a
        [[ ${a:-y} =~ ^[YyJj] ]] && make_plan keyd
    fi
    applied && { echo "macOS shortcuts are already set."; exit 0; }
    echo "These changes will be made (⌘ = Command, ⌥ = Option, ⌃ = Control; existing shortcuts are kept):"
    [ $MODE = keyd ] && echo "   keyd (apt, sudo) with $KEYD_CONF for $([ -n "$(other_ids)" ] \
        && echo "your Apple keyboard ($(other_ids | sed 's/^k://' | paste -sd' '))" || echo "the internal keyboard"), and a libinput rule in $QUIRKS" \
        && echo "        so the trackpad still ignores touches while typing (after logging out once)"
    plan_lines | cut -f2 | sed 's/^/   /'
    case $MODE in
      super) echo "   Already like macOS: ⌘Tab apps, ⌘\` windows of an app, ⌘H hide, F3 Mission Control, F4 Launchpad." ;;
      control) echo "   ⌘ is Ctrl and ⌃ is Super then: ⌘C/⌘V/⌘Q/⌘W work in apps, ⌘C stops a terminal command (⌃C no longer does); ⌥Tab switches apps." ;;
      keyd) echo "   From keyd: ⌘Tab apps, ⌘< windows of an app, ⌘H/⌘M minimize, ⌘↑/↓ top/bottom, ⌥⌫ delete a word, ⌘⌫ delete (Files: Move to Trash; in text one character to the right)."
            echo "   Terminal tabs stay on ⇧⌘T/⇧⌘W (⌘W there is the shell's delete-word). Panic exit: ⌫+Esc+⏎ stops keyd." ;;
    esac
    echo "   Undo: bash tools/keys/install.sh remove"
    if ! answered; then   # with --answers the user saw this list in MacBook Pro Setup and chose it there
        [ -t 0 ] || { echo "Not asking without a terminal - nothing changed."; exit 3; }
        read -r -p "   Apply these changes? [Y/n] " a
        [[ ${a:-y} =~ ^[YyJj] ]] || { echo "Nothing changed."; exit 3; }
    fi
    # save each key the first time the plan touches it: later runs must not overwrite the original values
    mkdir -p "${BACKUP%/*}"; touch "$BACKUP"
    for p in "${PLAN[@]}"; do
        read -r _ s k _ <<<"${p%|*}"
        has_key "$s" "$k" && ! grep -q "^$s $k " "$BACKUP" && echo "$s $k $(gsettings get "$s" "$k")" >> "$BACKUP"
    done
    if [ $MODE = keyd ]; then keyd_install || { echo "keyd could not be set up - nothing else changed."; exit 1; }; fi
    apply
    # tiling-assistant puts back the keys it had cleared for its own Super+arrows when it is next disabled (screen
    # lock), so ⌃←/→/↑ would clash again: restart it now that its own keys are gone, then drop them for good
    if gsettings get $TILE overridden-settings 2>/dev/null | grep -q keybindings; then
        gnome-extensions disable tiling-assistant@ubuntu.com
        for _ in 1 2 3 4 5 6 7 8 9 10; do gsettings get $TILE overridden-settings | grep -q keybindings || break; sleep 0.2; done
        gnome-extensions enable tiling-assistant@ubuntu.com
        apply
    fi
    applied || { echo "Some changes could not be made."; exit 1; }
    echo "Done - the shortcuts work right away."
    [ $MODE = keyd ] && spotlight_on \
        && ! bash "$here/../spotlight/install.sh" status 2>/dev/null && echo "   Spotlight moves to ⌘Space with: ./setup.sh --only spotlight"
    true
    ;;
  remove)
    if [ -e "$KEYD_CONF" ]; then
        sudo rm -f "$KEYD_CONF" && sudo sed -i '/# mbp115-keyd begin/,/# mbp115-keyd end/d' "$QUIRKS" && sudo systemctl restart keyd \
            && echo "keyd no longer changes the keyboard (the keyd package stays installed)."
    fi
    [ -e "$BACKUP" ] || { echo "No backup ($BACKUP) - nothing to restore."; exit 0; }
    while read -r s k v; do has_key "$s" "$k" && gsettings set "$s" "$k" "$v"; done < "$BACKUP"
    rm -f "$BACKUP"
    echo "Previous shortcuts restored."
    ;;
  status) off || applied ;;
  plan) [ "${2:-}" = keyd ] && make_plan keyd; plan_lines | sed -E 's/\t +/\t/' ;;   # for MacBook Pro Setup: plan [keyd|gnome]
  *) echo "Usage: $0 [install|remove|status|plan [keyd|gnome]]"; exit 2 ;;
esac
