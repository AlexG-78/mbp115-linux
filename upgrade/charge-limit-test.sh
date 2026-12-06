#!/bin/bash
# charge-limit-test.sh - sandbox test for upgrade/charge-limit.sh (no root, nothing outside a temp dir, nothing loaded)
#   bash upgrade/charge-limit-test.sh
# Part 1 runs anywhere: the patch against patches/0005, the udev rule, status from files. Part 2 builds the two modules
# for real through DKMS below the temp dir; it needs a Linux 7.0 kernel with its headers, dkms, and the three kernel
# files (from the network, or MBP115_KERNEL_FILES=<dir with drivers/...>). It is skipped, and says so, where one is missing.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd); KIT=${here%/*}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0 bad=0
t() { n=$((n+1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; bad=$((bad+1)); fi; }
C=$here/charge-limit.sh P=$here/charge-limit-7.0.patch RULE=61-mbp115-charge-limit.rules
cl() { MBP115_ROOT=$T/root bash "$C" "$@"; }

# the 7.0 patch is patches/0005 carried over: the same lines added and removed, but for the Kconfig hunk
changed() { awk -v c="$2" 'substr($0, 1, 1) == c && substr($0, 2, 1) != c' "$1" | grep -v 'depends on ACPI_SBS' | sort; }
P5=$KIT/patches/0005-applesmc-battery-charge-limit-through-SMC-key-BCLM.patch
t "patch: adds what patches/0005 adds" "$(changed "$P" + | sha256sum)" "$(changed "$P5" + | sha256sum)"
t "patch: removes what patches/0005 removes" "$(changed "$P" - | sha256sum)" "$(changed "$P5" - | sha256sum)"
t "patch: the files it changes" "$(sed -n 's|^+++ b/||p' "$P" | tr '\n' ' ')" "drivers/acpi/sbs.c drivers/hwmon/applesmc.c include/acpi/sbs.h "

# the rule for UPower: only a battery with an end threshold and no start threshold gets a limit
if udevadm verify --help >/dev/null 2>&1; then
    udevadm verify --no-summary "$here/$RULE" >/dev/null 2>&1; t "rule: udev accepts it" $? 0
fi
t "rule: one rule, for the end threshold alone" "$(grep -vc '^#' "$here/$RULE")|$(grep -c 'TEST=="charge_control_end_threshold", TEST!="charge_control_start_threshold", ENV{CHARGE_LIMIT}="_,80"' "$here/$RULE")" "1|1"

# which kernels, and status from the files DKMS leaves
export MBP115_KREL=7.0.0-44-generic
cl supported; t "kernel 7.0: supported" $? 0
MBP115_KREL=7.3.0-10-generic cl supported; t "kernel 7.3: not yet" $? 1
MBP115_KREL=6.8.0-155-generic cl supported; t "kernel 6.8: no" $? 1
out=$(MBP115_KREL=7.3.0-10-generic cl 2>&1); t "kernel 7.3: the installer changes nothing" "$?|$(grep -c 'made for Linux 7.0' <<<"$out")|$(ls "$T/root" 2>/dev/null | wc -l)" "1|1|0"
v=$(cl version); t "version: the kernel release of the files and the kit's suffix" "$([[ $v =~ ^7\.0\.[0-9]+-mbp[0-9]+$ ]] && echo yes)" yes
cl status; t "status: nothing there" $? 1
m=$T/root/var/lib/dkms/mbp115-charge-limit/$v/$MBP115_KREL/$(uname -m)/module
mkdir -p "$T/root/usr/src/mbp115-charge-limit-$v" "$m" "$T/root/etc/udev/rules.d"
: > "$T/root/usr/src/mbp115-charge-limit-$v/dkms.conf"; : > "$m/sbs.ko.zst"; : > "$m/applesmc.ko.zst"
cl status; t "status: built, no rule" $? 1
echo "# older" > "$T/root/etc/udev/rules.d/$RULE"; cl status; t "status: an older rule" $? 1
cp "$here/$RULE" "$T/root/etc/udev/rules.d/"; cl status; t "status: built and the kit's rule" $? 0
MBP115_KREL=7.0.0-45-generic cl status; t "status: not built for the next kernel" $? 1
rm "$m/sbs.ko.zst"; cl status; t "status: one module missing" $? 1
out=$(MBP115_ROOT="" bash "$C" 2>&1); t "without root and without a test dir: refused" "$?|$out" "1|Run with sudo"
unset MBP115_KREL; rm -rf "$T/root"

# part 2: the real build
skip=""
bash "$C" supported || skip="this kernel ($(uname -r)) is not Linux 7.0"
[ -n "$skip" ] || command -v dkms >/dev/null || skip="no dkms"
[ -n "$skip" ] || [ -e "/lib/modules/$(uname -r)/build/Makefile" ] || skip="no headers for the running kernel"
if [ -z "$skip" ]; then
    out=$(cl 2>&1); rc=$?
    if [ $rc -ne 0 ] && grep -q 'could not be fetched' <<<"$out"; then skip="the kernel files could not be fetched (no network?)"; fi
fi
if [ -n "$skip" ]; then
    echo "skip the build through DKMS: $skip"
else
    v=$(cl version); m=$T/root/var/lib/dkms/mbp115-charge-limit/$v/$(uname -r)/$(uname -m)/module
    t "build: installer exit 0" "$rc|$(tail -1 <<<"$out")" "0|   mbp115-charge-limit $v built"
    cl status; t "build: status" $? 0
    unpack() { case $1 in *.zst) zstd -dqc "$1" ;; *.xz) xz -dc "$1" ;; *.gz) gzip -dc "$1" ;; *) cat "$1" ;; esac; }   # as DKMS compressed it
    for mod in sbs applesmc; do f=$(compgen -G "$m/$mod.ko*" | head -1); unpack "$f" > "$T/$mod.ko"; done
    t "build: for the running kernel" "$(modinfo -F vermagic "$T/applesmc.ko" | cut -d' ' -f1)" "$(uname -r)"
    t "build: applesmc uses the patched sbs" "$(modinfo -F depends "$T/applesmc.ko")" sbs
    # counted, not grep -q: a reader that leaves early kills strings, and pipefail turns the match into a miss
    t "build: sbs has the battery hooks" "$([ "$(strings "$T/sbs.ko" | grep -cx 'sbs_hook_register')" -ge 1 ] && echo yes)" yes
    t "build: applesmc reports the key" "$([ "$(strings "$T/applesmc.ko" | grep -c 'bclm=%d')" -ge 1 ] && echo yes)" yes
    t "build: DKMS builds it for the 7.0 series only" "$(sed -n 's/^BUILD_EXCLUSIVE_KERNEL=//p' "$T/root/usr/src/mbp115-charge-limit-$v/dkms.conf")" '"^7\.0\."'
    t "build: the rule is installed" "$(cmp -s "$here/$RULE" "$T/root/etc/udev/rules.d/$RULE"; echo $?)" 0
    stamp=$(stat -c %Y "$T/root/usr/src/mbp115-charge-limit-$v/drivers/acpi/sbs.c")
    out=$(MBP115_KERNEL_FILES=$T/none cl 2>&1); t "second run: nothing fetched, nothing rebuilt" "$?|$(stat -c %Y "$T/root/usr/src/mbp115-charge-limit-$v/drivers/acpi/sbs.c")" "0|$stamp"
    cl remove >/dev/null 2>&1; t "remove: exit 0" $? 0
    cl status; t "remove: status" $? 1
    t "remove: source and rule gone" "$(ls "$T/root/usr/src" | wc -l)|$(ls "$T/root/etc/udev/rules.d" | wc -l)" "0|0"
fi

echo; [ $bad -eq 0 ] && echo "all ok ($n checks)" || echo "$bad failed of $n"
exit $((bad > 0))
