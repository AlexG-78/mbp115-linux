// The settings window's page Changes on its own, started by the headless test (mbp115-desktop-test) inside its
// throwaway shell: the page must list mbp115-ui's changes and switch one on and off through its row.
//   gjs -m changes-page.js <installed lib/pages.js> <mbp115-ui>
// "buttons" (window buttons on the left) is a plain dconf key: on, the kit's value; off, the one before.
import Adw from 'gi://Adw?version=1';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import 'gi://Gtk?version=4.0';
import System from 'system';

const [pages, ui] = System.programArgs;
const {changesPage} = await import(`file://${pages}`);
const {run} = await import(`file://${GLib.path_get_dirname(pages)}/proc.js`);

const ID = 'buttons', TITLE = 'Window Buttons on the Left', KIT = 'close,minimize,maximize:';
const wm = new Gio.Settings({schema_id: 'org.gnome.desktop.wm.preferences'});
const failures = [];
const wait = ms => new Promise(r => GLib.timeout_add(GLib.PRIORITY_DEFAULT, ms, () => {
    r();
    return GLib.SOURCE_REMOVE;
}));
const check = (ok, what) => {
    print(`CHANGES-TEST ${what}: ${ok ? 'ok' : 'FAILED'}`);
    if (!ok)
        failures.push(what);
};
const listed = async () => (await run([ui, 'list'])).out.split('\n').filter(l => l.includes('\t')).map(l => l.split('\t'));
const state = async id => (await listed()).find(f => f[0] === id)?.slice(2, 4).join(' ');
const until = async (fn, what, tries = 40) => {
    for (let i = 0; i < tries; i++) {
        if (await fn())
            return true;
        await wait(250);
    }
    check(false, `timeout: ${what}`);
    return false;
};
const rows = (widget, out = []) => {
    for (let c = widget.get_first_child(); c; c = c.get_next_sibling()) {
        if (c instanceof Adw.PreferencesRow)
            out.push(c);
        rows(c, out);
    }
    return out;
};

async function test(app) {
    const win = new Adw.PreferencesWindow({application: app, title: 'Changes page test', default_width: 720, default_height: 720});
    win.add(changesPage(s => s, win, {ui, hide: ['iso-keys']}));
    win.present();
    let all = [];
    await until(() => (all = rows(win)).some(r => r instanceof Adw.SwitchRow), 'rows listed');
    const want = (await listed()).filter(f => f[0] !== 'iso-keys' && !(['admin', 'step'].includes(f[5]) && f[2] === 'na')).length;
    check(all.length - 1 === want, `one row per change: ${all.length - 1} rows, ${want} changes`);   // - 1: Restore All
    check(!all.some(r => r.title === 'ISO Keys'), 'a hidden change is left out');
    const row = all.find(r => r instanceof Adw.SwitchRow && r.title === TITLE);
    const before = wm.get_string('button-layout');
    check(row && !row.active && (await state(ID)) === 'original on', `"${TITLE}" listed and off (${await state(ID)})`);
    if (!row)
        return;

    row.active = true;
    await until(async () => (await state(ID)) === 'kit on', 'switched on');
    await wait(300);
    check(wm.get_string('button-layout') === KIT, `on: button-layout ${wm.get_string('button-layout')}`);
    check(row.active, 'on: the row stays on');

    row.active = false;
    await until(async () => (await state(ID)) === 'original off', 'switched off');
    await wait(300);
    check(wm.get_string('button-layout') === before, `off: button-layout back to ${wm.get_string('button-layout')}`);
    check(!row.active, 'off: the row stays off');
}

const app = new Adw.Application({application_id: 'org.mbp115.ChangesPageTest', flags: Gio.ApplicationFlags.NON_UNIQUE});
app.connect('activate', () => test(app).catch(e => check(false, `exception: ${e}\n${e.stack}`)).finally(() => {
    print(failures.length ? `CHANGES-TEST FAIL ${failures.length}` : 'CHANGES-TEST PASS');
    app.quit();
}));
await app.runAsync([]);   // run() after a top-level await would stall every promise of the page
