// MacBook Pro Control - settings window (Extensions app / Extension Manager, or "Settings…" in the menu).
// Everything that is set once lives here, the menu keeps status and the everyday switches. Writes the same
// key=value files as the menu (it applies panel.conf at once; the trackpad library re-reads input.conf by
// itself); root actions go through the same pkexec helpers.
import Adw from 'gi://Adw';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk';

import {ExtensionPreferences, gettext as _} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';
import {INPUT_CONF, PANEL_CONF, readConf, writeConf} from './lib/conf.js';
import {BIN, LIBEXEC, STATE_DIR, lastLines, openTerminal, run} from './lib/proc.js';

const CTL = `${LIBEXEC}/mbp115-ctl`;
const BOOTGPU = `${LIBEXEC}/mbp115-bootgpu`;
const TOUCHPAD = 'org.gnome.desktop.peripherals.touchpad';
const KEYS = 'org.gnome.shell.keybindings';
const SPOTLIGHT = 'mbp115-spotlight@alexg-78';
const decoder = new TextDecoder();

function readFile(path) {
    try {
        return decoder.decode(GLib.file_get_contents(path)[1]).trim();
    } catch {
        return null;
    }
}

function radeon() {   // sysfs dir of the AMD GPU, or null
    try {
        const dir = Gio.File.new_for_path('/sys/bus/pci/devices').enumerate_children('standard::name', 0, null);
        for (let info; (info = dir.next_file(null));) {
            const p = `/sys/bus/pci/devices/${info.get_name()}`;
            if (readFile(`${p}/vendor`) === '0x1002' && (readFile(`${p}/class`) ?? '').startsWith('0x03'))
                return p;
        }
    } catch {}
    return null;
}

function group(page, title, description = null) {
    const g = new Adw.PreferencesGroup({title, description});
    page.add(g);
    return g;
}

function confSwitch(g, title, subtitle, path, key, defaultOn) {
    const row = new Adw.SwitchRow({title, subtitle: subtitle ?? ''});
    const v = readConf(path)[key];
    row.active = v === undefined ? defaultOn : v !== '0';
    row.connect('notify::active', () => writeConf(path, {[key]: row.active ? 1 : 0}));
    g.add(row);
    return row;
}

function terminalRow(g, title, command) {
    const row = new Adw.ButtonRow({title, end_icon_name: 'go-next-symbolic'});
    row.connect('activated', () => openTerminal(command));
    g.add(row);
    return row;
}

// a switch or combo whose change runs a command: on failure it goes back and a toast says why
function guarded(row, prop, window, apply) {
    let reverting = false;
    row.connect(`notify::${prop}`, async () => {
        if (reverting)
            return;
        const before = !row[prop];
        const r = await apply(row[prop]);
        if (r && !r.ok && r.status !== 126) {   // 126: the password dialog was dismissed
            window.add_toast(new Adw.Toast({title: lastLines(r.out, 1) || _('That did not work.')}));
        }
        if (r && !r.ok && prop === 'active') {
            reverting = true;
            row.active = before;
            reverting = false;
        }
    });
}

export default class MacBookProControlPrefs extends ExtensionPreferences {
    fillPreferencesWindow(window) {
        window.set_default_size(720, 720);
        window.search_enabled = true;
        for (const page of [this._general(), this._graphics(window), this._trackpad(window), this._keyboard(window),
            this._updates(), this._diagnostics()])
            window.add(page);
        // open on the page used last, like macOS settings
        const last = readConf(PANEL_CONF).prefs_page;
        if (last)
            window.visible_page_name = last;
        window.connect('notify::visible-page-name', () => writeConf(PANEL_CONF, {prefs_page: window.visible_page_name}));
    }

    _general() {
        const page = new Adw.PreferencesPage({name: 'general', title: _('General'), icon_name: 'preferences-system-symbolic'});
        const light = group(page, _('Automatic Brightness'), _('Follows the light sensor of the Mac.'));
        confSwitch(light, _('Screen'), null, PANEL_CONF, 'auto_screen', false);
        confSwitch(light, _('Keyboard Backlight'), null, PANEL_CONF, 'auto_kbd', false);
        return page;
    }

    _graphics(window) {
        const page = new Adw.PreferencesPage({name: 'graphics', title: _('Graphics'), icon_name: 'video-display-symbolic'});
        const dgpu = radeon();
        const g = group(page, _('Discrete Graphics'), 'AMD Radeon R9 M370X');
        const off = new Adw.SwitchRow({title: _('Off at Startup'), subtitle: _('Saves power; switch it on in the menu when needed.')});
        run(['systemctl', 'is-enabled', 'mbp115-dgpu-off.service']).then(r => {
            off.active = r.out === 'enabled';
            guarded(off, 'active', window, on => run(['pkexec', CTL, 'auto-off', on ? 'on' : 'off']));
        });
        g.add(off);
        confSwitch(g, _('Hint on Battery'), _('After 10 minutes on battery with the Radeon on.'),
            PANEL_CONF, 'radeon_battery_warn', true);

        const boot = group(page, _('Startup GPU'), _('The GPU that drives the screen. Takes effect after a restart.'));
        const choice = new Adw.ComboRow({title: _('Drive the Screen With'), subtitle: _('Intel runs cooler and longer on battery.'),
            model: Gtk.StringList.new(['Intel', 'Radeon'])});
        const pending = readFile(`${STATE_DIR}/bootgpu-pending`);
        let current = pending ?? (dgpu && readFile(`${dgpu}/boot_vga`) === '1' ? 'dgpu' : 'igpu');
        choice.selected = current === 'dgpu' ? 1 : 0;
        choice.connect('notify::selected', () => {
            const target = choice.selected === 1 ? 'dgpu' : 'igpu';
            if (target !== current)
                this._askBootGpu(window, choice, target, () => (current = target));
        });
        boot.add(choice);
        if (!dgpu)
            page.sensitive = false;
        return page;
    }

    _askBootGpu(window, choice, target, done) {
        const toRadeon = target === 'dgpu';
        const dialog = new Adw.AlertDialog({
            heading: toRadeon ? _('Start on the Radeon?') : _('Start on Intel?'),
            body: toRadeon
                ? _('After a restart the Radeon drives the screen. It then cannot be turned off, uses more power and makes the Mac warmer.')
                : _('After a restart Intel drives the screen: cooler and longer battery life, the Radeon stays available on demand. If the screen stays black: in the GRUB menu press e, add mbp115.gpu=dgpu to the linux line and press F10.'),
        });
        dialog.add_response('cancel', _('Cancel'));
        dialog.add_response('later', _('Restart Later'));
        dialog.add_response('now', _('Restart Now'));
        dialog.set_response_appearance('now', Adw.ResponseAppearance.SUGGESTED);
        dialog.connect('response', async (_d, response) => {
            if (response === 'cancel') {
                choice.selected = target === 'dgpu' ? 0 : 1;
                return;
            }
            const r = await run(['pkexec', BOOTGPU, target]);
            if (!r.ok) {
                choice.selected = target === 'dgpu' ? 0 : 1;
                if (r.status !== 126)
                    window.add_toast(new Adw.Toast({title: lastLines(r.out, 1) || _('That did not work.')}));
                return;
            }
            done();
            try {
                GLib.mkdir_with_parents(STATE_DIR, 0o755);
                GLib.file_set_contents(`${STATE_DIR}/bootgpu-pending`, target);
            } catch {}
            if (response === 'now')
                run(['gnome-session-quit', '--reboot']);
            else
                window.add_toast(new Adw.Toast({title: _('Takes effect after the next restart.')}));
        });
        dialog.present(window);
    }

    _trackpad(window) {
        const page = new Adw.PreferencesPage({name: 'trackpad', title: _('Trackpad'), icon_name: 'input-touchpad-symbolic'});
        const tp = new Gio.Settings({schema_id: TOUCHPAD});
        const conf = readConf(INPUT_CONF);

        const pointer = group(page, _('Pointer'));
        const curve = new Adw.ComboRow({title: _('Acceleration'), model: Gtk.StringList.new([_('macOS'), _('GNOME')])});
        curve.selected = tp.get_string('accel-profile') === 'custom' ? 0 : 1;
        const speed = new Adw.SpinRow({title: _('Tracking Speed'), subtitle: _('With macOS acceleration; GNOME has its own in Settings.'),
            digits: 2, adjustment: new Gtk.Adjustment({lower: 0.5, upper: 2.0, step_increment: 0.05, page_increment: 0.25})});
        speed.value = Number(conf.pointer_factor ?? '') || 1;
        speed.sensitive = curve.selected === 0;
        const applyPointer = () => {
            speed.sensitive = curve.selected === 0;
            run([`${BIN}/mbp115-touchpad`, 'pointer', ...curve.selected === 0 ? ['mac', speed.value.toFixed(2)] : ['default']]);
        };
        curve.connect('notify::selected', applyPointer);
        let timer = 0;   // a spin row fires for every step; apply once it rests
        speed.connect('notify::value', () => {
            if (timer)
                GLib.Source.remove(timer);
            timer = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 400, () => {
                timer = 0;
                applyPointer();
                return GLib.SOURCE_REMOVE;
            });
        });
        pointer.add(curve);
        pointer.add(speed);

        const scrolling = group(page, _('Scrolling'), _('The same for every app. Chrome and Electron apps scroll a bit farther.'));
        const factor = new Adw.SpinRow({title: _('Scroll Speed'), digits: 2,
            adjustment: new Gtk.Adjustment({lower: 0.1, upper: 1.5, step_increment: 0.05, page_increment: 0.1})});
        factor.value = Number(conf.scroll ?? '1') || 1;
        factor.connect('notify::value', () => writeConf(INPUT_CONF, {scroll: factor.value.toFixed(2)}));
        scrolling.add(factor);
        confSwitch(scrolling, _('macOS Scroll Acceleration'), _('Slow movements scroll precisely, fast ones go farther.'),
            INPUT_CONF, 'scroll_accel', true);

        const gestures = group(page, _('Gestures'));
        const drag = new Adw.SwitchRow({title: _('Three-Finger Drag'),
            subtitle: _('Workspace and overview gestures then use four fingers.')});
        drag.active = conf.drag3 !== '0';
        guarded(drag, 'active', window, on => run([`${BIN}/mbp115-touchpad`, 'drag', on ? 'on' : 'off']));
        gestures.add(drag);

        const more = group(page, null, _('Tap to click, natural scrolling and secondary click are in GNOME Settings.'));
        const link = new Adw.ButtonRow({title: _('Trackpad Settings…'), end_icon_name: 'adw-external-link-symbolic'});
        link.connect('activated', () => run(['gnome-control-center', 'mouse']));
        more.add(link);
        return page;
    }

    _keyboard(window) {
        const page = new Adw.PreferencesPage({name: 'keyboard', title: _('Keyboard'), icon_name: 'input-keyboard-symbolic'});
        const g = group(page, _('Function Keys'));
        const fn = new Adw.ComboRow({title: _('F1–F12 Keys'),
            model: Gtk.StringList.new([_('Media keys first (Fn + F1 for F1)'), _('F1–F12 first (Fn + F1 for brightness)'),
                _('Automatic')])});
        const modes = ['1', '2', '3'];
        fn.selected = Math.max(0, modes.indexOf(readFile('/sys/module/hid_apple/parameters/fnmode')));
        let reverting = false, current = fn.selected;
        fn.connect('notify::selected', async () => {
            if (reverting)
                return;
            const r = await run(['pkexec', CTL, 'fnmode', modes[fn.selected]]);
            if (r.ok) {
                current = fn.selected;
                return;
            }
            reverting = true;
            fn.selected = current;
            reverting = false;
            if (r.status !== 126)
                window.add_toast(new Adw.Toast({title: lastLines(r.out, 1) || _('That did not work.')}));
        });
        g.add(fn);

        // F3 = Mission Control (overview), F4 = Launchpad (app grid), unless Spotlight Search owns F4
        const keys = new Gio.Settings({schema_id: KEYS});
        const pairs = () => {
            const spotlight = new Gio.Settings({schema_id: 'org.gnome.shell'}).get_strv('enabled-extensions').includes(SPOTLIGHT);
            return [['toggle-overview', 'XF86LaunchA'], ...spotlight ? [] : [['toggle-application-view', 'XF86LaunchB']]];
        };
        const launch = new Adw.SwitchRow({title: _('Mission Control and Launchpad Keys'),
            subtitle: _('F3 opens the overview, F4 all apps.')});
        launch.active = pairs().every(([key, sym]) => keys.get_strv(key).includes(sym));
        launch.connect('notify::active', () => {
            for (const [key, sym] of pairs()) {
                const cur = keys.get_strv(key).filter(s => s !== sym);
                keys.set_strv(key, launch.active ? [...cur, sym] : cur);
            }
        });
        g.add(launch);
        return page;
    }

    _updates() {
        const page = new Adw.PreferencesPage({name: 'updates', title: _('Updates'), icon_name: 'software-update-available-symbolic'});
        const g = group(page, _('Kernel'), _('The Ubuntu kernel with the MacBook patches. Nothing is built or installed without asking.'));
        const rows = {};
        for (const [key, title] of [['running', _('Running')], ['patched (-mbp)', _('Patched')],
            ['Ubuntu installed', _('Ubuntu')], ['Ubuntu archive', _('Available')]]) {
            rows[key] = new Adw.ActionRow({title, subtitle: '…', subtitle_selectable: true});
            rows[key].add_css_class('property');
            g.add(rows[key]);
        }
        const notify = new Adw.SwitchRow({title: _('Update Notifications'), subtitle: _('Once a day when Ubuntu has a newer kernel.')});
        g.add(notify);
        terminalRow(g, _('Build Kernel…'), `${BIN}/mbp115-kernel build`);
        run([`${BIN}/mbp115-kernel`, 'status']).then(st => {
            const values = {};
            for (const line of st.out.split('\n'))
                values[line.slice(0, 20).trim()] = line.slice(20).trim();
            for (const [key, row] of Object.entries(rows))
                row.subtitle = values[key] || '–';
            notify.active = !/notifications off/.test(values.watcher ?? '');
            notify.connect('notify::active', () => run([`${BIN}/mbp115-kernel`, 'watch', notify.active ? 'on' : 'off']));
        });
        return page;
    }

    _diagnostics() {
        const page = new Adw.PreferencesPage({name: 'diagnostics', title: _('Diagnostics'), icon_name: 'utilities-terminal-symbolic'});
        const g = group(page, _('Checks'), _('Each opens a terminal and shows the report.'));
        terminalRow(g, _('System Check…'), `${BIN}/mbp115-check`);
        terminalRow(g, _('Suspend Test…'), `${BIN}/mbp115-check --sleep`);
        terminalRow(g, _('Hibernate Test…'), `${BIN}/mbp115-check --hibernate`);
        terminalRow(g, _('Logs of the Previous Start…'), `${BIN}/mbp115-check --logs -b -1`);
        return page;
    }
}
