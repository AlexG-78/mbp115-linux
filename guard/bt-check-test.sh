#!/bin/bash
# Sandbox test for mbp115-bt-check: stub commands in PATH, nothing touches the real Bluetooth.
#   bash guard/bt-check-test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"
stub() { printf '#!/bin/bash\n%s\n' "$2" > "$T/bin/$1"; chmod +x "$T/bin/$1"; }
stub sleep ':'
stub lsusb '[ -e "$T/chip" ]'
stub systemctl '[ -e "$T/bluetoothd" ]'
stub modprobe 'echo "modprobe $*" >> "$T/log"'
# the controller appears after the usbreset given in $T/fixed-after (0 = there from the start)
stub usbreset 'n=$(( $(cat "$T/resets" 2>/dev/null || echo 0) + 1 )); echo $n > "$T/resets"'
stub bluetoothctl 'f=$(cat "$T/fixed-after" 2>/dev/null || echo 99); [ "$(cat "$T/resets" 2>/dev/null || echo 0)" -ge "$f" ] && echo "Controller A0:99:9B:00:00:00 mac [default]"; true'
export T PATH="$T/bin:$PATH"
fails=0
case_() {   # name, chip, bluetoothd, fixed-after, expected exit code, expected resets
    rm -f "$T"/{chip,bluetoothd,fixed-after,resets,log}
    [ "$2" = yes ] && touch "$T/chip"; [ "$3" = yes ] && touch "$T/bluetoothd"
    echo "$4" > "$T/fixed-after"
    out=$(bash "$here/mbp115-bt-check"); rc=$?
    r=$(cat "$T/resets" 2>/dev/null || echo 0)
    if [ "$rc" = "$5" ] && [ "$r" = "$6" ]; then echo "ok   $1"; else echo "FAIL $1: exit $rc resets $r ($out)"; fails=$((fails + 1)); fi
}
case_ "no Apple chip: nothing to do"          no  yes 99 0 0
case_ "bluetoothd off: nothing to do"         yes no  99 0 0
case_ "controller there: no reset"            yes yes 0  0 0
case_ "hung chip, back after one reset"       yes yes 1  0 1
case_ "hung chip, back after the third reset" yes yes 3  0 3
case_ "never back: gives up after 3 resets"   yes yes 99 1 3
echo "$fails failed"; exit $fails
