// The kit behind MacBook Pro Setup: paths, setup.sh --list, the answers file, the status file of a run,
// mbp115-ui and the keys plan. GLib/Gio only. The interface is in setup.sh (--list, --answers, --stop, --remove).
import GLib from 'gi://GLib';
import Gettext from 'gettext';

import {CONF_DIR, readConf, writeConf} from '../panel/extension/mbp115-panel@alexg-78/lib/conf.js';
import {changes} from '../panel/extension/mbp115-panel@alexg-78/lib/changes.js';
import {STATE_DIR, lastLines, openTerminal, run, spawn} from '../panel/extension/mbp115-panel@alexg-78/lib/proc.js';

export {readConf, run, lastLines, STATE_DIR};

const HERE = GLib.path_get_dirname(GLib.filename_from_uri(import.meta.url)[0]);
export const REPO = GLib.path_get_dirname(GLib.path_get_dirname(HERE));
export const KIT = GLib.getenv('MBP115_SETUP_KIT') || REPO;   // tests point it at test/fake-kit
export const SETUP = `${KIT}/setup.sh`;
export const UI = `${KIT}/tools/ui/mbp115-ui`;
export const ANSWERS = `${CONF_DIR}/setup.conf`;
export const RUN_FILE = `${STATE_DIR}/setup-run`;
export const BUILD_FILE = `${STATE_DIR}/kernel-build`;
export const LOG = `${STATE_DIR}/setup.log`;
export const ICON = `${HERE}/icon.svg`;
export const PANEL_UUID = 'mbp115-panel@alexg-78';

Gettext.bindtextdomain('mbp115-panel', `${REPO}/tools/panel/extension/${PANEL_UUID}/locale`);
export const _ = s => Gettext.dgettext('mbp115-panel', s);
export const N_ = s => s;
// setup.sh --list: why a step is n/a, the title of the Mac (tools/model.sh)
[N_('start Thunderbird once first'), N_('no FaceTime HD camera'), N_('MacBook Pro Control has it'), N_('no Apple keyboard attached'),
    N_("this Mac's SMC has no charge limit"), N_('for Linux 7.0 only'), N_('this Mac has no SD card reader'),
    N_('MacBook Air (11-inch, Mid 2013 / Early 2014)'), N_('MacBook Air (13-inch, Mid 2013 / Early 2014)')];
export const fmt = (s, ...args) => args.reduce((t, a) => t.replace(/%[sd]/, a), s);

// what the app says about each step (setup.sh --list gives state, part, duration and needs)
export const STEPS = {
    base: [N_('System Fixes'), N_('Boot parameters, GRUB menu, Wi-Fi, USB, sleep, camera, ISO keyboard, kernel watcher'), 'applications-system-symbolic'],
    camera: [N_('FaceTime Camera'), N_('Camera driver (facetimehd) and its firmware'), 'camera-web-symbolic'],
    video: [N_('Video Decoding'), N_('H.264 video on the Intel graphics in Brave and Chrome'), 'video-x-generic-symbolic'],
    charge: [N_('Charge Limit'), N_('Battery Charging in GNOME Settings: stop at 80 %'), 'battery-level-80-symbolic'],
    wake: [N_('Fast Wake-Up'), N_('SD card reader off during sleep, ready again after it'), 'media-flash-symbolic'],
    touchpad: [N_('Trackpad'), N_('Pointer curve, scroll speed, three-finger drag'), 'input-touchpad-symbolic'],
    panel: [N_('MacBook Pro Control'), N_('Sensors, fans, Radeon, brightness, settings window'), 'computer-symbolic'],
    desktop: [N_('Apple Menu and Menu Bar'), N_('Apple menu, windows reopen at login, disk warning, menu bar size'), 'computer-symbolic'],
    keys: [N_('Mac Keyboard'), N_('⌘C, ⌘V, ⌘Q and the Mac shortcuts'), 'input-keyboard-symbolic'],
    theme: [N_('macOS Look'), N_('Windows, icons, mouse pointer and sounds (MacTahoe)'), 'preferences-desktop-appearance-symbolic'],
    login: [N_('Boot Logo and Login Screen'), N_('Plymouth and GDM theme'), 'image-x-generic-symbolic'],
    spotlight: [N_('Spotlight Search'), N_('⌘Space: apps, files, settings, calculator'), 'system-search-symbolic'],
    mail: [N_('Thunderbird Like Mail'), N_('Sidebar, message list, toolbar, quick actions'), 'mail-unread-symbolic'],
    mbpfan: [N_('Fan Control'), N_('mbpfan for applesmc on Linux 7.3'), 'weather-clear-night-symbolic'],
    prochot: [N_('Performance Guard'), N_('Clears the SMC clock limit after wake-up'), 'power-profile-balanced-symbolic'],
    igpu: [N_('Intel Graphics at Startup'), N_('Sets a firmware variable'), 'video-display-symbolic'],
    kernel: [N_('Patched Kernel'), N_('Sleep with the Radeon, fast wake-up, charge limit, battery percent, mouse pointer'), 'system-run-symbolic'],
    'dgpu-off': [N_('Radeon Off at Startup'), N_('Needs Intel graphics and the kernel'), 'system-shutdown-symbolic'],
    lookfeel: [N_('Look and Feel Profile'), N_('Only on the command line'), 'preferences-other-symbolic'],
    check: [N_('System Check'), N_('Graphics, sleep, Wi-Fi, sound, camera'), 'security-high-symbolic'],
};
export const title = s => _(STEPS[s]?.[0] ?? s);

export function minutes(m) {
    m = Math.max(1, Math.round(m));
    if (m < 60)
        return fmt(_('about %d min.'), m);
    const h = Math.floor(m / 60), r = Math.round((m % 60) / 5) * 5;
    return r ? fmt(_('about %d hr. %d min.'), h, r) : fmt(_('about %d hr.'), h);
}

// setup.sh --list: {info: {model, ubuntu, path, title, ubuntu_need, ubuntu_ok, ...}, steps: [{step, part, state, detail, sudo,
// after, minutes, needs}]}; path: the Mac's path in tools/model.sh (mbp115, mba6, other: no steps, desktop.sh)
export async function list() {
    const r = await run([SETUP, '--list']);
    const lines = r.out.split('\n');
    if (!r.ok || !lines.some(l => l.startsWith('#mbp115-list\t')))
        throw new Error(lastLines(r.out, 1) || 'setup.sh --list failed');
    const info = {}, steps = [];
    for (const line of lines) {
        const f = line.split('\t');
        if (line.startsWith('#'))
            info[f[0].slice(1)] = f[1] ?? '';
        else if (f.length >= 8 && f[0] !== 'step')
            steps.push({step: f[0], part: Number(f[1]), state: f[2], detail: f[3] === '-' ? '' : f[3], sudo: f[4] === 'yes',
                after: f[5], minutes: Number(f[6]) || 0, needs: f[7] === '-' ? [] : f[7].split(',')});
    }
    return {info, steps, get: name => steps.find(s => s.step === name)};
}

export const alive = pid => !!pid && GLib.file_test(`/proc/${pid}`, GLib.FileTest.EXISTS);
const words = s => (s ?? '').split(/[\s,]+/).filter(Boolean);

export function readRun() {
    const s = readConf(RUN_FILE);
    return {...s, alive: alive(s.pid), started: Number(s.started) || 0, done: words(s.done), failed: words(s.failed),
        skipped: words(s.skipped)};
}

export const readBuild = () => readConf(BUILD_FILE);
export const readAnswers = () => readConf(ANSWERS);
export const answersSteps = () => words(readAnswers().steps);

// key=value, version=1; keys the app does not set (lookfeel.monitors) stay
export function writeAnswers(values) {
    writeConf(ANSWERS, {version: 1, ...values});
}

export function answersText(values) {
    return Object.entries({version: 1, ...values}).map(([k, v]) => `${k}=${v}`).join('\n');
}

// tools/ui/mbp115-ui list: id, group, state, choice, title, kind
export async function uiList() {
    const r = await run([UI, 'list']);
    return r.out.split('\n').filter(l => l.split('\t').length >= 6).map(l => {
        const [id, grp, state, choice, text, kind] = l.split('\t');
        return {id, grp, state, choice, text, kind};
    });
}

// tools/keys/install.sh plan keyd|gnome: add|set|drop<TAB><keys><two spaces><what it does>; drops have no keys
export async function keysPlan(mode) {
    const r = await run(['bash', `${KIT}/tools/keys/install.sh`, 'plan', mode]);
    return r.out.split('\n').filter(l => /^(add|set|drop)\t/.test(l)).map(l => {
        const [op, text] = l.split('\t');
        const m = text.trim().match(/^(\S+(?: \S+)?)\s{2,}(.*)$/);
        return {op, keys: m ? m[1] : '', text: (m ? m[2] : text.trim()).replace(/^\((.*)\)$/, '$1')};
    });
}

// the titles of the desktop changes, the same as on the settings window's page "Changes"
export const changeTitles = () => changes(_);

export const quote = argv => argv.map(a => GLib.shell_quote(a)).join(' ');

// a command in its own terminal window (sudo asks there); MBP115_SETUP_TERMINAL=none runs it without one (tests)
export function openInTerminal(argv) {
    if (GLib.getenv('MBP115_SETUP_TERMINAL') === 'none')
        return spawn(argv);
    const ptyxis = GLib.find_program_in_path('ptyxis');
    if (ptyxis)
        return spawn([ptyxis, '--new-window', '--', 'bash', '-c', `${quote(argv)}; echo; read -r -p ${GLib.shell_quote(_('Press Enter to close'))} _`]);
    return openTerminal(quote(argv));
}

// newest ~/mbp115-check-*.txt, or null
export function lastReport() {
    const home = GLib.get_home_dir();
    let best = null;
    try {
        const dir = GLib.Dir.open(home, 0);
        for (let n; (n = dir.read_name());) {
            if (/^mbp115-check-.*\.txt$/.test(n) && (!best || n > best))
                best = n;
        }
    } catch {}
    return best && `${home}/${best}`;
}
