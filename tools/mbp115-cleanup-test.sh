#!/bin/bash
# Sandbox test for mbp115-cleanup.sh: fake /boot and build folder, stub sudo, dpkg-query and apt-get.
# Nothing on the real machine is read or changed.
#   bash tools/mbp115-cleanup-test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
R=$T/root KB=$T/kb; mkdir -p "$R/boot" "$R/lib/modules/9.9.0-2-generic" "$KB" "$T/bin"
touch "$R"/boot/vmlinuz-9.9.0-1-mbp "$R"/boot/vmlinuz-9.9.0-2-generic
mkdir -p "$KB"/src-9.9.0-1 "$KB"/build-9.9.0-1 "$KB"/src-9.9.0-2 "$R/lib/modules/8.8.0-5-generic"
touch "$KB"/linux_9.9.0.orig.tar.gz "$KB"/linux_9.9.0-1.1.dsc "$KB"/linux_9.9.0-2.3.dsc "$KB"/build-9.9.0-1-mbp.log \
      "$KB"/linux-image-9.9.0-1-mbp_9.9.0-1_amd64.deb "$KB"/linux-image-9.9.0-1-mbp_9.9.0-2_amd64.deb \
      "$KB"/linux-image-9.9.0-0-mbp_9.9.0-1_amd64.deb
printf '#!/bin/sh\n[ "$1" = -v ] && exit 0\nexec "$@"\n' > "$T/bin/sudo"
printf '#!/bin/sh\necho "$*" >> "%s/apt.log"\n' "$T" > "$T/bin/apt-get"
cat > "$T/bin/dpkg-query" <<'EOF'
#!/bin/sh
case "$*" in *Status-Abbrev*) printf '%s\n' "ii  linux-headers-8.8.0-5-generic 30000" "ii  linux-hwe-8.8-headers-8.8.0-5 80000" \
                                            "ii  linux-headers-9.9.0-2-generic 30000" "ii  linux-headers-generic 13" ;;
         *) exit 1 ;; esac    # no package records: the kernels came by hand
EOF
chmod +x "$T"/bin/*
export MBP115_ROOT=$R KBUILD_DIR=$KB PATH="$T/bin:$PATH"
fails=0 n=0
has() { n=$((n + 1)); if grep -qF -- "$2" <<<"$out"; then echo "ok   $1"; else echo "FAIL $1: no '$2'"; fails=$((fails + 1)); fi; }
gone() { n=$((n + 1)); if [ ! -e "$2" ]; then echo "ok   $1"; else echo "FAIL $1: $2 still there"; fails=$((fails + 1)); fi; }
there() { n=$((n + 1)); if [ -e "$2" ]; then echo "ok   $1"; else echo "FAIL $1: $2 is gone"; fails=$((fails + 1)); fi; }
out=$(bash "$here/mbp115-cleanup.sh" --keep 9.9.0-2)
has "old sources are listed"                "$KB/src-9.9.0-1  (sources/build)"
has "the target's sources are kept"         "$KB/src-9.9.0-2  (kept: for the build of 9.9.0-2)"
has "the shared upstream tarball is kept"   "linux_9.9.0.orig.tar.gz  (kept: for the build of 9.9.0-2)"
has "the target's .dsc is kept"             "linux_9.9.0-2.3.dsc  (kept"
has "an old .dsc is a leftover"             "linux_9.9.0-1.1.dsc  (build leftover)"
has "an older build of an installed kernel" "linux-image-9.9.0-1-mbp_9.9.0-1_amd64.deb  (older build"
has "its newest build is kept"              "linux-image-9.9.0-1-mbp_9.9.0-2_amd64.deb  (kept: kernel 9.9.0-1-mbp installed)"
has "a .deb of a removed kernel"            "linux-image-9.9.0-0-mbp_9.9.0-1_amd64.deb  (kernel 9.9.0-0-mbp no longer installed)"
has "headers of a removed kernel"           "linux-headers-8.8.0-5-generic  (no kernel 8.8.0-5"
has "their common package too"              "linux-hwe-8.8-headers-8.8.0-5  (no kernel 8.8.0-5"
n=$((n + 1)); if grep -qE 'linux-headers-(9\.9\.0-2-generic|generic) ' <<<"$out"; then echo "FAIL headers of an installed kernel listed"; fails=$((fails + 1)); else echo "ok   headers of installed kernels and the metapackage stay"; fi
has "orphaned modules are listed"           "lib/modules/8.8.0-5-generic  (no kernel"
bash "$here/mbp115-cleanup.sh" --apply --keep 9.9.0-2 >/dev/null
gone  "apply: old sources deleted"          "$KB/src-9.9.0-1"
there "apply: target's sources kept"        "$KB/src-9.9.0-2"
there "apply: upstream tarball kept"        "$KB/linux_9.9.0.orig.tar.gz"
gone  "apply: older build deleted"          "$KB/linux-image-9.9.0-1-mbp_9.9.0-1_amd64.deb"
there "apply: newest build kept"            "$KB/linux-image-9.9.0-1-mbp_9.9.0-2_amd64.deb"
out=$(cat "$T/apt.log" 2>/dev/null)
has "apply: headers purged with apt-get"    "purge -y -q linux-headers-8.8.0-5-generic linux-hwe-8.8-headers-8.8.0-5"
bash "$here/mbp115-cleanup.sh" --apply >/dev/null
gone  "after the build: every tree deleted" "$KB/src-9.9.0-2"
echo "$n checks, $fails failed"; exit $fails
