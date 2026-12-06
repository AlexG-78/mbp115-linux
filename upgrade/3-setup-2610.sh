#!/bin/bash
# Step 3 - on Ubuntu 26.10: set up all settings and the camera.
#   sudo bash upgrade/3-setup-2610.sh
#   sudo bash upgrade/3-setup-2610.sh remove   take it back (the build tools stay; the kernel parameters too: without them a
#                                              stock kernel on the Radeon can black out the screen: upgrade/grub-params.sh remove)
# Does:
#   - GRUB: intel_iommu=off amdgpu.ip_block_mask=0x7f mem_sleep_default=deep (+ NVMe APST off with an NVMe SSD),
#     in /etc/default/grub, the one file OpenCore's OpenLinuxBoot also reads; the menu visible for 3 s (upgrade/grub-params.sh)
#   - Wi-Fi: power saving off (otherwise the brcmfmac firmware hangs after resume)
#   - USB controller XHC1 no longer a wakeup source (spurious wakeups)
#   - sleep hook: unload the Wi-Fi and camera modules before suspend/hibernate, reload them afterwards
#   - camera: facetimehd via DKMS from a pinned commit plus the kit patch + firmware (upgrade/facetimehd.sh)
#   - video decoding on the Intel GPU in Chromium-based browsers: patched i965 driver (upgrade/i965.sh)
#   - build tools for the kernel build (step 4)
set -euo pipefail
KIT=$(cd "$(dirname "$0")/.." && pwd)
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo"; exit 1; }
if [ "${1:-}" = remove ]; then
    rm -f /etc/NetworkManager/conf.d/99-mbp115.conf /etc/udev/rules.d/90-mbp115-wakeup.rules /usr/lib/systemd/system-sleep/50-mbp115 \
          /usr/local/bin/mbp115-check /etc/default/grub.d/mbp115-default.cfg /etc/default/grub.d/mbp115-menu.cfg
    grub-editenv /boot/grub/grubenv unset saved_entry 2>/dev/null || true
    udevadm control --reload
    bash "$KIT/upgrade/facetimehd.sh" remove
    bash "$KIT/upgrade/i965.sh" remove
    bash "$KIT/guard/install.sh" remove
    bash "$KIT/tools/kernel/install.sh" remove
    update-grub 2>&1 | tail -1
    echo "Removed. Takes full effect after a restart. The kernel parameters stay; to remove them too: sudo bash $KIT/upgrade/grub-params.sh remove"
    exit 0
fi
# shellcheck disable=SC1091
. /etc/os-release
[ "$VERSION_ID" = 26.10 ] || { echo "Expected Ubuntu 26.10, found: $VERSION_ID"; exit 1; }

echo "== GRUB parameters"
bash "$KIT/upgrade/grub-params.sh"

echo "== GDM: Wayland (GNOME on 26.10 has no X11)"
[ -f /etc/gdm3/custom.conf ] && sed -i 's/^WaylandEnable=false/#WaylandEnable=false/' /etc/gdm3/custom.conf
echo "== System libdrm"
# grep -c, not -q: -q stops at the match, ldconfig dies of SIGPIPE in the middle of its list and pipefail hides the match
if ldconfig -p | grep -c '/opt/amdgpu/.*libdrm' >/dev/null; then echo "WARNING: libdrm from /opt/amdgpu is active - AMD 3D fails (revisit step 1)"; else echo "   ok"; fi

echo "== Wi-Fi: power saving off, no MAC randomization while scanning"
cat > /etc/NetworkManager/conf.d/99-mbp115.conf <<'EOF'
# MacBookPro11,5 / BCM43602 (brcmfmac): otherwise the firmware hangs after resume
[connection]
wifi.powersave = 2
[device]
wifi.scan-rand-mac-address = no
EOF

echo "== XHC1 off as a wakeup source"
echo 'SUBSYSTEM=="pci", KERNEL=="0000:00:14.0", ATTR{power/wakeup}="disabled"' > /etc/udev/rules.d/90-mbp115-wakeup.rules
udevadm control --reload && udevadm trigger -s pci -a power/wakeup 2>/dev/null || true

echo "== Sleep hook (Wi-Fi + camera)"
install -d /usr/lib/systemd/system-sleep
cat > /usr/lib/systemd/system-sleep/50-mbp115 <<'EOF'
#!/bin/sh
# MacBookPro11,5: brcmfmac and facetimehd do not reliably survive suspend/hibernate
case "$1" in
  pre)  modprobe -r facetimehd 2>/dev/null; modprobe -r brcmfmac_wcc 2>/dev/null; modprobe -r brcmfmac 2>/dev/null ;;
  post) modprobe brcmfmac; modprobe facetimehd 2>/dev/null ;;
esac
exit 0
EOF
chmod 755 /usr/lib/systemd/system-sleep/50-mbp115

echo "== Build tools"
apt-get update -qq
apt-get install -y --no-install-recommends git dkms curl xz-utils cpio build-essential bc bison flex \
    libssl-dev libelf-dev libdw-dev gawk zstd kmod rsync fakeroot dpkg-dev debhelper python3 \
    "linux-headers-$(uname -r)"
# the terminal inside MacBook Pro Setup (GTK 4 VTE for GJS, 18 KB; libvte-2.91-gtk4 comes with Ptyxis)
apt-get install -y --no-install-recommends gir1.2-vte-3.91 || echo "   gir1.2-vte-3.91 missing: MacBook Pro Setup opens its own terminal window instead"

echo "== Camera (facetimehd)"
bash "$KIT/upgrade/facetimehd.sh"

echo "== Video decoding in Brave and Chrome (i965)"
bash "$KIT/upgrade/i965.sh" || true   # without it the browsers decode on the CPU, as before

echo "== Release-upgrade leftovers"
# dpkg keeps the obsolete conffile logrotate.d/cloud-init next to its successor cloud-init-base; logrotate fails on the duplicate
cmp -s /etc/logrotate.d/cloud-init /etc/logrotate.d/cloud-init-base \
    && mv /etc/logrotate.d/cloud-init /etc/logrotate.d/cloud-init.dpkg-old && echo "   logrotate.d/cloud-init set aside (duplicate)"

echo "== Update the sleep guard"
bash "$KIT/guard/install.sh"

[ -n "${MBP115_SETUP:-}" ] && exit 0      # setup.sh runs the next steps itself
cat <<EOF

Done. Next steps (as your normal user, NOT with sudo):
  4. bash $KIT/ubuntu/build-kernel-mbp115.sh build     # ~1-1.5 h
  5. sudo bash $KIT/ubuntu/build-kernel-mbp115.sh install
  6. Reboot, then:  bash $KIT/upgrade/4-verify.sh --sleep
EOF
