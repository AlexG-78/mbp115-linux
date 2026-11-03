#!/bin/bash
# Install the Intel GPU switcher (does NOT switch yet).
#   sudo bash tools/igpu/install.sh           install
#   sudo bash tools/igpu/install.sh remove    remove (reset the firmware setting first with "mbp115-gpu dgpu")
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo"; exit 1; }
case ${1:-install} in
  install)
    install -Dm755 "$here/mbp115-gpu"                /usr/local/sbin/mbp115-gpu
    install -Dm644 "$here/mbp115-gpu-rescue.service" /etc/systemd/system/mbp115-gpu-rescue.service
    install -Dm644 "$here/mbp115-dgpu-off.service"   /etc/systemd/system/mbp115-dgpu-off.service
    install -Dm755 "$here/61-mbp115-dgpu"            /usr/lib/systemd/system-sleep/61-mbp115-dgpu
    install -Dm644 "$here/61-mbp115-mutter-primary.rules" /etc/udev/rules.d/61-mbp115-mutter-primary.rules
    udevadm control --reload            # no trigger: rules apply at the next boot (a trigger disrupts the running session)
    /usr/local/sbin/mbp115-gpu amd-edp-off || true
    # installs switched before "mbp115-gpu igpu" recorded the choice: an Intel boot means Intel was chosen
    [ -e /etc/mbp115/boot-gpu ] || [ "$(cat /sys/bus/pci/devices/0000:00:02.0/boot_vga 2>/dev/null)" != 1 ] \
        || { mkdir -p /etc/mbp115 && echo intel > /etc/mbp115/boot-gpu; }
    systemctl daemon-reload
    systemctl enable mbp115-gpu-rescue.service
    /usr/local/sbin/mbp115-gpu status
    echo
    echo "Switch to Intel: sudo mbp115-gpu igpu  -> reboot"
    echo "If Intel is already active: log out and back in once so GNOME renders on Intel"
    ;;
  remove)
    systemctl disable mbp115-gpu-rescue.service mbp115-dgpu-off.service 2>/dev/null || true
    rm -f /usr/local/sbin/mbp115-gpu /etc/mbp115/boot-gpu /etc/systemd/system/mbp115-gpu-rescue.service /etc/systemd/system/mbp115-dgpu-off.service /usr/lib/systemd/system-sleep/61-mbp115-dgpu /etc/udev/rules.d/61-mbp115-mutter-primary.rules
    udevadm control --reload
    systemctl daemon-reload
    echo "removed"
    ;;
  *) echo "Usage: $0 [install|remove]"; exit 2 ;;
esac
