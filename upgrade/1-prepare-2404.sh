#!/bin/bash
# Step 1 - on Ubuntu 24.04: prepare a MacBookPro11,5 for the upgrade 24.04 -> 26.04 -> 26.10.
#   sudo bash upgrade/1-prepare-2404.sh
# Does:
#   - backs up the GRUB, APT, modprobe and NetworkManager config to /root/mbp115-backup-<time>
#   - GRUB: menu visible (3 s), intel_iommu=off (Ubuntu kernels enable the IOMMU by default -> black display)
#   - disables kernel/testing sources: XanMod, kernel team PPAs, mainline PPA, old facetimehd PPA,
#     grub-customizer, kisak-mesa, repo.radeon.com (installed kernels stay as fallback kernels)
#   - reverts Mesa packages from kisak to the Ubuntu versions (clean release upgrade)
#   - removes the AMD Pro/ROCm libdrm under /opt/amdgpu (otherwise it shadows the system libdrm -> no AMD 3D)
#   - GDM: valid custom.conf, Wayland on (GNOME on 26.04/26.10 no longer has X11)
#   - disables the broken recover-suspend-logs.service (the file is backed up)
#   - installs the sleep guard (guard/) and brings 24.04 fully up to date
set -euo pipefail
KIT=$(cd "$(dirname "$0")/.." && pwd)
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo"; exit 1; }
# shellcheck disable=SC1091
. /etc/os-release
[ "$VERSION_CODENAME" = noble ] || { echo "Expected Ubuntu 24.04 (noble), found: $VERSION_CODENAME"; exit 1; }
grep -q 'MacBookPro11,5' /sys/class/dmi/id/product_name || echo "WARNING: this machine is not a MacBookPro11,5"

BK=/root/mbp115-backup-$(date +%F-%H%M)
mkdir -p "$BK/disabled-sources"
echo "== Backup to $BK"
cp -a /etc/default/grub /etc/apt/sources.list.d /etc/modprobe.d /etc/NetworkManager/conf.d "$BK"/ 2>/dev/null || true
[ -f /etc/apt/sources.list ] && cp -a /etc/apt/sources.list "$BK"/

echo "== Free space"
df -h / /boot /boot/efi 2>/dev/null | sed 1d
avail=$(df --output=avail -BG / | tail -1 | tr -dc 0-9)
[ "$avail" -ge 15 ] || echo "WARNING: less than 15 GB free on / (upgrade + kernel build need about 15-25 GB)"

echo "== GRUB: menu visible, intel_iommu=off"
sed -i 's/^GRUB_TIMEOUT_STYLE=.*/GRUB_TIMEOUT_STYLE="menu"/; s/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT="3"/' /etc/default/grub
grep '^GRUB_CMDLINE_LINUX_DEFAULT=' /etc/default/grub | grep -qF intel_iommu=off \
    || sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT="/&intel_iommu=off /' /etc/default/grub
grep -E '^GRUB_(TIMEOUT|CMDLINE_LINUX_DEFAULT)' /etc/default/grub
update-grub 2>&1 | tail -1

echo "== Disable kernel/testing sources"
for f in /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
    [ -e "$f" ] || continue
    if grep -qE 'canonical-kernel-team|cappelikan|xanmod|greg-whiteley|grub-customizer|kisak|repo\.radeon\.com' "$f"; then
        mv "$f" "$BK/disabled-sources/"; echo "   off: $(basename "$f")"
    fi
done
apt-get update -qq

echo "== Mesa: revert kisak packages to the Ubuntu versions"
mapfile -t kis < <(dpkg-query -W -f='${binary:Package} ${Version}\n' | awk '$2 ~ /kisak/ {print $1}')
if [ ${#kis[@]} -gt 0 ]; then
    args=(); orphans=()
    for p in "${kis[@]}"; do
        v=$(apt-cache madison "${p%%:*}" 2>/dev/null | awk -F'|' 'NR==1{gsub(/ /,"",$2); print $2}')
        if [ -n "$v" ]; then args+=("$p=$v"); else orphans+=("$p"); fi
    done
    [ ${#args[@]} -gt 0 ] && apt-get install -y --allow-downgrades "${args[@]}"
    [ ${#orphans[@]} -gt 0 ] && echo "   Note: no Ubuntu version (kept, the upgrade handles them): ${orphans[*]}"
else
    echo "   no kisak packages installed"
fi

echo "== Remove AMD Pro/ROCm libraries under /opt/amdgpu (they shadow the system libdrm -> no AMD 3D)"
mapfile -t optpk < <(dpkg -S '/opt/amdgpu/*' /etc/ld.so.conf.d/20-amdgpu.conf 2>/dev/null | cut -d: -f1 | tr ',' '\n' | tr -d ' ' | sort -u)
if [ ${#optpk[@]} -gt 0 ]; then
    echo "   Packages: ${optpk[*]}"
    echo "   Would remove:"; apt-get -s purge "${optpk[@]}" | awk '/^Purg/{print "     " $2}'
    read -r -p "   Remove? [y/N] " a
    if [[ "$a" =~ ^[jJyY]$ ]]; then apt-get purge -y "${optpk[@]}"; else echo "   skipped - AMD 3D stays broken!"; fi
fi
rm -f /etc/ld.so.conf.d/20-amdgpu.conf; ldconfig
# grep -c, not -q: -q stops at the match, ldconfig dies of SIGPIPE in the middle of its list and pipefail hides the match
ldconfig -p | grep -c '/opt/amdgpu/.*libdrm' >/dev/null && echo "WARNING: libdrm from /opt/amdgpu is still active" || echo "   system libdrm active"

echo "== GDM: valid custom.conf, Wayland on (GNOME on 26.04/26.10 no longer has X11)"
c=/etc/gdm3/custom.conf
[ -f "$c" ] && cp -a "$c" "$BK/"
if ! grep -q '^\[daemon\]' "$c" 2>/dev/null; then
    printf '# GDM configuration\n[daemon]\n\n[security]\n\n[xdmcp]\n\n[chooser]\n\n[debug]\n' > "$c"
fi
sed -i 's/^WaylandEnable=.*/#WaylandEnable=false/' "$c"
echo "   Wayland active from the next reboot (test before the upgrade)"

echo "== Disable the broken recover-suspend-logs.service"
u=/etc/systemd/system/recover-suspend-logs.service
if [ -e "$u" ]; then
    systemctl disable recover-suspend-logs.service 2>/dev/null || true
    mv "$u" "$BK"/; systemctl daemon-reload; echo "   backed up: $BK/recover-suspend-logs.service"
else
    echo "   not present"
fi

echo "== Install the sleep guard"
bash "$KIT/guard/install.sh"

echo "== Update 24.04, upgrade channel LTS"
apt-get install -y update-manager-core
sed -i 's/^Prompt=.*/Prompt=lts/' /etc/update-manager/release-upgrades
apt-get -y full-upgrade

cat <<EOF

Done. Next steps:
  1. Back up your data (home, Docker volumes).
  2. Reboot. The login now runs under Wayland:
     - login screen appears  -> continue with 3.
     - screen stays black    -> STOP: Ctrl+Alt+fn+F3, in /etc/gdm3/custom.conf
       set "WaylandEnable=false" under [daemon], sudo systemctl restart gdm3, report the log.
  3. sudo do-release-upgrade                     # 24.04 -> 26.04
     Prompt "Remove obsolete packages?" (German: "Veraltete Pakete entfernen?")  ->  N
     (keeps your current kernels as a fallback)
  4. After the reboot into 26.04:  sudo bash $KIT/upgrade/2-after-2604.sh
EOF
