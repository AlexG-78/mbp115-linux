#!/bin/bash
# Install or remove mbp115-kernel and its watcher (systemd user timer, enabled for every user).
#   sudo bash tools/kernel/install.sh          install
#   sudo bash tools/kernel/install.sh remove   remove
# Installs:
#   /usr/local/bin/mbp115-kernel                         status / check / build / skip / watch
#   /etc/systemd/user/mbp115-kernel-watch.{service,timer}  notification after login and once a day
#   /usr/local/share/mbp115/{ubuntu,patches,tools}/      copy of the build script, patches and cleanup,
#                                                          so builds keep working if the repo is moved
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
kit=$(cd "$here/../.." && pwd)
SH=/usr/local/share/mbp115
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo"; exit 1; }
for_users() {   # run "systemctl --user <args>" in every logged-in user session
    local d u
    for d in /run/user/[0-9]*; do
        [ -d "$d" ] && [ "${d##*/}" -ge 1000 ] || continue
        u=$(id -nu "${d##*/}" 2>/dev/null) || continue
        systemctl --user --machine="$u@.host" "$@" >/dev/null 2>&1 || true
    done
}
case ${1:-install} in
  install)
    install -Dm755 "$here/mbp115-kernel"                 /usr/local/bin/mbp115-kernel
    install -Dm644 "$here/mbp115-kernel-watch.service"   /etc/systemd/user/mbp115-kernel-watch.service
    install -Dm644 "$here/mbp115-kernel-watch.timer"     /etc/systemd/user/mbp115-kernel-watch.timer
    install -Dm755 "$kit/ubuntu/build-kernel-mbp115.sh"  "$SH/ubuntu/build-kernel-mbp115.sh"
    install -Dm755 "$kit/tools/mbp115-cleanup.sh"        "$SH/tools/mbp115-cleanup.sh"
    mkdir -p "$SH/patches"; rm -f "$SH"/patches/*.patch
    install -m644 "$kit"/patches/*.patch "$SH/patches/"
    systemctl --global enable mbp115-kernel-watch.timer >/dev/null
    for_users daemon-reload; for_users start mbp115-kernel-watch.timer
    echo "mbp115-kernel installed: notifies after login and once a day, builds only when you say so"
    ;;
  remove)
    for_users stop mbp115-kernel-watch.timer
    systemctl --global disable mbp115-kernel-watch.timer >/dev/null 2>&1 || true
    rm -f /usr/local/bin/mbp115-kernel /etc/systemd/user/mbp115-kernel-watch.service /etc/systemd/user/mbp115-kernel-watch.timer
    rm -rf "$SH/ubuntu" "$SH/patches" "$SH/tools"
    for_users daemon-reload
    echo "removed"
    ;;
  *) echo "Usage: $0 [install|remove]"; exit 2 ;;
esac
