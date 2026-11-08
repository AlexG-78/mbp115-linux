#!/bin/bash
# Sandbox test for greeter.sh: every path under a temp dir, nothing on the system changes.   bash tools/login/test/greeter-test.sh
set -uo pipefail
G=$(cd "$(dirname "$0")/.." && pwd)/greeter.sh
R=$(mktemp -d); trap 'rm -rf "$R"' EXIT
export MBP115_ROOT=$R
n=0 bad=0
t() { n=$((n+1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; bad=$((bad+1)); fi; }
D=gnome-session@gnome-login.target.d/gnome-login.session.conf V=$R/usr/lib/systemd/user/$D O=$R/etc/systemd/user/$D
M=$R/usr/share/gnome-shell/modes/mbp115-gdm.json X=$R/usr/share/gnome-shell/extensions/mbp115-login@alexg-78
mkdir -p "${V%/*}"; printf '[Unit]\nRequires=gnome-session-basic-services.target\nRequires=org.gnome.Shell@gdm.service\n' > "$V"

bash "$G" ext-ok && r=yes || r=no; t "ext-ok before install" $r no
bash "$G" mode-ok && r=yes || r=no; t "mode-ok before install" $r no
bash "$G" ext; t "ext installs" $? 0
bash "$G" ext-ok; t "ext-ok after install" $? 0
t "extension readable by GDM's user" "$(stat -c %a "$X/extension.js")" 644
bash "$G" mode; t "mode installs" $? 0
bash "$G" mode-ok; t "mode-ok after install" $? 0
t "the greeter starts the kit's mode" "$(grep -c 'org.gnome.Shell@mbp115-gdm.service' "$O")" 1
t "not GDM's own mode any more" "$(grep -c 'org.gnome.Shell@gdm.service' "$O")" 0
t "other dependencies stay" "$(grep -c 'gnome-session-basic-services.target' "$O")" 1
echo 'Requires=new.target' >> "$V"
bash "$G" mode-ok; t "a changed vendor file means not installed" $? 1
bash "$G" mode; bash "$G" mode-ok; t "installing again takes it over" $? 0
t "with the new dependency" "$(grep -c 'new.target' "$O")" 1
bash "$G" remove-mode; t "remove-mode" $? 0
t "override gone" "$([ -e "$O" ] && echo yes || echo no)" no
t "mode file gone" "$([ -e "$M" ] && echo yes || echo no)" no
t "extension stays for the lock screen" "$([ -d "$X" ] && echo yes || echo no)" yes
echo 'Requires=other.service' > "$V"
bash "$G" mode >/dev/null; t "an unknown vendor file stops" $? 1
t "and writes nothing" "$([ -e "$O" ] || [ -e "$M" ] && echo yes || echo no)" no
bash "$G" remove-ext; t "remove-ext" "$([ -d "$X" ] && echo yes || echo no)" no

echo "$n checks, $([ $bad -eq 0 ] && echo "all passed" || echo "$bad failed")"
[ $bad -eq 0 ]
