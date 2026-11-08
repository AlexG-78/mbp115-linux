// key=value config files (~/.config/mbp115/*.conf), shared with the command-line tools and the
// trackpad library. GLib only: also used by the preferences window, which runs outside the shell.
import GLib from 'gi://GLib';

export const CONF_DIR = GLib.build_filenamev([GLib.get_user_config_dir(), 'mbp115']);
export const INPUT_CONF = GLib.build_filenamev([CONF_DIR, 'input.conf']);
export const PANEL_CONF = GLib.build_filenamev([CONF_DIR, 'panel.conf']);
export const BAR_DEFAULTS = {bar_icons: 20, bar_text: 13};   // top bar: icons in px, text in pt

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
