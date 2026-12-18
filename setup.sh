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
#   ./setup.sh --again login   run these steps even if they are done
#   ./setup.sh --skip igpu,dgpu-off      skip these steps
#   ./setup.sh --answers FILE  take the answers from FILE (what MacBook Pro Setup writes, ~/.config/mbp115/setup.conf):
#                              version=1  steps=a,b  kernel.cleanup=yes|no  keys.mode=keyd|gnome  theme.inter|blur|lamp=yes|no
#                              login.logo=FILE  login.wallpaper=FILE  offered=a,b (the steps the app showed)
#   ./setup.sh --gui           open MacBook Pro Setup, the app for all of this
#   ./setup.sh --list          the state of every step, tab separated (for the app; no password)
#   ./setup.sh --remove STEP   remove what a step installed (where the step can be removed)
#   ./setup.sh --stop          a running setup.sh stops after its current step
#
# Steps (in order: first the ones that need you, then the long kernel build, then what needs the reboot):
#   base      boot parameters, GRUB menu (3 s), Wi-Fi/USB/sleep fixes, FaceTime camera (DKMS), sleep guard, build tools,
#             kernel update watcher (mbp115-kernel: notifies, builds only when you click/confirm)
#   touchpad  macOS-like pointer curve, scroll factor, 3-finger drag (log out/in afterwards)
#   panel     top-bar menu: sensors, fans, Radeon, brightness, kernel updates; settings window (log out/in)
#   keys      Mac keyboard via keyd (⌘C/⌘V, ⌃ as Control) and shortcuts (⇧⌘3/4/5, ⌘Space, ⌃⌘Q); lists them, always asks  [optional]
#   theme     macOS look: MacTahoe theme, icons, cursors, elementary sounds; lists it and always asks  [optional]
#   login     Mac-like boot logo (Plymouth) and login screen picture (GDM); lists it and always asks  [optional]
#   spotlight Spotlight Search on ⌘Space, its app view on F4; lists it and always asks  [optional]
#   mail      Thunderbird like Apple's Mail: look, toolbar, sidebar; lists it and always asks  [optional]
#   mbpfan    fan control that understands the Linux >= 7.3 applesmc interface
#   prochot   watcher that stops the SMC from pinning the CPU to 800 MHz
#   igpu      desktop on the Intel GPU like macOS (firmware switch), then reboot          [optional]
#   kernel    build + install the patched kernel (exact Ubuntu kernel + patches/), ~1-1.5 h, then reboot
#   dgpu-off  keep the Radeon powered off unless needed (games, external displays)       [optional]
#   lookfeel  apply the look & feel profile in tools/lookfeel/profile/ if present         [optional]
#   check     full system check (tools/mbp115-check)
#
# Which steps: first setup.sh checks which Mac this is (tools/model.sh) and takes that Mac's path:
#   MacBookPro11,5             every step above (Ubuntu 26.10)
#   MacBookAir6,1 / 6,2        camera video charge wake touchpad desktop keys theme login spotlight mail (Ubuntu 26.04 or 26.10):
#                              camera    FaceTime HD camera (facetimehd via DKMS, firmware)
#                              video     H.264 video decoding on the Intel GPU in Brave and Chrome (patched i965 driver)
#                              charge    battery charge limit, GNOME's "Preserve Battery Health" (sbs and applesmc with the
#                                        kit patch via DKMS; Linux 7.0, so Ubuntu 26.04)
#                              wake      SD card reader off during sleep: it stays usable, no 30 s wake-up (6,2 only)
#                              desktop   mbp115 Desktop: Apple menu, windows reopen at login, disk warning, top-bar size
#                              none of the 11,5's other system fixes (they are written for its hardware)
#   any other computer         the look only: setup.sh hands over to desktop.sh
#
# Up to two reboots and one log-out of the desktop are needed. setup.sh remembers where it stopped and opens itself
# in a terminal again after the next login. Log: ~/.local/state/mbp115/setup.log
set -uo pipefail
KIT=$(cd "$(dirname "$0")" && pwd)
STATE=/var/lib/mbp115/setup
AUTOSTART=$HOME/.config/autostart/mbp115-setup.desktop
RESUMER=$HOME/.local/share/mbp115/resume-setup.sh
OS_RELEASE=${MBP115_OS_RELEASE:-/etc/os-release}   # tests: another release
# shellcheck source=tools/model.sh
. "$KIT/tools/model.sh"
# This Mac's path decides the steps. Part 1 needs you (questions, GNOME's extension dialogs), part 2 runs alone (the
# kernel build last), part 3 after the reboot. MacBookPro11,5: base touchpad panel keys theme login spotlight mail
# mbpfan prochot igpu kernel dgpu-off lookfeel check
PROFILE=$(model_profile)
read -ra STEPS <<<"$(model_steps "$PROFILE")"
ALL_STEPS="base camera video charge wake touchpad panel desktop keys theme login spotlight mail mbpfan prochot igpu kernel dgpu-off lookfeel check"

ARGV=("$@")
YES=no DRY=no STATUS=no ONLY="" AGAIN="" SKIP="" RESUMED=no LIST=no GUI=no STOP=no REMOVE="" ANSWERS_FILE=""
while [ $# -gt 0 ]; do
    case $1 in
        --yes|-y) YES=yes ;;
        --dry-run) DRY=yes ;;
        --status) STATUS=yes ;;
        --only) ONLY=${2:?}; shift ;;
        --again) AGAIN=${2:?}; shift ;;
        --skip) SKIP=${2:?}; shift ;;
        --resume) RESUMED=yes ;;       # started by the autostart entry after a reboot/logout
        --answers) ANSWERS_FILE=${2:?}; shift ;;
        --list) LIST=yes ;;
        --gui) GUI=yes ;;
        --stop) STOP=yes ;;
        --remove) REMOVE=${2:?}; shift ;;
        -h|--help) sed -n '2,/^set -/{/^#/p}' "$0"; exit 0 ;;
        *) echo "Unknown option: $1 (see --help)"; exit 2 ;;
    esac
    shift
done
[ -z "$AGAIN" ] || ONLY=${ONLY:+$ONLY,}$AGAIN
IFS=, read -ra names <<<"$ONLY,$SKIP,$REMOVE"   # a step of another path is refused, --remove too
for s in "${names[@]}"; do
    [ -z "$s" ] || { [[ " ${STEPS[*]} " == *" $s "* && $s != *" "* ]]; } && continue
    [[ " $ALL_STEPS " == *" $s "* && $s != *" "* ]] \
        && echo "Step $s is not part of the path for this Mac, $(model_title "$PROFILE") (steps: ${STEPS[*]})" \
        || echo "Unknown step: $s (steps: ${STEPS[*]})"
    exit 2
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
    read -r -p "   $q [$([ "$d" = y ] && echo Y/n || echo y/N)] " a || return 1   # end of input (Ctrl+D) is not a yes
    a=${a:-$d}; [[ $a =~ ^[YyJj] ]]
}
wanted() {  # step on this Mac's path and selected by --only/--skip?
    local s=$1
    [[ " ${STEPS[*]} " == *" $s "* ]] || return 1
    [ -n "$ONLY" ] && [[ ",$ONLY," != *",$s,"* ]] && return 1
    [[ ",$SKIP," == *",$s,"* ]] && return 1
    return 0
}
mark()   { sudo mkdir -p "$STATE" && sudo touch "$STATE/$1"; }
marked() { [ -e "$STATE/$1" ]; }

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
    "guard/60-mbp115-power.conf /etc/sysctl.d/60-mbp115-power.conf" "guard/61-mbp115-panic.conf /etc/sysctl.d/61-mbp115-panic.conf"
    "guard/mbp115-audio.fw /usr/lib/firmware/mbp115-audio.fw" "guard/mbp115-audio.conf /etc/modprobe.d/mbp115-audio.conf"
    "guard/mbp115-bt-check /usr/local/sbin/mbp115-bt-check" "guard/mbp115-bt-check.service /etc/systemd/system/mbp115-bt-check.service"
    "guard/mbp115-lid-guard /usr/local/sbin/mbp115-lid-guard" "guard/mbp115-lid-guard.service /etc/systemd/system/mbp115-lid-guard.service"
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
PANEL_FILES+=("tools/ui/mbp115-ui $HOME/.local/bin/mbp115-ui" "tools/ui/mbp115-cursor $HOME/.local/bin/mbp115-cursor")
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
SPOT_REPO=https://github.com/AlexG-78/spotlight-search   SPOT_REV=5eb61eb6b06eadbf4f28315aee06d5953d4b6860
TOUCH_REPO=https://github.com/AlexG-78/maclike-trackpad  TOUCH_REV=454c41972441c579685e2a4cee9c35c4e457c683
fetched() { [ -e "$KIT/tools/$1/.git" ] && [ "$(git -C "$KIT/tools/$1" rev-parse HEAD 2>/dev/null)" = "$2" ]; }   # fetched <dir> <rev>
fetch() {   # fetch <dir> <repo> <rev>: exactly that commit into tools/<dir>, shallow
    local d=$KIT/tools/$1
    fetched "$1" "$3" && return 0
    command -v git >/dev/null || sudo apt-get install -y -qq git >/dev/null || return 1
    { [ -e "$d/.git" ] || git init -q "$d"; } && git -C "$d" fetch -q --depth 1 "$2" "$3" && git -C "$d" checkout -q FETCH_HEAD \
        || { echo "Cannot fetch $2 at ${3:0:7} (no network? private repository? then: gh auth login && gh auth setup-git)"; return 1; }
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
    bash "$KIT/upgrade/i965.sh" status || { echo "update (video decoding)"; return; }
    bash "$KIT/upgrade/grub-params.sh" status || { echo "update (GRUB settings)"; return; }
    # /etc/mbp115/iso-off: switched off in MacBook Pro Control's settings (page Changes)
    grep -qs '^0d$' /sys/bus/hid/devices/*:05AC:*/country && ! grep -qs 'iso_layout=1' /etc/modprobe.d/mbp115-hid-apple.conf \
        && [ ! -e /etc/mbp115/iso-off ] && { echo "update (ISO keyboard: ^ and < swapped)"; return; }
    # the speaker fix (mbp115-audio.fw) takes effect when the sound driver loads at the next start
    local cs; cs=$(grep -ls 0x10134208 /sys/class/sound/hwC*D0/vendor_id | head -1)
    [ -n "$cs" ] && [ "$(cat "${cs%/*}/modelname" 2>/dev/null)" != mbp11 ] && { echo pending-reboot; return; }
    grep -qw intel_iommu=off /proc/cmdline && echo "done" || echo pending-reboot
}
base_run() {
    if [[ $(base_state) == update* ]]; then       # only refresh the installed tools
        sudo bash "$KIT/guard/install.sh" >/dev/null && sudo install -Dm755 "$KIT/tools/mbp115-check" /usr/local/bin/mbp115-check \
            && sudo bash "$KIT/tools/kernel/install.sh" \
            && { bash "$KIT/upgrade/facetimehd.sh" status || sudo bash "$KIT/upgrade/facetimehd.sh"; } \
            && { bash "$KIT/upgrade/i965.sh" status || { sudo bash "$KIT/upgrade/i965.sh" && systemctl --user daemon-reload; } || true; } \
            && { bash "$KIT/upgrade/grub-params.sh" status || sudo bash "$KIT/upgrade/grub-params.sh"; }
        return
    fi
    sudo MBP115_SETUP=1 bash "$KIT/upgrade/3-setup-2610.sh" || return 1
    sudo install -Dm755 "$KIT/tools/mbp115-check" /usr/local/bin/mbp115-check
    sudo bash "$KIT/tools/kernel/install.sh"
    systemctl --user daemon-reload   # the user manager outlives a log-out; a reload reads environment.d again (i965 path)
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
kernel_phase() {   # same file as mbp115-kernel's phase(), read by MacBook Pro Setup and the menu; uses kernel_run's v, t0, log
    local est; est=$(awk '$1=="buildmin" {m=$2} END {print m ? m : 75}' "$STATEDIR/kernel-watch" 2>/dev/null)
    printf 'phase=%s\nversion=%s\nstarted=%s\nchanged=%s\npid=%s\nlog=%s\nestimate=%s\n' "$1" "$v" "$t0" "$(date +%s)" $$ "$log" "${est:-75}" > "$STATEDIR/kernel-build.tmp" \
        && mv "$STATEDIR/kernel-build.tmp" "$STATEDIR/kernel-build"
}
kernel_run() {
    local v; v=$(newest_generic)
    local c; c=$(ans kernel.cleanup)
    local old; old=$(bash "$KIT/tools/mbp115-cleanup.sh" --keep "$v" 2>/dev/null)
    if [ -n "$old" ] && ! grep -q '^Total: 0$' <<<"$old"; then   # old kernel sources and headers first
        if [ -n "$c" ]; then [ "$c" = yes ]; else ask "Delete old kernel sources and headers before the build ($(sed -n 's/^Total: //p' <<<"$old"))?" y; fi \
            && bash "$KIT/tools/mbp115-cleanup.sh" --apply --keep "$v" >/dev/null
    fi
    local free; free=$(df -BG --output=avail "$HOME" | tail -1 | tr -dc 0-9)
    [ "${free:-0}" -ge 20 ] || { note "Need ~20 GB free in $HOME for the kernel build, have ${free} GB."; return 1; }
    [ "$(cat /sys/class/power_supply/ADP1/online 2>/dev/null)" != 0 ] || { note "Connect the power adapter: the kernel build takes 1-1.5 h at full load."; return 1; }
    note "Building the kernel for $v. This takes about 1-1.5 hours; the fans will be loud."
    local out t0 log; out=$(mktemp); t0=$(date +%s); log=${KBUILD_DIR:-$HOME/kernel-build}/build-$v-mbp.log
    mkdir -p "${log%/*}"; : > "$log"
    kernel_phase build
    KVER=$v MBP115_ESTIMATE_MIN=$(awk '$1=="buildmin" {m=$2} END {print m ? m : 75}' "$STATEDIR/kernel-watch" 2>/dev/null) \
        bash "$KIT/ubuntu/build-kernel-mbp115.sh" build 2>&1 | tee "$out"; local rc=${PIPESTATUS[0]}
    if grep -q 'Nothing to apply' "$out"; then rm -f "$out"; kernel_phase stock; mark "kernel-stock-ok-$v"; note "Stock kernel $v already contains all fixes."; return 0; fi
    rm -f "$out"; [ "$rc" -eq 0 ] || { kernel_phase failed; return 1; }
    kernel_phase install
    sudo KVER="$v" bash "$KIT/ubuntu/build-kernel-mbp115.sh" install || { kernel_phase failed; return 1; }
    kernel_phase "done"
    sed -i '/^buildmin /d' "$STATEDIR/kernel-watch" 2>/dev/null
    echo "buildmin $(( ($(date +%s) - t0) / 60 ))" >> "$STATEDIR/kernel-watch"
    if [ -n "$c" ]; then [ "$c" = yes ]; else ask "Delete the kernel build tree now (frees ~10-15 GB; the .debs of installed kernels are kept)?" y; fi \
        && bash "$KIT/tools/mbp115-cleanup.sh" --apply
    return 0
}

mbpfan_state() {
    if ! compgen -G '/sys/devices/platform/applesmc.768/hwmon/hwmon*/fan1_target' >/dev/null; then
        echo "n/a (old applesmc ABI: stock mbpfan works)"; return; fi
    [ -x /usr/local/sbin/mbpfan ] && [ "$(cat /usr/local/share/mbp115/mbpfan-patch.sha256 2>/dev/null)" \
        != "$(sha256sum "$KIT/tools/mbpfan-hwmon/mbpfan-hwmon-abi.patch" | cut -d' ' -f1)" ] && { echo "update (newer mbpfan patch in the kit)"; return; }
    [ -x /usr/local/sbin/mbpfan ] && ! cmp -s "$KIT/tools/mbpfan-hwmon/64-mbp115-fans" /usr/lib/systemd/system-sleep/64-mbp115-fans \
        && { echo "update (fans back to the SMC during sleep)"; return; }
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
    LC_ALL=C gnome-extensions info mbp115-panel@alexg-78 2>/dev/null | grep -qE 'State: *(ACTIVE|ENABLED)' \
        || { echo pending-logout; return; }
    newer_than_shell "$HOME/.local/share/gnome-shell/extensions/mbp115-panel@alexg-78/extension.js" \
        && { echo "pending-logout (new version)"; return; }
    echo "done"
}
panel_run() { bash "$KIT/tools/panel/install.sh"; }

# MacBook Air path: mbp115 Desktop in place of the panel (its menu is for the 11,5); the camera and video decoding
# without the rest of base; the charge limit as modules for Ubuntu's kernel (the 11,5 has it in its patched kernel)
DESK=mbp115-desktop@alexg-78
desktop_state() {   # like desktop.sh's
    [ -d "$HOME/.local/share/gnome-shell/extensions/mbp115-panel@alexg-78" ] && { echo "n/a (MacBook Pro Control has it)"; return; }
    if bash "$KIT/tools/desktop/install.sh" status; then
        LC_ALL=C gnome-extensions info $DESK 2>/dev/null | grep -qE 'State: *(ACTIVE|ENABLED)' || { echo pending-logout; return; }
        newer_than_shell "$HOME/.local/share/gnome-shell/extensions/$DESK/extension.js" && { echo "pending-logout (new version)"; return; }
        echo "done"; return
    fi
    [ -e "$HOME/.local/share/gnome-shell/extensions/$DESK" ] && echo "update (newer mbp115 Desktop in the kit)" || echo todo
}
desktop_run() { bash "$KIT/tools/desktop/install.sh"; }
camera_state() {
    has_facetime || { echo "n/a (no FaceTime HD camera)"; return; }
    bash "$KIT/upgrade/facetimehd.sh" status && { echo "done"; return; }
    [ -n "$(dkms status -m facetimehd 2>/dev/null)" ] && echo "update (camera driver)" || echo todo
}
camera_run() { sudo bash "$KIT/upgrade/facetimehd.sh"; }
VA_DIR=/usr/local/lib/mbp115/dri   # where upgrade/i965.sh installs (tests: below MBP115_ROOT)
video_state() {
    if bash "$KIT/upgrade/i965.sh" status; then
        # the desktop session reads the driver's path (environment.d) when it starts: its apps have it after the next log-out
        [[ ${LIBVA_DRIVERS_PATH:-} == "$VA_DIR"* ]] && echo "done" || echo pending-logout
        return
    fi
    [ -e "${MBP115_ROOT:-}$VA_DIR/i965_drv_video.so" ] && echo "update (video driver)" || echo todo
}
video_run() { sudo bash "$KIT/upgrade/i965.sh" && systemctl --user daemon-reload; }   # the reload: as in base_run
CHARGE_LIMIT=/sys/class/power_supply/BAT0/charge_control_end_threshold   # tests: below MBP115_ROOT, like the mark
charge_state() {
    [ -e "${MBP115_ROOT:-}$STATE/no-charge-limit" ] && { echo "n/a (this Mac's SMC has no charge limit)"; return; }
    if bash "$KIT/upgrade/charge-limit.sh" status; then
        # sbs or applesmc was in use when the step ran: the kernel's own are still loaded until the next start
        [ -e "${MBP115_ROOT:-}$CHARGE_LIMIT" ] && echo "done" || echo pending-reboot
        return
    fi
    bash "$KIT/upgrade/charge-limit.sh" supported || { echo "n/a (for Linux 7.0 only)"; return; }
    compgen -G "${MBP115_ROOT:-}/usr/src/mbp115-charge-limit-*" >/dev/null && echo "update (charge limit modules)" || echo todo
}
charge_run() {
    local rc=0
    sudo bash "$KIT/upgrade/charge-limit.sh" || rc=$?
    [ "$rc" -ne 3 ] || { mark no-charge-limit; return 0; }   # the SMC has no such key: nothing to set up, now or later
    return "$rc"
}
wake_state() {
    [ "$(model_id)" = MacBookAir6,2 ] || { echo "n/a (this Mac has no SD card reader)"; return; }   # the 11-inch Air
    bash "$KIT/upgrade/sdcard-sleep.sh" status && { echo "done"; return; }
    [ -e "${MBP115_ROOT:-}/usr/lib/systemd/system-sleep/63-mba6-sdcard" ] && echo "update (sleep hook)" || echo todo
}
wake_run() { sudo bash "$KIT/upgrade/sdcard-sleep.sh"; }

stale() { [ -e "$1" ] && echo "update ($2)" || echo "todo (optional, asks first)"; }   # stale <its backup> <why>: installed once, differs now
# keyd changes the 11,5's internal keyboard (tools/keys/keyd.conf); on other Macs the Apple keyboards found, as in desktop.sh
IDS=$HOME/.config/mbp115/keyd-ids
keys_state() {
    bash "$KIT/tools/keys/install.sh" status && { echo "done"; return; }
    [ "$PROFILE" = mbp115 ] || [ -s "$IDS" ] || [ -n "$(apple_keyboards)" ] || { echo "n/a (no Apple keyboard attached)"; return; }
    stale "$HOME/.config/mbp115/keys.backup" "shortcuts differ from the kit"
}
keys_run() {   # shows the shortcuts and asks itself, even with --yes; 3 = nothing changed (main loop)
    [ "$PROFILE" = mbp115 ] || save_ids "$IDS"
    bash "$KIT/tools/keys/install.sh"
}

spotlight_state() {
    if fetched spotlight "$SPOT_REV" && bash "$KIT/tools/spotlight/install.sh" status; then
        gnome-extensions info mbp115-spotlight@alexg-78 >/dev/null 2>&1 && echo "done" || echo pending-logout   # the shell knows it after a login
        return
    fi
    [ -e "$HOME/.local/share/gnome-shell/extensions/mbp115-spotlight@alexg-78" ] && echo "update (spotlight-search ${SPOT_REV:0:7})" \
        || echo "todo (optional, asks first)"
}
spotlight_run() {   # same contract as keys
    fetch spotlight "$SPOT_REPO" "$SPOT_REV" || return 1
    bash "$KIT/tools/spotlight/install.sh"
}

theme_state() { bash "$KIT/tools/theme/install.sh" status && echo "done" || stale "$HOME/.config/mbp115/theme.backup" "look differs from the kit"; }
theme_run() { bash "$KIT/tools/theme/install.sh"; }   # same contract as keys

login_state() { bash "$KIT/tools/login/install.sh" status && echo "done" || stale /var/lib/mbp115/login/alternatives "boot logo or login screen differs"; }
login_run() {   # same contract as keys
    local a=()
    [ -z "$(ans login.logo)" ] || a+=(--logo "$(ans login.logo)")
    [ -z "$(ans login.wallpaper)" ] || a+=(--wallpaper "$(ans login.wallpaper)")
    bash "$KIT/tools/login/install.sh" install "${a[@]}"
}

mail_state() {
    bash "$KIT/tools/mail/install.sh" status; case $? in
        0) echo "done" ;;
        4) echo "n/a (start Thunderbird once first)" ;;
        *) [ -e "$HOME/.config/mbp115/mail.backup.json" ] && echo "update (Mail look)" || echo "todo (optional, asks first)" ;;
    esac
}
mail_run() { bash "$KIT/tools/mail/install.sh"; }   # same contract as keys; also 3 while Thunderbird stays open

igpu_state() {
    if [ "$(boot_gpu)" = intel ]; then
        [ -x /usr/local/sbin/mbp115-gpu ] || { echo todo; return; }
        outdated "${IGPU_FILES[@]}" && echo "update (newer GPU tools in the kit)" || echo "done"
        return
    fi
    [ -e /run/mbp115-igpu-requested ] && echo pending-reboot || echo "todo (optional)"   # /run: a later Radeon boot (macOS resets the choice) is todo again
}
igpu_run() {
    sudo bash "$KIT/tools/igpu/install.sh" || return 1
    [ "$(boot_gpu)" = intel ] && return 0          # update only: firmware already boots on Intel
    # back on the Radeon on purpose (the black-screen rescue records that): an automatic resume leaves the firmware alone
    if [ "$RESUMED" = yes ] && [ -n "$ANSWERS" ] && [ "$(cat /etc/mbp115/boot-gpu 2>/dev/null)" = radeon ]; then note "Radeon chosen: firmware left alone."; return 0; fi
    sudo /usr/local/sbin/mbp115-gpu igpu || return 1
    sudo touch /run/mbp115-igpu-requested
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
        base) echo "boot parameters, GRUB menu (3 s), Wi-Fi/USB/sleep fixes, camera, video decoding in Brave/Chrome, sleep guard, kernel update watcher" ;;
        kernel) echo "patched kernel (amdgpu suspend, cursor, fast resume, Radeon power-up, charge limit, battery percent)" ;;
        mbpfan) echo "fan control for the Linux >= 7.3 applesmc interface" ;;
        prochot) echo "stop the SMC from pinning the CPU to 800 MHz" ;;
        camera) echo "FaceTime HD camera: facetimehd driver (DKMS) and its firmware" ;;
        video) echo "H.264 video decoding on the Intel GPU in Brave and Chrome: patched i965 driver" ;;
        charge) echo "battery charge limit (GNOME Settings > Power, stop at 80 %): sbs and applesmc with the kit patch (DKMS)" ;;
        wake) echo "SD card reader off during sleep: it stays usable after a wake-up, and no wake-up takes 30 s longer" ;;
        touchpad) echo "macOS-like pointer curve, scroll factor, 3-finger drag" ;;
        panel) echo "top-bar menu: sensors, fans, Radeon, brightness; settings window; F3/F4 as Mission Control/Launchpad, no banners on the lock screen" ;;
        desktop) echo "Apple menu, windows reopen at login, warning for disks pulled out, top-bar size; F3/F4, no banners on the lock screen" ;;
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

# --- answers file (--answers), run status for MacBook Pro Setup, --list, --remove, the app's launcher -------------
ANSWERS=""
declare -A ANS=()
ans() { printf '%s' "${ANS[$1]:-}"; }
load_answers() {   # key=value lines, read without sourcing; unknown keys warn, wrong values stop (exit 2)
    local f=$1 line k v s n=0 bad=0
    [ -r "$f" ] || { echo "Answers file not readable: $f"; exit 2; }
    while IFS= read -r line || [ -n "$line" ]; do
        n=$((n+1)); [[ $line =~ ^[[:space:]]*(#.*)?$ ]] && continue   # only whole lines are comments: a picture's path may hold a #
        [[ $line =~ ^[[:space:]]*([a-z.]+)[[:space:]]*=[[:space:]]*(.*[^[:space:]])?[[:space:]]*$ ]] \
            || { echo "$f:$n: not key=value: $line"; bad=1; continue; }
        k=${BASH_REMATCH[1]} v=${BASH_REMATCH[2]}
        case $k in
            version) [ "$v" = 1 ] || { echo "$f:$n: version $v is not supported (1)"; bad=1; } ;;
            steps) for s in ${v//,/ }; do [[ " ${STEPS[*]} " == *" $s "* ]] || { echo "$f:$n: unknown step $s"; bad=1; }; done ;;
            kernel.cleanup|theme.inter|theme.lamp|theme.blur|lookfeel.monitors)
                [[ $v =~ ^(yes|no)$ ]] || { echo "$f:$n: $k must be yes or no"; bad=1; } ;;
            keys.mode) [[ $v =~ ^(keyd|gnome)$ ]] || { echo "$f:$n: keys.mode must be keyd or gnome"; bad=1; } ;;
            login.logo|login.wallpaper) [ -z "$v" ] || [ -r "$v" ] || { echo "$f:$n: $k: file not found, ignored: $v"; continue; } ;;
            offered) ;;   # the steps MacBook Pro Setup showed, so that it can tell a new step from a declined one; not checked
            *) echo "$f:$n: unknown key $k (ignored)"; continue ;;
        esac
        ANS[$k]=$v
    done < "$f"
    [ "${ANS[version]:-}" = 1 ] || { echo "$f: version=1 is missing"; bad=1; }
    [ $bad -eq 0 ] || { [ "$DRY" = yes ] || run_status pid=$$ started="$(date +%s)" phase=failed; exit 2; }   # the app waits for that file
    ANSWERS=$(readlink -f "$f"); export MBP115_ANSWERS=$ANSWERS   # the steps' installers read their answers too
    # the steps the user chose; --only on the command line wins; an empty list means none
    [ -n "$ONLY" ] || { [ -v 'ANS[steps]' ] && ONLY=${ANS[steps]:-none}; }
}

STATEDIR=${XDG_STATE_HOME:-$HOME/.local/state}/mbp115
RUNF=$STATEDIR/setup-run STOPF=$STATEDIR/setup-stop
declare -A RUN=()
run_status() {   # run_status key=value ...: the file MacBook Pro Setup watches, replaced atomically
    local kv tmp
    for kv; do RUN[${kv%%=*}]=${kv#*=}; done
    RUN[changed]=$(date +%s)
    mkdir -p "$STATEDIR" && tmp=$(mktemp "$RUNF.XXXXXX") || return 0
    for kv in pid started changed phase step 'done' failed skipped waiting log; do printf '%s=%s\n' "$kv" "${RUN[$kv]:-}"; done > "$tmp" \
        && mv -f "$tmp" "$RUNF"
}
running_pid() {   # the pid of a setup.sh run that is still going
    local p; p=$(sed -n 's/^pid=//p' "$RUNF" 2>/dev/null)
    [ -n "$p" ] && [ -d "/proc/$p" ] && grep -qsE '^phase=(running|stopping)$' "$RUNF" && echo "$p"
}

meta() {   # meta <step> -> part sudo after minutes needs (part 1 = needs you, 2 = runs alone, 3 = after the reboot)
    case $1 in
        base) echo "1 yes reboot 5 -" ;;           touchpad|panel|keys) echo "1 yes logout 1 -" ;;
        camera) echo "1 yes - 3 -" ;;              desktop) echo "1 no logout 1 -" ;;
        video) echo "1 yes logout 3 -" ;;         charge) echo "1 yes - 2 -" ;;
        wake) echo "1 yes - 1 -" ;;
        theme) echo "1 yes - 5 -" ;;               login) echo "1 yes reboot 2 -" ;;
        spotlight) echo "1 yes logout 1 -" ;;           mail) echo "1 no - 1 -" ;;
        mbpfan) echo "2 yes - 2 -" ;;              prochot) echo "2 yes - 1 -" ;;
        igpu) echo "2 yes reboot 1 -" ;;           kernel) echo "2 yes reboot 75 base" ;;
        dgpu-off) echo "3 yes - 1 igpu,kernel" ;;  lookfeel) echo "3 yes - 3 -" ;;
        check) echo "3 no - 1 -" ;;
    esac
}
battery_percent() {   # like GNOME (charge_now of charge_full), not the kernel's capacity (of the design capacity)
    local d=/sys/class/power_supply/BAT0 n f
    n=$(cat "$d/charge_now" 2>/dev/null) f=$(cat "$d/charge_full" 2>/dev/null)
    if [ -n "$n" ] && [ "${f:-0}" -gt 0 ]; then echo $((n * 100 / f)); else cat "$d/capacity" 2>/dev/null; fi
}
print_list() {   # TSV for the app; no sudo, no log
    local s st first rest p su af mi ne ac need
    # shellcheck disable=SC1090
    . "$OS_RELEASE"
    need=$(model_ubuntu "$PROFILE")
    case $(cat /sys/class/power_supply/ADP1/online 2>/dev/null) in 1) ac=yes ;; 0) ac=no ;; *) ac=unknown ;; esac
    printf '#mbp115-list\t1\n#model\t%s\n#ubuntu\t%s\n#free_gb\t%s\n#ac\t%s\n#battery\t%s\n#gnome\t%s\n#kit\t%s\n#running\t%s\n' \
        "$(model_id)" "$VERSION_ID" "$(df -BG --output=avail "$HOME" | tail -1 | tr -dc 0-9)" \
        "$ac" "$(battery_percent)" "$([[ ${XDG_CURRENT_DESKTOP:-} == *GNOME* ]] && echo yes || echo no)" "$KIT" "$(running_pid)"
    printf '#path\t%s\n#title\t%s\n#ubuntu_need\t%s\n#ubuntu_ok\t%s\n' "$PROFILE" "$(model_title "$PROFILE")" "${need// /, }" \
        "$([[ " $need " == *" $VERSION_ID "* ]] && echo yes || echo no)"
    printf 'step\tpart\tstate\tdetail\tsudo\tafter\tminutes\tneeds\n'
    [ "$PROFILE" != other ] || return 0   # no path here: desktop.sh sets up the look
    for s in "${STEPS[@]}"; do
        st=$(state_of "$s"); first=${st%% *}; rest=${st#"$first"}; rest=${rest# }; rest=${rest#(}; rest=${rest%)}
        read -r p su af mi ne <<<"$(meta "$s")"
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$s" "$p" "$first" "${rest:--}" "$su" "$af" "$mi" "$ne"
    done
}

remove_step() {   # 0 removed, 3 not possible from here, 2 unknown
    case $1 in
        touchpad) { fetched input "$TOUCH_REV" || fetch input "$TOUCH_REPO" "$TOUCH_REV"; } && bash "$KIT/tools/input/install.sh" remove ;;
        spotlight) { fetched spotlight "$SPOT_REV" || fetch spotlight "$SPOT_REPO" "$SPOT_REV"; } && bash "$KIT/tools/spotlight/install.sh" remove ;;
        panel|desktop|keys|theme|login|mail) bash "$KIT/tools/$1/install.sh" remove ;;
        camera) sudo bash "$KIT/upgrade/facetimehd.sh" remove ;;
        video) sudo bash "$KIT/upgrade/i965.sh" remove ;;
        charge) sudo bash "$KIT/upgrade/charge-limit.sh" remove ;;
        wake) sudo bash "$KIT/upgrade/sdcard-sleep.sh" remove ;;
        dgpu-off) sudo /usr/local/sbin/mbp115-gpu auto-off off ;;
        igpu) echo "To start on the Radeon again: MacBook Pro Control > Settings > Graphics > Startup GPU (or: sudo mbp115-gpu dgpu, then restart)."
              return 3 ;;
        base) sudo bash "$KIT/upgrade/3-setup-2610.sh" remove ;;
        kernel) sudo bash "$KIT/ubuntu/build-kernel-mbp115.sh" remove ;;
        mbpfan) sudo bash "$KIT/tools/mbpfan-hwmon/install.sh" remove ;;
        prochot) sudo bash "$KIT/tools/prochot/install.sh" remove ;;
        lookfeel|check) echo "$1 cannot be removed from setup.sh; see the README, section Uninstall."; return 3 ;;
        *) echo "Unknown step: $1 (steps: ${STEPS[*]})"; return 2 ;;
    esac
}
CONF=${XDG_CONFIG_HOME:-$HOME/.config}/mbp115/setup.conf
unchoose() {   # a removed step leaves the app's answers, so the next run does not set it up again
    [ -f "$CONF" ] || return 0
    sed -i -E "/^[[:space:]]*steps[[:space:]]*=/ { s/([=,])$1(,|$)/\1/; s/,,/,/g; s/=,/=/; s/,$// }" "$CONF"
}

APP_ID=io.github.alexg78.mbp115.Setup
install_launcher() {   # MacBook Pro Setup in the app grid (for this user), once the app is in the kit
    [ -f "$KIT/tools/setup/main.js" ] || return 0
    local d=${XDG_DATA_HOME:-$HOME/.local/share} want
    want=$(printf '[Desktop Entry]\nType=Application\nName=MacBook Pro Setup\nComment=Set up the MacBook Pro kit and change it later\nExec="%s" --gui\nIcon=%s\nTerminal=false\nCategories=System;Settings;\nStartupNotify=true\nX-Mbp115=setup' \
        "$KIT/setup.sh" "$APP_ID")
    [ "$(cat "$d/applications/$APP_ID.desktop" 2>/dev/null)" = "$want" ] \
        || { mkdir -p "$d/applications" && printf '%s\n' "$want" > "$d/applications/$APP_ID.desktop"; }
    [ ! -f "$KIT/tools/setup/icon.svg" ] || cmp -s "$KIT/tools/setup/icon.svg" "$d/icons/hicolor/scalable/apps/$APP_ID.svg" \
        || install -Dm644 "$KIT/tools/setup/icon.svg" "$d/icons/hicolor/scalable/apps/$APP_ID.svg"
}

# ---------------------------------------------------------------------------------------------------
install_resume() {   # re-open setup.sh in a terminal after the next login
    mkdir -p "${RESUMER%/*}" "${AUTOSTART%/*}"
    local kit resans="" cmd msg
    printf -v kit %q "$KIT"
    [ -z "$ANSWERS" ] || printf -v resans ' --answers %q' "$ANSWERS"   # the app's answers, so nothing is asked twice
    printf -v cmd %q "$kit/setup.sh --resume$resans; echo; read -r -p 'Press Enter to close' _"
    printf -v msg %q "Open a terminal and run: $KIT/setup.sh"
    cat > "$RESUMER" <<EOF
#!/bin/bash
# written by setup.sh: continue the MacBook setup after a reboot/logout, in MacBook Pro Setup when it can open
$kit/setup.sh --gui --resume 2>/dev/null && exit 0
cmd=$cmd
for t in ptyxis gnome-terminal kgx xterm; do
    command -v "\$t" >/dev/null || continue
    case \$t in xterm) exec xterm -e bash -c "\$cmd" ;; *) exec "\$t" -- bash -c "\$cmd" ;; esac
done
notify-send "MacBook setup" $msg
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
# shellcheck source=/dev/null
[ -z "${MBP115_SETUP_TEST:-}" ] || . "$MBP115_SETUP_TEST"   # tests only: stub steps and sudo (tools/setup/test/setup-test.sh)

if [ "$PROFILE" = other ] && [ "$LIST" = no ] && [ "$GUI" = no ]; then
    echo "No MacBook path for this computer ($(model_id)): only the look, with desktop.sh."
    for a in "${ARGV[@]}"; do
        case $a in --yes|-y|--skip|--resume|--answers|--stop) echo "desktop.sh has no $a; see ./desktop.sh --help"; exit 2 ;; esac
    done
    exec "$KIT/desktop.sh" "${ARGV[@]}"
fi
if [ "$STATUS" = yes ]; then print_status; exit 0; fi
if [ "$LIST" = yes ]; then print_list; exit 0; fi
if [ "$STOP" = yes ]; then
    mkdir -p "$STATEDIR" && touch "$STOPF"
    if [ -n "$(running_pid)" ]; then echo "setup.sh stops after its current step."; else echo "No setup.sh is running."; fi
    exit 0
fi
if [ "$GUI" = yes ]; then
    install_launcher
    [ -f "$KIT/tools/setup/main.js" ] || { echo "MacBook Pro Setup is not in this kit ($KIT/tools/setup)."; exit 1; }
    [ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] && command -v gjs >/dev/null \
        || { echo "No graphical session: run ./setup.sh in a terminal instead."; exit 1; }
    a=(); [ "$RESUMED" = yes ] && a=(--resume)
    exec gjs -m "$KIT/tools/setup/main.js" "${a[@]}"
fi
[ -z "$ANSWERS_FILE" ] || load_answers "$ANSWERS_FILE"
if [ -n "$REMOVE" ]; then
    [ "$DRY" != yes ] || { echo "Dry run: $REMOVE not removed."; exit 0; }
    exec 9>"${XDG_RUNTIME_DIR:-/tmp}/mbp115-setup.lock"
    flock -n 9 || { echo "setup.sh is already running (in another terminal or in MacBook Pro Setup)."; exit 5; }
    remove_step "$REMOVE"; rc=$?
    [ $rc -ne 0 ] || { unchoose "$REMOVE"; echo "$c_ok $REMOVE removed."; }
    exit $rc
fi

# a real run: the Mac does not fall asleep meanwhile (logind inhibitor), and only one run at a time
if [ "$DRY" != yes ] && [ -z "${MBP115_INHIBITED:-}" ] && systemd-inhibit --what=sleep:idle:handle-lid-switch --mode=block true 2>/dev/null; then
    export MBP115_INHIBITED=1
    exec systemd-inhibit --what=sleep:idle:handle-lid-switch --who="MacBook Pro Setup" --why="Setting up the MacBook (setup.sh)" --mode=block \
        "$KIT/setup.sh" "${ARGV[@]}"
fi
if [ "$DRY" != yes ]; then
    mkdir -p "${LOG%/*}"
    [ -e "$HOME/mbp115-setup.log" ] && [ ! -e "$LOG" ] && mv "$HOME/mbp115-setup.log" "$LOG"   # older kits logged into ~
    exec > >(tee -a "$LOG") 2>&1
    exec 9>"${XDG_RUNTIME_DIR:-/tmp}/mbp115-setup.lock"
    flock -n 9 || { echo "setup.sh is already running (in another terminal or in MacBook Pro Setup)."; exit 5; }
    rm -f "$STOPF"
    run_status pid=$$ started="$(date +%s)" phase=running step= done= failed= skipped= waiting= log="$LOG"
    trap 'run_status phase=stopped step=; exit 130' INT TERM HUP
    install_launcher
    export MBP115_UI_WAIT=${MBP115_UI_WAIT:-300}   # GNOME's extension dialogs: 5 minutes to click (mbp115-ui waits 60 s alone)
fi
echo "=== setup.sh $(date '+%F %T')  kit $KIT$([ "$RESUMED" = yes ] && echo '  (resumed after reboot/logout)')$([ -n "$ANSWERS" ] && echo "  answers $ANSWERS")"
# shellcheck disable=SC1090
. "$OS_RELEASE"
model=$(model_id)
say "Preflight"
note "Machine: $model, Ubuntu $VERSION_ID, kernel $k"
note "Path: $(model_title "$PROFILE") - ${STEPS[*]}"
case $PROFILE:$VERSION_ID in
    mbp115:26.10) ;;
    mba6:26.04|mba6:26.10) ;;
    mba6:*) note "$c_bad Ubuntu $VERSION_ID is not supported on this Mac (needs 26.04 or 26.10)."; run_status phase=failed; exit 1 ;;
    *:24.04) note "Upgrade first: sudo bash upgrade/1-prepare-2404.sh, reboot, sudo do-release-upgrade (to 26.04),"
           note "then sudo bash upgrade/2-after-2604.sh, sudo do-release-upgrade (to 26.10), then run setup.sh again."; run_status phase=failed; exit 1 ;;
    *:26.04) note "Upgrade first: sudo bash upgrade/2-after-2604.sh, sudo do-release-upgrade (to 26.10), then run setup.sh again."; run_status phase=failed; exit 1 ;;
    *) note "$c_bad Ubuntu $VERSION_ID is not supported (needs 26.10)."; run_status phase=failed; exit 1 ;;
esac
[ "${XDG_CURRENT_DESKTOP:-}" = "ubuntu:GNOME" ] || [[ ${XDG_CURRENT_DESKTOP:-} == *GNOME* ]] \
    || note "Not running inside a GNOME session: the touchpad and look & feel steps will be skipped."
# a dry run needs no password and writes no log
if [ "$DRY" = yes ]; then print_status; echo; echo "Dry run: nothing changed."; exit 0; fi
run_status waiting=sudo
sudo -v || { run_status phase=failed waiting=; exit 1; }
run_status waiting=
( while kill -0 $$ 2>/dev/null; do sudo -n true; sleep 50; done ) 2>/dev/null 9>&- &

print_status

# a terminal run: the questions of the steps that run alone come now, so that the kernel build really runs on its own
declare -A DECIDED=()
if [ -z "$ANSWERS" ] && [ "$YES" != yes ]; then
    for s in mbpfan prochot igpu kernel; do
        wanted "$s" || continue
        st=$(state_of "$s"); case $st in todo*|update*) ;; *) continue ;; esac
        if ask "$(describe "$s"): $([[ $st == update* ]] && echo update || echo set up)?" y; then DECIDED[$s]=yes; else DECIDED[$s]=no; fi
    done
    if [ "${DECIDED[kernel]:-}" = yes ]; then
        if ask "Delete old kernel sources and headers before the build and the build tree afterwards (frees ~10-15 GB; the .debs of installed kernels are kept)?" y; then ANS[kernel.cleanup]=yes; else ANS[kernel.cleanup]=no; fi
    fi
fi

need_reboot=no need_logout=no stopped=no failed=() ok=() skipped=()
for s in "${STEPS[@]}"; do
    if [ -e "$STOPF" ]; then rm -f "$STOPF"; stopped=yes; break; fi   # setup.sh --stop (the app's "Stop ...")
    wanted "$s" || continue
    [ "$s" = check ] && continue
    st=$(state_of "$s")
    case $st in
        n/a*) continue ;;
        done*) [[ ",$AGAIN," == *",$s,"* ]] || continue ;;
        pending-reboot*) need_reboot=yes; continue ;;
        pending-logout*) need_logout=yes; continue ;;
    esac
    # steps that only make sense after the reboot of an earlier step
    if [ "$s" = dgpu-off ] && [ "$need_reboot" = yes ]; then continue; fi
    if [[ $s == touchpad || $s == panel || $s == desktop || $s == keys || $s == theme || $s == spotlight || $s == lookfeel ]] && [[ ${XDG_CURRENT_DESKTOP:-} != *GNOME* ]]; then continue; fi
    say "$s - $(describe "$s")"
    # every change to the system is confirmed first; keys/theme/login/spotlight/mail list their changes and ask themselves;
    # with --answers the user chose the steps in the app already
    case $s in keys|theme|login|spotlight|mail) ;;
        *) [ -n "$ANSWERS" ] || [ "${DECIDED[$s]:-}" = yes ] || { [ -z "${DECIDED[$s]:-}" ] \
               && ask "$([[ $st == update* ]] && echo Update || echo Do) this step?" "$([ "$s" = lookfeel ] && echo n || echo y)"; } \
               || { note "skipped"; skipped+=("$s"); run_status skipped="${skipped[*]}"; continue; } ;;
    esac
    f=${s//-/_}_run
    run_status step="$s"
    apt_wait
    "$f"; rc=$?
    if [ $rc -eq 3 ] && [[ $s =~ ^(keys|theme|login|spotlight|mail)$ ]]; then   # only these installers ask themselves
        note "$s: not changed"
        skipped+=("$s"); run_status skipped="${skipped[*]}"
    elif [ $rc -eq 0 ]; then
        st=$(state_of "$s")
        case $st in pending-reboot*) need_reboot=yes ;; pending-logout*) need_logout=yes ;; esac
        note "$c_ok $s: ${st}"
        ok+=("$s"); run_status done="${ok[*]}"
    else
        failed+=("$s"); run_status failed="${failed[*]}"
        note "$c_bad $s failed - see the output above and ${LOG/#"$HOME"/\~}"
        [ "$s" = base ] || [ "$s" = kernel ] && break     # later steps depend on these
    fi
done
run_status step=

print_status
if [ ${#failed[@]} -gt 0 ]; then
    run_status phase=failed
    echo; echo "$c_bad Failed: ${failed[*]}. Fix the cause and run ./setup.sh again (it continues where it stopped)."
    exit 1
fi
if [ "$stopped" = yes ]; then
    run_status phase=stopped
    echo; echo "$c_wait Stopped on request. Run ./setup.sh again (or MacBook Pro Setup) to continue where it stopped."
    exit 0
fi
if [ "$need_reboot" = yes ] || [ "$need_logout" = yes ]; then
    install_resume
    d=y; [ "$YES" = yes ] && d=n   # --yes confirms the steps, never a reboot or log-out; with --answers the app asks
    if [ "$need_reboot" = yes ]; then
        run_status phase=reboot
        echo; echo "$c_wait A reboot is needed. setup.sh opens itself again after the next login."
        if [ -z "$ANSWERS" ] && ask "Reboot now?" $d; then sleep 2; sudo systemctl reboot; fi
    else
        run_status phase=logout
        echo; echo "$c_wait Log out of the desktop and back in (desktop session, not an online account): new extensions and the video driver's path load at login."
        if [ -z "$ANSWERS" ] && ask "Log out of the desktop now?" $d; then gnome-session-quit --logout; fi
    fi
    exit 0
fi
remove_resume
if wanted check; then run_status step=check; say "check - $(describe check)"; check_run; fi
run_status step= phase=done
echo; echo "$c_ok Setup complete. Re-run ./setup.sh any time: after kernel updates it rebuilds what is needed."
