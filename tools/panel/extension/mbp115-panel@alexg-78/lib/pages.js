// Settings window parts that MacBook Pro Control and mbp115 Desktop share: the groups for logging out and the menu
// bar, and the page Changes. _ is the caller's gettext (domain mbp115-panel). Not for the shell: it needs Adw.
import Adw from 'gi://Adw';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk';

import {askReset, changes} from './changes.js';
import {BAR_DEFAULTS, PANEL_CONF, readConf, writeConf} from './conf.js';
import {lastLines, openTerminal, run} from './proc.js';

const UI = GLib.build_filenamev([GLib.get_home_dir(), '.local', 'bin', 'mbp115-ui']);

export function group(page, title, description = null) {
    const g = new Adw.PreferencesGroup({title, description});
    page.add(g);
    return g;
}

export function confSwitch(g, title, subtitle, path, key, defaultOn) {
    const row = new Adw.SwitchRow({title, subtitle: subtitle ?? ''});
    const v = readConf(path)[key];
    row.active = v === undefined ? defaultOn : v !== '0';
    row.connect('notify::active', () => writeConf(path, {[key]: row.active ? 1 : 0}));
    g.add(row);
    return row;
}

// page General: reopen windows (lib/reopen.js), the Apple menu (lib/applemenu.js) and the size of the top bar
// (lib/bar.js), all in panel.conf
export function sessionGroups(_, page) {
    confSwitch(group(page, _('Log Out, Restart and Power Off')), _('Reopen Windows at Login'), null, PANEL_CONF, 'reopen', true);
    const g = group(page, _('Menu Bar'));
    confSwitch(g, _('Apple Menu'), _('Instead of Activities at the left end'), PANEL_CONF, 'apple_menu', true);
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

// every change the kit made to the desktop, each one switchable (tools/ui/mbp115-ui keeps the user's values
// and choices; setup leaves a change alone once it is switched off here or changed by the user)
//   ui: mbp115-ui to run, hide: ids not shown, missing: what to do when mbp115-ui is not installed
export function changesPage(_, window, {ui = UI, hide = [], missing = _('Run MacBook Pro Setup first.')} = {}) {
    const page = new Adw.PreferencesPage({name: 'changes', title: _('Changes'),
        icon_name: 'preferences-desktop-appearance-symbolic'});
    const {groups, texts} = changes(_);
    const intro = group(page, null, _('Off restores your previous setting.'));
    if (!GLib.file_test(ui, GLib.FileTest.IS_EXECUTABLE)) {
        intro.description = missing;
        return page;
    }
    const rows = {}, admins = {}, applied = {}, made = {};
    let syncing = false;
    const parse = out => out.split('\n').filter(l => l.includes('\t')).map(l => {
        const [id, grp, state, choice, title, kind] = l.split('\t');
        return {id, grp, state, choice, title, kind};
    }).filter(c => !hide.includes(c.id));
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
        for (const c of parse((await run([ui, 'list'])).out)) {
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
        const r = await run([ui, on ? 'apply' : 'revert', id]);
        await refresh();
        if (!r.ok) {
            window.add_toast(new Adw.Toast({title: lastLines(r.out, 1) || _('That did not work.')}));
            return;
        }
        const toast = new Adw.Toast({title: on ? _('Switched on') : _('Previous setting restored'), button_label: _('Undo')});
        toast.connect('button-clicked', () => (row.active = !on));
        window.add_toast(toast);
    };
    run([ui, 'list']).then(r => {
        for (const c of parse(r.out)) {
            const step = c.kind === 'admin' || c.kind === 'step';
            if (step && c.state === 'na')
                continue;
            made[c.grp] ??= group(page, groups[c.grp] ?? c.grp);
            if (step) {
                const row = new Adw.ActionRow({title: texts[c.id]?.[0] ?? c.title, use_markup: false});   // '</>' in a text
                const button = new Gtk.Button({valign: Gtk.Align.CENTER});
                button.connect('clicked', () => openTerminal(`'${ui}' ${applied[c.id] ? 'revert' : 'apply'} ${c.id}`));
                row.add_suffix(button);
                admins[c.id] = [row, button];
                showAdmin(admins[c.id], c);
                made[c.grp].add(row);
                continue;
            }
            const row = new Adw.SwitchRow({title: texts[c.id]?.[0] ?? c.title, use_markup: false});
            row.reset = new Gtk.Button({label: _('Reset…'), valign: Gtk.Align.CENTER, css_classes: ['flat']});
            row.reset.connect('clicked', () => askReset(_, window, ui, run, c.id, row.title, async res => {
                await refresh();
                window.add_toast(new Adw.Toast({title: res.ok ? _('Reset to the kit’s values') : lastLines(res.out, 1) || _('That did not work.')}));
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
        restore.connect('activated', () => askRestore(_, window, ui, refresh));
        all.add(restore);
    }).catch(e => console.error(`mbp115: Changes page: ${e.message}`));
    return page;
}

function askRestore(_, window, ui, refresh) {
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
        const r = await run([ui, 'revert', '--all']);
        await refresh();
        window.add_toast(new Adw.Toast({title: r.ok ? _('Your previous settings are back.') : lastLines(r.out, 1) || _('That did not work.')}));
    });
    dialog.present(window);
}
