// Helpers: async file reads, subprocesses, terminal, key=value config files, number formatting.
import GLib from 'gi://GLib';
import Gio from 'gi://Gio';
import Clutter from 'gi://Clutter';
import St from 'gi://St';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {gettext as _} from 'resource:///org/gnome/shell/extensions/extension.js';

export {CONF_DIR, INPUT_CONF, PANEL_CONF, readConf, writeConf} from './conf.js';
export {BIN, LIBEXEC, STATE_DIR, run, spawn, lastLines} from './proc.js';
import {openTerminal as openTerminalProc} from './proc.js';

Gio._promisify(Gio.File.prototype, 'load_contents_async');
Gio._promisify(Gio.DBusConnection.prototype, 'call');

export const R = GLib.getenv('MBP115_ROOT') ?? '';     // tests only: prefix for sysfs/proc/etc reads

const decoder = new TextDecoder();

export const N_ = s => s;                                // marks strings for xgettext, translated later

export function vbox(params = {}) {
    const b = new St.BoxLayout(params);
    if ('orientation' in b)
        b.orientation = Clutter.Orientation.VERTICAL;     // GNOME 48+
    else
        b.vertical = true;                                // older GNOME
    return b;
}

// sysfs/proc/etc: prefixed with MBP115_ROOT in tests; user files: pass {root: false}
export async function readText(path, {root = true} = {}) {
    try {
        const [bytes] = await Gio.File.new_for_path((root ? R : '') + path).load_contents_async(null);
        return decoder.decode(bytes).trim();
    } catch {
        return null;
    }
}

export async function readNumber(path) {
    const t = await readText(path);
    const n = t === null || t === '' ? NaN : Number(t);
    return Number.isFinite(n) ? n : null;
}

export function readSync(path, {root = true} = {}) {
    try {
        const [ok, bytes] = GLib.file_get_contents((root ? R : '') + path);
        return ok ? decoder.decode(bytes).trim() : null;
    } catch {
        return null;
    }
}

export function listDir(path) {
    const names = [];
    try {
        const dir = GLib.Dir.open(R + path, 0);
        let name;
        while ((name = dir.read_name()) !== null)
            names.push(name);
        dir.close();
    } catch {}
    return names.sort((a, b) => a.localeCompare(b, undefined, {numeric: true}));
}

export function exists(path) {
    return GLib.file_test(R + path, GLib.FileTest.EXISTS);
}

export function openTerminal(command) {
    if (!openTerminalProc(command))
        Main.notify('MacBook', _('No terminal found. Run: %s').format(command));
}

export function fmt(n, digits = 0) {
    try {
        return n.toLocaleString(undefined, {minimumFractionDigits: digits, maximumFractionDigits: digits});
    } catch {
        return n.toFixed(digits);
    }
}

export function minutes(seconds) {
    return Math.max(0, Math.round(seconds / 60));
}
