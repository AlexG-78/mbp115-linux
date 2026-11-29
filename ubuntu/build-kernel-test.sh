#!/bin/bash
# Sandbox test for the build script's progress bar: a fake make writes "  CC" lines into a log.
# Runs under set -euo pipefail like the build script. Takes about 30 s.
#   bash ubuntu/build-kernel-test.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
eval "$(sed -n '/^progress() {/,/^}/p' "$here/build-kernel-mbp115.sh")"
# shellcheck disable=SC2034  # read by the sourced progress function
WORK=$T/kb USER_HOME=$T XDG_STATE_HOME=$T/state; mkdir -p "$WORK" "$T/state/mbp115"
fails=0 n=0
fake_make() { for _ in 1 2 3 4 5 6; do for _ in $(seq 20); do echo "  CC      x.o" >> "$1"; done; sleep 1; done; }
run() {   # full (yes|no) -> output of one fake build, the state file afterwards in $state
    : > "$T/log"; printf 'phase=build\n' > "$T/state/mbp115/kernel-build"
    fake_make "$T/log" & local p=$!
    out=$(progress "$p" "$T/log" "$1" < /dev/null 2>&1); wait "$p"
    # shellcheck disable=SC2034  # read by check()
    state=$(cat "$T/state/mbp115/kernel-build")
}
check() { n=$((n + 1)); if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; sed 's/^/     /' <<<"$out"; fails=$((fails + 1)); fi; }
echo 200 > "$WORK/.mbp115-objects"
run yes
check "full build: a bar by files"        'grep -qE "^\s+\[[#.]{30}\] +[0-9]+ %" <<<"$out"'
check "full build: progress in the state" 'p=$(sed -n "s/^progress=//p" <<<"$state"); [ "$p" -ge 1 ] && [ "$p" -le 99 ]'
rm "$WORK/.mbp115-objects"
MBP115_ESTIMATE_MIN=60 run yes
check "first build: a bar by time"        'grep -qE "\] +0 %" <<<"$out"'
run no
check "incremental: files, no bar"        'grep -q "files compiled" <<<"$out" && ! grep -q "%" <<<"$out"'
check "incremental: no progress in state" '! grep -q "^progress=" <<<"$state"'
echo "$n checks, $fails failed"; exit $fails
