// Subprocesses and the terminal. GLib/Gio only: also used by the preferences window, which runs outside the shell.
import GLib from 'gi://GLib';
import Gio from 'gi://Gio';

Gio._promisify(Gio.Subprocess.prototype, 'communicate_utf8_async');

const _ = s => GLib.dgettext('mbp115-panel', s);   // the shell binds the domain in both processes

export const BIN = '/usr/local/bin';
export const LIBEXEC = '/usr/local/libexec/mbp115';
export const STATE_DIR = GLib.build_filenamev([GLib.get_user_state_dir(), 'mbp115']);

export async function run(argv) {
    try {
        const proc = Gio.Subprocess.new(argv,
            Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_MERGE);
        const [out] = await proc.communicate_utf8_async(null, null);
        return {ok: proc.get_successful(), status: proc.get_exit_status(), out: (out ?? '').trim()};
    } catch (e) {
        return {ok: false, status: -1, out: e.message};
    }
}

export function spawn(argv) {
    try {
        Gio.Subprocess.new(argv, Gio.SubprocessFlags.NONE);
        return true;
    } catch {
        return false;
    }
}

// false: no terminal found
export function openTerminal(command) {
    const wrapped = `${command}; echo; read -r -p "${_('Press Enter to close')}" _`;
    for (const t of ['ptyxis', 'gnome-terminal', 'kgx', 'xterm']) {
        const path = GLib.find_program_in_path(t);
        if (path && spawn(t === 'xterm' ? [path, '-e', 'bash', '-c', wrapped] : [path, '--', 'bash', '-c', wrapped]))
            return true;
    }
    return false;
}

export function lastLines(text, n = 3) {
    return (text || '').split('\n').filter(l => l.trim()).slice(-n).join('\n');
}
