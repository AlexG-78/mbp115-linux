#!/bin/bash
# Fake setup.sh for MacBook Pro Setup's tests (the interface of the real one, nothing is changed):
#   --list      FAKE=fresh|installed|other|old picks the machine
#   --answers F simulates a run: writes the status file step by step (FAKE_DELAY s per step, one waiting=sudo,
#               FAKE_FAIL=<step> fails there), honours --only, --resume (part 3) and the stop file
#   --stop, --remove STEP
set -u
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/mbp115
RUN=$STATE/setup-run STOP=$STATE/setup-stop
mkdir -p "$STATE"
FAKE=${FAKE:-fresh} D=${FAKE_DELAY:-1}
# step part after minutes needs
TABLE="base 1 reboot 5 -
touchpad 1 logout 1 -
panel 1 logout 1 -
keys 1 logout 1 -
theme 1 logout 4 -
login 1 reboot 2 -
spotlight 1 logout 1 -
mail 1 - 1 -
mbpfan 2 - 2 -
prochot 2 - 1 -
igpu 2 reboot 1 -
kernel 2 reboot 75 base
dgpu-off 3 - 1 igpu,kernel
lookfeel 3 - 3 -
check 3 - 1 -"

state() {   # step -> state<TAB>detail
    case $FAKE:$1 in
        *:lookfeel) printf 'n/a\tno profile in tools/lookfeel/profile/' ;;
        *:check) printf 'todo\talways runs last' ;;
        installed:base) printf 'update\tcamera driver 0.7.2-mbp2' ;;
        installed:theme) printf 'update\tnewer MacTahoe' ;;
        installed:kernel) printf 'done\t7.3.0-10-mbp running, 4 fixes, 1 already in Ubuntu' ;;
        installed:spotlight) printf 'todo\t-' ;;
        installed:*) printf 'done\t-' ;;
        *:dgpu-off) printf 'n/a\tneeds the igpu step first' ;;
        *) printf 'todo\t-' ;;
    esac
}

list() {
    printf '#mbp115-list\t1\n#model\t%s\n#ubuntu\t%s\n#free_gb\t48\n#ac\t%s\n#battery\t64\n#gnome\tyes\n#kit\t%s\n#running\t\n' \
        "$([ "$FAKE" = other ] && echo MacBookPro12,1 || echo MacBookPro11,5)" "$([ "$FAKE" = old ] && echo 26.04 || echo 26.10)" \
        "$([ "$FAKE" = other ] && echo no || echo yes)" "$(dirname "$0")"
    printf 'step\tpart\tstate\tdetail\tsudo\tafter\tminutes\tneeds\n'
    while read -r s p a m n; do
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$s" "$p" "$(state "$s")" "$([ "$s" = check ] && echo no || echo yes)" "$a" "$m" "$n"
    done <<< "$TABLE"
}

simulate() {
    local answers=$1 only=$2 resume=$3 s steps want started=$(date +%s) phase=running cur= done= failed= waiting=
    write() {
        printf 'pid=%s\nstarted=%s\nchanged=%s\nphase=%s\nstep=%s\ndone=%s\nfailed=%s\nskipped=\nwaiting=%s\nlog=%s\n' \
            $$ "$started" "$(date +%s)" "$phase" "$cur" "${done# }" "$failed" "$waiting" "$STATE/setup.log" > "$RUN.tmp" && mv "$RUN.tmp" "$RUN"
    }
    want=$(sed -n 's/^steps=//p' "$answers")
    [ -n "$only" ] && want=$only
    rm -f "$STOP"
    steps=$(while read -r s p _; do
        [[ ",$want," == *",$s,"* ]] || continue
        { [ "$resume" = yes ] && [ "$p" = 3 ]; } || { [ "$resume" = no ] && [ "$p" != 3 ]; } && echo "$s"
    done <<< "$TABLE")
    waiting=sudo; write; sleep "$D"; waiting=
    for s in $steps; do
        cur=$s; write; echo "== $s"
        if [ "$s" = kernel ]; then
            printf 'phase=build\nversion=7.3.0-10\nstarted=%s\npid=%s\nestimate=75\nlog=%s\n' "$(( $(date +%s) - 2520 ))" $$ "$STATE/build.log" > "$STATE/kernel-build"
            printf '  CC [M]  drivers/gpu/drm/amd/amdgpu/si.o\n  CC      kernel/sched/fair.o\n' > "$STATE/build.log"
        fi
        sleep "$D"
        if [ "${FAKE_FAIL:-}" = "$s" ]; then failed=$s phase=failed; write; exit 1; fi
        done="$done $s"
        if [ -e "$STOP" ]; then rm -f "$STOP"; cur= phase=stopped; write; exit 0; fi
    done
    cur=
    if [ "$resume" = yes ]; then phase=done; else phase=reboot; fi
    write
}

ANS= ONLY= RESUME=no
while [ $# -gt 0 ]; do
    case $1 in
        --list) list; exit 0 ;;
        --stop) touch "$STOP"; exit 0 ;;
        --remove) echo "fake: removed $2"; exit 0 ;;
        --answers) ANS=$2; shift ;;
        --only) ONLY=$2; shift ;;
        --resume) RESUME=yes ;;
        --status) echo "fake"; exit 0 ;;
        *) echo "Unknown option: $1"; exit 2 ;;
    esac
    shift
done
[ -n "$ANS" ] && simulate "$ANS" "$ONLY" "$RESUME"
