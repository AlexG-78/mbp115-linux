#!/bin/bash
# mbp115-cleanup - clean up leftovers from kernel builds and old kernels.
#   bash tools/mbp115-cleanup.sh            list only
#   bash tools/mbp115-cleanup.sh --apply    delete (asks for sudo once)
# Deletes:
#   ~/kernel-build: source trees (src-*), build directories (build-*), source tarballs, logs,
#                   linux-libc-dev packages and .debs of kernels that are no longer installed
#   /lib/modules/<ver>  without a matching kernel in /boot (e.g. DKMS leftovers of removed kernels)
#   /usr/src/linux-headers-*  no longer owned by any installed package
# Keeps: .debs of the installed -mbp kernels (to reinstall without rebuilding), /root/mbp115-backup-*
set -uo pipefail
APPLY=no; [ "${1:-}" = --apply ] && APPLY=yes
KB="${KBUILD_DIR:-$HOME/kernel-build}"
[ "$APPLY" = yes ] && { sudo -v || exit 1; }
total=0
item() {  # $1 path, $2 reason, $3 sudo?
    [ -e "$1" ] || return 0
    local kb; kb=$(${3:+sudo} du -sk "$1" 2>/dev/null | cut -f1); total=$((total + ${kb:-0}))
    printf '  %8s  %s  (%s)\n' "$(numfmt --to=iec $(( ${kb:-0} * 1024 )))" "$1" "$2"
    if [ "$APPLY" = yes ]; then ${3:+sudo} rm -rf -- "$1"; fi
}

echo "Kernel build ($KB)"
if [ -d "$KB" ]; then
    for d in "$KB"/src-* "$KB"/build-* "$KB"/vanilla; do [ -d "$d" ] && item "$d" "sources/build"; done
    for f in "$KB"/*.tar.* "$KB"/*.dsc "$KB"/*.log "$KB"/*.buildinfo "$KB"/*.changes "$KB"/linux-libc-dev_*.deb; do
        item "$f" "build leftover"
    done
    for f in "$KB"/linux-image-*.deb "$KB"/linux-headers-*.deb; do
        [ -e "$f" ] || continue
        rel=$(basename "$f" | sed -E 's/^linux-(image|headers)-(.*)_[^_]+_[^_]+\.deb$/\2/')
        if [ -e "/boot/vmlinuz-$rel" ]; then
            printf '  %8s  %s  (kept: kernel %s installed)\n' "$(du -sh "$f" | cut -f1)" "$f" "$rel"
        else
            item "$f" "kernel $rel no longer installed"
        fi
    done
else
    echo "  (not present)"
fi

echo "Orphaned module directories (/lib/modules)"
for d in /lib/modules/*; do
    v=${d##*/}
    [ -e "/boot/vmlinuz-$v" ] || item "$d" "no kernel $v in /boot" sudo
done

echo "Orphaned headers (/usr/src)"
for d in /usr/src/linux-headers-* /usr/src/linux-hwe-*; do
    [ -e "$d" ] || continue
    dpkg -S "$d" >/dev/null 2>&1 || item "$d" "not owned by any package" sudo
done

echo
echo "Total: $(numfmt --to=iec $((total * 1024)))"
[ "$APPLY" = yes ] && echo "deleted." || echo "List only. To delete: bash $0 --apply"
