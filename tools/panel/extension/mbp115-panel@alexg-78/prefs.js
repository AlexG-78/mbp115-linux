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
const UI = GLib.build_filenamev([GLib.get_home_dir(), '.local', 'bin', 'mbp115-ui']);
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
        // like macOS: off after some seconds without typing or pointing, back on with the next input
        const light = group(page, _('Keyboard Backlight'));
        const secs = [5, 10, 30, 60, 300, 0];
        const idle = new Adw.ComboRow({title: _('Turn Off After Inactivity'), subtitle: _('Saves power; any key or touch turns it back on.'),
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
        const groups = {
            menubar: _('Menu Bar and Menus'), quicksettings: _('Quick Settings'), windows: _('Windows'), dock: _('Dock'), desktop: _('Desktop'),
            notifications: _('Notifications'), lockscreen: _('Lock Screen'), startup: _('Startup and Login'),
            keyboard: _('Keyboard'), colours: _('Colours and Sounds'), apps: _('Apps'),
        };
        const texts = {
            'shell-dark': [_('Dark Menus and Quick Settings'), _('White text on dark glass, in the light and the dark style.')],
            'menus-glass': [_('Glass Behind Menus'), _('Blur my Shell keeps the theme’s look and uses dark glass.')],
            'menubar-glass': [_('Frosted Menu Bar'), _('Dark and blurred; no blur behind app windows (Blur my Shell).')],
            'quick-settings': [_('Control Center Layout'), _('Even tiles with rounded corners.')],
            'titlebars': [_('Slim Title Bars'), _('36 instead of 48 pixels. Apps pick it up after a restart.')],
            'buttons': [_('Window Buttons on the Left'), _('Close, minimize, maximize.')],
            'dock': [_('Dock at the Bottom'), _('Centred; hides when a window needs the room.')],
            'global-menu': [_('App Menus in the Menu Bar'), _('File, Edit, View… of the active app, like macOS (Global Menu).')],
            'dhruva': [_('Dhruva Dock'), _('Instead of Ubuntu Dock: like the macOS Dock, icons close together. Spacing, size and magnification in Dhruva’s settings.')],
            'badges': [_('Red Badges'), _('Unread counts on dock icons in red.')],
            'dock-glass': [_('Glass Dock'), _('Blurs the windows behind it (Blur my Shell).')],
            'desk-disks': [_('Disks on the Desktop'), _('Memory cards and USB disks show up on the desktop, like in the Finder. Right-click to eject (Desktop Icons).')],
            'banners': [_('Banners Top Right'), _('Gone after 5 seconds, also when you were away (Notification Configurator).')],
            'lock-notify': [_('No Banners on the Lock Screen'), _('They turned the screen back on. They wait in the list until you unlock.')],
            'lock-sharp': [_('Sharp Desktop Picture'), _('Instead of blurred and darkened (Blur my Shell).')],
            'f3f4': [_('Mission Control and Launchpad Keys'), _('F3 opens the overview, F4 all apps.')],
            'accent': [_('Blue Accent Colour'), _('Only replaces Ubuntu’s orange.')],
            'sound': [_('elementary Sounds'), _('Only replaces the default sounds.')],
            'boot-logo': [_('Boot Logo'), _('Black with the logo and a thin progress bar.')],
            'login-screen': [_('Login Screen'), _('Your desktop picture, avatar and field as on the lock screen.')],
            'mac-keyboard': [_('Mac Keyboard'), _('⌘ for app shortcuts and copy and paste (keyd), Mac shortcuts in GNOME.')],
            'iso-keys': [_('ISO Keys'), _('^/° and </> where they are printed.')],
            'mail': [_('Thunderbird Like Mail'), _('Grey sidebar, plain message list with blue dots, icon toolbar.')],
        };
        const intro = group(page, null, _('What the kit changed on your desktop. Switch a change off to get your previous setting back; setup then leaves it off.'));
        if (!GLib.file_test(UI, GLib.FileTest.IS_EXECUTABLE)) {
            intro.description = _('Run the kit’s setup (panel or theme step) to see the changes here.');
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
            row.subtitle = `${texts[c.id]?.[1] ?? ''} ${c.kind === 'step' ? _('Quit Thunderbird first: opens a terminal.')
                : _('Needs administrator rights: opens a terminal.')}`;
        };
        const show = (row, c) => {
            syncing = true;
            row.active = c.state === 'kit' || c.state === 'update';
            syncing = false;
            row.sensitive = c.state !== 'na';
            // the extension it works through: switching on installs it (GNOME asks) or turns it on
            const ext = {'shell-dark': 'User Themes', 'banners': 'Notification Configurator', 'dhruva': 'Dhruva', 'global-menu': 'Global Menu'}[c.id] ?? 'Blur my Shell';
            row.subtitle = c.state === 'changed' ? _('Changed by you. Switch on to use the kit’s setting again.')
                : c.state === 'na' ? (c.grp === 'dock' ? _('Not available while Dhruva replaces Ubuntu Dock.') : _('Not available: the theme it needs is missing.'))
                    : c.state === 'missing' ? _('Needs %s: switching on installs or turns it on.').replace('%s', ext)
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
            const toast = new Adw.Toast({title: on ? _('Switched on.') : _('Your previous setting is back.'), button_label: _('Undo')});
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
            body: _('Every change with a switch goes back to your previous setting. You can switch each one on again. Changes that need administrator rights stay as they are.')});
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
