#!/bin/bash
# grub-params.sh - the kit's kernel parameters in GRUB_CMDLINE_LINUX_DEFAULT of /etc/default/grub.
# They stay in that file on purpose: OpenCore's OpenLinuxBoot (OCLP setups that start Linux without GRUB) reads
# only GRUB_CMDLINE_LINUX[_DEFAULT] from the fixed path /etc/default/grub, no /etc/default/grub.d drop-ins and no
# $VAR expansion (OpenCorePkg Platform/OpenLinuxBoot/Autodetect.c). Kit 2b09622 used a drop-in for a few hours;
# install moves the parameters back and deletes it.
# Ubuntu hides GRUB's menu, but the way back needs it (the -generic kernel, mbp115.gpu=dgpu): install shows it for
# 3 s through the drop-in mbp115-menu.cfg when it is hidden. Only the menu: the parameters stay out of grub.d.
#   sudo bash upgrade/grub-params.sh            add the missing ones, update-grub
#   bash upgrade/grub-params.sh status          0 = all of them in /etc/default/grub, no parameter drop-in, menu visible
#   bash upgrade/grub-params.sh active          0 = GRUB passes all of them, whichever file sets them
#   sudo bash upgrade/grub-params.sh remove     take the kit's ones out of /etc/default/grub, the menu back, update-grub
# The first change keeps a copy of /etc/default/grub in /var/lib/mbp115/default-grub.bak.
# MBP115_ROOT prefixes every path (tests: upgrade/grub-params-test.sh); then no update-grub.
set -euo pipefail
R=${MBP115_ROOT:-}
GRUB=$R/etc/default/grub
DROP=$R/etc/default/grub.d/mbp115.cfg     # only written by kit 2b09622
MENU=$R/etc/default/grub.d/mbp115-menu.cfg
BAK=$R/var/lib/mbp115/default-grub.bak
params=(intel_iommu=off amdgpu.ip_block_mask=0x7f mem_sleep_default=deep)
# retrofitted NVMe SSD (the original is AHCI): APST off, otherwise hangs/errors after suspend
compgen -G "$R/sys/class/nvme/nvme*" >/dev/null && params+=(nvme_core.default_ps_max_latency_us=0)

effective() {   # the line grub-mkconfig passes: /etc/default/grub, then every drop-in, as it sources them
    GRUB=$GRUB DIR=${DROP%/*} bash -c '. "$GRUB"; for f in "$DIR"/*.cfg; do [ -r "$f" ] && . "$f"; done; echo " $GRUB_CMDLINE_LINUX_DEFAULT "' 2>/dev/null
}
menu_hidden() {   # no menu at boot, as grub-mkconfig sees it (a timeout of 0 shows none either)
    GRUB=$GRUB DIR=${DROP%/*} bash -c '. "$GRUB"; for f in "$DIR"/*.cfg; do [ -r "$f" ] && . "$f"; done
        [ "${GRUB_TIMEOUT_STYLE:-menu}" = hidden ] || [ "${GRUB_TIMEOUT:-5}" = 0 ]' 2>/dev/null
}
inline() {   # the kit's parameters that are in /etc/default/grub itself (what OpenLinuxBoot sees)
    local v p; v=$(sed -n 's/^GRUB_CMDLINE_LINUX_DEFAULT=//p' "$GRUB" 2>/dev/null | tr -d "\"'")
    for p in "${params[@]}"; do [[ " $v " == *" $p "* ]] && echo "$p"; done
    return 0
}
missing() { local have p; have=" $(inline | tr '\n' ' ') "; for p in "${params[@]}"; do [[ $have == *" $p "* ]] || echo "$p"; done; return 0; }
all_in() { local p; for p in "${params[@]}"; do [[ $1 == *" $p "* ]] || return 1; done; }
root() { [ "$(id -u)" -eq 0 ] || [ -n "$R" ] || { echo "Run with sudo"; exit 1; }; }
regen() { [ -n "$R" ] || update-grub 2>&1 | tail -1; }
backup() { [ -e "$BAK" ] || install -Dm644 "$GRUB" "$BAK"; }
tidy() { sed -i -E '/^GRUB_CMDLINE_LINUX_DEFAULT=/ { s/=" +/="/; s/ +"$/"/; s/  +/ /g }' "$GRUB"; }

case ${1:-install} in
  status) [ -z "$(missing)" ] && [ ! -e "$DROP" ] && ! menu_hidden ;;
  active) all_in "$(effective)" ;;
  install)
    root
    miss=$(missing); miss=${miss//$'\n'/ }
    if [ -n "$miss" ]; then
        tmp=$(mktemp); cp -a "$GRUB" "$tmp"; backup
        if grep -q '^GRUB_CMDLINE_LINUX_DEFAULT=' "$GRUB"; then sed -i "s/^GRUB_CMDLINE_LINUX_DEFAULT=\"/&$miss /" "$GRUB"; tidy
        else echo "GRUB_CMDLINE_LINUX_DEFAULT=\"$miss\"" >> "$GRUB"; fi
        # never leave GRUB without them: the old file comes back (and a 2b09622 drop-in stays) if this did not work
        [ -z "$(missing)" ] || { echo "Could not add the kernel parameters to /etc/default/grub; left it as it was."; cp -a "$tmp" "$GRUB"; rm -f "$tmp"; exit 1; }
        rm -f "$tmp"
        echo "   added to /etc/default/grub: $miss"
    fi
    [ ! -e "$DROP" ] || { rm -f "$DROP"; echo "   removed ${DROP#"$R"} (OpenCore's OpenLinuxBoot reads only /etc/default/grub)"; }
    if menu_hidden; then
        mkdir -p "${MENU%/*}"
        printf '# mbp115 kit: the way back to another kernel and to mbp115.gpu=dgpu\nGRUB_TIMEOUT_STYLE=menu\nGRUB_TIMEOUT=3\n' > "$MENU"
        echo "   GRUB menu visible for 3 s (${MENU#"$R"})"
    fi
    echo "   GRUB passes:$(effective | sed 's/ $//')"
    regen ;;
  remove)
    root
    mapfile -t have < <(inline)
    if [ ${#have[@]} -gt 0 ]; then
        backup
        for p in "${have[@]}"; do sed -i -E "/^GRUB_CMDLINE_LINUX_DEFAULT=/ s/([\" ])${p//./\\.}([\" ])/\1\2/" "$GRUB"; done
        tidy
    fi
    rm -f "$DROP" "$MENU"; regen ;;
  *) echo "usage: $0 [install|status|active|remove]"; exit 2 ;;
esac
