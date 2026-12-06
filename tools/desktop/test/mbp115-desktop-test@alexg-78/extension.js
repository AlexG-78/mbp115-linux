// Headless test driver for mbp115 Desktop. Run through ../run.sh, never install it.
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Shell from 'gi://Shell';
import St from 'gi://St';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as LoginManager from 'resource:///org/gnome/shell/misc/loginManager.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';

import {EndSessionDialog} from 'resource:///org/gnome/shell/ui/endSessionDialog.js';

Gio._promisify(Shell.Screenshot.prototype, 'screenshot');
Gio._promisify(Gio.DBusConnection.prototype, 'call');
Gio._promisify(Gio.Subprocess.prototype, 'communicate_utf8_async');

const UUID = 'mbp115-desktop@alexg-78';
const OUT = GLib.getenv('DESKTOP_TEST_OUT');
const DIR = GLib.getenv('DESKTOP_TEST_DIR');
const SD_HOOK = '/usr/lib/systemd/system-sleep/63-mbp115-sdcard';
const TRAY = 'org.gnome.shell.extensions.appindicator';
const COMPACT = 'compact-mode-enabled';

const wait = ms => new Promise(r => GLib.timeout_add(GLib.PRIORITY_DEFAULT, ms, () => {
    r();
    return GLib.SOURCE_REMOVE;
}));
const ext = () => Main.extensionManager.lookup(UUID)?.stateObj;   // the same object across disable and enable
const read = path => new TextDecoder().decode(GLib.file_get_contents(path)[1]);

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
            console.log(this._failures.length ? `DESKTOP-TEST FAIL ${this._failures.length}` : 'DESKTOP-TEST PASS');
            global.context.terminate();
        });
    }

    _fail(msg) {
        this._failures.push(msg);
        console.log(`DESKTOP-TEST fail: ${msg}`);
    }

    _check(ok, what) {
        console.log(`DESKTOP-TEST ${what}: ${ok ? 'ok' : 'FAILED'}`);
        if (!ok)
            this._fail(what);
    }

    async _shot(name) {
        const stream = Gio.File.new_for_path(`${OUT}/${name}.png`).replace(null, false, Gio.FileCreateFlags.NONE, null);
        await new Shell.Screenshot().screenshot(false, stream);
        stream.close(null);
    }

    async _toggle() {
        Main.extensionManager.disableExtension(UUID);
        await wait(300);
        Main.extensionManager.enableExtension(UUID);
        await wait(1000);
    }

    // run.sh left a snapshot: the app must be started and its two windows put back
    async _reopenRestore(snapshot) {
        let wins = [];
        for (let i = 0; i < 80 && wins.length < 2; i++) {
            await wait(250);
            wins = global.get_window_actors().map(a => a.meta_window).filter(w => w.get_gtk_application_id() === 'org.mbp115.TestWindow');
        }
        this._check(wins.length === 2, `reopen: two windows started (${wins.length})`);
        await wait(1500);
        const placed = wins.find(w => !w.is_maximized());
        const r = placed?.get_frame_rect();
        this._check(r?.x === 200 && r?.y === 120 && r?.width === 500 && r?.height === 400, `reopen: window at its place (${r?.x},${r?.y} ${r?.width}x${r?.height})`);
        this._check(placed?.get_workspace().index() === 1, 'reopen: window on its workspace');
        this._check(wins.some(w => w.is_maximized() && w.get_workspace().index() === 0), 'reopen: other window maximized');
        this._check(!GLib.file_test(snapshot, GLib.FileTest.EXISTS), 'reopen: snapshot used up');
        return wins;
    }

    // the check box in GNOME's dialog; a confirmed dialog only sends a D-Bus signal here, nothing ends
    async _reopenDialog(snapshot) {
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
        const box = ext()._reopen._again;
        this._check(box?.visible && box.checked, 'reopen: dialog asks');
        await confirm(dialog);
        const saved = JSON.parse(read(snapshot));
        this._check(saved.length === 2 && saved.every(p => p.app === 'org.mbp115.TestWindow.desktop') &&
            saved.some(p => p.maximized) && saved.some(p => p.workspace === 1 && p.x === 200 && p.width === 500), `reopen: snapshot written (${JSON.stringify(saved)})`);

        await open(0);
        await wait(800);
        box.checked = false;
        await confirm(dialog);
        this._check(!GLib.file_test(snapshot, GLib.FileTest.EXISTS), 'reopen: unticked, no snapshot');
        this._check(this._conf.readConf(this._conf.PANEL_CONF).reopen === '0', 'reopen: choice kept in panel.conf');

        await open(2);
        await wait(800);
        this._check(!box.checked, 'reopen: box keeps its last state');
        dialog.cancel();
        await wait(500);

        // the shell disables the extension at every lock: nothing of it may stay, and an unlock must not restore
        const boxCount = dialog._messageDialogContent.get_n_children();
        const injected = EndSessionDialog.prototype._confirm;
        this._conf.writeConf(this._conf.PANEL_CONF, {reopen: 1});
        const saved2 = () => GLib.file_test(snapshot, GLib.FileTest.EXISTS) && JSON.parse(read(snapshot)).length === 2;
        LoginManager.getLoginManager().emit('prepare-for-sleep', true);
        this._check(saved2(), 'reopen: saved before sleep');
        LoginManager.getLoginManager().emit('prepare-for-sleep', false);
        this._check(!GLib.file_test(snapshot, GLib.FileTest.EXISTS), 'reopen: dropped after waking up');
        Main.sessionMode.isLocked = true;
        Main.extensionManager.disableExtension(UUID);
        await wait(300);
        Main.sessionMode.isLocked = false;
        this._check(saved2(), 'reopen: saved at a lock');
        this._check(dialog._messageDialogContent.get_n_children() === boxCount - 1 && EndSessionDialog.prototype._confirm !== injected, 'reopen: disable takes it out');
        Main.extensionManager.enableExtension(UUID);
        await wait(1000);
        this._check(!GLib.file_test(snapshot, GLib.FileTest.EXISTS) && !ext()._reopen._places, 'reopen: unlock drops it and does not restore');
    }

    // top bar size through panel.conf, as the settings window writes it: "<icon px> <text pt>" (+ tray key), then the
    // bar's height and the room beside a status button's highlight (spacing / 2 - 4), its colours and font, and the
    // tray's compact mode
    async _barSize() {
        const button = new PanelMenu.Button(0.5, 'desktop-test');
        const icon = new St.Icon({icon_name: 'drive-removable-media-symbolic', style_class: 'system-status-icon'});
        button.add_child(icon);
        Main.panel.addToStatusArea('mbp115-desktop-test', button);
        const tray = Gio.SettingsSchemaSource.get_default().lookup(TRAY, true) ? new Gio.Settings({schema_id: TRAY}) : null;
        const pt = () => Math.round(Main.panel.get_theme_node().get_font().get_size() / 1024 * 0.75);
        const now = () => `${icon.get_theme_node().get_length('icon-size')} ${pt()}`;
        const expect = async (changes, want, trayWant) => {
            this._conf.writeConf(this._conf.PANEL_CONF, changes);   // the extension watches the file
            await wait(600);
            this._check(now() === want, `bar: ${JSON.stringify(changes)}: ${now()}, expected ${want}`);
            if (tray && trayWant !== undefined)
                this._check(tray.get_int('icon-size') === trayWant, `bar: tray icons ${tray.get_int('icon-size')}, expected ${trayWant}`);
        };
        await expect({}, '20 13', 20);
        const compact = tray?.settings_schema.has_key(COMPACT) ? tray : null;   // Ubuntu's AppIndicator has it
        if (compact)
            this._check(compact.get_boolean(COMPACT) === false, 'bar: tray compact mode off while the kit spaces the bar');
        const geo = () => `${Main.panel.height} ${button.get_theme_node().get_length('-natural-hpadding')}`;
        const own = Main.panel.height;   // the theme's
        const expectGeo = async (changes, want) => {
            this._conf.writeConf(this._conf.PANEL_CONF, changes);
            await wait(600);
            this._check(geo() === want, `bar: ${JSON.stringify(changes)}: ${geo()}, expected ${want}`);
        };
        this._check(geo() === `${own} 4`, `bar: 16 px spacing by default: ${geo()}`);
        await expectGeo({bar_height: 24, bar_gap: 24}, '24 8');
        await expectGeo({bar_height: own === 30 ? 32 : 30, bar_gap: 8}, `${own === 30 ? 32 : 30} 0`);
        await expectGeo({bar_height: null, bar_gap: null}, `${own} 4`);
        // "<background r,g,b,a> <text r,g,b> <icon r,g,b> <font family weight style>"
        const look = () => {
            const bg = Main.panel.get_theme_node().get_background_color(), fg = button.get_theme_node().get_foreground_color();
            const sign = icon.get_theme_node().get_foreground_color(), font = Main.panel.get_theme_node().get_font();
            return `${bg.red},${bg.green},${bg.blue},${bg.alpha} ${fg.red},${fg.green},${fg.blue} ${sign.red},${sign.green},${sign.blue} ${font.get_family()} ${font.get_weight()} ${font.get_style()}`;
        };
        // as an Ubuntu session: its own stylesheet (Yaru) stays below every shell theme and colours the status icons
        const yaru = Gio.File.new_for_path(GLib.build_filenamev([GLib.get_user_runtime_dir(), 'desktop-test-yaru.css']));
        GLib.file_set_contents(yaru.get_path(), '#panel .system-status-icon { color: #f2f2f2 !important; }\n');
        const theme = St.ThemeContext.get_for_stage(global.stage).get_theme();
        theme.load_stylesheet(yaru);
        await wait(300);
        const theirs = look();   // the theme's
        this._check(theirs.split(' ')[2] === '242,242,242', `bar: Ubuntu's colour on a status icon before the test: ${theirs}`);
        const expectLook = async (changes, want) => {
            this._conf.writeConf(this._conf.PANEL_CONF, changes);
            await wait(600);
            this._check(look() === want, `bar: ${JSON.stringify(changes)}: ${look()}, expected ${want}`);
        };
        await expectLook({bar_bg: '#ffffff', bar_transparency: 20, bar_fg: '#102030', bar_font: 'Serif Bold Italic'},
            '255,255,255,204 16,32,48 16,32,48 Serif 700 2');
        await expectLook({bar_transparency: 0, bar_font: 'Monospace'}, '255,255,255,255 16,32,48 16,32,48 Monospace 400 0');
        await expectLook({bar_bg: null, bar_fg: null, bar_font: null}, theirs);   // a transparency alone does nothing
        await expectLook({bar_transparency: null}, theirs);
        theme.unload_stylesheet(yaru);
        GLib.unlink(yaru.get_path());
        await expect({bar_icons: 24, bar_text: 15}, '24 15', 24);
        Main.extensionManager.disableExtension(UUID);
        await wait(300);
        const [px, size] = now().split(' ');
        this._check(px !== '24' && size !== '15' && (!tray || tray.get_int('icon-size') === 0), `bar: after disable ${now()}, tray ${tray?.get_int('icon-size')}`);
        if (compact) {
            this._check(compact.get_user_value(COMPACT) === null, 'bar: tray compact mode back at its default after disable');
            compact.set_boolean(COMPACT, true);   // switched on by the user: stays
        }
        Main.extensionManager.enableExtension(UUID);
        await wait(1000);
        this._check(now() === '24 15', `bar: enabled again ${now()}`);
        if (compact) {
            this._check(compact.get_boolean(COMPACT) === true, 'bar: compact mode the user switched on stays');
            compact.reset(COMPACT);
        }
        if (tray) {
            tray.set_int('icon-size', 18);   // set by the user in the tray extension
            await expect({bar_icons: 22}, '22 15', 18);
            tray.reset('icon-size');
        }
        await expect({bar_icons: null, bar_text: null}, '20 13');
        button.destroy();
    }

    // "Disk Not Ejected Properly" for a pull, not for an eject or a umount in a terminal (stand-in mounts)
    async _eject() {
        const e = ext(), w = e._eject, notify = e._notify;
        const bodies = [];
        e._notify = (_title, body) => bodies.push(body);
        try {
            const mount = name => ({get_root: () => ({get_uri: () => `file:///media/test/${name}`})});
            w._mounts.set('file:///media/test/PULLED', {name: 'PULLED', dev: '/dev/mbp115-test-gone', ejecting: false});
            w._mounts.set('file:///media/test/EJECTED', {name: 'EJECTED', dev: '/dev/mbp115-test-gone', ejecting: true});
            w._mounts.set('file:///media/test/UMOUNTED', {name: 'UMOUNTED', dev: '/dev/null', ejecting: false});   // the node stays
            for (const name of ['PULLED', 'EJECTED', 'UMOUNTED'])
                w._removed(mount(name));
            await wait(2500);   // its check runs a second later (timeout_add_seconds: up to two)
            this._check(bodies.length === 1 && bodies[0].includes('PULLED'), `eject: only the pulled disk (${bodies.join(' | ')})`);
            // the quiet time around sleep is for the MacBook's SD card hook only
            this._check(Boolean(w._sleepId) === GLib.file_test(SD_HOOK, GLib.FileTest.EXISTS), `eject: quiet around sleep: ${Boolean(w._sleepId)}`);
        } finally {
            e._notify = notify;
        }
        e._notify('Disk Not Ejected Properly', 'Eject “PULLED” before you remove it. Data still being written may be lost.');
        await wait(1000);
        this._check(Main.messageTray.getSources().some(s => s.title === 'mbp115 Desktop'), 'eject: notification shown');
        await this._shot('eject-warning');
    }

    // Global Menu's popup beside Blur my Shell, both as stand-ins: a button that colours its popup as Global Menu
    // does (clears the popup's style, takes the background in effect, 65 % opacity), the stage with Blur my Shell's
    // dark popup style (stylesheet.css) and the popup marked as one it leaves unblurred
    async _globalMenu() {
        const button = new PanelMenu.Button(0.0, 'Edit');
        button.add_child(new St.Label({text: 'Edit', y_align: Clutter.ActorAlign.CENTER}));
        button._globalMenuButton = true;
        button.menu.addAction('Copy', () => {});
        button.menu.connect('open-state-changed', (menu, open) => {
            if (!open)
                return;
            menu.box.set_style(null);
            const c = menu.box.get_theme_node().get_background_color();
            menu.box.set_style(`border-radius: 12px; background-color: rgba(${c.red}, ${c.green}, ${c.blue}, 0.65);`);
        });
        Main.uiGroup.add_style_class_name('bms-popup-surface-dark');
        button.menu.box.add_style_class_name('bms-popup-unblurred');
        Main.panel.addToStatusArea('mbp115-test-gmenu', button, 1, 'left');   // added while the extension is on
        this._gmenu = button;
        await wait(300);   // opened before its first allocation, the menu's pointer gets no position
        const copy = new St.Widget({style_class: 'popup-menu-content', visible: false});   // outside uiGroup: the theme's own
        global.stage.add_child(copy);
        const t = copy.get_theme_node().get_background_color();
        copy.destroy();
        this._gmenuTheme = `background-color: rgba(${t.red}, ${t.green}, ${t.blue}, ${(t.alpha / 255).toFixed(2)});`;
        await this._globalMenuOpen('unblurred');
        button.menu.box.remove_style_class_name('bms-popup-unblurred');
        const style = await this._globalMenuStyle();
        this._check(style.endsWith(', 0.65);'), `global menu: a popup Blur my Shell blurs keeps Global Menu's own (${style})`);
        button.menu.box.add_style_class_name('bms-popup-unblurred');
    }

    async _globalMenuStyle() {
        this._gmenu.menu.open(false);
        await wait(400);
        const style = this._gmenu.menu.box.get_style() ?? '';
        this._gmenu.menu.close(false);
        await wait(200);
        return style;
    }

    async _globalMenuOpen(when) {
        const style = await this._globalMenuStyle();
        this._check(style === `border-radius: 12px; ${this._gmenuTheme}`,
            `global menu, ${when}: the shell theme's background, not Blur my Shell's dark fallback (${style})`);
    }

    // the Apple menu in place of Activities, switchable in panel.conf, gone again with the extension
    async _appleMenu() {
        const button = () => Main.panel.statusArea['mbp115-apple-menu'];
        const activities = Main.panel.statusArea.activities.container;
        const first = () => Main.panel._leftBox.get_first_child();
        this._check(button() && first() === button().container && !activities.visible, 'apple: first in the top bar, Activities hidden');
        const items = button().menu._getMenuItems().filter(i => i.label?.text);
        console.log(`DESKTOP-TEST apple: items ${items.map(i => `${i.label.text}${i.visible ? '' : ' (hidden)'}`).join(' | ')}`);
        const labels = items.map(i => i.label.text);
        this._check(labels[0] === 'About This Computer' && labels.includes('System Settings…') && labels.includes('Restart…') &&
            labels.some(l => l.startsWith('Log Out ')), 'apple: menu items');
        const gicon = button()._icon.gicon;
        const file = gicon instanceof Gio.FileIcon ? gicon.get_file().get_basename() : null;
        this._check(!file || file.endsWith('-symbolic.svg'), `apple: logo ${file ?? 'of the distribution'}`);
        button().menu.open(false);
        await wait(800);
        await this._shot('apple-menu');
        button().menu.close(false);
        this._conf.writeConf(this._conf.PANEL_CONF, {apple_menu: 0});
        await wait(600);
        this._check(!button() && activities.visible, 'apple: switched off, Activities back');
        this._conf.writeConf(this._conf.PANEL_CONF, {apple_menu: null});
        await wait(600);
        this._check(button() && !activities.visible, 'apple: on again');
        Main.extensionManager.disableExtension(UUID);
        await wait(300);
        this._check(!button() && activities.visible, 'apple: disable puts Activities back');
        Main.extensionManager.enableExtension(UUID);
        await wait(1000);
        this._check(button() && first() === button().container && !activities.visible, 'apple: back after enable');
    }

    // Apps with a four-finger pinch-in, only while Touchpad Gesture Customization is on (fake events, stubbed lookups)
    _appsPinch() {
        const apps = ext()._apps, mgr = Main.extensionManager, lookup = mgr.lookup, showApps = Main.overview.showApps;
        let gestures = false, opened = 0;
        mgr.lookup = uuid => uuid === 'touchpad-gesture-customization@coooolapps.com' ? {state: gestures ? 1 : 2}
            : uuid === 'mbp115-spotlight@alexg-78' ? undefined : lookup.call(mgr, uuid);
        Main.overview.showApps = () => opened++;
        const P = Clutter.TouchpadGesturePhase;
        const pinch = (fingers, scale) => [[P.BEGIN, 1], [P.UPDATE, (1 + scale) / 2], [P.UPDATE, scale], [P.END, 0]]
            .forEach(([phase, sc]) => apps._event({type: () => Clutter.EventType.TOUCHPAD_PINCH,
                get_touchpad_gesture_finger_count: () => fingers, get_gesture_phase: () => phase, get_gesture_pinch_scale: () => sc}));
        try {
            this._check(apps._id > 0, 'pinch: event filter added');
            pinch(4, 0.5);
            this._check(opened === 0, 'pinch: nothing without the gesture extension');
            gestures = true;
            pinch(4, 0.5);
            this._check(opened === 1, 'pinch: four fingers together open Apps');
            pinch(3, 0.5);
            this._check(opened === 1, 'pinch: three fingers do nothing');
        } finally {
            mgr.lookup = lookup;
            Main.overview.showApps = showApps;
        }
    }

    // the real settings window (the Extensions app's process), one screenshot per page
    async _prefs() {
        for (const [page, settle] of [['general', 1500], ['bar', 1500], ['changes', 6000]]) {
            this._conf.writeConf(this._conf.PANEL_CONF, {prefs_page: page});
            Main.extensionManager.openExtensionPrefs(UUID, '', {});
            let win = null;
            for (let i = 0; i < 40 && !win; i++) {
                await wait(250);
                win = global.get_window_actors().map(a => a.meta_window).find(w => /mbp115 Desktop/.test(w.get_title() ?? ''));
            }
            this._check(Boolean(win), `settings: window for ${page}`);
            if (!win)
                continue;
            await wait(settle);   // the page Changes lists once mbp115-ui has answered
            await this._shot(`settings-${page}`);
            win.delete(global.get_current_time());
            await wait(800);
        }
    }

    // the page Changes switches a change through its row (changes-page.js runs the page's own code)
    async _changesPage() {
        const launcher = new Gio.SubprocessLauncher({flags: Gio.SubprocessFlags.STDOUT_PIPE | Gio.SubprocessFlags.STDERR_MERGE});
        launcher.setenv('WAYLAND_DISPLAY', GLib.getenv('WAYLAND_DISPLAY') ?? 'wayland-0', false);
        const ui = GLib.build_filenamev([GLib.get_home_dir(), '.local', 'bin', 'mbp115-ui']);
        const proc = launcher.spawnv(['timeout', '60', 'gjs', '-m', `${DIR}/changes-page.js`,
            `${Main.extensionManager.lookup(UUID).path}/lib/pages.js`, ui]);
        const [out] = await proc.communicate_utf8_async(null, null);
        for (const line of (out ?? '').split('\n').filter(l => l.trim()))
            console.log(line.startsWith('CHANGES-TEST') ? `DESKTOP-TEST ${line}` : `changes-page.js: ${line}`);
        this._check(/^CHANGES-TEST PASS$/m.test(out ?? ''), 'changes page: switches mbp115-ui changes');
    }

    async _run() {
        // enabled after the startup animation: that is when the restore used to be skipped
        while (Main.layoutManager._startingUp)
            await wait(100);
        Main.extensionManager.enableExtension(UUID);
        await wait(2000);
        if (!ext()?._reopen)
            throw new Error('mbp115 Desktop not enabled');
        this._conf = await import(`file://${Main.extensionManager.lookup(UUID).path}/lib/conf.js`);   // the extension's own module
        const snapshot = `${GLib.get_user_state_dir()}/mbp115/reopen.json`;
        const windows = await this._reopenRestore(snapshot);
        await this._reopenDialog(snapshot);
        windows.forEach(w => w.delete(global.get_current_time()));
        await wait(800);
        await this._barSize();
        await this._eject();
        await this._globalMenu();
        await this._appleMenu();
        this._appsPinch();
        await this._toggle();   // off and on, as at every lock and unlock
        this._check(Boolean(ext()?._eject && ext()._bar && ext()._apps && ext()._apple && ext()._gmenu), 'enabled again');
        await this._globalMenuOpen('a button that was there before the extension');
        this._gmenu.destroy();
        Main.uiGroup.remove_style_class_name('bms-popup-surface-dark');
        await this._prefs();
        await this._changesPage();
        console.log(`DESKTOP-TEST panel.conf: ${read(this._conf.PANEL_CONF).trim().split('\n').join(' ')}`);
    }
}
