#!/bin/bash
# setup-test.sh - sandbox test for setup.sh's runner: --list, --answers, the status file MacBook Pro Setup watches,
# --stop, the lock, --remove and the launcher. The steps and sudo are stubs (MBP115_SETUP_TEST); HOME and every XDG dir
# are temp dirs. Runs on any computer: MBP115_MODEL and MBP115_OS_RELEASE make setup.sh see a MacBookPro11,5 with
# Ubuntu 26.10, later a MacBook Air 2013 and a computer without a path (tools/model.sh).
#   bash tools/setup/test/setup-test.sh
set -uo pipefail
KIT=$(cd "$(dirname "$0")/../../.." && pwd)
T=$(mktemp -d /tmp/mbpst.XXXXXX); trap 'rm -rf "$T"' EXIT
n=0 bad=0
t() { n=$((n+1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; bad=$((bad+1)); fi; }

cat > "$T/stubs.sh" <<'EOF'
# every step's state comes from $T/state-<step> (default todo), its run appends to $T/ran and fails if $T/fail-<step> exists;
# TEST_REAL="<step> ..." keeps those steps' own functions
for _s in "${STEPS[@]}"; do
    [[ " ${TEST_REAL:-} " != *" $_s "* ]] || continue   # this step's own state function is under test
    eval "${_s//-/_}_state() { cat \"\$TT/state-$_s\" 2>/dev/null || echo todo; }"
    eval "${_s//-/_}_run() { echo $_s >> \"\$TT/ran\"; [ ! -e \"\$TT/after-$_s\" ] || cp \"\$TT/after-$_s\" \"\$TT/state-$_s\"; [ ! -e \"\$TT/stop-in-$_s\" ] || touch \"\$STOPF\"; [ ! -e \"\$TT/decline-$_s\" ] || return 3; [ ! -e \"\$TT/fail-$_s\" ]; }"
done
check_run() { echo check >> "$TT/ran"; }
# TEST_SUDO_RC: what an installer run through sudo returns
sudo() { case $1 in -v|-n) return 0 ;; *) echo "sudo $*" >> "$TT/sudo"; [ "$1" != bash ] || return "${TEST_SUDO_RC:-0}"; return 0 ;; esac; }
[ -z "${TEST_REMOVE_OK:-}" ] || remove_step() { echo "removed $1"; return 0; }
EOF
export TT=$T MBP115_SETUP_TEST=$T/stubs.sh MBP115_INHIBITED=1 HOME=$T/home XDG_CONFIG_HOME=$T/home/.config \
    XDG_STATE_HOME=$T/home/.local/state XDG_DATA_HOME=$T/home/.local/share XDG_RUNTIME_DIR=$T/run XDG_CURRENT_DESKTOP=ubuntu:GNOME
mkdir -p "$HOME" "$XDG_RUNTIME_DIR"
for v in 24.04 26.04 26.10; do printf 'NAME="Ubuntu"\nID=ubuntu\nVERSION_ID="%s"\n' "$v" > "$T/os-$v"; done
export MBP115_MODEL=MacBookPro11,5 MBP115_OS_RELEASE=$T/os-26.10
S=$KIT/setup.sh RUNF=$XDG_STATE_HOME/mbp115/setup-run CONF=$XDG_CONFIG_HOME/mbp115/setup.conf
st() { sed -n "s/^$1=//p" "$RUNF"; }
reset() { rm -f "$T"/state-* "$T"/after-* "$T"/fail-* "$T"/decline-* "$T"/stop-in-* "$T/ran" "$T/sudo" "$RUNF"; }
answers() { mkdir -p "${CONF%/*}"; printf '%s\n' "$@" > "$CONF"; }
ran() { tr '\n' ' ' 2>/dev/null < "$T/ran" | sed 's/ $//'; }

# --list: header, one row per step in the new order, 8 columns
out=$("$S" --list)
t "list: format line" "$(head -1 <<<"$out")" $'#mbp115-list\t1'
t "list: column header" "$(grep -m1 '^step' <<<"$out")" $'step\tpart\tstate\tdetail\tsudo\tafter\tminutes\tneeds'
t "list: step order" "$(grep -v '^#' <<<"$out" | tail -n +2 | cut -f1 | tr '\n' ' ')" "base touchpad panel keys theme login spotlight mail mbpfan prochot igpu kernel dgpu-off lookfeel check "
t "list: 8 columns everywhere" "$(grep -v '^#' <<<"$out" | awk -F'\t' 'NF!=8' | wc -l)" 0
echo "pending-reboot (installed 7.3.0-10-mbp, running 7.3.0-9-generic)" > "$T/state-kernel"
t "list: state and detail split" "$("$S" --list | awk -F'\t' '$1=="kernel"{print $3"|"$4"|"$2"|"$6"|"$7}')" "pending-reboot|installed 7.3.0-10-mbp, running 7.3.0-9-generic|2|reboot|75"
reset

# answers file: checked before anything runs
answers 'steps=base'; "$S" --answers "$CONF" --dry-run >/dev/null 2>&1; t "answers: version missing stops" $? 2
answers 'version=1' 'theme.blur=maybe'; "$S" --answers "$CONF" --dry-run >/dev/null 2>&1; t "answers: wrong value stops" $? 2
answers 'version=1' 'steps=base,nonsense'; "$S" --answers "$CONF" --dry-run >/dev/null 2>&1; t "answers: unknown step stops" $? 2
answers 'version=1' 'colour=red' 'steps=base'; out=$("$S" --answers "$CONF" --dry-run 2>&1); t "answers: unknown key only warns" "$(grep -c 'unknown key colour' <<<"$out")" 1
answers 'version=1' 'offered=base,video,gone' 'steps=base'; out=$("$S" --answers "$CONF" --dry-run 2>&1)
t "answers: offered is the app's own, any step name" "$?$(grep -c 'unknown' <<<"$out")" 00

# a run with answers: only the chosen steps, in order, no questions, status file follows
reset; answers 'version=1' 'steps=base,theme,kernel,check' '# a comment' 'kernel.cleanup=no'
out=$("$S" --answers "$CONF" </dev/null 2>&1); rc=$?
t "run: exit 0" $rc 0
t "run: chosen steps in order, check last" "$(ran)" "base theme kernel check"
t "run: no step questions" "$(grep -c 'this step?' <<<"$out")" 0
t "run: phase done" "$(st phase)" 'done'
t "run: done list" "$(st 'done')" "base theme kernel"
t "run: pid of the run" "$([ -n "$(st pid)" ] && echo set)" set
t "run: log path" "$(st log)" "$XDG_STATE_HOME/mbp115/setup.log"
t "run: log written" "$(grep -c 'answers' "$XDG_STATE_HOME/mbp115/setup.log")" 1

# a step that needs a reboot: phase reboot, the autostart continues with the same answers, nothing reboots by itself
reset; echo "pending-reboot" > "$T/after-base"
"$S" --answers "$CONF" </dev/null >/dev/null 2>&1
t "reboot: phase" "$(st phase)" reboot
t "reboot: no reboot by itself" "$(grep -c reboot "$T/sudo" 2>/dev/null || echo 0)" 0
t "reboot: resume opens the app first" "$(grep -c -- '--gui --resume' "$HOME/.local/share/mbp115/resume-setup.sh")" 1
t "reboot: resume keeps the answers" "$(grep -c -- '--answers' "$HOME/.local/share/mbp115/resume-setup.sh")" 1
bash -n "$HOME/.local/share/mbp115/resume-setup.sh"; t "reboot: resume script is valid" $? 0
t "reboot: check waits for the reboot" "$(ran)" "base theme kernel"

# an installer that changed nothing (exit 3, e.g. Thunderbird still open): skipped, not done, and the run goes on
reset; answers 'version=1' 'steps=base,mail,kernel'; touch "$T/decline-mail"
out=$("$S" --answers "$CONF" </dev/null 2>&1)
t "declined: the run goes on" "$(ran)" "base mail kernel"
t "declined: not in done" "$(st 'done')" "base kernel"
t "declined: in skipped" "$(st skipped)" mail
t "declined: not failed" "$(st failed)" ""
t "declined: phase done" "$(st phase)" 'done'
t "declined: says so" "$(grep -c 'mail: not changed' <<<"$out")" 1
# exit 3 from a step without its own question is a failure
reset; answers 'version=1' 'steps=mbpfan'; touch "$T/decline-mbpfan"
"$S" --answers "$CONF" </dev/null >/dev/null 2>&1
t "exit 3 elsewhere: failed" "$(st failed)" mbpfan
t "exit 3 elsewhere: not skipped" "$(st skipped)" ""

# --again: a done step runs only when asked for by name
reset; answers 'version=1' 'steps=login'; echo done > "$T/state-login"
"$S" --answers "$CONF" --only login </dev/null >/dev/null 2>&1; t "again: --only skips a done step" "$(ran)" ""
reset; echo done > "$T/state-login"; "$S" --answers "$CONF" --only login --again login </dev/null >/dev/null 2>&1; t "again: --again runs it" "$(ran)" login
reset; echo done > "$T/state-login"; "$S" --only mail --again login </dev/null >/dev/null 2>&1; t "again: adds to --only" "$(ran)" "login mail"
"$S" --only nonsense </dev/null >/dev/null 2>&1; t "only: unknown step stops" $? 2

# pictures: a # in the path, a picture that is gone
reset; mkdir -p "$T/pics"; : > "$T/pics/Foto #1.png"; answers 'version=1' 'steps=mail' "login.wallpaper=$T/pics/Foto #1.png"
"$S" --answers "$CONF" </dev/null >/dev/null 2>&1; t "answers: a # in a path is kept" "$?$(ran)" 0mail
reset; answers 'version=1' 'steps=mail' "login.wallpaper=$T/pics/gone.png"; "$S" --answers "$CONF" </dev/null >/dev/null 2>&1
t "answers: a missing picture does not stop the run" "$?$(ran)" 0mail

# end of input is not a yes: no reboot
reset; rm -f "$CONF"; echo pending-reboot > "$T/state-base"; "$S" --only base </dev/null >/dev/null 2>&1; t "ask: no reboot at end of input" "$(cat "$T/sudo" 2>/dev/null | grep -c reboot)" 0
answers 'version=1' 'steps=base,theme,kernel,check' 'kernel.cleanup=no'

# failures: a failed theme is listed and the rest goes on; a failed base stops everything
reset; touch "$T/fail-theme"; "$S" --answers "$CONF" </dev/null >/dev/null 2>&1; rc=$?
t "fail: exit 1" $rc 1
t "fail: phase failed" "$(st phase)" failed
t "fail: failed list" "$(st failed)" theme
t "fail: later steps still ran" "$(ran)" "base theme kernel"
reset; touch "$T/fail-base"; "$S" --answers "$CONF" </dev/null >/dev/null 2>&1
t "fail: base stops the run" "$(ran)" base

# --stop: the run ends after the current step
reset; touch "$T/stop-in-base"; "$S" --answers "$CONF" </dev/null >/dev/null 2>&1; rc=$?
t "stop: exit 0" $rc 0
t "stop: phase stopped" "$(st phase)" stopped
t "stop: only the current step ran" "$(ran)" base
t "stop: stop file gone" "$([ -e "$XDG_STATE_HOME/mbp115/setup-stop" ] && echo yes || echo no)" no
reset; out=$("$S" --stop); t "stop: without a run" "$out" "No setup.sh is running."
rm -f "$XDG_STATE_HOME/mbp115/setup-stop"

# only one run at a time
reset; exec 8>"$XDG_RUNTIME_DIR/mbp115-setup.lock"; flock -n 8
"$S" --answers "$CONF" </dev/null >/dev/null 2>&1; t "lock: second run refused" $? 5
exec 8>&-

# --remove
"$S" --remove igpu >/dev/null 2>&1; t "remove: igpu only through the settings" $? 3
"$S" --remove check >/dev/null 2>&1; t "remove: check has nothing to remove" $? 3
"$S" --remove nonsense >/dev/null 2>&1; t "remove: unknown step" $? 2
answers 'version=1' 'steps=base,mail,check'
TEST_REMOVE_OK=1 "$S" --remove mail >/dev/null 2>&1; t "remove: ok" $? 0
t "remove: step taken out of the answers" "$(sed -n 's/^steps=//p' "$CONF")" "base,check"
answers 'version=1' 'steps=mail,base'; TEST_REMOVE_OK=1 "$S" --remove mail >/dev/null 2>&1
t "remove: first step taken out" "$(sed -n 's/^steps=//p' "$CONF")" "base"

# paths (tools/model.sh): the MacBook Air 2013 has its own steps, Ubuntu 26.04 is fine there
reset; rm -f "$CONF"
"$S" --remove camera >/dev/null 2>&1; t "11,5: the camera step is not on its path" $? 2
"$S" --remove video >/dev/null 2>&1; t "11,5: the video step is not on its path (base has it)" $? 2
"$S" --remove charge >/dev/null 2>&1; t "11,5: the charge step is not on its path (its kernel has the limit)" $? 2
"$S" --remove wake >/dev/null 2>&1; t "11,5: the wake step is not on its path (base has its own hook)" $? 2
MBP115_OS_RELEASE=$T/os-26.04 "$S" --dry-run </dev/null >/dev/null 2>&1; t "11,5: Ubuntu 26.04 stops" $? 1
export MBP115_MODEL=MacBookAir6,2 MBP115_OS_RELEASE=$T/os-26.04
out=$("$S" --list)
t "air: path" "$(sed -n 's/^#path\t//p' <<<"$out")" mba6
t "air: title" "$(sed -n 's/^#title\t//p' <<<"$out")" "MacBook Air (13-inch, Mid 2013 / Early 2014)"
t "air: Ubuntu 26.04 is fine" "$(sed -n 's/^#ubuntu_need\t//p;s/^#ubuntu_ok\t//p' <<<"$out" | tr '\n' '|')" "26.04, 26.10|yes|"
t "air: step order" "$(grep -v '^#' <<<"$out" | tail -n +2 | cut -f1 | tr '\n' ' ')" "camera video charge wake touchpad desktop keys theme login spotlight mail "
"$S" --only base </dev/null >/dev/null 2>&1; t "air: --only with a step of the 11,5 stops" $? 2
"$S" --remove kernel >/dev/null 2>&1; t "air: --remove with a step of the 11,5 stops" $? 2
answers 'version=1' 'steps=base,mail'; "$S" --answers "$CONF" --dry-run >/dev/null 2>&1; t "air: answers with a step of the 11,5 stop" $? 2
answers 'version=1' 'steps=camera,video,charge,touchpad,desktop,mail'
"$S" --answers "$CONF" </dev/null >/dev/null 2>&1; t "air: run exit 0" $? 0
t "air: the chosen steps, no system check" "$(ran)" "camera video charge touchpad desktop mail"
reset; out=$("$S" --yes </dev/null 2>&1)
t "air: --yes runs the path, nothing of the 11,5" "$(ran)" "camera video charge wake touchpad desktop keys theme login spotlight mail"
t "air: preflight names the path" "$(grep -c 'Path: MacBook Air (13-inch' <<<"$out")" 1
reset; MBP115_OS_RELEASE=$T/os-24.04 "$S" --answers "$CONF" </dev/null >/dev/null 2>&1; t "air: Ubuntu 24.04 stops" "$?$(ran)" 1
TEST_REMOVE_OK=1 "$S" --remove camera >/dev/null 2>&1; t "air: remove the camera" $? 0
t "air: video is part 1 and asks for a log-out" "$("$S" --list | awk -F'\t' '$1=="video"{print $2"|"$5"|"$6"|"$7}')" "1|yes|logout|3"
# the video step's own state (upgrade/i965.sh below MBP115_ROOT): the driver, then the session that has its path
vid() { TEST_REAL=video MBP115_ROOT=$T/root "$S" --list | awk -F'\t' '$1=="video"{print $3"|"$4}'; }
va=$T/root/usr/local/lib/mbp115/dri; unset LIBVA_DRIVERS_PATH
t "air: video, nothing installed" "$(vid)" "todo|-"
mkdir -p "$va" "$T/root/etc/environment.d"; echo x > "$va/i965_drv_video.so"; echo 0-old > "$va/i965.version"
t "air: video, an older build" "$(vid)" "update|video driver"
sed -n 's/^V=\([^ ]*\).*/\1/p' "$KIT/upgrade/i965.sh" > "$va/i965.version"; : > "$T/root/etc/environment.d/60-mbp115-vaapi.conf"
t "air: video, installed in a session from before" "$(vid)" "pending-logout|-"
t "air: video, the session has the driver's path" "$(LIBVA_DRIVERS_PATH=/usr/local/lib/mbp115/dri:/usr/lib/x86_64-linux-gnu/dri vid)" "done|-"
t "air: video, another driver path in the session" "$(LIBVA_DRIVERS_PATH=/usr/lib/x86_64-linux-gnu/dri vid)" "pending-logout|-"
t "air: charge is part 1 and needs neither log-out nor restart" "$("$S" --list | awk -F'\t' '$1=="charge"{print $2"|"$5"|"$6"|"$7}')" "1|yes|-|2"
# the charge step's own state (upgrade/charge-limit.sh below MBP115_ROOT, as on a Linux 7.0 kernel): source and modules
# where DKMS keeps them, UPower's rule, then the battery that has the limit
C=$KIT/upgrade/charge-limit.sh; export MBP115_KREL=7.0.0-44-generic
chg() { TEST_REAL=charge MBP115_ROOT=$T/root "$S" --list | awk -F'\t' '$1=="charge"{print $3"|"$4}'; }
t "air: charge, nothing installed" "$(chg)" "todo|-"
t "air: charge, a kernel series without the patch" "$(MBP115_KREL=7.3.0-10-generic chg)" "n/a|for Linux 7.0 only"
mkdir -p "$T/root/usr/src/mbp115-charge-limit-0-old"
t "air: charge, an older build" "$(chg)" "update|charge limit modules"
cv=$(bash "$C" version); cm=$T/root/var/lib/dkms/mbp115-charge-limit/$cv/$MBP115_KREL/$(uname -m)/module
mkdir -p "$T/root/usr/src/mbp115-charge-limit-$cv" "$cm" "$T/root/etc/udev/rules.d"; : > "$T/root/usr/src/mbp115-charge-limit-$cv/dkms.conf"
: > "$cm/sbs.ko.zst"
t "air: charge, one module of two" "$(chg)" "update|charge limit modules"
: > "$cm/applesmc.ko.zst"
t "air: charge, built but without the rule for UPower" "$(chg)" "update|charge limit modules"
cp "$KIT/upgrade/61-mbp115-charge-limit.rules" "$T/root/etc/udev/rules.d/"
t "air: charge, installed while the kernel's own modules are loaded" "$(chg)" "pending-reboot|-"
mkdir -p "$T/root/sys/class/power_supply/BAT0"; : > "$T/root/sys/class/power_supply/BAT0/charge_control_end_threshold"
t "air: charge, the battery has the limit" "$(chg)" "done|-"
t "air: charge, built for another kernel than the running one" "$(MBP115_KREL=7.0.0-45-generic chg)" "update|charge limit modules"
# exit 3 of the installer: this Mac's SMC has no such key. The step is not a failure, and it is marked
reset; rm -rf "$T/root"; TEST_REAL=charge TEST_SUDO_RC=3 MBP115_ROOT=$T/root "$S" --only charge --yes </dev/null >/dev/null 2>&1
t "air: charge, an SMC without the key: no failure, marked" "$?|$(grep -c "^sudo touch /var/lib/mbp115/setup/no-charge-limit$" "$T/sudo")" "0|1"
mkdir -p "$T/root/var/lib/mbp115/setup"; : > "$T/root/var/lib/mbp115/setup/no-charge-limit"
t "air: charge, marked: not offered again" "$(chg)" "n/a|this Mac's SMC has no charge limit"
reset; rm -rf "$T/root"; TEST_REAL=charge TEST_SUDO_RC=1 MBP115_ROOT=$T/root "$S" --only charge --yes </dev/null >/dev/null 2>&1
t "air: charge, the installer fails: the run fails, nothing marked" "$?|$(grep -c "no-charge-limit" "$T/sudo")" "1|0"
unset MBP115_KREL
# the wake step (upgrade/sdcard-sleep.sh below MBP115_ROOT): the 13-inch Air only, the 11-inch one has no card reader
wk() { TEST_REAL=wake MBP115_ROOT=$T/root "$S" --list | awk -F'\t' '$1=="wake"{print $3"|"$4}'; }
W=$KIT/upgrade/sdcard-sleep.sh h=$T/root/usr/lib/systemd/system-sleep/63-mba6-sdcard; rm -rf "$T/root"
t "air: wake is part 1 and needs neither log-out nor restart" "$("$S" --list | awk -F'\t' '$1=="wake"{print $2"|"$5"|"$6"|"$7}')" "1|yes|-|1"
t "air: wake, nothing installed" "$(wk)" "todo|-"
t "air: wake, the 11-inch Air" "$(MBP115_MODEL=MacBookAir6,1 wk)" "n/a|this Mac has no SD card reader"
MBP115_MODEL=MacBookAir6,1 MBP115_ROOT=$T/root bash "$W" >/dev/null 2>&1; t "air: wake, not installed on the 11-inch Air" "$?|$(ls "$h" 2>/dev/null)" "1|"
MBP115_ROOT=$T/root bash "$W" >/dev/null 2>&1; t "air: wake, installed" "$?|$(wk)" "0|done|-"
echo >> "$h"; t "air: wake, an older hook" "$(wk)" "update|sleep hook"
MBP115_ROOT=$T/root bash "$W" remove >/dev/null 2>&1; t "air: wake, removed" "$?|$(wk)" "0|todo|-"

# another computer: no path, setup.sh hands over to desktop.sh (only the look)
export MBP115_MODEL=MacBookPro12,1 MBP115_OS_RELEASE=$T/os-26.10
out=$("$S" --list)
t "other: path" "$(sed -n 's/^#path\t//p' <<<"$out")" other
t "other: no steps" "$(grep -v '^#' <<<"$out" | tail -n +2 | wc -l)" 0
out=$("$S" --yes </dev/null 2>&1); t "other: --yes is not for desktop.sh" "$?|$(grep -c 'only the look, with desktop.sh' <<<"$out")" "2|1"
out=$("$S" --dry-run </dev/null 2>&1); t "other: handed over to desktop.sh" "$(grep -c 'only the look, with desktop.sh' <<<"$out")" 1
export MBP115_MODEL=MacBookPro11,5 MBP115_OS_RELEASE=$T/os-26.10
reset

# the app's launcher, once the app is in the kit
if [ -f "$KIT/tools/setup/main.js" ]; then
    d=$XDG_DATA_HOME/applications/io.github.alexg78.mbp115.Setup.desktop
    t "launcher: written by a run" "$(sed -n 's/^Exec=//p' "$d")" "\"$KIT/setup.sh\" --gui"
else echo "skip launcher: tools/setup/main.js not there yet"; fi

echo "$n checks, $([ $bad -eq 0 ] && echo "all passed" || echo "$bad failed")"
[ $bad -eq 0 ]
