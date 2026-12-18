#!/bin/bash
# Sandbox test for mbp115-lid-guard: a fake /proc and /sys, stub systemctl, busctl, systemd-run, and a fake
# clock (the stub "date" moves 20 s per call, "sleep" returns at once). Nothing real is touched.
#   bash guard/lid-guard-test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
r=$T/root
mkdir -p "$T/bin" "$r/proc/acpi/button/lid/LID0" "$r/sys/class/power_supply/BAT0" "$r/sys/class/power_supply/ADP1" \
    "$r/run/user/$(id -u)" "$r"/sys/class/drm/card1-eDP-1 "$r"/sys/class/drm/card1-DP-1 "$r"/sys/class/drm/card2-eDP-2
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$T/bin/$1"; chmod +x "$T/bin/$1"; }
stub sleep ':'
stub sync ':'
stub date 't=$(cat "$T/clock"); echo "$t"; echo $((t + 20)) > "$T/clock"'
# a suspend that works puts the Mac to sleep: the clock jumps
stub systemctl 'echo "$*" >> "$T/calls"; case "$1" in suspend) [ -e "$T/suspend-works" ] && echo $(( $(cat "$T/clock") + 600 )) > "$T/clock";; esac; true'
stub systemd-run 'echo "notify $*" >> "$T/calls"'
stub busctl '[ -e "$T/logind-dead" ] && exit 1
case "$*" in
    *HandleLidSwitchExternalPower) echo "s \"\"" ;;
    *HandleLidSwitch) echo "s \"$(cat "$T/lid-action")\"" ;;
    *ListInhibitors) cat "$T/inhibitors" ;;
esac'
export T MBP115_ROOT=$r PATH="$T/bin:$PATH"
fails=0 n=0
world() {   # lid(open|closed) battery(°C) external-display(yes|no): everything else back to normal
    echo "state:      $1" > "$r/proc/acpi/button/lid/LID0/state"
    echo $(( $2 * 10 )) > "$r/sys/class/power_supply/BAT0/temp"; echo 0 > "$r/sys/class/power_supply/ADP1/online"
    echo connected > "$r/sys/class/drm/card1-eDP-1/status"; echo disconnected > "$r/sys/class/drm/card2-eDP-2/status"
    [ "$3" = yes ] && echo connected > "$r/sys/class/drm/card1-DP-1/status" || echo disconnected > "$r/sys/class/drm/card1-DP-1/status"
    echo suspend > "$T/lid-action"; echo 'a(ssssuu) 1 "sleep" "GNOME Shell" "GNOME needs to lock the screen" "delay" 1000 5513' > "$T/inhibitors"
    rm -f "$T/suspend-works" "$T/logind-dead"
}
run() { echo 1000 > "$T/clock"; : > "$T/calls"; MBP115_LID_TICKS=$1 bash "$here/mbp115-lid-guard" > "$T/out" 2>&1; }   # $1 ticks of 20 s
count() { grep -c -- "$1" "$T/calls"; }
check() { n=$((n + 1)); if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; sed 's/^/     /' "$T/calls" "$T/out"; fails=$((fails + 1)); fi; }

world open 40 no; run 30
check "lid open: nothing"                                    '[ ! -s "$T/calls" ]'
world closed 40 no; run 4
check "closed, 80 s: not yet"                                '[ "$(count suspend)" = 0 ]'
run 5
check "closed, 100 s: suspend"                               '[ "$(count "^suspend -i")" = 1 ] && [ "$(count poweroff)" = 0 ]'
run 13
check "suspend did nothing, 160 s later: still waiting"      '[ "$(count suspend)" = 1 ] && [ "$(count poweroff)" = 0 ]'
run 14
check "suspend did nothing, 3 min later: power off"          '[ "$(count "^poweroff -i")" = 1 ]'
touch "$T/suspend-works"; run 40
check "suspend works each time: never a power-off"           '[ "$(count suspend)" -ge 2 ] && [ "$(count poweroff)" = 0 ]'
world closed 40 no; echo 'a(ssssuu) 1 "sleep:idle:handle-lid-switch" "mbp115 kernel build" "Building kernel" "block" 0 77' > "$T/inhibitors"; run 30
check "a lid lock (kernel build): left alone"                '[ ! -s "$T/calls" ]'
world closed 40 no; echo ignore > "$T/lid-action"; run 30
check "logind set to ignore the lid: left alone"             '[ ! -s "$T/calls" ]'
world closed 40 no; touch "$T/logind-dead"; run 5
check "logind does not answer: the guard acts"               '[ "$(count suspend)" = 1 ]'
world closed 40 no; echo connected > "$r/sys/class/drm/card2-eDP-2/status"; run 5
check "only the Radeon panel connector: not a desk"          '[ "$(count suspend)" = 1 ]'
world closed 61 no; run 1
check "hot: suspend at the first look"                       '[ "$(count "^suspend -i")" = 1 ]'
run 6
check "hot, suspend did nothing, 100 s later: still waiting" '[ "$(count poweroff)" = 0 ]'
run 7
check "hot, 2 min later: power off"                          '[ "$(count "^poweroff -i")" = 1 ]'
world closed 61 no; echo 'a(ssssuu) 1 "handle-lid-switch" "x" "y" "block" 0 77' > "$T/inhibitors"; run 1
check "hot with a lid lock: suspend anyway"                  '[ "$(count suspend)" = 1 ]'
world closed 40 yes; run 30
check "at a desk: closed and awake is left alone"            '[ ! -s "$T/calls" ]'
world closed 61 yes; run 30
check "at a desk, hot: one notification, no suspend"         '[ "$(count notify)" = 1 ] && [ "$(count suspend)" = 0 ] && [ "$(count poweroff)" = 0 ]'
world closed 47 no; touch "$T/suspend-works"; run 3; world open 47 no
check "the highest reading is kept for the log"              'grep -q "watching the lid" "$T/out"'
echo "$n checks, $fails failed"; exit $fails
