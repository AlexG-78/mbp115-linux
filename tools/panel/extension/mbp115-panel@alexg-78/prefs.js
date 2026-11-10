// MacBook Pro Control - settings window (Extensions app / Extension Manager, or "Settings…" in the menu).
// Everything that is set once lives here, the menu keeps status and the everyday switches. Writes the same
// key=value files as the menu (it applies panel.conf at once; the trackpad library re-reads input.conf by
// itself); root actions go through the same pkexec helpers.
import Adw from 'gi://Adw';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk';

import {ExtensionPreferences, gettext as _} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';
import {BAR_DEFAULTS, INPUT_CONF, PANEL_CONF, readConf, writeConf} from './lib/conf.js';
import {BIN, LIBEXEC, STATE_DIR, lastLines, openTerminal, run} from './lib/proc.js';
import {askReset, changes} from './lib/changes.js';

const CTL = `${LIBEXEC}/mbp115-ctl`;
const BOOTGPU = `${LIBEXEC}/mbp115-bootgpu`;
const TOUCHPAD = 'org.gnome.desktop.peripherals.touchpad';
const UI = GLib.build_filenamev([GLib.get_home_dir(), '.local', 'bin', 'mbp115-ui']);
const CURSOR_TOOL = GLib.build_filenamev([GLib.get_home_dir(), '.local', 'bin', 'mbp115-cursor']);
const CURSORS = [['MacTahoe-cursors', 'MacTahoe-dark-cursors'], ['mbp115-macos-cursors', 'mbp115-macos-white-cursors']];   // style: [black, white]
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
    const row = new Adw.ButtonRow({title, end_icon_name: 'adw-external-link-symbolic'});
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
            this._changes(window), this._updates(), this._diagnostics()])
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
        confSwitch(group(page, _('Log Out, Restart and Power Off')), _('Reopen Windows at Login'), null, PANEL_CONF, 'reopen', true);
        this._menuBar(page);
        return page;
    }

    _menuBar(page) {
        const g = group(page, _('Menu Bar'));
        const conf = readConf(PANEL_CONF);
        const rows = [[_('Icon Size (px)'), 'bar_icons', 14, 28], [_('Text Size (pt)'), 'bar_text', 9, 16]].map(([title, key, lower, upper]) => {
            const row = new Adw.SpinRow({title, adjustment: new Gtk.Adjustment({lower, upper, step_increment: 1, page_increment: 2})});
            row.value = Number(conf[key]) || BAR_DEFAULTS[key];
            row.connect('notify::value', () => writeConf(PANEL_CONF, {[key]: row.value}));
            g.add(row);
            return [row, key];
        });
        const reset = new Adw.ButtonRow({title: _('Reset')});
        reset.connect('activated', () => rows.forEach(([row, key]) => (row.value = BAR_DEFAULTS[key])));
        g.add(reset);
    }

    _graphics(window) {
        const page = new Adw.PreferencesPage({name: 'graphics', title: _('Graphics'), icon_name: 'video-display-symbolic'});
        const dgpu = radeon();
        const g = group(page, _('Discrete Graphics'), 'AMD Radeon R9 M370X');
        const off = new Adw.SwitchRow({title: _('Off at Startup')});
        run(['systemctl', 'is-enabled', 'mbp115-dgpu-off.service']).then(r => {
            off.active = r.out === 'enabled';
            guarded(off, 'active', window, on => run(['pkexec', CTL, 'auto-off', on ? 'on' : 'off']));
        });
        g.add(off);
        confSwitch(g, _('Hint on Battery'), _('After 10 minutes on battery with the Radeon on.'),
            PANEL_CONF, 'radeon_battery_warn', true);

        const boot = group(page, _('Startup GPU'), _('Takes effect after the next restart.'));
        const choice = new Adw.ComboRow({title: _('Drive the Screen With'), model: Gtk.StringList.new(['Intel', 'Radeon'])});
        // chosen in this boot and not in effect yet; the boot id makes it end with the restart
        const [chosen, bootId] = (readFile(`${STATE_DIR}/bootgpu-pending`) ?? '').split(' ');
        const pending = bootId === readFile('/proc/sys/kernel/random/boot_id') ? chosen : null;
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
                ? _('Takes effect after a restart. The Radeon then stays on.')
                : _('Takes effect after a restart. If the screen stays black: in GRUB press e, add mbp115.gpu=dgpu to the linux line, press F10.'),
        });
        dialog.add_response('cancel', _('Cancel'));
        dialog.add_response('later', _('Restart Later'));
        dialog.add_response('now', _('Restart Now'));
        dialog.set_response_appearance('now', Adw.ResponseAppearance.SUGGESTED);
        dialog.default_response = dialog.close_response = 'cancel';   // Esc must not change the firmware variable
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
                GLib.file_set_contents(`${STATE_DIR}/bootgpu-pending`, `${target} ${readFile('/proc/sys/kernel/random/boot_id')}`);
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
        const speed = new Adw.SpinRow({title: _('Tracking Speed'), digits: 2, adjustment: new Gtk.Adjustment({lower: 0.5, upper: 2.0, step_increment: 0.05, page_increment: 0.25})});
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
        this._pointerLook(page, window);

        const scrolling = group(page, _('Scrolling'));
        const factor = new Adw.SpinRow({title: _('Scroll Speed'), digits: 2,
            adjustment: new Gtk.Adjustment({lower: 0.1, upper: 1.5, step_increment: 0.05, page_increment: 0.1})});
        factor.value = Number(conf.scroll ?? '1') || 1;
        factor.connect('notify::value', () => writeConf(INPUT_CONF, {scroll: factor.value.toFixed(2)}));
        scrolling.add(factor);
        confSwitch(scrolling, _('macOS Scroll Acceleration'), null, INPUT_CONF, 'scroll_accel', true);

        const gestures = group(page, _('Gestures'));
        const drag = new Adw.SwitchRow({title: _('Three-Finger Drag'),
            subtitle: _('Workspace and overview gestures then use four fingers.')});
        drag.active = conf.drag3 !== '0';
        guarded(drag, 'active', window, on => run([`${BIN}/mbp115-touchpad`, 'drag', on ? 'on' : 'off']));
        gestures.add(drag);
        pointer.visible = scrolling.visible = gestures.visible = GLib.file_test(`${BIN}/mbp115-touchpad`, GLib.FileTest.EXISTS);   // the touchpad step is optional

        const more = group(page, null, _('Tap to click, natural scrolling and secondary click are in GNOME Settings.'));
        const link = new Adw.ButtonRow({title: _('Trackpad Settings…'), end_icon_name: 'adw-external-link-symbolic'});
        link.connect('activated', () => run(['gnome-control-center', 'mouse']));
        more.add(link);
        return page;
    }

    _pointerLook(page, window) {
        if (!GLib.file_test(`${GLib.get_user_data_dir()}/icons/${CURSORS[0][0]}`, GLib.FileTest.IS_DIR))
            return;   // the theme step is optional
        const iface = new Gio.Settings({schema_id: 'org.gnome.desktop.interface'});
        const g = group(page, _('Pointer Appearance'));
        const style = new Adw.ComboRow({title: _('Style'), model: Gtk.StringList.new(['MacTahoe', _('Classic macOS')])});
        const color = new Adw.ComboRow({title: _('Color'), model: Gtk.StringList.new([_('Black'), _('White')])});
        const scale = new Adw.SpinRow({title: _('Scale (%)'),
            adjustment: new Gtk.Adjustment({lower: 50, upper: 400, step_increment: 5, page_increment: 25})});
        // 100 % = cursor-size 24, GNOME's default; a whole-number size reads back as the same 5 % step
        scale.value = Math.round(iface.get_int('cursor-size') / 1.2) * 5;
        scale.connect('notify::value', () => iface.set_int('cursor-size', Math.round(scale.value * 0.24)));
        const show = () => {
            const name = iface.get_string('cursor-theme');
            const s = CURSORS.findIndex(pair => pair.includes(name));
            style.subtitle = s < 0 ? name : '';   // a theme set elsewhere
            if (s >= 0) {
                style.selected = s;
                color.selected = CURSORS[s].indexOf(name);
            }
        };
        show();
        let last = [style.selected, color.selected];   // what a failed download goes back to
        let restoring = false;
        const apply = async () => {
            const name = CURSORS[style.selected][color.selected];
            if (restoring || name === iface.get_string('cursor-theme'))
                return;
            if (style.selected === 1) {   // downloaded when first chosen
                g.sensitive = false;
                style.subtitle = _('Downloading…');
                const r = await run([CURSOR_TOOL, 'install']);
                g.sensitive = true;
                if (!r.ok) {
                    window.add_toast(new Adw.Toast({title: lastLines(r.out, 1) || _('That did not work.')}));
                    restoring = true;
                    [style.selected, color.selected] = last;
                    restoring = false;
                    show();
                    return;
                }
            }
            iface.set_string('cursor-theme', name);
            last = [style.selected, color.selected];
            show();
        };
        style.connect('notify::selected', apply);
        color.connect('notify::selected', apply);
        g.add(style);
        g.add(color);
        g.add(scale);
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
        // like macOS: off after some seconds without typing or pointing, back on with the next input
        const light = group(page, _('Keyboard Backlight'));
        const secs = [5, 10, 30, 60, 300, 0];
        const idle = new Adw.ComboRow({title: _('Turn Off After Inactivity'),
            model: Gtk.StringList.new([_('5 Seconds'), _('10 Seconds'), _('30 Seconds'), _('1 Minute'), _('5 Minutes'), _('Never')])});
        idle.selected = Math.max(0, secs.indexOf(Number(readConf(PANEL_CONF).kbd_idle ?? 10)));
        idle.connect('notify::selected', () => writeConf(PANEL_CONF, {kbd_idle: secs[idle.selected]}));
        light.add(idle);
        return page;
    }

    // every change the kit made to the desktop, each one switchable (tools/ui/mbp115-ui keeps the user's values
    // and choices; setup leaves a change alone once it is switched off here or changed by the user)
    _changes(window) {
        const page = new Adw.PreferencesPage({name: 'changes', title: _('Changes'),
            icon_name: 'preferences-desktop-appearance-symbolic'});
        const {groups, texts} = changes(_);
        const intro = group(page, null, _('Off restores your previous setting.'));
        if (!GLib.file_test(UI, GLib.FileTest.IS_EXECUTABLE)) {
            intro.description = _('Run MacBook Pro Setup first.');
            return page;
        }
        const rows = {}, admins = {}, applied = {}, made = {};
        let syncing = false;
        const parse = out => out.split('\n').filter(l => l.includes('\t')).map(l => {
            const [id, grp, state, choice, title, kind] = l.split('\t');
            return {id, grp, state, choice, title, kind};
        });
        // changes made by a setup step (with administrator rights, or Thunderbird's profile): it runs in a terminal,
        // lists and asks first
        const showAdmin = ([row, button], c) => {
            applied[c.id] = c.state === 'kit';
            button.label = applied[c.id] ? _('Restore…') : _('Apply…');
            row.subtitle = `${texts[c.id]?.[1] ?? ''} ${c.kind === 'step' ? _('Opens a terminal (quit Thunderbird first)')
                : _('Opens a terminal (sudo)')}`;
        };
        const show = (row, c) => {
            syncing = true;
            row.active = ['kit', 'update', 'changed'].includes(c.state);   // parameters the user changed: still on
            syncing = false;
            row.sensitive = c.state !== 'na';
            row.reset.visible = c.state === 'changed';
            // the extension it works through: switching on installs it (GNOME asks) or turns it on
            const ext = {'shell-dark': 'User Themes', 'banners': 'Notification Configurator', 'dhruva': 'Dhruva', 'global-menu': 'Global Menu', 'gestures': 'Touchpad Gesture Customization', 'clock-right': 'Move Clock', 'desk-disks': 'Desktop Icons'}[c.id] ?? 'Blur my Shell';
            row.subtitle = c.state === 'changed' ? _('Own settings')
                : c.state === 'na' ? (c.grp === 'dock' ? _('Needs Ubuntu Dock') : c.id === 'lock-prompt' ? _('Needs %s').replace('%s', _('Boot Logo and Login Screen')) : _('Needs the MacTahoe theme'))
                    : c.state === 'missing' ? _('Needs %s').replace('%s', ext)
                        : (texts[c.id]?.[1] ?? '');
        };
        const refresh = async () => {
            for (const c of parse((await run([UI, 'list'])).out)) {
                if (rows[c.id])
                    show(rows[c.id], c);
                else if (admins[c.id])
                    showAdmin(admins[c.id], c);
            }
        };
        // a terminal ran: read the states again when the window is back in front
        window.connect('notify::is-active', () => window.is_active && refresh());
        const toggle = async (row, id) => {
            if (syncing)
                return;
            const on = row.active;
            const r = await run([UI, on ? 'apply' : 'revert', id]);
            await refresh();
            if (!r.ok) {
                window.add_toast(new Adw.Toast({title: lastLines(r.out, 1) || _('That did not work.')}));
                return;
            }
            const toast = new Adw.Toast({title: on ? _('Switched on') : _('Previous setting restored'), button_label: _('Undo')});
            toast.connect('button-clicked', () => (row.active = !on));
            window.add_toast(toast);
        };
        run([UI, 'list']).then(r => {
            for (const c of parse(r.out)) {
                const step = c.kind === 'admin' || c.kind === 'step';
                if (step && c.state === 'na')
                    continue;
                made[c.grp] ??= group(page, groups[c.grp] ?? c.grp);
                if (step) {
                    const row = new Adw.ActionRow({title: texts[c.id]?.[0] ?? c.title, use_markup: false});   // '</>' in a text
                    const button = new Gtk.Button({valign: Gtk.Align.CENTER});
                    button.connect('clicked', () => openTerminal(`'${UI}' ${applied[c.id] ? 'revert' : 'apply'} ${c.id}`));
                    row.add_suffix(button);
                    admins[c.id] = [row, button];
                    showAdmin(admins[c.id], c);
                    made[c.grp].add(row);
                    continue;
                }
                const row = new Adw.SwitchRow({title: texts[c.id]?.[0] ?? c.title, use_markup: false});
                row.reset = new Gtk.Button({label: _('Reset…'), valign: Gtk.Align.CENTER, css_classes: ['flat']});
                row.reset.connect('clicked', () => askReset(_, window, UI, run, c.id, row.title, async r => {
                    await refresh();
                    window.add_toast(new Adw.Toast({title: r.ok ? _('Reset to the kit’s values') : lastLines(r.out, 1) || _('That did not work.')}));
                }));
                row.add_suffix(row.reset);
                row.reset.get_parent().reorder_child_after(row.reset, null);   // left of the switch, so the switches stay in line
                show(row, c);
                row.connect('notify::active', () => toggle(row, c.id));
                made[c.grp].add(row);
                rows[c.id] = row;
            }
            const all = group(page, null);
            const restore = new Adw.ButtonRow({title: _('Restore All Previous Settings…')});
            restore.add_css_class('destructive-action');
            restore.connect('activated', () => this._askRestore(window, refresh));
            all.add(restore);
        }).catch(e => console.error(`mbp115-panel: Changes page: ${e.message}`));
        return page;
    }

    _askRestore(window, refresh) {
        const dialog = new Adw.AlertDialog({heading: _('Restore All Previous Settings?'),
            body: _('Changes with a switch go back to your previous settings.')});
        dialog.add_response('cancel', _('Cancel'));
        dialog.add_response('restore', _('Restore'));
        dialog.set_response_appearance('restore', Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.default_response = 'cancel';
        dialog.close_response = 'cancel';
        dialog.connect('response', async (_d, response) => {
            if (response !== 'restore')
                return;
            const r = await run([UI, 'revert', '--all']);
            await refresh();
            window.add_toast(new Adw.Toast({title: r.ok ? _('Your previous settings are back.') : lastLines(r.out, 1) || _('That did not work.')}));
        });
        dialog.present(window);
    }

    _updates() {
        const page = new Adw.PreferencesPage({name: 'updates', title: _('Updates'), icon_name: 'software-update-available-symbolic'});
        const g = group(page, _('Kernel'), _('The Ubuntu kernel with the MacBook patches.'));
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
