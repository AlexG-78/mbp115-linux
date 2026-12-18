#!/bin/bash
# MacBookPro11,5 kernel for Ubuntu (and Ubuntu-based distros such as Mint/Pop!_OS):
# the EXACT Ubuntu kernel you run (same source package + config), plus
#   0001 drm/amdgpu: reset SI ASIC on MacBookPros with VRAM at 0   -> S3/hibernate with amdgpu
#   0002 drm/amdgpu: make Mac FB workaround generic                 -> cursor fix (in 7.3 final,
#                                                                       missing in Ubuntu 7.3.0-9 = rc6)
#   0003 x86/mtrr: expedite cache init if MTRRs change on resume   -> S3 wake ~5 s instead of 15-23 s
#   0004 vga_switcheroo: wait for GPU after power-up               -> Radeon can be powered on again
#   0005 applesmc: battery charge limit through SMC key BCLM       -> GNOME's battery health option works
#   0006 ACPI: SBS: ignore an impossible remaining capacity        -> no false battery percentage
#   + CONFIG_INTEL_IOMMU_DEFAULT_ON disabled (Ubuntu enables it; it blacks out the panel under amdgpu)
#   + CONFIG_DPM_WATCHDOG, 60 s: a driver stuck in sleep or wake-up panics (and the Mac restarts, see
#     guard/61-mbp115-panic.conf) instead of hanging for good; a warning with the stack after 20 s
# Patches that are already in the Ubuntu source are skipped automatically, so the script keeps
# working while Ubuntu picks the fixes up through stable updates.
#
# Based on kernel/build-kernel-ubuntu.sh from https://github.com/mkucharek/mbp-2015-linux (MIT).
#
#   bash build-kernel-mbp115.sh prepare        # download source + apply patches (no sudo)
#   bash build-kernel-mbp115.sh build          # prepare + build .debs, ~1-1.5 h on the MBP
#   sudo bash build-kernel-mbp115.sh install   # install image + headers (becomes the GRUB default)
#   sudo bash build-kernel-mbp115.sh remove    # purge all -mbp kernels (boot a -generic one first)
#   KVER=7.3.0-12 bash build-kernel-mbp115.sh build   # target another installed -generic kernel
set -euo pipefail
export LC_ALL=C
HERE=$(cd "$(dirname "$0")" && pwd)
PATCHDIR=${PATCHDIR:-$HERE/../patches}
SUFFIX=mbp
USER_HOME=$(getent passwd "${SUDO_USER:-${USER:-$(id -un)}}" | cut -d: -f6)
WORK="${KBUILD_DIR:-$USER_HOME/kernel-build}"
ARCHIVE=https://archive.ubuntu.com/ubuntu/pool/main/l
CMD=${1:-}

# Newest installed stock kernel, e.g. 7.3.0-9
KVER=${KVER:-$(ls /boot/vmlinuz-*-generic | sed 's|/boot/vmlinuz-||; s|-generic$||' | sort -V | tail -1)}
KREL="$KVER-$SUFFIX"                 # 7.3.0-9-mbp
SRCDIR="$WORK/src-$KVER"
OBJDIR="$WORK/build-$KVER"

apply_patches() {
    # .mbp115-applied lists one line per patch: "applied <name>" or "upstream <name>".
    # New patches added to $PATCHDIR later are applied on the next run.
    local p n m=.mbp115-applied
    if [ -f "$m" ] && ! grep -qE '^(applied|upstream) ' "$m"; then
        echo "    old-format $m in $SRCDIR - start fresh: rm -rf '$SRCDIR' '$OBJDIR'"; exit 1
    fi
    touch "$m"
    for p in "$PATCHDIR"/*.patch; do
        n=$(basename "$p"); sum=$(sha256sum "$p" | cut -d' ' -f1)
        if grep -q "^sum $n " "$m" && ! grep -qx "sum $n $sum" "$m"; then
            echo "    $n changed since it was applied here - start fresh: rm -rf '$SRCDIR' '$OBJDIR'"; exit 1
        fi
        grep -q "^sum $n " "$m" || echo "sum $n $sum" >> "$m"
        if grep -qE "^(applied|upstream) $n\$" "$m"; then
            echo "    $n: done in an earlier run"
        elif patch -p1 -R --dry-run -s -f < "$p" >/dev/null 2>&1; then
            echo "    $n: already in source, skipped"; echo "upstream $n" >> "$m"
        elif patch -p1 --dry-run -s -f < "$p" >/dev/null 2>&1; then
            patch -p1 -s < "$p"; echo "applied $n" >> "$m"
            echo "    $n: applied"
        else
            echo "    $n: does NOT apply to $KVER (partly merged upstream?). Remove it from $PATCHDIR or refresh it."
            exit 1
        fi
    done
    if ! grep -q '^applied ' "$m"; then
        echo "=== Nothing to apply: all fixes are already in $KVER. Use the stock kernel, no build needed."
        exit 0
    fi
}

prepare() {
    command -v dpkg-source >/dev/null || { echo "dpkg-dev missing: run 'build' (installs tools) or: sudo apt install dpkg-dev"; exit 1; }
    mkdir -p "$WORK"; cd "$WORK"
    local pkgver src dsc
    pkgver=$(dpkg-query -W -f='${Version}' "linux-image-$KVER-generic")
    # awk reads to the end: with "exit", gawk (one of the tools build() installs) leaves at the match, apt-cache
    # can die of SIGPIPE in the rest of the record, and set -e ends the build without a word
    src=$(apt-cache show "linux-headers-$KVER-generic=$pkgver" | awk '/^Source:/ && !n++ {print $2}')
    dsc="${src}_${pkgver}.dsc"
    echo "=== Kernel $KVER-generic: source package $src $pkgver"
    if [ ! -d "$SRCDIR" ]; then
        [ -s "$dsc" ] || curl -sfO "$ARCHIVE/$src/$dsc"
        # download every file listed in the .dsc and verify its SHA256
        awk '/^Checksums-Sha256:/{on=1; next} /^[A-Z]/{on=0} on && NF==3 {print $1, $3}' "$dsc" |
        while read -r sum file; do
            [ -s "$file" ] || { echo "downloading $file"; curl -sfO "$ARCHIVE/$src/$file"; }
            echo "$sum  $file" | sha256sum -c --quiet 2>/dev/null || {   # a dropped connection leaves part of the file
                echo "downloading $file again"; rm -f "$file"; curl -sfO "$ARCHIVE/$src/$file"
                echo "$sum  $file" | sha256sum -c --quiet || { echo "checksum FAILED: $file"; exit 1; }; }
        done
        echo "=== Unpacking to $SRCDIR"
        dpkg-source --no-check -x "$dsc" "$SRCDIR" >/dev/null
    fi
    cd "$SRCDIR"
    echo "=== Patches from $PATCHDIR"
    apply_patches
}

progress() {   # $1 make's pid, $2 its log, $3 full (yes|no): a bar on the terminal, a line per 5 min in the log
    local n total pct e est=${MBP115_ESTIMATE_MIN:-75} t0=$SECONDS bar line last=-5 tty=no
    local state=${XDG_STATE_HOME:-$USER_HOME/.local/state}/mbp115/kernel-build
    total=$(cat "$WORK/.mbp115-objects" 2>/dev/null || true); [[ $total =~ ^[1-9][0-9]*$ ]] || total=""
    { : > /dev/tty; } 2>/dev/null && tty=yes
    while kill -0 "$1" 2>/dev/null; do
        n=$(grep -c '^  CC' "$2" 2>/dev/null || true); e=$(( (SECONDS - t0) / 60 ))
        pct=""
        if [ "$3" = yes ]; then   # by files when the last full build counted them, else by time
            if [ -n "$total" ]; then pct=$(( n * 100 / total )); else pct=$(( e * 100 / est )); fi
            [ "$pct" -gt 99 ] && pct=99
        fi
        if [ -n "$pct" ]; then
            printf -v bar '%*s' $((pct * 30 / 100)) ''; bar=${bar// /#}; printf -v bar '%-30s' "$bar"
            line=$(printf '[%s] %3d %%  %6d files  %d min' "${bar// /.}" "$pct" "$n" "$e")
            [ -w "$state" ] && { sed -i '/^progress=/d' "$state"; echo "progress=$pct" >> "$state"; }
        else line=$(printf '%6d files compiled  %d min' "$n" "$e"); fi
        [ $tty = yes ] && printf '\r  %s ' "$line" > /dev/tty
        [ $((e - last)) -ge 5 ] && { [ $tty = yes ] || echo "  $line"; last=$e; }
        sleep 5
    done
    [ $tty = yes ] && printf '\n' > /dev/tty
    return 0
}

build() {
    [ "$(id -u)" -ne 0 ] || { echo "Run 'build' as your normal user, not with sudo"; exit 1; }
    local missing=()
    for p in build-essential bc bison flex libssl-dev libelf-dev libdw-dev gawk zstd cpio kmod rsync fakeroot dpkg-dev debhelper python3; do
        dpkg -s "$p" >/dev/null 2>&1 || missing+=("$p")
    done
    if [ ${#missing[@]} -gt 0 ]; then
        echo "=== Installing build tools: ${missing[*]}"
        sudo apt-get install -y --no-install-recommends "${missing[@]}"
    fi
    prepare

    echo "=== Config: Ubuntu's /boot/config-$KVER-generic, minus Rust/debug info, IOMMU default off, driver timeout for sleep"
    mkdir -p "$OBJDIR"
    cp "/boot/config-$KVER-generic" "$OBJDIR/.config"
    scripts/config --file "$OBJDIR/.config" \
        --disable RUST \
        --disable DEBUG_INFO_DWARF5 --disable DEBUG_INFO_DWARF4 \
        --disable DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT --enable DEBUG_INFO_NONE \
        --disable DEBUG_INFO_BTF --disable DEBUG_INFO_BTF_MODULES \
        --disable INTEL_IOMMU_DEFAULT_ON \
        --enable DPM_WATCHDOG --set-val DPM_WATCHDOG_TIMEOUT 60 --set-val DPM_WATCHDOG_WARNING_TIMEOUT 20 \
        --set-str SYSTEM_TRUSTED_KEYS "" --set-str SYSTEM_REVOCATION_KEYS "" \
        --set-str LOCALVERSION ""
    # KERNELVERSION + LOCALVERSION give Ubuntu-style naming: 7.3.0-9-mbp
    local mk=(make O="$OBJDIR" KERNELVERSION="${KVER%-*}" LOCALVERSION="-${KVER##*-}-$SUFFIX")
    "${mk[@]}" olddefconfig >/dev/null
    local rel; rel=$("${mk[@]}" -s kernelrelease)
    [ "$rel" = "$KREL" ] || { echo "Unexpected kernel release '$rel' (wanted $KREL)"; exit 1; }
    grep -q '^CONFIG_DEBUG_INFO_NONE=y' "$OBJDIR/.config" && ! grep -q '^CONFIG_RUST=y' "$OBJDIR/.config" \
        && grep -q '^# CONFIG_INTEL_IOMMU_DEFAULT_ON is not set' "$OBJDIR/.config" \
        || { echo "Config adjustments did not stick"; exit 1; }
    for o in DRM_AMDGPU_SI DRM_AMD_DC_SI; do grep -q "^CONFIG_$o=y" "$OBJDIR/.config" || echo "WARNING: CONFIG_$o is not =y"; done
    # a warning, not an error: the kernel is fine without it, only the net under a stuck driver is missing
    grep -q '^CONFIG_DPM_WATCHDOG_TIMEOUT=60' "$OBJDIR/.config" || echo "WARNING: no driver timeout for sleep and wake-up (CONFIG_DPM_WATCHDOG)"

    echo "=== Building $KREL with $(nproc) jobs (~1-1.5 h). Log: $WORK/build-$KREL.log"
    local t0=$SECONDS full=no mpid
    [ -e "$OBJDIR/vmlinux" ] || full=yes      # else only what changed is compiled: no total to show
    nice -n 10 "${mk[@]}" -j"$(nproc)" bindeb-pkg > "$WORK/build-$KREL.log" 2>&1 & mpid=$!
    progress "$mpid" "$WORK/build-$KREL.log" "$full"
    wait "$mpid" || { tail -30 "$WORK/build-$KREL.log"; echo "=== BUILD FAILED, see log"; exit 1; }
    # the files a full build compiles: the 100 % of the next one
    [ $full = yes ] && { grep -c '^  CC' "$WORK/build-$KREL.log" > "$WORK/.mbp115-objects" || true; }
    echo "=== Built in $(( (SECONDS-t0)/60 )) min:"
    ls -1 "$WORK"/linux-image-"$KREL"_*.deb "$WORK"/linux-headers-"$KREL"_*.deb
    echo "Next: sudo bash $0 install"
}

install_kernel() {
    [ "$(id -u)" -eq 0 ] || { echo "Run with sudo"; exit 1; }
    local img hdr
    img=$(ls -t "$WORK"/linux-image-"$KREL"_*.deb 2>/dev/null | head -1 || true)
    hdr=$(ls -t "$WORK"/linux-headers-"$KREL"_*.deb 2>/dev/null | head -1 || true)
    [ -n "$img" ] && [ -n "$hdr" ] || { echo "No packages for $KREL in $WORK; run build first"; exit 1; }
    # Only image + headers: never install the linux-libc-dev package the build also produces
    echo "=== Installing $(basename "$img") + $(basename "$hdr")"
    dpkg -i "$img" "$hdr"
    # record which patches this kernel carries (mbp115-gpu checks for 0004 before powering the Radeon back on)
    mkdir -p /etc/mbp115
    sed -n 's/^applied //p' "$SRCDIR/.mbp115-applied" 2>/dev/null > "/etc/mbp115/patches-$KREL"
    # fingerprint of the patch set this kernel was built from (setup.sh rebuilds when patches/ changes)
    cat "$PATCHDIR"/*.patch | sha256sum | cut -c1-16 > "/etc/mbp115/patchset-$KREL"
    echo "    patches in $KREL: $(tr '\n' ' ' < "/etc/mbp115/patches-$KREL")"
    echo "=== Checks"
    dkms status 2>/dev/null | grep "$KREL" || echo "NOTE: no DKMS module built for $KREL (facetimehd camera?)"
    # information only (Ubuntu 26.10 ships none, the stock kernel neither); grep -c exits 1 on 0, fatal under pipefail
    echo "GPU drivers in initramfs: $(lsinitramfs "/boot/initrd.img-$KREL" | grep -cE '/(amdgpu|radeon|i915)\.ko' || true)"
    if [ -x /usr/local/sbin/mbp115-set-default ]; then
        /usr/local/sbin/mbp115-set-default "$KREL"      # pin: newer stock kernels must not take over
    else
        echo "GRUB default: $(grep -m1 -oE "vmlinuz-[^ ]+" /boot/grub/grub.cfg)"
    fi
    echo "=== Done. Reboot, check 'uname -r' = $KREL, then test: systemctl suspend"
    echo "    Problems? Pick the -generic kernel in GRUB (Advanced options), then: sudo bash $0 remove"
}

remove_kernel() {
    [ "$(id -u)" -eq 0 ] || { echo "Run with sudo"; exit 1; }
    case "$(uname -r)" in *-"$SUFFIX") echo "Running a patched kernel now; boot the -generic one first"; exit 1;; esac
    local pkgs; pkgs=$(dpkg-query -W -f='${Package}\n' "linux-image-*-$SUFFIX" "linux-headers-*-$SUFFIX" 2>/dev/null || true)
    [ -n "$pkgs" ] || { echo "No patched kernels installed"; exit 0; }
    echo "=== Removing: $pkgs"
    # shellcheck disable=SC2086
    dpkg --purge $pkgs
    echo "=== Done (build files stay in $WORK; delete them to free space)"
}

case "$CMD" in
    prepare) prepare ;;
    build)
        # the whole build: no suspend or hibernate, the lid does nothing, no screen lock or log-out
        if [ -z "${MBP115_AWAKE:-}" ]; then
            export MBP115_AWAKE=1 KVER
            inh=()
            systemd-inhibit --what=sleep:idle:handle-lid-switch --mode=block true 2>/dev/null \
                && inh+=(systemd-inhibit --what=sleep:idle:handle-lid-switch --who="mbp115 kernel build" --why="Building kernel $KREL" --mode=block)
            gnome-session-inhibit --inhibit=idle true 2>/dev/null \
                && inh+=(gnome-session-inhibit --app-id=io.github.alexg78.mbp115.Setup --reason="Building kernel $KREL" --inhibit=logout:idle:suspend)
            [ ${#inh[@]} -gt 0 ] && exec "${inh[@]}" bash "$0" build
        fi
        build ;;
    install) install_kernel ;;
    remove)  remove_kernel ;;
    *) sed -n '2,20p' "$0"; exit 1 ;;
esac
