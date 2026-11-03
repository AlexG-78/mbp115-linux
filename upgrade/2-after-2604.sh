#!/bin/bash
# Step 2 - on Ubuntu 26.04 (after the first upgrade): check the state, set the channel to "normal" for 26.10.
#   sudo bash upgrade/2-after-2604.sh
set -euo pipefail
KIT=$(cd "$(dirname "$0")/.." && pwd)
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo"; exit 1; }
# shellcheck disable=SC1091
. /etc/os-release
[ "$VERSION_CODENAME" = resolute ] || { echo "Expected Ubuntu 26.04 (resolute), found: $VERSION_CODENAME"; exit 1; }

echo "== Running kernel: $(uname -r)"
grep -qF intel_iommu=off /proc/cmdline && echo "   intel_iommu=off: ok" || echo "   WARNING: intel_iommu=off missing from /proc/cmdline"
[ -d /sys/module/amdgpu ] && echo "   amdgpu: loaded" || echo "   amdgpu: not loaded"
/usr/local/sbin/mbp115-sleep-guard --status || true

echo "== Update 26.04, upgrade channel normal (for 26.10)"
apt-get update -qq
apt-get -y full-upgrade
sed -i 's/^Prompt=.*/Prompt=normal/' /etc/update-manager/release-upgrades

cat <<EOF

Done. Next steps:
  1. Reboot (if a new kernel was installed).
  2. sudo do-release-upgrade                     # 26.04 -> 26.10
     Prompt "Remove obsolete packages?" (German: "Veraltete Pakete entfernen?")  ->  N
  3. After the reboot into 26.10:  sudo python3 $KIT/tools/mbp115-sources.py --apply   # re-enable third-party apt sources
                                   sudo bash $KIT/upgrade/3-setup-2610.sh
EOF
