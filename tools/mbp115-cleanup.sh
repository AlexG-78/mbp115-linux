#!/bin/bash
# mbp115-cleanup - clean up leftovers from kernel builds and old kernels.
#   bash tools/mbp115-cleanup.sh                       list only
#   bash tools/mbp115-cleanup.sh --apply               delete (asks for sudo once)
#   bash tools/mbp115-cleanup.sh [--apply] --keep V    before building V: keep V's sources and build tree
# Deletes:
#   ~/kernel-build: source trees (src-*), build directories (build-*), source tarballs, logs,
#                   linux-libc-dev packages, .debs of kernels that are no longer installed and older
#                   builds of installed ones
#   header packages of kernels that are no longer installed (apt-get purge)
#   /lib/modules/<ver>  without a matching kernel in /boot (e.g. DKMS leftovers of removed kernels)
#   /usr/src/linux-headers-*  no longer owned by any installed package
# Keeps: the headers of every installed kernel (DKMS needs them), the .debs of the installed -mbp
#   kernels (to reinstall without rebuilding), /root/mbp115-backup-*, with --keep V everything V's build uses.
set -uo pipefail
R=${MBP115_ROOT:-}
APPLY=no KEEP=""
while [ $# -gt 0 ]; do
    case $1 in
        --apply) APPLY=yes ;;
        --keep) KEEP=${2:?--keep needs a version, e.g. 7.3.0-11}; shift ;;
        *) echo "usage: $0 [--apply] [--keep VERSION]" >&2; exit 2 ;;
    esac
    shift
done
KB="${KBUILD_DIR:-$HOME/kernel-build}"
[ "$APPLY" = yes ] && { sudo -v || exit 1; }
total=0
item() {  # $1 path, $2 reason, $3 sudo?
    [ -e "$1" ] || return 0
    local kb; kb=$(${3:+sudo} du -sk "$1" 2>/dev/null | cut -f1); total=$((total + ${kb:-0}))
    printf '  %8s  %s  (%s)\n' "$(numfmt --to=iec $(( ${kb:-0} * 1024 )))" "$1" "$2"
    if [ "$APPLY" = yes ]; then ${3:+sudo} rm -rf -- "$1"; fi
}
kept() { [ -e "$1" ] && printf '  %8s  %s  (kept: %s)\n' "$(du -sh "$1" | cut -f1)" "$1" "$2"; }
# what the build of $KEEP uses: its trees, its source package files, the shared upstream tarball
keeps() { [ -n "$KEEP" ] && case ${1##*/} in src-"$KEEP" | build-"$KEEP" | linux_"$KEEP".* | linux_"${KEEP%-*}".orig.tar.*) ;; *) false ;; esac; }

echo "Kernel build ($KB)"
if [ -d "$KB" ]; then
    for d in "$KB"/src-* "$KB"/build-* "$KB"/vanilla; do
        [ -d "$d" ] || continue
        if keeps "$d"; then kept "$d" "for the build of $KEEP"; else item "$d" "sources/build"; fi
    done
    for f in "$KB"/*.tar.* "$KB"/*.dsc "$KB"/*.diff.gz "$KB"/*.log "$KB"/*.buildinfo "$KB"/*.changes "$KB"/linux-libc-dev_*.deb; do
        [ -e "$f" ] || continue
        if keeps "$f"; then kept "$f" "for the build of $KEEP"; else item "$f" "build leftover"; fi
    done
    for f in "$KB"/linux-image-*.deb "$KB"/linux-headers-*.deb; do
        [ -e "$f" ] || continue
        b=$(basename "$f"); pkg=${b%%_*}; ver=${b#*_}; ver=${ver%%_*}
        rel=$(sed -E 's/^linux-(image|headers)-//' <<<"$pkg")
        if [ ! -e "$R/boot/vmlinuz-$rel" ]; then item "$f" "kernel $rel no longer installed"; continue; fi
        inst=$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null)
        # no package record (kernel put in /boot by hand): keep the newest build
        [ -n "$inst" ] || inst=$(ls "$KB/${pkg}"_*.deb | sed -E 's/^[^_]*_([^_]+)_.*/\1/' | sort -V | tail -1)
        if [ "$ver" = "$inst" ]; then kept "$f" "kernel $rel installed"
        else item "$f" "older build of $rel (installed: $inst)"; fi
    done
else
    echo "  (not present)"
fi

echo "Header packages of removed kernels"
old=()
while read -r st p sz; do
    [[ $st == ii* ]] || continue
    abi=$(sed -nE 's/^linux-(.*-)?headers-([0-9]+\.[0-9]+\.[0-9]+-[0-9]+).*/\2/p' <<<"$p")
    [ -n "$abi" ] || continue                                     # metapackages like linux-headers-generic
    compgen -G "$R/boot/vmlinuz-$abi-*" >/dev/null && continue     # a kernel of this ABI is installed
    printf '  %8s  %s  (no kernel %s in /boot)\n' "$(numfmt --to=iec $(( ${sz:-0} * 1024 )))" "$p" "$abi"
    total=$((total + ${sz:-0})); old+=("$p")
done < <(dpkg-query -W -f='${db:Status-Abbrev} ${Package} ${Installed-Size}\n' 'linux-headers-*' 'linux-*-headers-*' 2>/dev/null)
[ ${#old[@]} -gt 0 ] && [ "$APPLY" = yes ] && sudo apt-get purge -y -q "${old[@]}" >/dev/null

echo "Orphaned module directories (/lib/modules)"
for d in "$R"/lib/modules/*; do
    v=${d##*/}
    [ -e "$R/boot/vmlinuz-$v" ] || item "$d" "no kernel $v in /boot" sudo
done

echo "Orphaned headers (/usr/src)"
for d in "$R"/usr/src/linux-headers-* "$R"/usr/src/linux-hwe-*; do
    [ -e "$d" ] || continue
    dpkg -S "${d#"$R"}" >/dev/null 2>&1 || item "$d" "not owned by any package" sudo
done

echo
echo "Total: $(numfmt --to=iec $((total * 1024)))"
[ "$APPLY" = yes ] && echo "deleted." || echo "List only. To delete: bash $0 --apply${KEEP:+ --keep $KEEP}"
