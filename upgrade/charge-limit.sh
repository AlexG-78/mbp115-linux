#!/bin/bash
# Battery charge limit on Ubuntu's own kernel (MacBook Air path): the kernel's modules sbs and applesmc with the kit's
# charge-limit patch, built through DKMS in place of the stock ones. The battery then has
# charge_control_end_threshold, backed by the SMC key BCLM, and a udev rule lets UPower offer it: GNOME Settings >
# Power shows "Battery Charging" with "Preserve Battery Health" (stop at 80 %).
#   sudo bash upgrade/charge-limit.sh          build, install and load; the limit itself stays as it is
#   bash upgrade/charge-limit.sh status        exit 0 when this build is installed for the running kernel
#   bash upgrade/charge-limit.sh supported     exit 0 when the kit has the patch for the running kernel's series
#   sudo bash upgrade/charge-limit.sh remove   limit back to 100 %, then the kernel's own modules again
# Exit 3: this Mac's SMC has no key BCLM, nothing was installed.
# The SMC keeps the limit across restarts and operating systems, and without these modules nothing on Linux can
# change it: that is why remove sets 100 % first.
# Kernels: Linux 7.0 (Ubuntu 26.04). DKMS rebuilds for every 7.0 kernel update. On another series it builds nothing:
# the kernel's own modules load, and the limit keeps its last value. The MacBook Pro's patched kernel has the same
# change built in (patches/0005).
set -euo pipefail
export LC_COLLATE=C   # SMC key names compare byte by byte
KIT=$(cd "$(dirname "$0")/.." && pwd)
R=${MBP115_ROOT:-}    # tests: sources, DKMS tree and udev rule below this directory; built, not installed; no apt
NAME=mbp115-charge-limit
KREL=${MBP115_KREL:-$(uname -r)}   # tests: another kernel
# One row per kernel series the patch is carried to. BASE: the kernel release the three files are taken from (7.0.14 is
# what Ubuntu's 7.0.0-44 is built on); FILES: their sha256 and path in that release.
case $KREL in
    7.0.*) SERIES='^7\.0\.' BASE=7.0.14 PATCH=$KIT/upgrade/charge-limit-7.0.patch
           FILES="f8a2b1123dd8cdf0c064632c7d51c37c22c40a47bc004829f0c430c610a13870 drivers/acpi/sbs.c
9ea00ff497586a62ae3f61c8f821cce9e140971b3550235d3404e93ed775f086 drivers/acpi/sbshc.h
5fa1519c633293c3dfa39769d8c2aa2051bcaff5a918888a159179f7089a0e00 drivers/hwmon/applesmc.c" ;;
    *) SERIES="" BASE=none PATCH="" FILES="" ;;
esac
V=$BASE-mbp1          # raise the suffix when the patch changes, so installs rebuild
RULE=/etc/udev/rules.d/61-mbp115-charge-limit.rules
BAT=/sys/class/power_supply/BAT0
LIMIT=$BAT/charge_control_end_threshold
SMC=/sys/devices/platform/applesmc.768

dk() {   # dkms on the system's trees, in tests on the ones below $R
    [ -n "$R" ] || { dkms "$@"; return; }
    mkdir -p "$R/var/lib/dkms" "$R/usr/src" "$R/lib/modules"
    dkms "$@" --dkmstree "$R/var/lib/dkms" --sourcetree "$R/usr/src" --installtree "$R/lib/modules"
}
versions() { dk status -m $NAME 2>/dev/null | sed -n "s|^$NAME/\([^,:]*\)[,:].*|\1|p" | sort -u; }
# This version's two modules for the running kernel, where DKMS installs them (tests: where it builds them, installing
# needs root). Files, not "dkms status": setup.sh asks on every status line, also where no dkms is installed.
modules() {
    local d=/lib/modules/$KREL/updates/dkms m
    [ -z "$R" ] || d=$R/var/lib/dkms/$NAME/$V/$KREL/$(uname -m)/module
    [ -f "$R/usr/src/$NAME-$V/dkms.conf" ] || return 1
    for m in sbs applesmc; do compgen -G "$d/$m.ko*" >/dev/null || return 1; done
}

if [ "${1:-}" = status ]; then
    modules && cmp -s "$KIT/upgrade/${RULE##*/}" "$R$RULE" || exit 1; exit 0
fi
if [ "${1:-}" = supported ]; then [ -n "$SERIES" ]; exit; fi
if [ "${1:-}" = version ]; then echo "$V"; exit; fi   # tests
[ "$(id -u)" -eq 0 ] || [ -n "$R" ] || { echo "Run with sudo"; exit 1; }

# 0 when the modules that are loaded are the ones modprobe would load now
current() {
    local m
    for m in sbs applesmc; do
        [ "$(cat /sys/module/$m/srcversion 2>/dev/null)" = "$(modinfo -F srcversion $m 2>/dev/null)" ] || return 1
    done
}
# The loaded sbs and applesmc out, the installed ones in. 1: one of them is in use, they change at the next restart.
swap() {
    current && return 0
    if [ -d /sys/module/applesmc ] && ! rmmod applesmc 2>/dev/null; then return 1; fi
    if [ -d /sys/module/sbs ] && ! rmmod sbs 2>/dev/null; then modprobe applesmc || true; return 1; fi
    modprobe sbs && modprobe applesmc
}
# udev looks at the battery again with the rules as they are now, then UPower starts again: it holds on to the keyboard
# backlight of an applesmc that left ("writing '77' to device failed", 2026-12-06) and to the limits a battery had
refresh() {
    udevadm settle --timeout=10 || true
    [ ! -e "$BAT" ] || udevadm trigger --action=change "$BAT" || true
    udevadm settle --timeout=10 || true
    systemctl try-restart upower 2>/dev/null || true
}

if [ "${1:-}" = remove ]; then
    rm -f "$R$RULE"
    back=no
    if [ -z "$R" ]; then
        udevadm control --reload
        if [ -w "$LIMIT" ]; then
            udevadm trigger --action=change "$BAT" && udevadm settle --timeout=10 || true   # UPower lets go of the limit first
            echo 100 > "$LIMIT" && back=yes
        fi
    fi
    for o in $(versions); do dk remove -m $NAME -v "$o" --all >/dev/null || true; rm -rf "$R/usr/src/$NAME-$o"; done
    if [ -z "$R" ]; then
        swap || echo "   sbs or applesmc is in use: the kernel's own modules load at the next restart"
        refresh
    fi
    if [ "$back" = yes ] || [ -n "$R" ]; then echo "   removed; the battery charges to 100 % again"
    else echo "   removed. The limit could not be set back to 100 % first (these modules were not loaded): the SMC keeps its last one"; fi
    exit 0
fi

[ -n "$SERIES" ] || { echo "The charge limit modules are made for Linux 7.0 (Ubuntu 26.04); this is Linux $KREL. Nothing changed."; exit 1; }

# 0 the SMC has the key BCLM, 1 it has not, 2 no applesmc to ask. Read-only: the driver's key list, sorted by name
has_bclm() {
    local i n k
    [ -e "$LIMIT" ] && return 0
    [ -e "$SMC/key_count" ] || modprobe applesmc 2>/dev/null || return 2
    n=$(cat "$SMC/key_count" 2>/dev/null) || return 2
    for ((i = 0; i < n; i++)); do
        echo "$i" > "$SMC/key_at_index" 2>/dev/null || return 2
        k=$(cat "$SMC/key_at_index_name" 2>/dev/null) || continue
        [[ $k < BCLM ]] && continue
        [ "$k" = BCLM ]; return
    done
    return 1
}
if [ -z "$R" ]; then
    rc=0; has_bclm || rc=$?
    [ "$rc" -ne 1 ] || { echo "This Mac's SMC has no charge limit (no key BCLM). Nothing changed."; exit 3; }
    [ "$rc" -ne 2 ] || { echo "The SMC driver applesmc does not load, so the SMC cannot be asked for its charge limit. Nothing changed."; exit 1; }
    apt-get install -y --no-install-recommends dkms curl patch "linux-headers-$KREL" >/dev/null \
        || { echo "WARNING: build tools for the charge limit modules not installed, nothing changed"; exit 1; }
fi

# fetch_file <path> <to> <sha256>: from kernel.org's stable tree, else from its mirror on GitHub; the checksum decides
fetch_file() {
    local url
    [ -z "${MBP115_KERNEL_FILES:-}" ] || { cp "$MBP115_KERNEL_FILES/$1" "$2" && echo "$3  $2" | sha256sum -c --quiet; return; }   # tests: local copies
    for url in "https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git/plain/$1?h=v$BASE" \
               "https://raw.githubusercontent.com/gregkh/linux/v$BASE/$1"; do
        curl -sfL --max-time 60 -o "$2" "$url" && echo "$3  $2" | sha256sum -c --quiet 2>/dev/null && return 0
    done
    return 1
}

for o in $(versions); do
    [ "$o" = "$V" ] || { dk remove -m $NAME -v "$o" --all >/dev/null || true; rm -rf "$R/usr/src/$NAME-$o"; }
done
if [ -z "$(versions)" ]; then
    src=$R/usr/src/$NAME-$V
    rm -rf "$src"; mkdir -p "$src"
    while read -r sum f; do
        mkdir -p "$src/${f%/*}"
        fetch_file "$f" "$src/$f" "$sum" || { rm -rf "$src"; echo "WARNING: $f of Linux $BASE could not be fetched (no network?), nothing changed"; exit 1; }
    done <<<"$FILES"
    patch -p1 -s --no-backup-if-mismatch -d "$src" < "$PATCH"
    printf 'obj-m := drivers/acpi/sbs.o drivers/hwmon/applesmc.o\nccflags-y := -I$(src)/include\n' > "$src/Kbuild"
    cat > "$src/dkms.conf" <<EOF
PACKAGE_NAME="$NAME"
PACKAGE_VERSION="$V"
BUILT_MODULE_NAME[0]="sbs"
BUILT_MODULE_LOCATION[0]="drivers/acpi"
DEST_MODULE_LOCATION[0]="/updates/dkms"
BUILT_MODULE_NAME[1]="applesmc"
BUILT_MODULE_LOCATION[1]="drivers/hwmon"
DEST_MODULE_LOCATION[1]="/updates/dkms"
BUILD_EXCLUSIVE_KERNEL="$SERIES"
AUTOINSTALL="yes"
EOF
    dk add -m $NAME -v "$V" >/dev/null
fi
if [ -n "$R" ]; then   # stderr too: without root DKMS cannot read its signing key and says so for every module
    dk build -m $NAME -v "$V" -k "$KREL" --kernelsourcedir "/lib/modules/$KREL/build" >/dev/null 2>&1 || true
else
    dk install -m $NAME -v "$V" -k "$KREL" >/dev/null || true
fi
modules || { echo "WARNING: the charge limit modules did not build (see the dkms make.log), nothing changed"; exit 1; }
install -Dm644 "$KIT/upgrade/${RULE##*/}" "$R$RULE"
[ -z "$R" ] || { echo "   $NAME $V built"; exit 0; }

udevadm control --reload
if swap; then
    refresh
    [ -e "$LIMIT" ] && echo "   charge limit ready, now at $(cat "$LIMIT") %; GNOME Settings > Power: Battery Charging" \
        || echo "WARNING: the modules are loaded, but the battery shows no charge limit"
else
    echo "   installed; sbs or applesmc is in use: the charge limit is there after the next restart"
fi
