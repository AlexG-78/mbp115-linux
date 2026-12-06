#!/bin/bash
# Sandbox test for mbp115-kernel's change check and notification: a fake /boot, changelog and state,
# stub notify-send, for one check stub apt-cache and dpkg-query. Nothing on the real machine is read or changed
# except the kit's patches/.
#   bash tools/kernel/test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
R=$T/root; mkdir -p "$R/boot" "$R/etc/mbp115" "$R/var/lib/mbp115/setup" "$T/bin" "$T/state" "$T/cfg"
touch "$R"/boot/vmlinuz-9.9.0-1-mbp "$R"/boot/vmlinuz-9.9.0-1-generic "$R"/boot/vmlinuz-9.9.0-2-generic
printf '%s\n' 0001-a.patch 0003-b.patch 0004-c.patch 0005-d.patch 0006-e.patch > "$R/etc/mbp115/patches-9.9.0-1-mbp"
export MBP115_ROOT=$R MBP115_UNAME=9.9.0-2-generic MBP115_ARCHIVE="" XDG_STATE_HOME=$T/state XDG_CONFIG_HOME=$T/cfg
export PATH="$T/bin:$PATH" T
# notify-send stub: knows --action, answers with $T/answer, or kills the watcher like a log-out does
cat > "$T/bin/notify-send" <<'EOF'
#!/bin/bash
[ "${1:-}" = --help ] && { echo "  -A, --action=[NAME=]Text..."; exit 0; }
[ -e "$T/kill" ] && { kill -TERM "$(cat "$T/pid")"; sleep 5; }
cat "$T/answer" 2>/dev/null
EOF
chmod +x "$T/bin/notify-send"
cl() {   # changelog of 9.9.0-2 with the given change lines
    local d=$R/usr/share/doc/linux-modules-9.9.0-2-generic; mkdir -p "$d"
    { echo "linux (9.9.0-2.3) stonking; urgency=medium"; echo
      echo "  * Stonking update: v9.9.1 upstream stable release (LP: #1)"
      for l; do echo "    - $l"; done
      echo; echo " -- Someone <x@example.com>  Fri, 06 Nov 2026 12:01:56 +0300"; echo
      echo "linux (9.9.0-1.1) stonking; urgency=medium"; echo "    - drm/amdgpu: older change"; } | gzip > "$d/changelog.Debian.gz"
    rm -f "$T/state/mbp115/kernel-watch"
}
fails=0 n=0
expect() {   # name, text expected in the output, command...
    local name=$1 want=$2 out; shift 2; n=$((n + 1))
    out=$("$@" 2>&1)
    if grep -qF -- "$want" <<<"$out"; then echo "ok   $name"; else echo "FAIL $name: want '$want'"; sed 's/^/     /' <<<"$out"; fails=$((fails + 1)); fi
}
k() { bash "$here/mbp115-kernel" "$@"; }
cl "tracing: fix a histogram" "keys: protect the type name"
expect "nothing for this Mac: optional"        "advice             optional: no CVEs, nothing for this Mac" k changes
expect "0002 is not counted (base had it)"     "still needed       0001 0003 0004 0005 0006" k changes
expect "only the latest upload is read"        "for this Mac       none" k changes
expect "check line carries the advice"         "optional: no CVEs, nothing for this Mac - mbp115-kernel changes" k check
cl "drm/amdgpu: reset SI ASIC on MacBookPros with VRAM at 0" "drm/i915: fix a hang" "net: CVE-2026-1234 fix"
expect "kit patch found in the changelog"      "kit patches inside 0001" k changes
expect "Mac changes and CVEs: worth building"  "advice             worth building: 1 CVEs, 2 changes for this Mac" k changes
expect "the Mac change is listed"              "drm/i915: fix a hang" k changes
cl "drm/amdgpu: reset SI ASIC on MacBookPros with VRAM at 0" "x86/mtrr: Expedite cache init if MTRRs change on resume" \
   "vga_switcheroo: wait for the GPU to reappear after power-up" "applesmc: battery charge limit through SMC key BCLM" \
   "ACPI: SBS: ignore an impossible remaining capacity"
expect "every patch inside: no build needed"   "no build needed: Ubuntu's kernel contains every kit patch" k changes
# the pocket of the newest kernel, from stub package tools: apt-cache goes on writing its version table after the
# candidate's entry. A reader that leaves there kills it with SIGPIPE, and pipefail made the update a plain one.
# 100000 more lines (3 MB): more than mawk reads ahead (256 KB) plus what the pipe holds, so it fails every time.
mkdir -p "$T/apt"
cat > "$T/apt/apt-cache" <<'EOF'
#!/bin/bash
case $1 in
    policy) printf '%s\n' "$2:" "  Installed: 9.9.0-1.1" "  Candidate: 9.9.0-2.3" "  Version table:" "     9.9.0-2.3 500" \
                "        500 http://security.example/ubuntu stonking-security/main amd64 Packages" " *** 9.9.0-1.1 500"
            seq -f '        100 /older/entry/%g' 100000 ;;
    show)   echo "Depends: linux-image-9.9.0-2-generic, linux-modules-extra-9.9.0-2-generic" ;;
esac
EOF
printf '%s\n' '#!/bin/bash' 'case "$*" in *linux-image-generic*) echo "linux-image-generic ii " ;; *) exit 1 ;; esac' > "$T/apt/dpkg-query"
printf '%s\n' '#!/bin/bash' 'exit 0' > "$T/apt/systemctl"
chmod +x "$T"/apt/*
expect "security update, apt-cache still writing" "9.9.0-2 (security)" env -u MBP115_ARCHIVE PATH="$T/apt:$PATH" bash "$here/mbp115-kernel" status
cl "tracing: fix a histogram"
echo skip > "$T/answer"
k check --notify >/dev/null 2>&1
expect "Skip is recorded"                      "skip 9.9.0-2" cat "$T/state/mbp115/kernel-watch"
expect "the notification is recorded"          "notified 9.9.0-2" cat "$T/state/mbp115/kernel-watch"
cl "tracing: fix a histogram"
touch "$T/kill"; rm -f "$T/answer"
bash "$here/mbp115-kernel" check --notify >/dev/null 2>&1 & echo $! > "$T/pid"; wait
n=$((n + 1))
if grep -q '^notified' "$T/state/mbp115/kernel-watch" 2>/dev/null; then echo "FAIL killed before seen: recorded anyway"; fails=$((fails + 1))
else echo "ok   killed before seen: not recorded, it comes again"; fi
echo "$n checks, $fails failed"; exit $fails
