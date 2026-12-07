#!/bin/bash
# MacBookAir6,2: the SD card reader is off while the Mac sleeps (63-mba6-sdcard, a systemd sleep hook). Without it the
# reader is gone after the first wake, and a later wake can take 30 s longer.
#   sudo bash upgrade/sdcard-sleep.sh          install; a reader that is gone already comes back at once
#   bash upgrade/sdcard-sleep.sh status        exit 0 when the kit's hook is installed
#   sudo bash upgrade/sdcard-sleep.sh remove
# Measure it: sdcard-sleep-test.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
R=${MBP115_ROOT:-}   # tests: the hook below this directory, the reader left alone
HOOK=/usr/lib/systemd/system-sleep/63-mba6-sdcard

case ${1:-install} in
  status) cmp -s "$here/${HOOK##*/}" "$R$HOOK" && [ -x "$R$HOOK" ] || exit 1; exit 0 ;;
  install|remove) ;;
  *) echo "Usage: $0 [status|remove]"; exit 2 ;;
esac
[ "$(id -u)" -eq 0 ] || [ -n "$R" ] || { echo "Run with sudo"; exit 1; }

if [ "${1:-install}" = remove ]; then
    rm -f "$R$HOOK"
    echo "SD card reader: the Mac sleeps without the hook again."
    exit 0
fi
model=${MBP115_MODEL:-$(cat /sys/class/dmi/id/product_name 2>/dev/null || true)}
[ "$model" = MacBookAir6,2 ] || { echo "For the MacBookAir6,2 only (this is $model)"; exit 1; }
install -Dm755 "$here/${HOOK##*/}" "$R$HOOK"
if [ -z "$R" ] && [ ! -e /sys/bus/usb/devices/2-3 ]; then $HOOK pre suspend; sleep 1; $HOOK post suspend; fi
echo "SD card reader: off during sleep, on again at wake-up."
