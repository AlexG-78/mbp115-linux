#!/bin/bash
# Install or remove the PROCHOT watchdog.
#   sudo bash tools/prochot/install.sh                   mode resume: acts only after resume
#   sudo MODE=always bash tools/prochot/install.sh       also acts from boot on
#   sudo bash tools/prochot/install.sh remove
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo"; exit 1; }
CONF=/etc/mbp115/mbp115.conf
case ${1:-install} in
  install)
    MODE=${MODE:-resume}
    case $MODE in resume|always) ;; *) echo "MODE must be resume or always"; exit 2 ;; esac
    command -v rdmsr >/dev/null || apt-get install -y msr-tools
    install -Dm755 "$here/mbp115-prochot"          /usr/local/sbin/mbp115-prochot
    install -Dm644 "$here/mbp115-prochot.service"  /etc/systemd/system/mbp115-prochot.service
    install -Dm755 "$here/60-mbp115-prochot"       /usr/lib/systemd/system-sleep/60-mbp115-prochot
    echo msr > /etc/modules-load.d/mbp115-msr.conf
    modprobe msr
    mkdir -p /etc/mbp115; touch "$CONF"
    if grep -q '^PROCHOT_MODE=' "$CONF"; then
        sed -i "s/^PROCHOT_MODE=.*/PROCHOT_MODE=$MODE/" "$CONF"
    else
        cat >> "$CONF" <<CFG
# PROCHOT watchdog (mbp115-prochot): resume = only after resume, always = from boot, off = disabled
PROCHOT_MODE=$MODE
# Power limits in W while the SMC throttle is ignored; temperature limits in °C
PL1_W=47
PL2_W=58
HOT_CPU=120
HOT_BAT=55
CFG
    fi
    systemctl daemon-reload
    if [ "$MODE" = always ]; then
        systemctl enable mbp115-prochot.service
    else
        systemctl disable mbp115-prochot.service 2>/dev/null || true
    fi
    # throttle already stuck, or mode always: start the watchdog now
    if [ "$MODE" = always ] || [ "$(rdmsr -p0 -f 2:2 0x1b1)" = 1 ]; then
        systemctl restart mbp115-prochot.service; sleep 8
    fi
    /usr/local/sbin/mbp115-prochot status
    ;;
  remove)
    systemctl disable --now mbp115-prochot.service 2>/dev/null || true
    rm -f /usr/local/sbin/mbp115-prochot /etc/systemd/system/mbp115-prochot.service \
          /usr/lib/systemd/system-sleep/60-mbp115-prochot /etc/modules-load.d/mbp115-msr.conf
    # "# Leistungsgrenzen in W" is the German comment written by earlier versions of this script
    [ -f "$CONF" ] && sed -i '/mbp115-prochot/d;/^PROCHOT_MODE=/d;/^# Power limits in W/d;/^# Leistungsgrenzen in W/d;/^PL1_W=/d;/^PL2_W=/d;/^HOT_CPU=/d;/^HOT_BAT=/d' "$CONF"
    systemctl daemon-reload
    echo "removed"
    ;;
  *) echo "Usage: $0 [install|remove]"; exit 2 ;;
esac
