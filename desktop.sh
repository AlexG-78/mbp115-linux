#!/bin/bash
# desktop.sh - the kit's macOS look on a regular GNOME desktop: only the steps that leave the hardware alone.
# For a computer that is not the MacBookPro11,5 (setup.sh sets that one up, the look included). Run it as your normal
# user in the GNOME session; every step lists its changes and asks first, sudo only for packages and keyd.
#
#   ./desktop.sh                     run every step that is not done yet
#   ./desktop.sh --status            the state of each step (changes nothing, no password)
#   ./desktop.sh --dry-run           the same, plus what a run would do
#   ./desktop.sh --only theme,keys   only these steps
#   ./desktop.sh --again theme       run these steps even if they are done (also after a kit update)
#   ./desktop.sh --remove STEP       undo a step
#   ./desktop.sh --changes           the single desktop changes and their state (switch one with mbp115-ui apply|revert ID)
#
# Steps:
#   theme      MacTahoe theme, icons, cursors, sounds, blue accent, slim title bars, Quick Settings, Dock like macOS,
#              app menus in the menu bar, banners top right, disks on the desktop, Blur my Shell (tools/theme)
#   desktop    mbp115 Desktop, the parts of MacBook Pro Control that need no MacBook: the Apple menu, windows reopen
#              at login, a warning for disks pulled out, top-bar size, a settings window with the page Changes (tools/desktop)
#   keys       Mac keyboard via keyd and Mac shortcuts; only with an Apple keyboard attached (tools/keys)
#   mail       Thunderbird like Apple's Mail (tools/mail)
#   spotlight  Spotlight Search on ⌘Space; needs GNOME 51 (Ubuntu 26.10)
#   login      boot logo and login screen; needs GNOME 51 (Ubuntu 26.10)
# Left out because they are for the MacBook's hardware: base touchpad panel mbpfan prochot igpu kernel dgpu-off check.
# The four-finger trackpad gestures of the theme step stay off without a touchpad. Where a step points to MacBook
# Pro Control's settings (page Changes), use mbp115 Desktop's settings (step desktop), or ./desktop.sh --changes and
# mbp115-ui. Log: ~/.local/state/mbp115/desktop.log
set -uo pipefail
KIT=$(cd "$(dirname "$0")" && pwd)
STEPS=(theme desktop keys mail spotlight login)

STATUS=no DRY=no CHANGES=no ONLY="" AGAIN="" REMOVE=""
while [ $# -gt 0 ]; do
    case $1 in
        --status) STATUS=yes ;;
        --dry-run) DRY=yes ;;
        --changes) CHANGES=yes ;;
        --only) ONLY=${2:?}; shift ;;
        --again) AGAIN=${2:?}; shift ;;
        --remove) REMOVE=${2:?}; shift ;;
        -h|--help) sed -n '2,/^set -/{/^#/p}' "$0"; exit 0 ;;
        *) echo "Unknown option: $1 (see --help)"; exit 2 ;;
    esac
    shift
done
[ -z "$AGAIN" ] || ONLY=${ONLY:+$ONLY,}$AGAIN
IFS=, read -ra names <<<"$ONLY,$REMOVE"
for s in "${names[@]}"; do
    [ -z "$s" ] || { [[ " ${STEPS[*]} " == *" $s "* && $s != *" "* ]]; } || { echo "Unknown step: $s (steps: ${STEPS[*]})"; exit 2; }
done
[ "$(id -u)" -ne 0 ] || { echo "Run as your normal user, not with sudo (the steps configure your desktop session)"; exit 1; }

c_ok=$'\342\234\205' c_bad=$'\342\235\214' c_wait=$'\342\217\263' c_skip=$'\342\236\226' c_upd=$'\360\237\224\204'
say()  { printf '\n\033[1m== %s\033[0m\n' "$*"; }
note() { printf '   %s\n' "$*"; }
LOG=${XDG_STATE_HOME:-$HOME/.local/state}/mbp115/desktop.log
CONF=${XDG_CONFIG_HOME:-$HOME/.config}/mbp115   # mbp115-ui's choices
IDS=$HOME/.config/mbp115/keyd-ids                # read by tools/keys/install.sh
UI=$KIT/tools/ui/mbp115-ui
GNOME=$(LC_ALL=C gnome-shell --version 2>/dev/null | sed -n 's/^GNOME Shell \([0-9]*\).*/\1/p')
wanted() { [ -z "$ONLY" ] || [[ ",$ONLY," == *",$1,"* ]]; }
EXT=$HOME/.local/share/gnome-shell/extensions DESK=mbp115-desktop@alexg-78
newer_than_shell() {   # installed after gnome-shell started: it runs the old code until the next login
    local pid; pid=$(pgrep -xu "$USER" gnome-shell | head -1); [ -n "$pid" ] || return 1
    [ "$(stat -c %Y "$1" 2>/dev/null || echo 0)" -gt $(( $(date +%s) - $(ps -o etimes= -p "$pid") )) ]
}

# Spotlight Search is its own repository; setup.sh pins the commit, the step clones it into tools/spotlight (gitignored)
SPOT_REPO=$(sed -n 's/^SPOT_REPO=\([^ ]*\).*/\1/p' "$KIT/setup.sh")
SPOT_REV=$(sed -n 's/.*SPOT_REV=\([0-9a-f]*\).*/\1/p' "$KIT/setup.sh")
fetched() { [ -e "$KIT/tools/spotlight/.git" ] && [ "$(git -C "$KIT/tools/spotlight" rev-parse HEAD 2>/dev/null)" = "$SPOT_REV" ]; }
fetch() {   # exactly the pinned commit, shallow
    local d=$KIT/tools/spotlight
    fetched && return 0
    [ -n "$SPOT_REPO" ] && [ -n "$SPOT_REV" ] || { echo "No Spotlight Search commit pinned in setup.sh."; return 1; }
    { [ -e "$d/.git" ] || git init -q "$d"; } && git -C "$d" fetch -q --depth 1 "$SPOT_REPO" "$SPOT_REV" && git -C "$d" checkout -q FETCH_HEAD \
        || { echo "Cannot fetch $SPOT_REPO at ${SPOT_REV:0:7} (no network?)"; return 1; }
}
needs51() {   # spotlight and login use GNOME 51's shell API (on GNOME 50 the extensions would not load)
    [ "${GNOME:-0}" -ge 51 ] && return 0
    echo "n/a (needs GNOME 51 / Ubuntu 26.10, here ${GNOME:-?})"; return 1
}
apple_keyboards() {   # vendor:product of every Apple keyboard attached (USB 05ac, Bluetooth 004c), as keyd names them
    awk '/^I:/ { v = p = ""; for (i = 2; i <= NF; i++) { if ($i ~ /^Vendor=/) v = substr($i, 8); if ($i ~ /^Product=/) p = substr($i, 9) } }
         /^N:/ { kb = /[Kk]eyboard/ }
         /^H:/ && /[= ]kbd( |$)/ && kb && (v == "05ac" || v == "004c") { print v ":" p }' /proc/bus/input/devices 2>/dev/null | sort -u
}
save_ids() {   # the keyboards keyd changes: the ones saved before and the ones attached now
    local now; now=$({ cat "$IDS" 2>/dev/null; apple_keyboards; } | grep -xE '[0-9a-f]{4}:[0-9a-f]{4}' | sort -u)
    [ -n "$now" ] && mkdir -p "${IDS%/*}" && printf '%s\n' "$now" > "$IDS"
}
has_touchpad() { udevadm info --export-db 2>/dev/null | grep -qx 'E: ID_INPUT_TOUCHPAD=1'; }
gestures_stay_off() {   # no touchpad: the theme step leaves Touchpad Gesture Customization out (unless you set it up before)
    ! has_touchpad && ! grep -qs touchpad-gesture-customization "$CONF/ui-applied"
}

# ---------------------------------------------------------------------------------------------------
# Each step: <step>_state prints done | pending-reboot | pending-logout | todo | update | n/a (+ reason)
#            <step>_run   runs the step's installer: 0 done, 3 not changed (you said no), else failed
stale() { [ -e "$1" ] && echo "update ($2)" || echo "todo"; }   # stale <its backup> <why>: installed once, differs now

theme_state() { bash "$KIT/tools/theme/install.sh" status && echo "done" || stale "$HOME/.config/mbp115/theme.backup" "look differs from the kit"; }
theme_run() {
    if gestures_stay_off; then bash "$UI" choose gestures off; note "No touchpad: the four-finger gestures stay off (mbp115-ui apply gestures)."; fi
    bash "$KIT/tools/theme/install.sh"
}

desktop_state() {   # like setup.sh's panel step
    [ -d "$EXT/mbp115-panel@alexg-78" ] && { echo "n/a (MacBook Pro Control has it)"; return; }
    if bash "$KIT/tools/desktop/install.sh" status; then
        LC_ALL=C gnome-extensions info $DESK 2>/dev/null | grep -qE 'State: *(ACTIVE|ENABLED)' || { echo pending-logout; return; }
        newer_than_shell "$EXT/$DESK/extension.js" && { echo "pending-logout (new version)"; return; }
        echo "done"; return
    fi
    [ -e "$EXT/$DESK" ] && echo "update (newer mbp115 Desktop in the kit)" || echo todo
}
desktop_run() { bash "$KIT/tools/desktop/install.sh"; }

keys_state() {
    bash "$KIT/tools/keys/install.sh" status && { echo "done"; return; }
    [ -s "$IDS" ] || [ -n "$(apple_keyboards)" ] || { echo "n/a (no Apple keyboard attached)"; return; }
    stale "$HOME/.config/mbp115/keys.backup" "shortcuts differ from the kit"
}
keys_run() { save_ids; bash "$KIT/tools/keys/install.sh"; }

mail_state() {
    bash "$KIT/tools/mail/install.sh" status; case $? in
        0) echo "done" ;;
        4) echo "n/a (start Thunderbird once first)" ;;
        *) stale "$HOME/.config/mbp115/mail.backup.json" "Mail look" ;;
    esac
}
mail_run() { bash "$KIT/tools/mail/install.sh"; }   # also 3 while Thunderbird stays open

spotlight_state() {
    needs51 || return 0
    if fetched && bash "$KIT/tools/spotlight/install.sh" status; then
        gnome-extensions info mbp115-spotlight@alexg-78 >/dev/null 2>&1 && echo "done" || echo pending-logout   # the shell knows it after a login
        return
    fi
    [ -e "$HOME/.local/share/gnome-shell/extensions/mbp115-spotlight@alexg-78" ] && echo "update (spotlight-search ${SPOT_REV:0:7})" || echo "todo"
}
spotlight_run() { fetch && bash "$KIT/tools/spotlight/install.sh"; }

login_state() {
    needs51 || return 0
    bash "$KIT/tools/login/install.sh" status && echo "done" || stale /var/lib/mbp115/login/alternatives "login screen differs from the kit"
}
login_run() { bash "$KIT/tools/login/install.sh"; }

state_of() { "$1_state" 2>/dev/null; }
describe() {
    case $1 in
        theme) echo "macOS look: MacTahoe theme, icons, cursors, sounds, Dock, app menus, banners (+ Inter, Magic Lamp, Blur my Shell)" ;;
        desktop) echo "Apple menu, windows reopen at login, warning for disks pulled out, top-bar size; settings with the page Changes" ;;
        keys) echo "Mac keyboard (keyd: ⌘C/⌘V, ⌃ as Control) and shortcuts: screenshots, search, Spaces, lock" ;;
        mail) echo "Thunderbird like Mail: grey sidebar, plain message list, icon toolbar, coloured window buttons" ;;
        spotlight) echo "Spotlight Search on ⌘Space: apps, files, settings, actions, calculator" ;;
        login) echo "boot logo and progress bar (Plymouth), login screen with your picture (GDM)" ;;
    esac
}
print_status() {
    printf '\n%-9s %-48s %s\n' STEP STATE DESCRIPTION
    for s in "${STEPS[@]}"; do
        st=$(state_of "$s")
        case $st in done*) i=$c_ok ;; pending*) i=$c_wait ;; n/a*) i=$c_skip ;; update*) i=$c_upd ;; *) i=$c_bad ;; esac
        printf '%-9s %s %-46s %s\n' "$s" "$i" "${st:0:46}" "$(describe "$s")"
    done
}
ui_cmd() {   # the theme step installs it to ~/.local/bin; before that, the kit's copy
    [ -x "$HOME/.local/bin/mbp115-ui" ] && { echo mbp115-ui; return; }
    [ "$PWD" = "$KIT" ] && echo "bash tools/ui/mbp115-ui" || echo "bash $UI"
}
print_changes() {   # mbp115-ui's list, without what only the MacBook has
    local id group state choice title kind hide=" lock-prompt iso-keys "
    [ "${GNOME:-0}" -ge 51 ] || hide+="boot-logo login-screen "
    printf '\n%-15s %-9s %s\n' CHANGE STATE TITLE
    bash "$UI" list | while IFS=$'\t' read -r id group state choice title kind; do
        [[ $hide == *" $id "* ]] && continue
        [ "$choice" = off ] && state=off   # also when its extension was never installed (missing)
        printf '%-15s %-9s %s\n' "$id" "$state" "$title"
    done
    cat <<TXT

kit: set by the kit   original: yours, never set   off: switched off by you   changed: you changed it since
missing: its extension is not installed or off   update: an older kit value   na: needs something that is not here
Switch one on:   $(ui_cmd) apply ID
Switch one off:  $(ui_cmd) revert ID
(mac-keyboard, mail, boot-logo and login-screen run their step in this terminal and ask first)
TXT
}
remove_step() {
    case $1 in
        theme|desktop|mail|login) bash "$KIT/tools/$1/install.sh" remove ;;
        keys) bash "$KIT/tools/keys/install.sh" remove && rm -f "$IDS" ;;
        spotlight) fetch && bash "$KIT/tools/spotlight/install.sh" remove ;;
    esac
}

# ---------------------------------------------------------------------------------------------------
if [ "$STATUS" = yes ]; then print_status; exit 0; fi
if [ "$CHANGES" = yes ]; then print_changes; exit 0; fi

# shellcheck disable=SC1091
. /etc/os-release
model=$(cat /sys/class/dmi/id/product_name 2>/dev/null)
if [ "$model" = MacBookPro11,5 ]; then
    echo "This is the MacBookPro11,5: ./setup.sh sets it up, the look included (only the look: ./setup.sh --only theme)."; exit 1
fi
[[ ${XDG_CURRENT_DESKTOP:-} == *GNOME* ]] || { echo "Run this inside your GNOME session (it sets up GNOME)."; exit 1; }
command -v apt-get >/dev/null || { echo "The steps install their packages with apt: Ubuntu (or Debian) only."; exit 1; }

if [ -n "$REMOVE" ]; then
    [ "$DRY" != yes ] || { echo "Dry run: $REMOVE not removed."; exit 0; }
    exec 9>"${XDG_RUNTIME_DIR:-/tmp}/mbp115-setup.lock"
    flock -n 9 || { echo "setup.sh or desktop.sh is already running."; exit 5; }
    remove_step "$REMOVE" && echo "$c_ok $REMOVE removed."
    exit
fi

if [ "$DRY" != yes ]; then
    mkdir -p "${LOG%/*}"
    exec > >(tee -a "$LOG") 2>&1
    exec 9>"${XDG_RUNTIME_DIR:-/tmp}/mbp115-setup.lock"   # the same lock as setup.sh: one run at a time
    flock -n 9 || { echo "setup.sh or desktop.sh is already running."; exit 5; }
    export MBP115_UI_WAIT=${MBP115_UI_WAIT:-300}   # GNOME's extension dialogs: 5 minutes to click
fi
echo "=== desktop.sh $(date '+%F %T')  kit $KIT"
say "Preflight"
note "Computer: $(cat /sys/class/dmi/id/sys_vendor 2>/dev/null) ${model:-unknown}, ${PRETTY_NAME:-Linux}, GNOME ${GNOME:-?}"
if [ "${GNOME:-0}" -lt 50 ]; then
    note "$c_bad Written for GNOME 50 and 51 (Ubuntu 26.04 and 26.10); GNOME ${GNOME:-?} is untested."
    if [ "$DRY" != yes ]; then
        read -r -p "   Continue anyway? [y/N] " a || exit 1
        [[ $a =~ ^[YyJj] ]] || exit 1
    fi
fi
if [ "$DRY" = yes ]; then
    print_status
    echo
    if wanted theme; then
        if gestures_stay_off; then note "theme: the four-finger trackpad gestures stay off (no touchpad)."
        else note "theme: with the four-finger trackpad gestures (touchpad found, or set up before)."; fi
    fi
    if wanted keys; then
        k=$({ cat "$IDS" 2>/dev/null; apple_keyboards; } | sort -u | paste -sd' ')
        [ -z "$k" ] || note "keys: keyd would change the Apple keyboard(s) $k."
    fi
    echo; echo "Dry run: nothing changed."; exit 0
fi
note "The steps point to MacBook Pro Control's settings (page Changes): on this computer mbp115 Desktop's settings (step desktop),"
note "or ./desktop.sh --changes and $(ui_cmd)."

print_status
need_logout=no need_reboot=no ok=() failed=() skipped=()
for s in "${STEPS[@]}"; do
    wanted "$s" || continue
    st=$(state_of "$s")
    case $st in
        n/a*) st=${st#n/a (}; note "$c_skip $s: ${st%)}"; continue ;;
        done*) [[ ",$AGAIN," == *",$s,"* ]] || continue ;;
        pending-reboot*) need_reboot=yes; continue ;;
        pending-logout*) need_logout=yes; continue ;;
    esac
    say "$s - $(describe "$s")"
    "${s}_run"; rc=$?
    if [ $rc -eq 3 ]; then
        note "$s: not changed"; skipped+=("$s")
    elif [ $rc -eq 0 ]; then
        st=$(state_of "$s")
        case $st in pending-reboot*) need_reboot=yes ;; pending-logout*) need_logout=yes ;; esac
        [ "$s" = login ] && need_reboot=yes   # boot logo and login screen show at the next start
        note "$c_ok $s: $st"; ok+=("$s")
    else
        note "$c_bad $s failed - see the output above and ${LOG/#"$HOME"/\~}"; failed+=("$s")
    fi
done

print_status
echo
[ ${#ok[@]} -eq 0 ] || echo "$c_ok Done: ${ok[*]}"
[ ${#skipped[@]} -eq 0 ] || echo "$c_skip Not changed: ${skipped[*]}"
if [ ${#failed[@]} -gt 0 ]; then
    echo "$c_bad Failed: ${failed[*]}. Fix the cause and run ./desktop.sh again (it continues where it stopped)."; exit 1
fi
if [ "$need_reboot" = yes ]; then echo "$c_wait Restart the computer: the boot logo and login screen show then."
elif [ "$need_logout" = yes ]; then echo "$c_wait Log out and back in once: new extensions load at login."; fi
echo "Single changes: ./desktop.sh --changes. Undo a step: ./desktop.sh --remove STEP"
