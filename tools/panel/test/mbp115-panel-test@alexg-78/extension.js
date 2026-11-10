// Headless test driver for the top-bar menu. Run through ../run.sh, never install it.
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Shell from 'gi://Shell';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as LoginManager from 'resource:///org/gnome/shell/misc/loginManager.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

import {EndSessionDialog} from 'resource:///org/gnome/shell/ui/endSessionDialog.js';

Gio._promisify(Shell.Screenshot.prototype, 'screenshot');
Gio._promisify(Gio.DBusConnection.prototype, 'call');

const UUID = 'mbp115-panel@alexg-78';
const OUT = GLib.getenv('PANEL_TEST_OUT');

const wait = ms => new Promise(r => GLib.timeout_add(GLib.PRIORITY_DEFAULT, ms, () => {
    r();
    return GLib.SOURCE_REMOVE;
}));

export default class TestExtension extends Extension {
    enable() {
        if (this._failures)
            return;
        this._failures = [];
        if (Main.layoutManager._startingUp)
            Main.layoutManager.connectObject('startup-complete', () => this._start(), this);
        else
            this._start();
    }

    disable() {
        Main.layoutManager.disconnectObject(this);
    }

    _start() {
        this._run().catch(e => this._fail(`exception: ${e}\n${e.stack}`)).finally(() => {
            console.log(this._failures.length ? `PANEL-TEST FAIL ${this._failures.length}` : 'PANEL-TEST PASS');
            global.context.terminate();
        });
    }

    _fail(msg) {
        this._failures.push(msg);
        console.log(`PANEL-TEST fail: ${msg}`);
    }

    async _shot(name) {
        const stream = Gio.File.new_for_path(`${OUT}/${name}.png`).replace(null, false, Gio.FileCreateFlags.NONE, null);
        await new Shell.Screenshot().screenshot(false, stream);
        stream.close(null);
    }

    // the menu must keep one width whatever the texts and the mode say
    async _state(name, ind) {
        await wait(1200);
        const w = ind.menu.box.width;
        this._width ??= w;
        console.log(`PANEL-TEST ${name}: width ${w}`);
        if (w !== this._width)
            this._fail(`${name}: width ${w}, expected ${this._width}`);
        await this._shot(name);
    }

    _check(ok, what) {
        console.log(`PANEL-TEST reopen: ${what}: ${ok ? 'ok' : 'FAILED'}`);
        if (!ok)
            this._fail(what);
    }

    // run.sh left a snapshot: the app must be started and its two windows put back
    async _reopenRestore(snapshot) {
        let wins = [];
        for (let i = 0; i < 80 && wins.length < 2; i++) {
            await wait(250);
            wins = global.get_window_actors().map(a => a.meta_window).filter(w => w.get_gtk_application_id() === 'org.mbp115.TestWindow');
        }
        this._check(wins.length === 2, `two windows started (${wins.length})`);
        await wait(1500);
        const placed = wins.find(w => !w.is_maximized());
        const r = placed?.get_frame_rect();
        this._check(r?.x === 200 && r?.y === 120 && r?.width === 500 && r?.height === 400, `window at its place (${r?.x},${r?.y} ${r?.width}x${r?.height})`);
        this._check(placed?.get_workspace().index() === 1, 'window on its workspace');
        this._check(wins.some(w => w.is_maximized() && w.get_workspace().index() === 0), 'other window maximized');
        this._check(!GLib.file_test(snapshot, GLib.FileTest.EXISTS), 'snapshot used up');
        return wins;
    }

    // the two check boxes in GNOME's dialog; a confirmed dialog only sends a D-Bus signal here, nothing ends
    async _reopenDialog(ind, snapshot) {
        const open = type => Gio.DBus.session.call('org.gnome.Shell', '/org/gnome/SessionManager/EndSessionDialog',
            'org.gnome.SessionManager.EndSessionDialog', 'Open', new GLib.Variant('(uuuao)', [type, 0, 60, []]), null, 0, -1, null);
        const confirm = async dialog => {
            dialog.close(true);
            await wait(500);
            await dialog._confirm('ConfirmedReboot');
        };
        await open(2);
        await wait(800);
        const dialog = Main.layoutManager.modalDialogGroup.get_children().find(a => a instanceof EndSessionDialog);
        await this._shot('end-session');
        const box = ind._reopen._again;
        this._check(box.visible && box.checked, 'dialog asks');
        await confirm(dialog);
        const saved = JSON.parse(new TextDecoder().decode(GLib.file_get_contents(snapshot)[1]));
        this._check(saved.length === 2 && saved.every(p => p.app === 'org.mbp115.TestWindow.desktop') &&
            saved.some(p => p.maximized) && saved.some(p => p.workspace === 1 && p.x === 200 && p.width === 500), `snapshot written (${JSON.stringify(saved)})`);

        await open(0);
        await wait(800);
        box.checked = false;
        await confirm(dialog);
        this._check(!GLib.file_test(snapshot, GLib.FileTest.EXISTS), 'unticked: no snapshot');

        await open(2);
        await wait(800);
        this._check(!box.checked, 'box keeps its last state');
        dialog.cancel();
        await wait(500);

        // the shell disables the extension at every lock: nothing of it may stay, and an unlock must not restore
        const boxCount = dialog._messageDialogContent.get_n_children();
        const injected = EndSessionDialog.prototype._confirm;
        ind._setPanelConf({reopen: 1});
        await wait(300);
        const saved2 = () => JSON.parse(new TextDecoder().decode(GLib.file_get_contents(snapshot)[1])).length === 2;
        LoginManager.getLoginManager().emit('prepare-for-sleep', true);
        this._check(saved2(), 'saved before sleep');
        LoginManager.getLoginManager().emit('prepare-for-sleep', false);
        this._check(!GLib.file_test(snapshot, GLib.FileTest.EXISTS), 'dropped after waking up');
        Main.sessionMode.isLocked = true;
        Main.extensionManager.disableExtension(UUID);
        await wait(300);
        Main.sessionMode.isLocked = false;
        this._check(saved2(), 'saved at a lock');
        this._check(dialog._messageDialogContent.get_n_children() === boxCount - 1 && EndSessionDialog.prototype._confirm !== injected, 'disable takes it out');
        Main.extensionManager.enableExtension(UUID);
        await wait(1000);
        this._check(!GLib.file_test(snapshot, GLib.FileTest.EXISTS) && !Main.panel.statusArea[UUID]._reopen._places, 'unlock drops it and does not restore');
        return Main.panel.statusArea[UUID];
    }

    // top bar size: "<icon px> <text pt> <tray key>"
    async _barSize(ind) {
        const tray = new Gio.Settings({schema_id: 'org.gnome.shell.extensions.appindicator'});
        const pt = () => Math.round(Main.panel.get_theme_node().get_font().get_size() / 1024 * 0.75);
        const expect = async (changes, want) => {
            ind._setPanelConf(changes);
            await wait(300);
            const got = `${ind._icon.get_theme_node().get_length('icon-size')} ${pt()} ${tray.get_int('icon-size')}`;
            this._check(got === want, `bar size ${JSON.stringify(changes)}: ${got}, expected ${want}`);
        };
        await expect({}, '20 13 20');
        await expect({bar_icons: 24, bar_text: 15}, '24 15 24');
        await expect({bar_icons: null, bar_text: null}, '20 13 20');
        tray.set_int('icon-size', 18);   // set by the user in the tray extension
        await expect({bar_icons: 22}, '22 13 18');
        tray.reset('icon-size');
        await expect({bar_icons: null}, '20 13 20');
        Main.extensionManager.disableExtension(UUID);
        await wait(300);
        this._check(pt() !== 13 && tray.get_int('icon-size') === 0, `bar size after disable: ${pt()} pt, tray ${tray.get_int('icon-size')}`);
        Main.extensionManager.enableExtension(UUID);
        await wait(1000);
        return Main.panel.statusArea[UUID];
    }

    // Apps with a four-finger pinch-in, only while Touchpad Gesture Customization is on (fake events, stubbed lookups)
    _appsPinch(ind) {
        const apps = ind._apps, mgr = Main.extensionManager, lookup = mgr.lookup, showApps = Main.overview.showApps;
        let gestures = false, opened = 0;
        mgr.lookup = uuid => uuid === 'touchpad-gesture-customization@coooolapps.com' ? {state: gestures ? 1 : 2}
            : uuid === 'mbp115-spotlight@alexg-78' ? undefined : lookup.call(mgr, uuid);
        Main.overview.showApps = () => opened++;
        const P = Clutter.TouchpadGesturePhase;
        const pinch = (fingers, scale) => [[P.BEGIN, 1], [P.UPDATE, (1 + scale) / 2], [P.UPDATE, scale], [P.END, 0]]
            .forEach(([phase, sc]) => apps._event({type: () => Clutter.EventType.TOUCHPAD_PINCH,
                get_touchpad_gesture_finger_count: () => fingers, get_gesture_phase: () => phase, get_gesture_pinch_scale: () => sc}));
        const desktopShown = apps._desktopShown;
        try {
            this._check(apps._id > 0, 'pinch: event filter added');
            pinch(4, 0.5); this._check(opened === 0, 'pinch: nothing without the gesture extension');
            gestures = true;
            pinch(4, 0.5); this._check(opened === 1, 'pinch: four fingers together open Apps');
            pinch(4, 0.8); this._check(opened === 1, 'pinch: a small pinch does nothing');
            pinch(4, 1.6); this._check(opened === 1, 'pinch: spreading does nothing (Show Desktop)');
            pinch(3, 0.5); this._check(opened === 1, 'pinch: three fingers do nothing');
            apps._desktopShown = () => true;
            pinch(4, 0.5); this._check(opened === 1, 'pinch: after Show Desktop it only brings the windows back');
        } finally {
            mgr.lookup = lookup;
            Main.overview.showApps = showApps;
            apps._desktopShown = desktopShown;
        }
    }

    async _run() {
        // enabled after the startup animation: that is when the restore used to be skipped
        while (Main.layoutManager._startingUp)
            await wait(100);
        Main.extensionManager.enableExtension(UUID);
        await wait(2000);
        let ind = Main.panel.statusArea[UUID];
        if (!ind)
            throw new Error('indicator missing');
        const snapshot = `${GLib.get_user_state_dir()}/mbp115/reopen.json`;
        const windows = await this._reopenRestore(snapshot);
        ind = await this._reopenDialog(ind, snapshot);
        ind = await this._barSize(ind);
        this._appsPinch(ind);
        windows.forEach(w => w.delete(global.get_current_time()));
        await wait(800);
        ind.menu.open(false);
        await this._state('menu', ind);
        ind._setPanelConf({auto_screen: 1});   // screen only: the keyboard light is the real one (UPower)
        await this._state('menu-auto-brightness', ind);
        ind.showDetails(true);                 // what Option (Alt) shows while opening
        await this._state('menu-details', ind);
        ind.showDetails(false);
        ind._sensorsItem.setSubmenuShown(true);
        await this._state('menu-sensors', ind);
        ind.menu.close(false);
        const conf = new TextDecoder().decode(GLib.file_get_contents(`${GLib.get_user_config_dir()}/mbp115/panel.conf`)[1]);
        console.log(`PANEL-TEST panel.conf: ${conf.trim().split('\n').join(' ')}`);

        // the settings window, one screenshot per page (it opens on the page saved last)
        for (const page of ['general', 'graphics', 'trackpad', 'keyboard', 'changes', 'updates', 'diagnostics']) {
            ind._setPanelConf({prefs_page: page});
            Main.extensionManager.openExtensionPrefs(UUID, '', {});
            let win = null;
            for (let i = 0; i < 40 && !win; i++) {
                await wait(250);
                win = global.get_window_actors().map(a => a.meta_window).find(w => /MacBook Pro Control/.test(w.get_title() ?? ''));
            }
            if (!win) {
                this._fail(`settings window for ${page} did not open`);
                continue;
            }
            await wait(1500);
            await this._shot(`settings-${page}`);
            win.delete(global.get_current_time());
            await wait(800);
        }
    }
}
