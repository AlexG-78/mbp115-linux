#!/bin/bash
# FaceTime HD camera: facetimehd via DKMS from a pinned commit plus the kit patch, firmware with calibration files.
#   sudo bash upgrade/facetimehd.sh     build and install (also replaces an older kit version of the driver)
#   bash upgrade/facetimehd.sh status   exit 0 when this version is built for the running kernel
#   sudo bash upgrade/facetimehd.sh remove
# The patch makes the driver list fixed frame sizes, so Chromium-based browsers and apps find the camera.
set -euo pipefail
KIT=$(cd "$(dirname "$0")/.." && pwd)
V=0.7.2-mbp1   # raise the suffix when the patch changes, so installs rebuild
if [ "${1:-}" = status ]; then
    [[ $(dkms status -m facetimehd -v "$V" -k "$(uname -r)" 2>/dev/null) == *installed* ]]; exit   # no grep -q: pipefail
fi
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo"; exit 1; }
if [ "${1:-}" = remove ]; then
    modprobe -r facetimehd 2>/dev/null || true
    for o in $(dkms status -m facetimehd 2>/dev/null | sed -n 's|^facetimehd/\([^,]*\),.*|\1|p' | sort -u); do
        dkms remove -m facetimehd -v "$o" --all >/dev/null; rm -rf "/usr/src/facetimehd-$o"
    done
    rm -rf /lib/firmware/facetimehd
    rm -f /etc/modules-load.d/facetimehd.conf /etc/modprobe.d/facetimehd-blacklist.conf
    exit 0
fi

for old in facetimehd-dkms facetimehd; do
    dpkg-query -W -f='${Status}' "$old" 2>/dev/null | grep -q 'ok installed' && apt-get purge -y "$old"
done
for o in $(dkms status -m facetimehd 2>/dev/null | sed -n 's|^facetimehd/\([^,]*\),.*|\1|p' | sort -u); do
    [ "$o" = "$V" ] || { dkms remove -m facetimehd -v "$o" --all >/dev/null; rm -rf "/usr/src/facetimehd-$o"; }
done
if [ -z "$(dkms status -m facetimehd -v "$V" 2>/dev/null)" ]; then
    rm -rf "/usr/src/facetimehd-$V"
    # pinned commit (tested on the 11,5), shallow
    git init -q "/usr/src/facetimehd-$V" && git -C "/usr/src/facetimehd-$V" fetch -q --depth 1 \
        https://github.com/patjak/facetimehd.git 6dc8cd85e87993ff21cb01eb333ff42afb058551 && git -C "/usr/src/facetimehd-$V" checkout -q FETCH_HEAD
    git -C "/usr/src/facetimehd-$V" apply "$KIT/upgrade/facetimehd-discrete-sizes.patch"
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
# load the new build now; a camera in use keeps the old one until the next suspend or restart
if [ ! -d /sys/module/facetimehd ] || modprobe -r facetimehd 2>/dev/null; then modprobe facetimehd || echo "WARNING: facetimehd not loaded"
else echo "   camera in use: the new driver loads after the next suspend or restart"; fi
