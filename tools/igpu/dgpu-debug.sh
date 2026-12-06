#!/bin/bash
# Diagnostics: why does the Radeon not come back up after "off" (vga_switcheroo OFF)?
#   sudo bash tools/igpu/dgpu-debug.sh          off -> on
#   sudo bash tools/igpu/dgpu-debug.sh --s3     off -> suspend (wakes itself after 20 s) -> on
# Sequence: measure state -> Radeon off -> measure -> [S3] -> Radeon on (with amdgpu debug output) -> measure for 40 s.
# amdgpu tests the card itself ~2 s after power-on (IB tests) - so errors show up in the log.
# Afterwards amdgpu probably hangs: save the result file, then reboot (if needed, hold the power button for 5 s).
set -uo pipefail
S3=no; [ "${1:-}" = --s3 ] && S3=yes
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo"; exit 1; }
SW=/sys/kernel/debug/vgaswitcheroo/switch
DEV=0000:01:00.0; BR=0000:00:01.0
mountpoint -q /sys/kernel/debug || mount -t debugfs none /sys/kernel/debug
grep -q ':DIS:.*:Pwr:' "$SW" 2>/dev/null || { echo "Radeon is not on (reboot first)"; exit 1; }
grep -q 'IGD:+' "$SW" || { echo "Panel is not driven by Intel - aborting"; exit 1; }
user=${SUDO_USER:-root}; home=$(getent passwd "$user" | cut -d: -f6)
out=$home/dgpu-debug-$(date +%Y%m%d-%H%M)$([ "$S3" = yes ] && echo -s3).txt
echo "Warning: a reboot is required afterwards. Results go to $out"
read -r -p "Continue? [y/N] " a; [ "$a" = y ] || exit 0

snap() {   # $1 title
    echo "===== $1 ($(date +%T))"
    cat "$SW"
    echo "-- Radeon $DEV: Vendor=$(setpci -s $DEV VENDOR_ID 2>/dev/null) Command=$(setpci -s $DEV COMMAND 2>/dev/null) PM state=$(cat /sys/bus/pci/devices/$DEV/power_state 2>/dev/null)"
    lspci -vv -s $DEV 2>/dev/null | grep -E 'MSI:|LnkSta:|Status: Cap' | sed 's/^/   /'
    echo "   MSI IRQs: $(ls /sys/bus/pci/devices/$DEV/msi_irqs 2>/dev/null | tr '\n' ' ')"
    echo "-- Bridge $BR: $(lspci -vv -s $BR 2>/dev/null | grep -E 'LnkSta:' | head -1 | xargs) | PM=$(cat /sys/bus/pci/devices/$BR/power_state 2>/dev/null) runtime=$(cat /sys/bus/pci/devices/$BR/power/runtime_status 2>/dev/null)"
    echo "-- Interrupts: $(grep -i amdgpu /proc/interrupts | awk '{s=0; for(i=2;i<=NF;i++) if ($i ~ /^[0-9]+$/) s+=$i; print s}')"
}
{
    uname -r; cat /proc/cmdline
    snap "BEFORE (on)"
    echo "<6>mbp115-dgpu-debug: OFF" > /dev/kmsg
    echo OFF > "$SW"; sleep 3
    snap "AFTER OFF"
    if [ "$S3" = yes ]; then
        echo "<6>mbp115-dgpu-debug: S3" > /dev/kmsg
        rtcwake -m no -s 20 >/dev/null && systemctl suspend -i
        sleep 25                                   # continues after wake-up
        snap "AFTER S3"
    fi
    old=$(cat /sys/module/drm/parameters/debug); echo 0x2 > /sys/module/drm/parameters/debug   # amdgpu driver details
    echo "<6>mbp115-dgpu-debug: ON" > /dev/kmsg
    ( echo ON > "$SW"; echo "<6>mbp115-dgpu-debug: ON done" > /dev/kmsg ) &
    # grep -c, not -q: -q stops at the match, and when the driver has logged more since, dmesg dies of SIGPIPE
    # and pipefail turns "done" into "still blocked"
    for i in $(seq 40); do sleep 1; dmesg | grep -c 'mbp115-dgpu-debug: ON done' >/dev/null && break; done
    echo "ON write after ${i}s: $(dmesg | grep -c 'ON done' >/dev/null && echo finished || echo STILL BLOCKED)"
    sleep 8                                        # wait for the amdgpu IB tests
    snap "AFTER ON"
    echo "$old" > /sys/module/drm/parameters/debug
    echo "===== Kernel log since OFF"
    dmesg | sed -n '/mbp115-dgpu-debug: OFF/,$p' | grep -vE 'Call Trace|^\[ *[0-9.]+\]  [ ?]' \
        | grep -vE 'audit:|apparmor|veth|br-[0-9a-f]+:|Bluetooth|rfkill' | head -500
} > "$out" 2>&1
chown "$user": "$out"; sync
echo "Done: $out ($(wc -l < "$out") lines). Please send it, then reboot."
