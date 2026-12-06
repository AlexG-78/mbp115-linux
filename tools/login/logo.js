// Boot logo from a shell theme's own logo (assets/activities.svg, the one the Apple menu shows). For install.sh:
//   gjs -m logo.js SVG OUT.png [HEIGHT]   render it for the boot splash
//   gjs -m logo.js --check SVG            exit 0 when the file can be read as a picture
// Plymouth reads PNG only and draws on black: the picture's shape (its alpha channel) is kept and filled white,
// cut to the shape and scaled to HEIGHT px (a wide logo: to 1.5 x HEIGHT wide). A picture without transparency or
// one that fills its whole canvas has no shape to keep: exit 1, and install.sh takes the kit's logo.
import GdkPixbuf from 'gi://GdkPixbuf';
import GLib from 'gi://GLib';
import System from 'system';

function fail(text) {
    printerr(`logo.js: ${text}`);
    System.exit(1);
}

// the shape's bounding box: [x, y, width, height, share of the canvas that is drawn]
function shape(pixbuf) {
    const w = pixbuf.get_width(), h = pixbuf.get_height(), stride = pixbuf.get_rowstride();
    const px = pixbuf.get_pixels();
    let x0 = w, y0 = h, x1 = -1, y1 = -1, drawn = 0;
    for (let y = 0; y < h; y++) {
        for (let x = 0; x < w; x++) {
            if (px[y * stride + x * 4 + 3] > 8) {
                drawn++;
                x0 = Math.min(x0, x); x1 = Math.max(x1, x);
                y0 = Math.min(y0, y); y1 = Math.max(y1, y);
            }
        }
    }
    return [x0, y0, x1 - x0 + 1, y1 - y0 + 1, drawn / (w * h)];
}

// the same picture with every pixel white: only its alpha channel is left of the drawing
function white(pixbuf) {
    const w = pixbuf.get_width(), h = pixbuf.get_height(), stride = pixbuf.get_rowstride();
    const px = pixbuf.get_pixels();
    for (let y = 0; y < h; y++) {
        for (let x = 0; x < w; x++)
            px.fill(255, y * stride + x * 4, y * stride + x * 4 + 3);
    }
    return GdkPixbuf.Pixbuf.new_from_bytes(new GLib.Bytes(px), GdkPixbuf.Colorspace.RGB, true, 8, w, h, stride);
}

function render(src, dst, height) {
    // four times the size first: the shape's edge stays smooth after cutting and scaling down
    const big = GdkPixbuf.Pixbuf.new_from_file_at_scale(src, -1, 4 * height, true);
    if (!big.get_has_alpha() || big.get_n_channels() !== 4)
        fail(`${src}: no transparency, so no shape to draw`);
    const [x, y, w, h, share] = shape(big);
    if (w < 1)
        fail(`${src}: nothing drawn`);
    if (share > 0.9)
        fail(`${src}: fills its whole canvas, so no shape to draw`);
    const scale = Math.min(height / h, 1.5 * height / w);
    const small = big.new_subpixbuf(x, y, w, h)
        .scale_simple(Math.max(1, Math.round(w * scale)), Math.max(1, Math.round(h * scale)), GdkPixbuf.InterpType.BILINEAR);
    white(small).savev(dst, 'png', [], []);   // after scaling: mixing with the transparent pixels around greys the edge
}

try {
    if (ARGV[0] === '--check') {
        const [format] = GdkPixbuf.Pixbuf.get_file_info(ARGV[1] ?? '');
        System.exit(format ? 0 : 1);
    }
    const [src, dst, height = '100'] = ARGV;
    if (!src || !dst || !(Number(height) >= 16 && Number(height) <= 512))
        fail('usage: logo.js SVG OUT.png [HEIGHT 16..512] | --check SVG');
    render(src, dst, Number(height));
} catch (e) {
    fail(e.message);
}
