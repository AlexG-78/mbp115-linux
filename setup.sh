#!/bin/bash
# setup.sh - one-click setup: Ubuntu 26.10 on a MacBookPro11,5 (MacBook Pro Retina 15", Mid 2015,
# Core i7 + Radeon R9 M370X) with everything working the way macOS does it.
#
#   ./setup.sh                 run every step that is not done yet; asks before each one
#   ./setup.sh --yes           confirm the steps up front (keys/theme/spotlight still ask; sudo password needed;
#                              never reboots or logs out by itself)
#   ./setup.sh --status        show which steps are done
#   ./setup.sh --dry-run       show what would run, change nothing (no password needed)
#   ./setup.sh --only kernel,touchpad    run only these steps
#   ./setup.sh --skip igpu,dgpu-off      skip these steps
#
# Steps (in order):
#   base      boot parameters, Wi-Fi/USB/sleep fixes, FaceTime camera (DKMS), sleep guard, build tools,
#             kernel update watcher (mbp115-kernel: notifies, builds only when you click/confirm)
#   kernel    build + install the patched kernel (exact Ubuntu kernel + patches/), ~1-1.5 h, then reboot
#   mbpfan    fan control that understands the Linux >= 7.3 applesmc interface
#   prochot   watcher that stops the SMC from pinning the CPU to 800 MHz
#   touchpad  macOS-like pointer curve, scroll factor, 3-finger drag (log out/in afterwards)
#   panel     top-bar menu: sensors, fans, Radeon, brightness, kernel updates; settings window (log out/in)
#   keys      Mac keyboard via keyd (⌘C/⌘V, ⌃ as Control) and shortcuts (⇧⌘3/4/5, ⌘Space, ⌃⌘Q); lists them, always asks  [optional]
#   theme     macOS look: MacTahoe theme, icons, cursors, elementary sounds; lists it and always asks  [optional]
#   login     Mac-like boot logo (Plymouth) and login screen picture (GDM); lists it and always asks  [optional]
#   spotlight Spotlight Search on ⌘Space, its app view on F4; lists it and always asks  [optional]
#   mail      Thunderbird like Apple's Mail: look, toolbar, sidebar; lists it and always asks  [optional]
#   igpu      desktop on the Intel GPU like macOS (firmware switch), then reboot          [optional]
#   dgpu-off  keep the Radeon powered off unless needed (games, external displays)       [optional]
#   lookfeel  apply the look & feel profile in tools/lookfeel/profile/ if present         [optional]
#   check     full system check (tools/mbp115-check)
#
# Up to two reboots and one logout are needed. setup.sh remembers where it stopped and opens itself
# in a terminal again after the next login. Log: ~/.local/state/mbp115/setup.log
set -uo pipefail
KIT=$(cd "$(dirname "$0")" && pwd)
STATE=/var/lib/mbp115/setup
AUTOSTART=$HOME/.config/autostart/mbp115-setup.desktop
RESUMER=$HOME/.local/share/mbp115/resume-setup.sh
STEPS=(base kernel mbpfan prochot touchpad panel keys theme login spotlight mail igpu dgpu-off lookfeel check)

YES=no DRY=no STATUS=no ONLY="" SKIP="" RESUMED=no
while [ $# -gt 0 ]; do
    case $1 in
        --yes|-y) YES=yes ;;
        --dry-run) DRY=yes ;;
        --status) STATUS=yes ;;
        --only) ONLY=${2:?}; shift ;;
        --skip) SKIP=${2:?}; shift ;;
        --resume) RESUMED=yes ;;       # started by the autostart entry after a reboot/logout
        -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
        *) echo "Unknown option: $1 (see --help)"; exit 2 ;;
    esac
    shift
done
[ "$(id -u)" -ne 0 ] || { echo "Run as your normal user, not with sudo (some steps configure your desktop session)"; exit 1; }

c_ok=$'\342\234\205' c_bad=$'\342\235\214' c_wait=$'\342\217\263' c_skip=$'\342\236\226' c_upd=$'\360\237\224\204'
say()  { printf '\n\033[1m== %s\033[0m\n' "$*"; }
note() { printf '   %s\n' "$*"; }
LOG=${XDG_STATE_HOME:-$HOME/.local/state}/mbp115/setup.log   # XDG: logs are state, not documents in ~
apt_busy() {   # an installation that holds dpkg's lock is running; unattended-upgrade-shutdown waits all session long
    pgrep -x 'apt|apt-get|aptitude|dpkg' >/dev/null || pgrep -f '^/usr/bin/python3 /usr/bin/unattended-upgrade( |$)' >/dev/null   # and installs nothing
}
apt_wait() {   # another software installation (unattended-upgrades after boot, apt) holds dpkg's lock: wait, not fail
    local i
    for ((i = 0; i < 120; i++)); do
        apt_busy || return 0
        [ "$i" -eq 0 ] && note "$c_wait Waiting for another software installation to finish (apt/dpkg) ..."
        sleep 5
    done
    note "$c_bad Still busy after 10 minutes; trying anyway."
}
ask()  {   # ask "question" default(y|n) -> 0 = yes
    local q=$1 d=${2:-y} a
    [ "$YES" = yes ] && { [ "$d" = y ]; return; }
    read -r -p "   $q [$([ "$d" = y ] && echo Y/n || echo y/N)] " a
    a=${a:-$d}; [[ $a =~ ^[YyJj] ]]
}
wanted() {  # step selected by --only/--skip?
    local s=$1
    [ -n "$ONLY" ] && [[ ",$ONLY," != *",$s,"* ]] && return 1
    [[ ",$SKIP," == *",$s,"* ]] && return 1
    return 0
}
mark()   { sudo mkdir -p "$STATE" && sudo touch "$STATE/$1"; }
marked() { [ -e "$STATE/$1" ]; }
unmark() { sudo rm -f "$STATE/$1"; }

k=$(uname -r)
newest_generic() { ls /boot/vmlinuz-*-generic 2>/dev/null | sed 's|/boot/vmlinuz-||; s|-generic$||' | sort -V | tail -1; }
patchset() { cat "$KIT"/patches/*.patch | sha256sum | cut -c1-16; }
boot_gpu() {
    local d; for d in /sys/bus/pci/devices/*; do
        [ "$(cat "$d/boot_vga" 2>/dev/null)" = 1 ] && { [ "$(cat "$d/vendor")" = 0x8086 ] && echo intel || echo radeon; return; }
    done; echo unknown
}

# outdated "src dst" ... -> 0 if an installed copy is missing or differs from the kit (kit was updated)
outdated() {
    local pair src dst
    for pair in "$@"; do
        src=$KIT/${pair%% *}; dst=${pair#* }
        cmp -s "$src" "$dst" || return 0
    done
    return 1
}
BASE_FILES=("tools/mbp115-check /usr/local/bin/mbp115-check" "guard/mbp115-sleep-guard /usr/local/sbin/mbp115-sleep-guard"
    "guard/mbp115-sleep-guard.service /etc/systemd/system/mbp115-sleep-guard.service"
    "guard/90-mbp115-guard.rules /etc/udev/rules.d/90-mbp115-guard.rules"
    "guard/zz-mbp115-kernel-check /etc/kernel/postinst.d/zz-mbp115-kernel-check"
    "guard/62-mbp115-lid /usr/lib/systemd/system-sleep/62-mbp115-lid"
    "guard/63-mbp115-sdcard /usr/lib/systemd/system-sleep/63-mbp115-sdcard"
    "guard/60-mbp115-power.conf /etc/sysctl.d/60-mbp115-power.conf"
    "tools/mbp115-set-default /usr/local/sbin/mbp115-set-default"
    "tools/kernel/mbp115-kernel /usr/local/bin/mbp115-kernel"
    "tools/kernel/mbp115-kernel-watch.service /etc/systemd/user/mbp115-kernel-watch.service"
    "tools/kernel/mbp115-kernel-watch.timer /etc/systemd/user/mbp115-kernel-watch.timer"
    "ubuntu/build-kernel-mbp115.sh /usr/local/share/mbp115/ubuntu/build-kernel-mbp115.sh"
    "tools/mbp115-cleanup.sh /usr/local/share/mbp115/tools/mbp115-cleanup.sh")
for p in "$KIT"/patches/*.patch; do BASE_FILES+=("patches/${p##*/} /usr/local/share/mbp115/patches/${p##*/}"); done
PROCHOT_FILES=("tools/prochot/mbp115-prochot /usr/local/sbin/mbp115-prochot" "tools/prochot/60-mbp115-prochot /usr/lib/systemd/system-sleep/60-mbp115-prochot"
    "tools/prochot/mbp115-prochot.service /etc/systemd/system/mbp115-prochot.service")
IGPU_FILES=("tools/igpu/mbp115-gpu /usr/local/sbin/mbp115-gpu" "tools/igpu/61-mbp115-dgpu /usr/lib/systemd/system-sleep/61-mbp115-dgpu"
    "tools/igpu/61-mbp115-mutter-primary.rules /etc/udev/rules.d/61-mbp115-mutter-primary.rules"
    "tools/igpu/mbp115-dgpu-off.service /etc/systemd/system/mbp115-dgpu-off.service"
    "tools/igpu/mbp115-gpu-rescue.service /etc/systemd/system/mbp115-gpu-rescue.service")
PANEL_FILES=("tools/panel/mbp115-ctl /usr/local/libexec/mbp115/mbp115-ctl"
    "tools/panel/mbp115-bootgpu /usr/local/libexec/mbp115/mbp115-bootgpu"
    "tools/panel/io.github.alexg78.mbp115.policy /usr/local/share/polkit-1/actions/io.github.alexg78.mbp115.policy"
    "tools/panel/mbp115-fnmode.service /etc/systemd/system/mbp115-fnmode.service")
while IFS= read -r f; do
    PANEL_FILES+=("${f#"$KIT"/} $HOME/.local/share/gnome-shell/extensions/mbp115-panel@alexg-78/${f#*/mbp115-panel@alexg-78/}")
done < <(find "$KIT/tools/panel/extension/mbp115-panel@alexg-78" -type f | sort)
# mbp115-ui, the desktop changes one by one (also installed by the theme step)
PANEL_FILES+=("tools/ui/mbp115-ui $HOME/.local/bin/mbp115-ui")
for f in "$KIT"/tools/ui/*.css; do PANEL_FILES+=("${f#"$KIT"/} $HOME/.local/share/mbp115/ui/${f##*/}"); done
# gnome-shell keeps the old touchpad library and extension code until the next login
shell_started() {
    local pid; pid=$(pgrep -xu "$USER" gnome-shell | head -1)
    [ -n "$pid" ] && echo $(( $(date +%s) - $(ps -o etimes= -p "$pid") ))   # etimes: seconds since start, locale-proof
}
newer_than_shell() {   # file(s) installed after gnome-shell started
    local t f; t=$(shell_started) || return 1; [ -n "$t" ] || return 1
    for f in "$@"; do [ -e "$f" ] && [ "$(stat -c %Y "$f")" -gt "$t" ] && return 0; done
    return 1
}
# Spotlight Search and the trackpad parts are their own repositories; their steps clone them into tools/ (gitignored)
SPOT_REPO=https://github.com/AlexG-78/spotlight-search   SPOT_REV=48c94a11961fd78652a5ff14ca3a56930dd312f5
TOUCH_REPO=https://github.com/AlexG-78/maclike-trackpad  TOUCH_REV=49756c7c4eb0d17bf9cb793109cd8e00a5be36d0
fetched() { [ -e "$KIT/tools/$1/.git" ] && [ "$(git -C "$KIT/tools/$1" rev-parse HEAD 2>/dev/null)" = "$2" ]; }   # fetched <dir> <rev>
fetch() {   # fetch <dir> <repo> <rev>: exactly that commit into tools/<dir>, shallow
    local d=$KIT/tools/$1
    fetched "$1" "$3" && return 0
    command -v git >/dev/null || sudo apt-get install -y -qq git >/dev/null || return 1
    { [ -e "$d/.git" ] || git init -q "$d"; } && git -C "$d" fetch -q --depth 1 "$2" "$3" && git -C "$d" checkout -q FETCH_HEAD \
        || { echo "Cannot fetch $2 at ${3:0:7} (private repository? then: gh auth login && gh auth setup-git)"; return 1; }
}

# ---------------------------------------------------------------------------------------------------
# Each step: <step>_state prints done | pending-reboot | pending-logout | todo | n/a (+ reason)
#            <step>_run   does the work and returns 0 on success

base_state() {
    bash "$KIT/upgrade/grub-params.sh" active || { echo todo; return; }
    [ -x /usr/lib/systemd/system-sleep/50-mbp115 ] && [ -e /etc/NetworkManager/conf.d/99-mbp115.conf ] \
        && [ -x /usr/local/sbin/mbp115-sleep-guard ] && [ -x /usr/local/bin/mbp115-check ] || { echo todo; return; }
    outdated "${BASE_FILES[@]}" && { echo "update (newer tools in the kit)"; return; }
    bash "$KIT/upgrade/facetimehd.sh" status || { echo "update (camera driver)"; return; }
    bash "$KIT/upgrade/grub-params.sh" status || { echo "update (kernel parameters in /etc/default/grub)"; return; }
    # /etc/mbp115/iso-off: switched off in MacBook Pro Control's settings (page Changes)
    grep -qs '^0d$' /sys/bus/hid/devices/*:05AC:*/country && ! grep -qs 'iso_layout=1' /etc/modprobe.d/mbp115-hid-apple.conf \
        && [ ! -e /etc/mbp115/iso-off ] && { echo "update (ISO keyboard: ^ and < swapped)"; return; }
    grep -qw intel_iommu=off /proc/cmdline && echo "done" || echo pending-reboot
}
base_run() {
    if [[ $(base_state) == update* ]]; then       # only refresh the installed tools
        sudo bash "$KIT/guard/install.sh" >/dev/null && sudo install -Dm755 "$KIT/tools/mbp115-check" /usr/local/bin/mbp115-check \
            && sudo bash "$KIT/tools/kernel/install.sh" \
            && { bash "$KIT/upgrade/facetimehd.sh" status || sudo bash "$KIT/upgrade/facetimehd.sh"; } \
            && { bash "$KIT/upgrade/grub-params.sh" status || sudo bash "$KIT/upgrade/grub-params.sh"; }
        return
    fi
    sudo MBP115_SETUP=1 bash "$KIT/upgrade/3-setup-2610.sh" || return 1
    sudo install -Dm755 "$KIT/tools/mbp115-check" /usr/local/bin/mbp115-check
    sudo bash "$KIT/tools/kernel/install.sh"
}

kernel_state() {
    local v krel; v=$(newest_generic); krel=$v-mbp
    [ -n "$v" ] || { echo "n/a no -generic kernel installed"; return; }
    if marked "kernel-stock-ok-$v"; then echo "done (stock $v already has all fixes)"; return; fi
    [ -e "/boot/vmlinuz-$krel" ] || { echo "todo (build $krel from $v)"; return; }
    # no fingerprint: built before fingerprints existed, so it also lacks patch 0005
    if [ "$(cat "/etc/mbp115/patchset-$krel" 2>/dev/null)" != "$(patchset)" ]; then
        echo "todo (rebuild $krel: patches/ changed)"; return
    fi
    [ "$k" = "$krel" ] && echo "done" || echo "pending-reboot (installed $krel, running $k)"
}
kernel_run() {
    local v; v=$(newest_generic)
    local free; free=$(df -BG --output=avail "$HOME" | tail -1 | tr -dc 0-9)
    [ "${free:-0}" -ge 20 ] || { note "Need ~20 GB free in $HOME for the kernel build, have ${free} GB."; return 1; }
    [ "$(cat /sys/class/power_supply/ADP1/online 2>/dev/null)" = 1 ] || note "Tip: connect the power adapter - the build takes 1-1.5 h at full load."
    note "Building the kernel for $v. This takes about 1-1.5 hours; the fans will be loud."
    local out; out=$(mktemp)
    KVER=$v bash "$KIT/ubuntu/build-kernel-mbp115.sh" build 2>&1 | tee "$out"; local rc=${PIPESTATUS[0]}
    if grep -q 'Nothing to apply' "$out"; then rm -f "$out"; mark "kernel-stock-ok-$v"; note "Stock kernel $v already contains all fixes."; return 0; fi
    rm -f "$out"; [ "$rc" -eq 0 ] || return 1
    sudo KVER="$v" bash "$KIT/ubuntu/build-kernel-mbp115.sh" install || return 1
    ask "Delete the kernel build tree now (frees ~10-15 GB; the .debs are kept)?" y && bash "$KIT/tools/mbp115-cleanup.sh" --apply
    return 0
}

mbpfan_state() {
    if ! compgen -G '/sys/devices/platform/applesmc.768/hwmon/hwmon*/fan1_target' >/dev/null; then
        echo "n/a (old applesmc ABI: stock mbpfan works)"; return; fi
    [ -x /usr/local/sbin/mbpfan ] && [ "$(cat /usr/local/share/mbp115/mbpfan-patch.sha256 2>/dev/null)" \
        != "$(sha256sum "$KIT/tools/mbpfan-hwmon/mbpfan-hwmon-abi.patch" | cut -d' ' -f1)" ] && { echo "update (newer mbpfan patch in the kit)"; return; }
    [ -x /usr/local/sbin/mbpfan ] && systemctl is-active -q mbpfan && echo "done" || echo todo
}
mbpfan_run() { sudo bash "$KIT/tools/mbpfan-hwmon/install.sh"; }

prochot_state() {
    [ -x /usr/local/sbin/mbp115-prochot ] && outdated "${PROCHOT_FILES[@]}" && { echo "update (newer watcher in the kit)"; return; }
    systemctl is-enabled -q mbp115-prochot 2>/dev/null && grep -qs '^PROCHOT_MODE=always' /etc/mbp115/mbp115.conf \
        && grep -qsE '^HOT_CPU=(1[1-9][0-9])$' /etc/mbp115/mbp115.conf && echo "done" || echo todo
}
prochot_run() {
    sudo MODE=always bash "$KIT/tools/prochot/install.sh" || return 1
    sudo sed -i 's/^HOT_CPU=.*/HOT_CPU=120/' /etc/mbp115/mbp115.conf && sudo systemctl restart mbp115-prochot
}

touchpad_state() {
    [ -e /etc/systemd/user/org.gnome.Shell@.service.d/mbp115-input.conf ] && [ -e /usr/local/lib/mbp115/mbp115-input.so ] \
        || { echo todo; return; }
    fetched input "$TOUCH_REV" && bash "$KIT/tools/input/install.sh" status || { echo "update (maclike-trackpad ${TOUCH_REV:0:7})"; return; }
    local pid; pid=$(pgrep -xu "$USER" gnome-shell | head -1)
    [ -n "$pid" ] && grep -q mbp115-input "/proc/$pid/maps" 2>/dev/null || { echo pending-logout; return; }
    newer_than_shell /usr/local/lib/mbp115/mbp115-input.so && { echo "pending-logout (new library)"; return; }
    echo "done"
}
touchpad_run() { fetch input "$TOUCH_REPO" "$TOUCH_REV" && bash "$KIT/tools/input/install.sh"; }

panel_state() {
    [ -e "$HOME/.local/share/gnome-shell/extensions/mbp115-panel@alexg-78/extension.js" ] || { echo todo; return; }
    outdated "${PANEL_FILES[@]}" && { echo "update (newer top-bar menu in the kit)"; return; }
    gsettings get org.gnome.shell enabled-extensions 2>/dev/null | grep -q "mbp115-panel@alexg-78" || { echo todo; return; }
    gnome-extensions info mbp115-panel@alexg-78 2>/dev/null | grep -qiE '(State|Zustand): *(ACTIVE|ENABLED|AKTIV)' \
        || { echo pending-logout; return; }
    newer_than_shell "$HOME/.local/share/gnome-shell/extensions/mbp115-panel@alexg-78/extension.js" \
        && { echo "pending-logout (new version)"; return; }
    echo "done"
}
panel_run() { bash "$KIT/tools/panel/install.sh"; }

keys_state() { bash "$KIT/tools/keys/install.sh" status && echo "done" || echo "todo (optional, asks first)"; }
keys_run() {   # install.sh shows the shortcuts and asks itself, even with --yes; 3 = declined
    bash "$KIT/tools/keys/install.sh"; local rc=$?
    [ $rc -eq 3 ] && { note "keys: not changed"; return 0; }
    return $rc
}

spotlight_state() {
    fetched spotlight "$SPOT_REV" && bash "$KIT/tools/spotlight/install.sh" status && { echo "done"; return; }
    [ -e "$HOME/.local/share/gnome-shell/extensions/mbp115-spotlight@alexg-78" ] && echo "update (spotlight-search ${SPOT_REV:0:7})" \
        || echo "todo (optional, asks first)"
}
spotlight_run() {   # same contract as keys: the installer lists everything and asks itself; 3 = declined
    fetch spotlight "$SPOT_REPO" "$SPOT_REV" || return 1
    bash "$KIT/tools/spotlight/install.sh"; local rc=$?
    [ $rc -eq 3 ] && { note "spotlight: not changed"; return 0; }
    return $rc
}

theme_state() { bash "$KIT/tools/theme/install.sh" status && echo "done" || echo "todo (optional, asks first)"; }
theme_run() {   # same contract as keys: the installer lists everything and asks itself; 3 = declined
    bash "$KIT/tools/theme/install.sh"; local rc=$?
    [ $rc -eq 3 ] && { note "theme: not changed"; return 0; }
    return $rc
}

login_state() { bash "$KIT/tools/login/install.sh" status && echo "done" || echo "todo (optional, asks first)"; }
login_run() {   # same contract as keys: the installer lists everything and asks itself; 3 = declined
    bash "$KIT/tools/login/install.sh"; local rc=$?
    [ $rc -eq 3 ] && { note "login: not changed"; return 0; }
    return $rc
}

mail_state() {
    bash "$KIT/tools/mail/install.sh" status; case $? in
        0) echo "done" ;;
        4) echo "n/a (no Thunderbird profile)" ;;
        *) [ -e "$HOME/.config/mbp115/mail.backup.json" ] && echo "update (Mail look)" || echo "todo (optional, asks first)" ;;
    esac
}
mail_run() {   # same contract as keys: the installer lists everything and asks itself; 3 = declined
    bash "$KIT/tools/mail/install.sh"; local rc=$?
    [ $rc -eq 3 ] && { note "mail: not changed"; return 0; }
    return $rc
}

igpu_state() {
    if [ "$(boot_gpu)" = intel ]; then
        [ -x /usr/local/sbin/mbp115-gpu ] || { echo todo; return; }
        outdated "${IGPU_FILES[@]}" && echo "update (newer GPU tools in the kit)" || echo "done"
        return
    fi
    marked igpu-requested && echo pending-reboot || echo "todo (optional)"
}
igpu_run() {
    sudo bash "$KIT/tools/igpu/install.sh" || return 1
    [ "$(boot_gpu)" = intel ] && return 0          # update only: firmware already boots on Intel
    sudo /usr/local/sbin/mbp115-gpu igpu || return 1
    mark igpu-requested
}

dgpu_off_state() {
    [ "$(boot_gpu)" = intel ] || { echo "n/a (needs the igpu step first)"; return; }
    grep -qs '^0004-vga_switcheroo' "/etc/mbp115/patches-$k" || { echo "n/a (needs the kernel with patch 0004 running)"; return; }
    systemctl is-enabled -q mbp115-dgpu-off.service 2>/dev/null && echo "done" || echo "todo (optional)"
}
dgpu_off_run() {
    sudo bash "$KIT/tools/igpu/install.sh" >/dev/null || return 1     # also installs the sleep hook
    sudo /usr/local/sbin/mbp115-gpu auto-off on && sudo /usr/local/sbin/mbp115-gpu off
}

lookfeel_state() {
    [ -d "$KIT/tools/lookfeel/profile" ] && [ -n "$(ls -A "$KIT/tools/lookfeel/profile" 2>/dev/null)" ] || { echo "n/a (no profile in tools/lookfeel/profile/)"; return; }
    [ "$(cat "$STATE/lookfeel-applied" 2>/dev/null)" = "$(find "$KIT/tools/lookfeel/profile" -type f -exec sha256sum {} + | sort | sha256sum | cut -c1-16)" ] \
        && echo "done" || echo "todo (optional)"
}
lookfeel_run() {
    bash "$KIT/tools/lookfeel/apply.sh" "$KIT/tools/lookfeel/profile" || return 1
    find "$KIT/tools/lookfeel/profile" -type f -exec sha256sum {} + | sort | sha256sum | cut -c1-16 | sudo tee "$STATE/lookfeel-applied" >/dev/null
}

check_state() { echo "todo (always runs last)"; }
check_run() {   # only what setup installed and configured; the log analysis is for mbp115-check run by hand
    bash "$KIT/tools/mbp115-check" --no-logs; note "Full check including the system logs: mbp115-check"; return 0
}

state_of() { local f=${1//-/_}_state; "$f" 2>/dev/null; }
describe() {
    case $1 in
        base) echo "boot parameters, Wi-Fi/USB/sleep fixes, camera, sleep guard, kernel update watcher" ;;
        kernel) echo "patched kernel (amdgpu suspend, cursor, fast resume, Radeon power-up, charge limit)" ;;
        mbpfan) echo "fan control for the Linux >= 7.3 applesmc interface" ;;
        prochot) echo "stop the SMC from pinning the CPU to 800 MHz" ;;
        touchpad) echo "macOS-like pointer curve, scroll factor, 3-finger drag" ;;
        panel) echo "top-bar menu: sensors, fans, Radeon, brightness; settings window; F3/F4 as Mission Control/Launchpad, no banners on the lock screen" ;;
        keys) echo "Mac keyboard (keyd: ⌘C/⌘V, ⌃ as Control) and shortcuts: screenshots, Spotlight, Spaces, lock" ;;
        spotlight) echo "Spotlight Search on ⌘Space: apps, files, settings, actions, calculator" ;;
        theme) echo "macOS look: MacTahoe theme, icons, cursors, sounds (+ Inter, Magic Lamp, Blur my Shell)" ;;
        login) echo "boot logo and progress bar (Plymouth), login screen with your picture (GDM)" ;;
        mail) echo "Thunderbird like Mail: grey sidebar, plain message list, icon toolbar, coloured window buttons" ;;
        igpu) echo "desktop on the Intel GPU like macOS (cooler, longer battery life)" ;;
        dgpu-off) echo "Radeon off unless needed (sudo mbp115-gpu on for games/external displays)" ;;
        lookfeel) echo "look & feel profile (fonts, themes, extensions, settings)" ;;
        check) echo "full system check" ;;
    esac
}

print_status() {
    printf '\n%-9s %-48s %s\n' STEP STATE DESCRIPTION
    for s in "${STEPS[@]}"; do
        st=$(state_of "$s")
        case $st in done*) i=$c_ok ;; pending*) i=$c_wait ;; n/a*) i=$c_skip ;; update*) i=$c_upd ;; *) i=$c_bad ;; esac
        [ "$s" = check ] && i=" "
        printf '%-9s %s %-46s %s\n' "$s" "$i" "${st:0:46}" "$(describe "$s")"
    done
}

# ---------------------------------------------------------------------------------------------------
install_resume() {   # re-open setup.sh in a terminal after the next login
    mkdir -p "${RESUMER%/*}" "${AUTOSTART%/*}"
    cat > "$RESUMER" <<EOF
#!/bin/bash
# written by setup.sh: continue the MacBook setup after a reboot/logout
cmd="'$KIT/setup.sh' --resume; echo; read -r -p 'Press Enter to close' _"
for t in ptyxis gnome-terminal kgx xterm; do
    command -v "\$t" >/dev/null || continue
    case \$t in xterm) exec xterm -e bash -c "\$cmd" ;; *) exec "\$t" -- bash -c "\$cmd" ;; esac
done
notify-send "MacBook setup" "Open a terminal and run: $KIT/setup.sh"
EOF
    chmod 755 "$RESUMER"
    cat > "$AUTOSTART" <<EOF
[Desktop Entry]
Type=Application
Name=MacBook setup (continue)
Exec=$RESUMER
X-GNOME-Autostart-Delay=5
NoDisplay=true
EOF
}
remove_resume() { rm -f "$AUTOSTART" "$RESUMER"; }

# ---------------------------------------------------------------------------------------------------
if [ "$STATUS" = yes ]; then print_status; exit 0; fi

if [ "$DRY" != yes ]; then
    mkdir -p "${LOG%/*}"
    [ -e "$HOME/mbp115-setup.log" ] && [ ! -e "$LOG" ] && mv "$HOME/mbp115-setup.log" "$LOG"   # older kits logged into ~
    exec > >(tee -a "$LOG") 2>&1
fi
echo "=== setup.sh $(date '+%F %T')  kit $KIT$([ "$RESUMED" = yes ] && echo '  (resumed after reboot/logout)')"
# shellcheck disable=SC1091
. /etc/os-release
model=$(cat /sys/class/dmi/id/product_name 2>/dev/null)
say "Preflight"
note "Machine: $model, Ubuntu $VERSION_ID, kernel $k"
if [ "$model" != MacBookPro11,5 ]; then
    note "$c_bad This kit is written and tested for the MacBookPro11,5 only."
    ask "Continue anyway (at your own risk)?" n || exit 1
fi
case $VERSION_ID in
    26.10) ;;
    24.04) note "Upgrade first: sudo bash upgrade/1-prepare-2404.sh, reboot, sudo do-release-upgrade (to 26.04),"
           note "then sudo bash upgrade/2-after-2604.sh, sudo do-release-upgrade (to 26.10), then run setup.sh again."; exit 1 ;;
    26.04) note "Upgrade first: sudo bash upgrade/2-after-2604.sh, sudo do-release-upgrade (to 26.10), then run setup.sh again."; exit 1 ;;
    *) note "$c_bad Ubuntu $VERSION_ID is not supported (needs 26.10)."; exit 1 ;;
esac
[ "${XDG_CURRENT_DESKTOP:-}" = "ubuntu:GNOME" ] || [[ ${XDG_CURRENT_DESKTOP:-} == *GNOME* ]] \
    || note "Not running inside a GNOME session: the touchpad and look & feel steps will be skipped."
# a dry run needs no password and writes no log
if [ "$DRY" = yes ]; then print_status; echo; echo "Dry run: nothing changed."; exit 0; fi
sudo -v || exit 1
( while kill -0 $$ 2>/dev/null; do sudo -n true; sleep 50; done ) 2>/dev/null &

print_status

need_reboot=no need_logout=no failed=()
for s in "${STEPS[@]}"; do
    wanted "$s" || continue
    [ "$s" = check ] && continue
    st=$(state_of "$s")
    case $st in
        done*|n/a*) continue ;;
        pending-reboot*) need_reboot=yes; continue ;;
        pending-logout*) need_logout=yes; continue ;;
    esac
    # steps that only make sense after the reboot of an earlier step
    if [ "$s" = dgpu-off ] && [ "$need_reboot" = yes ]; then continue; fi
    if [[ $s == touchpad || $s == panel || $s == keys || $s == theme || $s == spotlight || $s == lookfeel ]] && [[ ${XDG_CURRENT_DESKTOP:-} != *GNOME* ]]; then continue; fi
    say "$s - $(describe "$s")"
    # every change to the system is confirmed first; keys/theme/login/spotlight/mail list their changes and ask themselves
    case $s in keys|theme|login|spotlight|mail) ;;
        *) ask "$([[ $st == update* ]] && echo Update || echo Do) this step?" "$([ "$s" = lookfeel ] && echo n || echo y)" \
               || { note "skipped"; continue; } ;;
    esac
    f=${s//-/_}_run
    apt_wait
    if "$f"; then
        st=$(state_of "$s")
        case $st in pending-reboot*) need_reboot=yes ;; pending-logout*) need_logout=yes ;; esac
        note "$c_ok $s: ${st}"
    else
        failed+=("$s"); note "$c_bad $s failed - see the output above and ${LOG/#"$HOME"/\~}"
        [ "$s" = base ] || [ "$s" = kernel ] && break     # later steps depend on these
    fi
done

print_status
if [ ${#failed[@]} -gt 0 ]; then
    echo; echo "$c_bad Failed: ${failed[*]}. Fix the cause and run ./setup.sh again (it continues where it stopped)."
    exit 1
fi
if [ "$need_reboot" = yes ] || [ "$need_logout" = yes ]; then
    install_resume
    d=y; [ "$YES" = yes ] && d=n   # --yes confirms the steps, never a reboot or log-out
    if [ "$need_reboot" = yes ]; then
        echo; echo "$c_wait A reboot is needed. setup.sh opens itself again after the next login."
        ask "Reboot now?" $d && { sleep 2; sudo systemctl reboot; }
    else
        echo; echo "$c_wait Log out and back in (touchpad library). setup.sh opens itself again after the next login."
        ask "Log out now?" $d && gnome-session-quit --logout --no-prompt
    fi
    exit 0
fi
remove_resume
if wanted check; then say "check - $(describe check)"; check_run; fi
echo; echo "$c_ok Setup complete. Re-run ./setup.sh any time: after kernel updates it rebuilds what is needed."
