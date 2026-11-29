#!/bin/bash
# Build and deploy mbpfan for Linux >= 7.3 (new applesmc hwmon interface).
#   sudo bash tools/mbpfan-hwmon/install.sh          build, install, start
#   sudo bash tools/mbpfan-hwmon/install.sh remove   back to the Ubuntu mbpfan (it finds no fans on Linux >= 7.3)
# Builds mbpfan 2.4.0 + patch to /usr/local/sbin/mbpfan; a systemd drop-in starts this build.
# The Ubuntu mbpfan package stays installed (its unit + /etc/mbpfan.conf are still used).
# 64-mbp115-fans (system-sleep hook, also the unit's ExecStopPost): the SMC controls the fans while the Mac
# sleeps and whenever mbpfan is not running.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo"; exit 1; }
SUM=/usr/local/share/mbp115/mbpfan-patch.sha256     # lets setup.sh notice a newer patch
HOOK=/usr/lib/systemd/system-sleep/64-mbp115-fans
case ${1:-install} in
  install) ;;
  remove)
    rm -f /etc/systemd/system/mbpfan.service.d/mbp115.conf /usr/local/sbin/mbpfan /etc/modules-load.d/mbpfan.conf "$SUM" "$HOOK"
    systemctl daemon-reload; systemctl restart mbpfan 2>/dev/null || true
    echo "Patched mbpfan removed; the Ubuntu mbpfan service runs again."; exit 0 ;;
  *) echo "Usage: $0 [install|remove]"; exit 2 ;;
esac

echo "== Build tools"
apt-get install -y --no-install-recommends git build-essential mbpfan >/dev/null

echo "== Build mbpfan 2.4.0 + patch"
W=$(mktemp -d)
# v2.4.0, pinned by commit (it is built and run as root)
git init -q "$W/mbpfan" && git -C "$W/mbpfan" fetch -q --depth 1 https://github.com/linux-on-mac/mbpfan.git a9c324db67470a222b20d8ddaa9b4e1e488e9771 \
    && git -C "$W/mbpfan" checkout -q FETCH_HEAD
patch -d "$W/mbpfan" -p1 -s < "$HERE/mbpfan-hwmon-abi.patch"
make -s -C "$W/mbpfan" > "$W/make.log" 2>&1 || { tail -20 "$W/make.log"; exit 1; }
install -Dm755 "$W/mbpfan/bin/mbpfan" /usr/local/sbin/mbpfan
install -d "${SUM%/*}"; sha256sum "$HERE/mbpfan-hwmon-abi.patch" | cut -d' ' -f1 > "$SUM"
rm -rf "$W"

echo "== systemd: start the patched build, after the sensor modules"
printf 'coretemp\napplesmc\n' > /etc/modules-load.d/mbpfan.conf
modprobe coretemp; modprobe applesmc
install -Dm755 "$HERE/64-mbp115-fans" "$HOOK"
install -d /etc/systemd/system/mbpfan.service.d
cat > /etc/systemd/system/mbpfan.service.d/mbp115.conf <<'UNIT'
[Unit]
After=systemd-modules-load.service
[Service]
ExecStart=
ExecStart=/usr/local/sbin/mbpfan -f
Restart=on-failure
RestartSec=5
# fans back to the SMC whenever mbpfan ends, also after a crash or a kill
ExecStopPost=/usr/lib/systemd/system-sleep/64-mbp115-fans auto
UNIT
systemctl daemon-reload
systemctl reset-failed mbpfan 2>/dev/null || true
systemctl enable --now mbpfan
systemctl restart mbpfan
sleep 4

echo "== Result"
systemctl is-active mbpfan || { journalctl -u mbpfan -b --no-pager | tail -5; exit 1; }
for h in /sys/devices/platform/applesmc.768/hwmon/hwmon*; do
    for f in "$h"/fan*_input; do
        n=${f##*/fan}; n=${n%_input}
        echo "  Fan $n: $(cat "$f") RPM, target $(cat "$h/fan${n}_target" 2>/dev/null), mode $(cat "$h/pwm${n}_enable" 2>/dev/null) (1 = mbpfan, 2 = SMC)"
    done
done
