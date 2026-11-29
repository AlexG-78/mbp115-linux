#!/bin/bash
# Sandbox test for 64-mbp115-fans: a fake applesmc tree and a stub systemctl, nothing real is touched.
#   bash tools/mbpfan-hwmon/fans-test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
H=$T/root/sys/devices/platform/applesmc.768/hwmon/hwmon4
mkdir -p "$H" "$T/root/run" "$T/bin"
# systemctl stub: logs the call; "is-active" is true while $T/active exists, "stop" fails while $T/stop-fails exists
cat > "$T/bin/systemctl" <<'EOF'
#!/bin/sh
echo "$*" >> "$T/calls"
case "$*" in
    *is-active*) [ -e "$T/active" ] ;;
    *stop*) [ ! -e "$T/stop-fails" ] ;;
esac
EOF
chmod +x "$T/bin/systemctl"
export T MBP115_ROOT=$T/root PATH="$T/bin:$PATH"
M=$T/root/run/mbp115-mbpfan-was-on
fails=0 n=0
run() {   # hook argument; the fans start forced, the call log empty
    echo 1 > "$H/pwm1_enable"; echo 1 > "$H/pwm2_enable"; : > "$T/calls"
    sh "$here/64-mbp115-fans" "$1"
}
check() { n=$((n + 1)); if eval "$2"; then echo "ok   $1"; else echo "FAIL $1 (calls: $(tr '\n' ';' < "$T/calls"))"; fails=$((fails + 1)); fi; }
auto() { [ "$(cat "$H/pwm1_enable")$(cat "$H/pwm2_enable")" = 22 ]; }
forced() { [ "$(cat "$H/pwm1_enable")$(cat "$H/pwm2_enable")" = 11 ]; }

touch "$T/active"; rm -f "$M"; run pre
check "pre, mbpfan running: stopped, fans to the SMC, remembered" 'grep -q "^stop mbpfan" "$T/calls" && auto && [ -e "$M" ]'
run post
check "post after that: mbpfan started, marker gone"              'grep -q "start mbpfan" "$T/calls" && [ ! -e "$M" ]'
check "post leaves the fan mode to mbpfan"                        'forced'
rm -f "$T/active"; run pre
check "pre, mbpfan not running: no stop, fans to the SMC anyway"  '! grep -q "^stop" "$T/calls" && auto && [ ! -e "$M" ]'
run post
check "post after that: mbpfan stays off"                         '! grep -q start "$T/calls"'
touch "$T/active" "$T/stop-fails"; run pre
check "pre, stop fails: fans to the SMC, not remembered"          'auto && [ ! -e "$M" ]'
rm -f "$T/stop-fails"; run auto
check "auto: fans to the SMC, systemctl untouched"                'auto && [ ! -s "$T/calls" ]'
rm -rf "$T/root/sys"; : > "$T/calls"
check "no applesmc: no error"                                     'sh "$here/64-mbp115-fans" pre'
echo "$n checks, $fails failed"; exit $fails
