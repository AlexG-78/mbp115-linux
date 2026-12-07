#!/bin/bash
# model.sh - which computer this is, and which of the kit's paths fits it. setup.sh and desktop.sh source it first
# and take their steps from it, so a Mac gets only what was made for it.
#   bash tools/model.sh        print model, path, title, steps and Ubuntu releases
# Paths:
#   mbp115  MacBookPro11,5 (Retina 15", Mid 2015): every step of setup.sh, tested
#   mba6    MacBookAir6,1 / 6,2 (11" and 13", Mid 2013 and Early 2014): the look, the FaceTime camera, video decoding,
#           the battery charge limit, the SD card reader's sleep hook and the trackpad parts. None of the 11,5's other
#           system fixes: its sleep hooks write to the 11,5's embedded controller and USB ports, the kernel, igpu and dgpu-off are for its Radeon, prochot's power limits are for
#           a 47 W CPU, mbp115-check tests the 11,5. Tested on a MacBookAir6,2 with Ubuntu 26.04.
#   other   every other computer: the look only (desktop.sh)
# MBP115_MODEL=<DMI product name> pretends to be that model (tests).

model_id() { printf '%s\n' "${MBP115_MODEL:-$(cat /sys/class/dmi/id/product_name 2>/dev/null)}"; }

model_profile() {
    case $(model_id) in
        MacBookPro11,5) echo mbp115 ;;
        MacBookAir6,1|MacBookAir6,2) echo mba6 ;;
        *) echo other ;;
    esac
}

model_title() {   # model_title [profile]
    case ${1:-$(model_profile)}:$(model_id) in
        mbp115:*) echo "MacBook Pro (Retina, 15-inch, Mid 2015)" ;;
        mba6:MacBookAir6,1) echo "MacBook Air (11-inch, Mid 2013 / Early 2014)" ;;
        mba6:*) echo "MacBook Air (13-inch, Mid 2013 / Early 2014)" ;;
        *) model_id ;;
    esac
}

# the steps of a path, in setup.sh's run order (first what needs you, then what runs alone, then after the reboot);
# other: desktop.sh's steps
model_steps() {
    case ${1:-$(model_profile)} in
        mbp115) echo "base touchpad panel keys theme login spotlight mail mbpfan prochot igpu kernel dgpu-off lookfeel check" ;;
        mba6) echo "camera video charge wake touchpad desktop keys theme login spotlight mail" ;;
        *) echo "theme desktop keys mail spotlight login" ;;
    esac
}

model_ubuntu() {   # the Ubuntu releases a path is made for
    case ${1:-$(model_profile)} in
        mbp115) echo "26.10" ;;
        *) echo "26.04 26.10" ;;
    esac
}

# --- what is attached ----------------------------------------------------------------------------------------------
apple_keyboards() {   # vendor:product of every Apple keyboard attached (USB 05ac, Bluetooth 004c), as keyd names them
    awk '/^I:/ { v = p = ""; for (i = 2; i <= NF; i++) { if ($i ~ /^Vendor=/) v = substr($i, 8); if ($i ~ /^Product=/) p = substr($i, 9) } }
         /^N:/ { kb = /[Kk]eyboard/ }
         /^H:/ && /[= ]kbd( |$)/ && kb && (v == "05ac" || v == "004c") { print v ":" p }' /proc/bus/input/devices 2>/dev/null | sort -u
}
save_ids() {   # save_ids <file>: the keyboards keyd changes, the ones saved before and the ones attached now
    local now; now=$({ cat "$1" 2>/dev/null; apple_keyboards; } | grep -xE '[0-9a-f]{4}:[0-9a-f]{4}' | sort -u)
    [ -n "$now" ] && mkdir -p "${1%/*}" && printf '%s\n' "$now" > "$1"
}
# Not a pipe: grep -q stops at the first match, udevadm then dies of SIGPIPE and pipefail turns that into "no touchpad"
# (seen on a MacBookAir6,2: the database is ~290 KB and the touchpad comes long before its end).
has_touchpad() { grep -qx 'E: ID_INPUT_TOUCHPAD=1' < <(udevadm info --export-db 2>/dev/null); }
has_facetime() { [ -n "$(lspci -n -d 14e4:1570 2>/dev/null)" ]; }   # the FaceTime HD camera (Broadcom 1570, PCIe)

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    p=$(model_profile)
    printf 'model\t%s\npath\t%s\ntitle\t%s\nsteps\t%s\nubuntu\t%s\n' "$(model_id)" "$p" "$(model_title "$p")" "$(model_steps "$p")" "$(model_ubuntu "$p")"
fi
