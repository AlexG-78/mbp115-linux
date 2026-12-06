#!/bin/bash
# Which boot logo install.sh takes (install.sh logo), and the white PNG logo.js draws from a shell theme's logo.
# Sample themes and a stand-in root for the installed logos in a temp dir, nothing on the system changes.
#   bash tools/login/test/logo-test.sh
set -uo pipefail
K=$(cd "$(dirname "$0")/.." && pwd); I=$K/install.sh
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0 bad=0
t() { n=$((n+1)); if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; bad=$((bad+1)); fi; }

# a theme with a logo (a disc off-centre on a 48 px canvas, drawn in black), one without, one whose file is no picture
for d in logo plain broken full; do mkdir -p "$T/$d/gnome-shell/assets"; : > "$T/$d/gnome-shell/gnome-shell.css"; done
svg=$T/logo/gnome-shell/assets/activities.svg
printf '<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48"><circle cx="20" cy="26" r="12" fill="#000"/></svg>\n' > "$svg"
echo "not a picture" > "$T/broken/gnome-shell/assets/activities.svg"
printf '<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48"><rect width="48" height="48" fill="#06c"/></svg>\n' > "$T/full/gnome-shell/assets/activities.svg"
css() { echo "$T/$1/gnome-shell/gnome-shell.css"; }
W=$T/root/usr/share/plymouth/themes/mbp115/watermark.png; M=$T/root/usr/share/plymouth/themes/mac/boot.png
mkdir -p "${W%/*}" "${M%/*}"
# logo <theme> [install.sh arguments]: the choice with that shell theme and the logos below $T/root
logo() { local th=$1; shift; MBP115_ROOT=$T/root MBP115_SHELL_CSS=$(css "$th") bash "$I" logo "$@"; }

t "nothing installed, the theme has a logo: the theme's" "$(logo logo)" "theme $svg"
t "nothing installed, the theme has none: the kit's" "$(logo plain)" "kit $K/logo.png"
t "the theme's file is no picture: the kit's" "$(logo broken)" "kit $K/logo.png"
t "no shell theme: the kit's" "$(MBP115_ROOT=$T/root MBP115_SHELL_CSS=/dev/null bash "$I" logo)" "kit $K/logo.png"
cp "$K/logo.png" "$W"
t "the kit's logo installed, the theme has one: the theme's" "$(logo logo)" "theme $svg"
t "the kit's logo installed, the theme has none: the kit's" "$(logo plain)" "kit $K/logo.png"
printf 'own' > "$W"
t "a logo of your own installed: kept, whatever the theme has" "$(logo logo)" "kept $W"
t "--logo FILE wins over the installed one" "$(logo logo --logo "$K/logo.png")" "file $K/logo.png"
t "--logo theme takes the theme's again" "$(logo logo --logo theme)" "theme $svg"
t "--logo theme without a logo in the theme" "$(logo plain --logo theme)" "none"
rm "$W"; printf 'mac' > "$M"
t "a hand-installed mac theme's logo comes before the shell theme's" "$(logo logo)" "file $M"
mkdir -p "$T/sp ace/gnome-shell/assets"; : > "$T/sp ace/gnome-shell/gnome-shell.css"; cp "$svg" "$T/sp ace/gnome-shell/assets/"; rm "$M"
t "a theme folder with a space" "$(logo "sp ace")" "theme $T/sp ace/gnome-shell/assets/activities.svg"

# the drawing: size, colour and shape of the PNG
info() {   # info <png>: width x height, how many visible pixels are not white, and the alpha at the centre and at a corner
    gjs -c "const {GdkPixbuf} = imports.gi; const p = GdkPixbuf.Pixbuf.new_from_file(ARGV[0]);
        const px = p.get_pixels(), rs = p.get_rowstride(), w = p.get_width(), h = p.get_height(); let off = 0;
        for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) { const i = y * rs + x * 4;
            if (px[i + 3] > 0 && (px[i] !== 255 || px[i + 1] !== 255 || px[i + 2] !== 255)) off++; }
        print(w + 'x' + h, off, px[(h >> 1) * rs + (w >> 1) * 4 + 3], px[3]);" "$1"
}
gjs -m "$K/logo.js" "$svg" "$T/disc.png" 100; rc=$?
t "a black disc with a margin: 100 px, cut to the shape, white, corners clear" "$rc $(info "$T/disc.png")" "0 100x100 0 255 0"
gjs -m "$K/logo.js" "$svg" "$T/disc64.png" 64; t "another height" "$? $(info "$T/disc64.png" | cut -d' ' -f1)" "0 64x64"
printf '<svg xmlns="http://www.w3.org/2000/svg" width="300" height="50"><rect x="10" y="10" width="280" height="30" fill="#f00"/></svg>\n' > "$T/wide.svg"
gjs -m "$K/logo.js" "$T/wide.svg" "$T/wide.png" 100; t "a wide logo: 150 px wide, not 100 px high" "$? $(info "$T/wide.png" | cut -d' ' -f1)" "0 150x16"
gjs -m "$K/logo.js" "$T/full/gnome-shell/assets/activities.svg" "$T/full.png" 100 2>/dev/null
t "a picture that fills its canvas: refused, nothing written" "$? $([ -e "$T/full.png" ] && echo written)" "1 "
gjs -m "$K/logo.js" "$T/broken/gnome-shell/assets/activities.svg" "$T/broken.png" 100 2>/dev/null; t "no picture: refused" $? 1
gjs -m "$K/logo.js" "$svg" "$T/huge.png" 5000 2>/dev/null; t "an odd height: refused" $? 1
gjs -m "$K/logo.js" --check "$svg"; t "check: a picture" $? 0
gjs -m "$K/logo.js" --check "$T/broken/gnome-shell/assets/activities.svg"; t "check: no picture" $? 1
gjs -m "$K/logo.js" --check "$T/missing.svg" 2>/dev/null; t "check: no file" $? 1

echo; [ $bad -eq 0 ] && echo "all ok ($n checks)" || echo "$bad failed of $n"
exit $((bad > 0))
