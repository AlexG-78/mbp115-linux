#!/bin/bash
# Step 3 - on Ubuntu 26.10: set up all settings and the camera.
#   sudo bash upgrade/3-setup-2610.sh
# Does:
#   - GRUB: intel_iommu=off amdgpu.ip_block_mask=0x7f mem_sleep_default=deep (+ NVMe APST off with an NVMe SSD)
#   - Wi-Fi: power saving off (otherwise the brcmfmac firmware hangs after resume)
#   - USB controller XHC1 no longer a wakeup source (spurious wakeups)
#   - sleep hook: unload the Wi-Fi and camera modules before suspend/hibernate, reload them afterwards
#   - camera: facetimehd via DKMS from GitHub (current state) + firmware with calibration files
#   - build tools for the kernel build (step 4)
set -euo pipefail
KIT=$(cd "$(dirname "$0")/.." && pwd)
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo"; exit 1; }
# shellcheck disable=SC1091
. /etc/os-release
[ "$VERSION_ID" = 26.10 ] || { echo "Expected Ubuntu 26.10, found: $VERSION_ID"; exit 1; }

echo "== GRUB parameters"
params=(intel_iommu=off amdgpu.ip_block_mask=0x7f mem_sleep_default=deep)
# retrofitted NVMe SSD (the original is AHCI): APST off, otherwise hangs/errors after suspend
compgen -G '/sys/class/nvme/nvme*' >/dev/null && params+=(nvme_core.default_ps_max_latency_us=0)
for p in "${params[@]}"; do
    grep '^GRUB_CMDLINE_LINUX_DEFAULT=' /etc/default/grub | grep -qF -- "$p" \
        || sed -i "s/^GRUB_CMDLINE_LINUX_DEFAULT=\"/&$p /" /etc/default/grub
done
grep '^GRUB_CMDLINE_LINUX_DEFAULT=' /etc/default/grub
update-grub 2>&1 | tail -1

echo "== GDM: Wayland (GNOME on 26.10 has no X11)"
[ -f /etc/gdm3/custom.conf ] && sed -i 's/^WaylandEnable=false/#WaylandEnable=false/' /etc/gdm3/custom.conf
echo "== System libdrm"
if ldconfig -p | grep -q '/opt/amdgpu/.*libdrm'; then echo "WARNING: libdrm from /opt/amdgpu is active - AMD 3D fails (revisit step 1)"; else echo "   ok"; fi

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

echo "== Camera (facetimehd)"
for old in facetimehd-dkms facetimehd; do
    dpkg-query -W -f='${Status}' "$old" 2>/dev/null | grep -q 'ok installed' && apt-get purge -y "$old"
done
V=0.7.2
if ! dkms status -m facetimehd 2>/dev/null | grep -q "$V"; then
    rm -rf "/usr/src/facetimehd-$V"
    # pinned commits (tested on the 11,5), shallow
    git init -q "/usr/src/facetimehd-$V" && git -C "/usr/src/facetimehd-$V" fetch -q --depth 1 \
        https://github.com/patjak/facetimehd.git 6dc8cd85e87993ff21cb01eb333ff42afb058551 && git -C "/usr/src/facetimehd-$V" checkout -q FETCH_HEAD
    sed -i "s/^PACKAGE_VERSION=.*/PACKAGE_VERSION=$V/" "/usr/src/facetimehd-$V/dkms.conf"
    dkms add -m facetimehd -v "$V"
fi
dkms install -m facetimehd -v "$V" -k "$(uname -r)" || echo "WARNING: facetimehd build failed (check the dkms make.log)"
fw=$(mktemp -d)
git init -q "$fw/fw" && git -C "$fw/fw" fetch -q --depth 1 https://github.com/patjak/facetimehd-firmware.git \
    60ee21228d9ca00a7bd84fdaefaff00a81f1db91 && git -C "$fw/fw" checkout -q FETCH_HEAD
make -C "$fw/fw" >/dev/null && make -C "$fw/fw" install >/dev/null && echo "   firmware + calibration files installed"
rm -rf "$fw"
echo facetimehd > /etc/modules-load.d/facetimehd.conf
echo 'blacklist bdc_pci' > /etc/modprobe.d/facetimehd-blacklist.conf
ls /lib/firmware/facetimehd/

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
