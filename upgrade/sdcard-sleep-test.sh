#!/bin/bash
# Sleep test for the MacBookAir6,2's SD card reader hook (63-mba6-sdcard). Save your work first, leave the lid open,
# nothing in the card reader.
#   sudo bash upgrade/sdcard-sleep-test.sh [awake] [log file]    default log: /var/tmp/mba6-sdcard-test.log
#   A       awake: the hook switches the reader off and on again; with "awake" that is all
#   1 - 3   sleep with the hook (in place for this test only, unless it is installed); the clock wakes the Mac
#   4       sleep without it: the reader dies; then the hook brings it back, awake
#   5       sleep with the hook again
# Each wake is measured by the kernel's own timestamps. The test stops at the first thing that is not as expected,
# above all a keyboard that is gone. It never touches the USB controller. It ends with the reader on and the hook as
# it was before.
set -uo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo"; exit 1; }
[ "$(cat /sys/class/dmi/id/product_name)" = MacBookAir6,2 ] || { echo "For the MacBookAir6,2 only"; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
only=""; [ "${1:-}" != awake ] || { only=awake; shift; }
log=${1:-/var/tmp/mba6-sdcard-test.log}
SRC=$here/63-mba6-sdcard
HOOK=/usr/lib/systemd/system-sleep/63-mba6-sdcard
SIDE=/run/mba6-sdcard-test.hook   # an installed hook waits here

say() { printf '%s %s\n' "$(date +%T)" "$*" | tee -a "$log"; }
stop() { say "STOP: $*"; exit 1; }
there() { [ "$(cat "/sys/bus/usb/devices/$1/idProduct" 2>/dev/null)" = "$2" ]; }
reader() { there 2-3 8406 && echo there || echo gone; }
port() { cat /sys/kernel/debug/usb/xhci/0000:00:14.0/ports/port12/portsc 2>/dev/null || echo "?"; }
keyboard() { there 1-5 0291 || stop "the keyboard is gone from USB"; }
wait_for() { local i; for i in $(seq 100); do [ "$(reader)" = "$1" ] && return 0; sleep .1; done; return 1; }   # 10 s
finish() {
    python3 -I "$SRC" post suspend
    if [ -e $SIDE ]; then install -m755 $SIDE $HOOK; rm -f $SIDE; else rm -f $HOOK; fi
    rtcwake -m disable >/dev/null 2>&1
    [ -z "${SUDO_UID:-}" ] || chown "$SUDO_UID" "$log"
}
off_on() {   # the hook by hand, the Mac awake
    "$SRC" pre suspend; wait_for gone || stop "the reader did not go off"
    say "$1: off, $("$SRC" status), port $(port)"; keyboard
    sleep 1; "$SRC" post suspend; wait_for there || stop "the reader did not come back"
    say "$1: on, $("$SRC" status), port $(port)"; keyboard
}
# the last sleep by the kernel's clock, which stands still during sleep: how long the Mac slept, the wake from the
# return of the firmware to the end of the resume, and a firmware loop that timed out
measure() {
    journalctl -k -b -o json --no-pager --since "$1" 2>/dev/null | python3 -I -c '
import json, sys
start = fw = end = None; slow = ""
for line in sys.stdin:
    e = json.loads(line); m = e.get("MESSAGE"); t = e.get("_SOURCE_MONOTONIC_TIMESTAMP")
    if not isinstance(m, str) or not t: continue
    t = int(t) / 1e6; now = int(e["__REALTIME_TIMESTAMP"]) / 1e6
    if "PM: suspend entry" in m: start, fw, end, slow = (t, now), None, None, ""
    if "Low-level resume complete" in m: fw = t
    if "AE_AML_LOOP_TIMEOUT" in m and "_PS0" in m: slow = ", firmware loop timed out"
    if "PM: suspend exit" in m: end = (t, now)
if start and fw and end: print("slept %.0f s, woke in %.1f s%s" % (end[1] - start[1] - end[0] + start[0], end[0] - fw, slow))
else: print("not measured")'
}
cycle() {
    local n0 since i
    say "$1: reader $(reader)"
    n0=$(cat /sys/power/suspend_stats/success); since=$(date '+%F %T'); sync
    rtcwake -m no -s 30 >/dev/null || stop "the clock's alarm cannot be set"
    systemctl suspend || stop "systemctl suspend failed"
    for i in $(seq 120); do [ "$(cat /sys/power/suspend_stats/success)" -gt "$n0" ] && break; sleep 1; done
    [ "$(cat /sys/power/suspend_stats/success)" -gt "$n0" ] || stop "the Mac did not sleep"
    sleep 10   # the reader, and the kernel's lines in the journal
    say "$1: $(measure "$since"), reader $(reader), port $(port)"; keyboard
}

: > "$log"
[ ! -e $HOOK ] || mv $HOOK $SIDE
trap finish EXIT; trap 'exit 130' INT TERM HUP
say "start, kernel $(uname -r), hook installed: $([ -e $SIDE ] && echo yes || echo no), reader $(reader), port $(port)"
say "$("$SRC" status)"; keyboard
off_on A
[ -z "$only" ] || { say END; exit 0; }
install -m755 "$SRC" $HOOK
for i in 1 2 3; do cycle "$i hook"; [ "$(reader)" = there ] || stop "the reader is gone"; done
rm -f $HOOK
cycle "4 no hook"
off_on "  hook by hand"
install -m755 "$SRC" $HOOK
cycle "5 hook"
say END
