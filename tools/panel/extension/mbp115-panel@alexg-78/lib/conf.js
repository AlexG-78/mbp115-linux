// key=value config files (~/.config/mbp115/*.conf), shared with the command-line tools and the
// trackpad library. GLib only: also used by the preferences window, which runs outside the shell.
import GLib from 'gi://GLib';

export const CONF_DIR = GLib.build_filenamev([GLib.get_user_config_dir(), 'mbp115']);
export const INPUT_CONF = GLib.build_filenamev([CONF_DIR, 'input.conf']);
export const PANEL_CONF = GLib.build_filenamev([CONF_DIR, 'panel.conf']);
// top bar: height, icons and the space between two status items in px, text in pt; the background's colour and how
// far one sees through it (%), the colour of text and icons. bar_height and the colours are what the settings window
// shows while the key is unset: then the theme's own stays (MacTahoe with Blur my Shell: 40 px, white on dark glass)
export const BAR_DEFAULTS = {bar_height: 40, bar_icons: 20, bar_text: 13, bar_gap: 16,
    bar_bg: '#1e1e21', bar_transparency: 50, bar_fg: '#ffffff'};
// every key of the top bar's look, for the settings window's Reset (bar_font: a font without its size, as Pango
// writes it: "Inter Semi-Bold Italic")
export const BAR_KEYS = [...Object.keys(BAR_DEFAULTS), 'bar_font'];
// a Mac without a notch at 1440 x 900: bar 24 pt, icons about 16 pt, text 13 px (9.75 pt here), items 16 pt apart
export const BAR_MACOS = {bar_height: 24, bar_icons: 16, bar_text: 10, bar_gap: 16};

const decoder = new TextDecoder();

function readText(path) {
    try {
        const [ok, bytes] = GLib.file_get_contents(path);
        return ok ? decoder.decode(bytes).trim() : '';
    } catch {
        return '';
    }
}

export function readConf(path) {
    const conf = {};
    for (const line of readText(path).split('\n')) {
        const m = line.match(/^([\w@.+-]+)=(.*)$/);
        if (m)
            conf[m[1]] = m[2];
    }
    return conf;
}

export function writeConf(path, changes) {   // changes: {key: value | null (= remove)}
    const lines = readText(path).split('\n').filter(l => l !== '');
    const out = [];
    const done = new Set();
    for (const line of lines) {
        const m = line.match(/^([\w@.+-]+)=/);
        if (m && Object.hasOwn(changes, m[1])) {
            if (changes[m[1]] !== null && !done.has(m[1]))
                out.push(`${m[1]}=${changes[m[1]]}`);
            done.add(m[1]);
        } else {
            out.push(line);
        }
    }
    for (const [k, v] of Object.entries(changes)) {
        if (!done.has(k) && v !== null)
            out.push(`${k}=${v}`);
    }
    try {
        GLib.mkdir_with_parents(GLib.path_get_dirname(path), 0o755);
        GLib.file_set_contents(path, `${out.join('\n')}\n`);
    } catch (e) {
        console.warn(`mbp115-panel: cannot write ${path}: ${e.message}`);
    }
}
