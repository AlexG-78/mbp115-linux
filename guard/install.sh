#!/bin/bash
# Install or remove the sleep guard, the kernel check hook and the tools.
#   sudo bash install.sh          install
#   sudo bash install.sh remove   remove
#   sudo bash install.sh iso on|off   the ISO key fix alone (MacBook Pro Control's settings, page Changes)
# Installs:
#   /usr/local/sbin/mbp115-sleep-guard     s2idle fallback when amdgpu runs without the fix (udev + systemd)
#   /etc/kernel/postinst.d/zz-mbp115-kernel-check   reports after every kernel update whether it has the fix
#   /usr/lib/systemd/system-sleep/62-mbp115-lid    sleep with the lid open: no instant wake-up, keys and the lid wake it
#   /usr/lib/systemd/system-sleep/63-mbp115-sdcard SD card reader back after sleep (USB controller reset on wake)
#   /etc/sysctl.d/60-mbp115-power.conf     NMI watchdog off (saves 0.5-1.6 W idle)
#   /etc/sysctl.d/61-mbp115-panic.conf     a kernel panic restarts the Mac instead of freezing it
#   /usr/local/sbin/mbp115-set-default     pins the GRUB default to one kernel
#   /etc/modprobe.d/mbp115-hid-apple.conf  ISO keyboards only: ^/° and </> in the right place (hid_apple iso_layout=1)
#   /usr/lib/firmware/mbp115-audio.fw, /etc/modprobe.d/mbp115-audio.conf   both speaker outputs (from the next start)
#   /usr/local/sbin/mbp115-bt-check (+ .service)   Bluetooth back when its chip missed the reset at boot
#   /usr/local/sbin/mbp115-lid-guard (+ .service)  a closed MacBook that stays awake or gets hot: sleep, then power off
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tools=$here/../tools
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo"; exit 1; }
ISO=/etc/modprobe.d/mbp115-hid-apple.conf ISO_OFF=/etc/mbp115/iso-off
# ISO keyboard (HID country code 13): hid_apple's automatic mode misses the internal keyboard of the 11,5
# (05ac:0274), so ^/° and </> come out swapped. Force the swap there; ANSI keyboards are left alone.
iso_apply() {
    [ ! -e $ISO_OFF ] || return 0   # switched off in the settings window
    grep -qs '^0d$' /sys/bus/hid/devices/*:05AC:*/country || return 0
    local conf='options hid_apple iso_layout=1'
    if [ "$(cat $ISO 2>/dev/null)" != "$conf" ]; then
        echo "$conf" > $ISO
        echo 1 > /sys/module/hid_apple/parameters/iso_layout 2>/dev/null || true
        update-initramfs -u >/dev/null      # hid_apple is in the initramfs (disk password prompt)
    fi
}
case ${1:-install} in
  install)
    install -Dm755 "$here/mbp115-sleep-guard"            /usr/local/sbin/mbp115-sleep-guard
    install -Dm644 "$here/mbp115-sleep-guard.service"    /etc/systemd/system/mbp115-sleep-guard.service
    install -Dm644 "$here/90-mbp115-guard.rules"         /etc/udev/rules.d/90-mbp115-guard.rules
    install -Dm755 "$here/zz-mbp115-kernel-check"        /etc/kernel/postinst.d/zz-mbp115-kernel-check
    install -Dm755 "$here/62-mbp115-lid"                 /usr/lib/systemd/system-sleep/62-mbp115-lid
    install -Dm755 "$here/63-mbp115-sdcard"              /usr/lib/systemd/system-sleep/63-mbp115-sdcard
    install -Dm755 "$tools/mbp115-set-default"           /usr/local/sbin/mbp115-set-default
    install -Dm644 "$here/60-mbp115-power.conf"          /etc/sysctl.d/60-mbp115-power.conf
    install -Dm644 "$here/61-mbp115-panic.conf"          /etc/sysctl.d/61-mbp115-panic.conf
    install -Dm644 "$here/mbp115-audio.fw"               /usr/lib/firmware/mbp115-audio.fw
    install -Dm644 "$here/mbp115-audio.conf"             /etc/modprobe.d/mbp115-audio.conf   # snd-hda-intel is not in the initramfs
    install -Dm755 "$here/mbp115-bt-check"               /usr/local/sbin/mbp115-bt-check
    install -Dm644 "$here/mbp115-bt-check.service"       /etc/systemd/system/mbp115-bt-check.service
    install -Dm755 "$here/mbp115-lid-guard"              /usr/local/sbin/mbp115-lid-guard
    install -Dm644 "$here/mbp115-lid-guard.service"      /etc/systemd/system/mbp115-lid-guard.service
    sysctl -q -p /etc/sysctl.d/60-mbp115-power.conf /etc/sysctl.d/61-mbp115-panic.conf
    mkdir -p /etc/mbp115; touch /etc/mbp115/fixed-kernels
    iso_apply
    # XanMod support was dropped: remove the old fix checker from earlier kit versions
    systemctl disable --now mbp115-fixcheck.timer 2>/dev/null || true
    rm -f /usr/local/sbin/mbp115-fixcheck /etc/systemd/system/mbp115-fixcheck.service /etc/systemd/system/mbp115-fixcheck.timer
    systemctl daemon-reload
    udevadm control --reload
    systemctl enable mbp115-sleep-guard.service mbp115-bt-check.service mbp115-lid-guard.service
    systemctl restart mbp115-lid-guard.service      # restart: an update must run the new script
    # classify every installed kernel once
    for k in /boot/vmlinuz-*; do
        [ -e "$k" ] || continue
        /etc/kernel/postinst.d/zz-mbp115-kernel-check "${k#/boot/vmlinuz-}" 2>&1 | sed 's/^/  /'
    done
    /usr/local/sbin/mbp115-sleep-guard --status
    ;;
  remove)
    hid=$([ -e $ISO ] && echo yes || true)
    systemctl disable mbp115-sleep-guard.service mbp115-bt-check.service 2>/dev/null || true
    systemctl disable --now mbp115-lid-guard.service 2>/dev/null || true
    systemctl disable --now mbp115-fixcheck.timer 2>/dev/null || true
    rm -f /usr/local/sbin/mbp115-sleep-guard /etc/systemd/system/mbp115-sleep-guard.service \
          /etc/udev/rules.d/90-mbp115-guard.rules /etc/kernel/postinst.d/zz-mbp115-kernel-check \
          /usr/lib/systemd/system-sleep/62-mbp115-lid /usr/lib/systemd/system-sleep/63-mbp115-sdcard \
          /etc/sysctl.d/60-mbp115-power.conf /etc/sysctl.d/61-mbp115-panic.conf /usr/lib/firmware/mbp115-audio.fw /etc/modprobe.d/mbp115-audio.conf \
          /usr/local/sbin/mbp115-bt-check /etc/systemd/system/mbp115-bt-check.service \
          /usr/local/sbin/mbp115-lid-guard /etc/systemd/system/mbp115-lid-guard.service \
          /usr/local/sbin/mbp115-fixcheck /usr/local/sbin/mbp115-set-default /etc/modprobe.d/mbp115-hid-apple.conf \
          /etc/systemd/system/mbp115-fixcheck.service /etc/systemd/system/mbp115-fixcheck.timer
    systemctl daemon-reload; udevadm control --reload
    sysctl -q kernel.nmi_watchdog=1 kernel.panic=0 kernel.softlockup_panic=0
    [ -n "$hid" ] && update-initramfs -u >/dev/null      # drop iso_layout from the initramfs too
    echo "removed (kept: /etc/mbp115/)"
    ;;
  iso)
    case ${2:-} in
      on) rm -f $ISO_OFF; iso_apply; echo "ISO key fix on." ;;
      off)
        mkdir -p /etc/mbp115; touch $ISO_OFF
        if [ -e $ISO ]; then
            rm -f $ISO
            echo -1 > /sys/module/hid_apple/parameters/iso_layout 2>/dev/null || true   # hid_apple's automatic mode
            update-initramfs -u >/dev/null
        fi
        echo "ISO key fix off: hid_apple decides again." ;;
      *) echo "Usage: $0 iso on|off"; exit 2 ;;
    esac ;;
  *) echo "Usage: $0 [install|remove|iso on|off]"; exit 2 ;;
esac
