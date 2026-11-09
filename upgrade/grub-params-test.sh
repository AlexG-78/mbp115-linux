#!/bin/bash
# grub-params-test.sh - sandbox test for upgrade/grub-params.sh (no root, nothing outside a temp dir)
#   bash upgrade/grub-params-test.sh
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export MBP115_ROOT=$T
n=0 bad=0
t() { n=$((n+1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; bad=$((bad+1)); fi; }
gp() { bash "$here/grub-params.sh" "$@"; }
line() { sed -n 's/^GRUB_CMDLINE_LINUX_DEFAULT=//p' "$T/etc/default/grub"; }
grub() { mkdir -p "$T/etc/default"; printf 'GRUB_DEFAULT=0\nGRUB_CMDLINE_LINUX_DEFAULT=%s\nGRUB_CMDLINE_LINUX=""\n' "$1" > "$T/etc/default/grub"; rm -rf "${T:?}/etc/default/grub.d" "${T:?}/var"; }
drop2b09622() { mkdir -p "$T/etc/default/grub.d"; printf '# mbp115 kit\nGRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT intel_iommu=off amdgpu.ip_block_mask=0x7f mem_sleep_default=deep"\n' > "$T/etc/default/grub.d/mbp115.cfg"; }
KIT='intel_iommu=off amdgpu.ip_block_mask=0x7f mem_sleep_default=deep'

# fresh Ubuntu: the parameters go into /etc/default/grub itself, where OpenCore's OpenLinuxBoot reads them
grub '"quiet splash"'
gp active; t "fresh: not active before" $? 1
gp status; t "fresh: status says todo" $? 1
gp >/dev/null; t "fresh: install" $? 0
t "fresh: in /etc/default/grub" "$(line)" "\"$KIT quiet splash\""
gp active; t "fresh: active" $? 0
gp status; t "fresh: status ok" $? 0
t "fresh: backup of the original" "$(sed -n 's/^GRUB_CMDLINE_LINUX_DEFAULT=//p' "$T/var/lib/mbp115/default-grub.bak")" '"quiet splash"'
gp >/dev/null; t "fresh: second run changes nothing" "$(line)" "\"$KIT quiet splash\""

# kit 2b09622: parameters in a drop-in, /etc/default/grub has only the user's: they move back, the drop-in goes
grub '"quiet splash acpi_osi=Darwin resume_offset=4335616"'; drop2b09622
gp active; t "2b09622: active through the drop-in" $? 0
gp status; t "2b09622: status says update" $? 1
gp >/dev/null; t "2b09622: install" $? 0
t "2b09622: back in /etc/default/grub, user's kept" "$(line)" "\"$KIT quiet splash acpi_osi=Darwin resume_offset=4335616\""
t "2b09622: drop-in removed" "$([ -e "$T/etc/default/grub.d/mbp115.cfg" ] && echo yes || echo no)" no
gp status; t "2b09622: status ok" $? 0

# older kits: everything already inline, nothing to do
grub "\"mem_sleep_default=deep amdgpu.ip_block_mask=0x7f intel_iommu=off quiet splash\""
gp status; t "old kit: status ok" $? 0
gp >/dev/null
t "old kit: unchanged" "$(line)" '"mem_sleep_default=deep amdgpu.ip_block_mask=0x7f intel_iommu=off quiet splash"'
t "old kit: no backup needed" "$([ -e "$T/var/lib/mbp115/default-grub.bak" ] && echo yes || echo no)" no

# only the missing ones are added, nothing twice
grub '"quiet mem_sleep_default=deep"'
gp >/dev/null
t "partial: only the missing ones" "$(line)" '"intel_iommu=off amdgpu.ip_block_mask=0x7f quiet mem_sleep_default=deep"'

# empty line, and no line at all
grub '""'; gp >/dev/null
t "empty line" "$(line)" "\"$KIT\""
grub '""'; sed -i '/^GRUB_CMDLINE_LINUX_DEFAULT=/d' "$T/etc/default/grub"; gp >/dev/null
t "no line: appended" "$(line)" "\"$KIT\""

# the NVMe parameter only with an NVMe disk
grub '"quiet"'; mkdir -p "$T/sys/class/nvme/nvme0"; gp >/dev/null
t "nvme: added" "$(line)" "\"$KIT nvme_core.default_ps_max_latency_us=0 quiet\""
rm -rf "${T:?}/sys"

# remove: the kit's parameters go, the user's stay, a 2b09622 drop-in goes too
grub "\"$KIT quiet splash acpi_osi=Darwin\""; drop2b09622
gp remove; t "remove" $? 0
t "remove: user's kept" "$(line)" '"quiet splash acpi_osi=Darwin"'
gp active; t "removed: not active" $? 1

# Ubuntu hides the menu: shown for 3 s through a drop-in, /etc/default/grub stays as it is; a choice of the user's stays
menu() { sed -i '/^GRUB_TIMEOUT/d' "$T/etc/default/grub"; printf '%s\n' "$@" >> "$T/etc/default/grub"; }
M=$T/etc/default/grub.d/mbp115-menu.cfg
grub "\"$KIT\""; menu GRUB_TIMEOUT_STYLE=hidden GRUB_TIMEOUT=0
gp status; t "menu hidden: status says update" $? 1
gp >/dev/null; t "menu hidden: install" $? 0
t "menu hidden: drop-in" "$(grep -v '^#' "$M" | xargs)" "GRUB_TIMEOUT_STYLE=menu GRUB_TIMEOUT=3"
t "menu hidden: /etc/default/grub unchanged" "$(grep -c '^GRUB_TIMEOUT_STYLE=hidden' "$T/etc/default/grub")" 1
gp status; t "menu hidden: status ok" $? 0
gp remove; t "menu hidden: remove" "$? $([ -e "$M" ] && echo yes || echo no)" "0 no"
grub "\"$KIT\""; menu GRUB_TIMEOUT_STYLE=menu GRUB_TIMEOUT=0
gp status; t "timeout 0: counts as hidden" $? 1
grub "\"$KIT\""; menu GRUB_TIMEOUT_STYLE=countdown GRUB_TIMEOUT=7
gp status; t "own choice: status ok" $? 0
gp >/dev/null; t "own choice: no drop-in" "$([ -e "$M" ] && echo yes || echo no)" no

echo "$n checks, $([ $bad -eq 0 ] && echo "all passed" || echo "$bad failed")"
[ $bad -eq 0 ]
