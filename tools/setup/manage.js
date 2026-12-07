// "Manage" (the app's start page once the kit is set up), the page "Single Changes" and the remove dialogs.
// Each row offers only what really does something; removing runs setup.sh --remove in a terminal (sudo asks there).
import Adw from 'gi://Adw';
import Gdk from 'gi://Gdk?version=4.0';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk?version=4.0';

import {ANSWERS, SETUP, STATE_DIR, STEPS, UI, _, alive, answersSteps, fmt, lastLines, lastReport, openInTerminal, quote, readBuild,
    run, title, uiList, writeAnswers} from './kit.js';
import {askReset} from '../panel/extension/mbp115-panel@alexg-78/lib/changes.js';
import {button, group, label, navPage, row, stateIcon} from './widgets.js';

const IS_ON = c => ['kit', 'update', 'changed'].includes(c?.state);   // parameters the user changed: still on
const BIN = '/usr/local/bin';
const BOOTGPU = '/usr/local/libexec/mbp115/mbp115-bootgpu';
const REMOVABLE = ['camera', 'video', 'charge', 'wake', 'touchpad', 'panel', 'desktop', 'keys', 'theme', 'login', 'spotlight', 'mail', 'dgpu-off'];
const CLI_ONLY = ['base', 'kernel', 'mbpfan', 'prochot'];
const OWN_CHANGES = ['keys', 'theme'];
const GROUPS = [[() => _('System'), ['base', 'kernel', 'mbpfan', 'prochot', 'camera', 'video', 'charge', 'wake', 'igpu', 'dgpu-off']],
    [() => _('Controls'), ['touchpad', 'panel', 'desktop', 'keys', 'spotlight']], [() => _('Appearance'), ['theme', '*changes', 'login']],
    [() => _('Apps'), ['mail']]];

// the same dialog as in MacBook Pro Control › Graphics (the texts are translated there already)
export function bootGpuDialog(app, target) {
    const toRadeon = target === 'dgpu';
    const d = new Adw.AlertDialog({
        heading: toRadeon ? _('Start on the Radeon?') : _('Start on Intel?'),
        body: toRadeon
            ? _('Takes effect after a restart. The Radeon then stays on.')
            : _('Takes effect after a restart. If the screen stays black: in GRUB press e, add mbp115.gpu=dgpu to the linux line, press F10.'),
    });
    d.add_response('cancel', _('Cancel'));
    d.add_response('later', _('Restart Later'));
    d.add_response('now', _('Restart Now'));
    d.set_response_appearance('now', Adw.ResponseAppearance.SUGGESTED);
    d.default_response = d.close_response = 'cancel';
    d.connect('response', async (_d, response) => {
        if (response === 'cancel')
            return;
        const r = await run(['pkexec', BOOTGPU, target]);
        if (!r.ok) {
            if (r.status !== 126)   // 126: the password dialog was dismissed
                app.toast(lastLines(r.out, 1) || _('That did not work.'));
            return;
        }
        try {
            const id = new TextDecoder().decode(GLib.file_get_contents('/proc/sys/kernel/random/boot_id')[1]).trim();
            GLib.file_set_contents(`${STATE_DIR}/bootgpu-pending`, `${target} ${id}`);   // the settings window shows it until the restart
        } catch {}
        if (response === 'now')
            run(['gnome-session-quit', '--reboot']);
        else
            app.toast(_('Takes effect after the next restart.'));
    });
    d.present(app.win);
}

export function removeDialog(app, step) {
    const [heading, body] = {
        mail: [_('Remove “Thunderbird Like Mail”?'), `${_('Restores Thunderbird’s previous settings. Your later changes stay.')}\n\n${_('Close Thunderbird first.')}`],
        keys: [_('Remove the Mac Keyboard?'), `${_('Stops keyd and restores your saved shortcuts, also over later changes.')}\n\n${_('Needs a desktop log-out.')}`],
        theme: [fmt(_('Remove “%s”?'), title(step)), _('Restores your saved settings, also over later changes.')],
        spotlight: [fmt(_('Remove “%s”?'), title(step)), _('Restores your saved settings, also over later changes.')],
    }[step] ?? [fmt(_('Remove “%s”?'), title(step)), _('Opens a terminal.')];
    const d = new Adw.AlertDialog({heading, body});
    d.add_response('cancel', _('Cancel'));
    d.add_response('remove', _('Remove'));
    d.set_response_appearance('remove', Adw.ResponseAppearance.DESTRUCTIVE);
    d.default_response = d.close_response = 'cancel';
    d.connect('response', (_d, r) => {
        if (r !== 'remove')
            return;
        if (GLib.file_test(ANSWERS, GLib.FileTest.EXISTS))   // the next run does not set it up again
            writeAnswers({steps: answersSteps().filter(s => s !== step).join(',')});
        if (openInTerminal([SETUP, '--remove', step]))
            app.reloadOnFocus = true;
        else
            app.toast(_('No terminal app found (Ptyxis, GNOME Terminal, Console or xterm).'));
    });
    d.present(app.win);
}

function chooseFile(app, key, types, step) {
    const filter = new Gtk.FileFilter({name: key === 'login.logo' ? _('Logo') : _('Background')});
    types.forEach(t => filter.add_mime_type(t));
    const store = new Gio.ListStore({item_type: Gtk.FileFilter});
    store.append(filter);
    new Gtk.FileDialog({filters: store, modal: true}).open(app.win, null, (d, res) => {
        try {
            writeAnswers({[key]: d.open_finish(res).get_path()});
        } catch {
            return;   // cancelled
        }
        app.startRun({only: [step], again: [step]});
    });
}

// the ⋮ menu of a row: [label, callback] items, a section of command-line-only items
function rowMenu(r, items, cli = null) {
    const menu = new Gio.Menu(), actions = new Gio.SimpleActionGroup();
    items.forEach(([text, cb], i) => {
        const a = new Gio.SimpleAction({name: `a${i}`});
        a.connect('activate', cb);
        actions.add_action(a);
        menu.append(text, `row.a${i}`);
    });
    if (cli) {
        const a = new Gio.SimpleAction({name: 'cli'});
        a.connect('activate', cli);
        actions.add_action(a);
        const section = new Gio.Menu();
        section.append(_('Copy Command'), 'row.cli');
        menu.append_section(_('Remove only on the command line'), section);
    }
    r.insert_action_group('row', actions);
    r.add_suffix(new Gtk.MenuButton({icon_name: 'view-more-symbolic', menu_model: menu, valign: Gtk.Align.CENTER,
        css_classes: ['flat'], tooltip_text: fmt(_('More Actions for %s'), r.title)}));
}

function stepRow(app, s) {
    const r = row(title(s.step), s.state !== 'todo' && s.detail || _(STEPS[s.step][1]), STEPS[s.step][2]);
    const ask = s.state === 'update' && OWN_CHANGES.includes(s.step);   // an update can mean the user's own changes: the step lists and asks
    const runStep = () => app.startRun({only: [s.step], again: s.state === 'done' ? [s.step] : [], ask});
    const b = readBuild();
    if (s.step === 'kernel' && ['prepare', 'build', 'install'].includes(b.phase) && alive(b.pid)) {
        const done = Math.floor((Date.now() / 1000 - Number(b.started)) / 60);
        r.add_suffix(new Adw.Spinner());
        r.add_suffix(label(b.estimate ? fmt(_('Building · %d of ~%d min.'), done, b.estimate) : _('Building'), 'dim-label'));
    } else if (s.state === 'update') {
        r.add_suffix(button(_('Update'), runStep));
    } else if (s.state === 'todo') {
        r.add_suffix(button(_('Set Up …'), runStep));
    } else if (s.state.startsWith('pending')) {
        r.add_suffix(label(s.state === 'pending-reboot' ? _('After Restart') : _('After Desktop Login'), 'dim-label'));
    } else if (s.state === 'done') {
        const ok = stateIcon('done');
        ok.tooltip_text = _('Set Up');
        ok.update_property([Gtk.AccessibleProperty.LABEL], [_('Set Up')]);
        r.add_suffix(ok);
    }
    if (s.state === 'todo' || s.state === 'n/a')
        return r;
    const items = [];
    const copy = () => {
        Gdk.Display.get_default().get_clipboard().set_content(Gdk.ContentProvider.new_for_value(quote([SETUP, '--remove', s.step])));
        app.toast(_('Command copied'));
    };
    if (s.step === 'kernel')
        items.push([_('Rebuild Kernel …'), () => openInTerminal([`${BIN}/mbp115-kernel`, 'build'])]);
    if (['mbpfan', 'prochot'].includes(s.step))
        items.push([_('Run Again'), runStep]);
    if (s.step === 'base')
        items.push([_('Open Log'), () => app.openLog()]);
    if (s.step === 'igpu')
        items.push([_('Start on the Radeon …'), () => bootGpuDialog(app, 'dgpu')]);
    if (['panel', 'desktop'].includes(s.step) || (s.step === 'touchpad' && app.data.get('panel')))   // the trackpad page is MacBook Pro Control's
        items.push([_('Open Settings'), () => app.openSettings()]);
    if (s.step === 'login') {
        items.push([_('Change Logo …'), () => chooseFile(app, 'login.logo', ['image/png'], 'login')]);
        items.push([_('Change Background …'), () => chooseFile(app, 'login.wallpaper', ['image/png', 'image/jpeg'], 'login')]);
    }
    if (REMOVABLE.includes(s.step))
        items.push([_('Remove …'), () => removeDialog(app, s.step)]);
    rowMenu(r, items, CLI_ONLY.includes(s.step) ? copy : null);
    return r;
}

export function managePage(app) {
    const page = new Adw.PreferencesPage();
    const steps = app.data.steps;
    for (const [name, ids] of GROUPS) {
        if (!ids.some(id => id === '*changes' || steps.find(s => s.step === id)))   // nothing of it on this Mac's path
            continue;
        const g = group(page, name());
        for (const id of ids) {
            if (id === '*changes') {
                const users = app.ui.filter(c => c.kind === 'user' && c.state !== 'na' && c.id !== 'dhruva');
                const r = row(_('Single Changes'), fmt(_('%d of %d on · Dock: %s'), users.filter(IS_ON).length,
                    users.length, IS_ON(app.ui.find(c => c.id === 'dhruva')) ? 'Dhruva' : _('Ubuntu Dock')), 'preferences-desktop-appearance-symbolic');
                r.activatable = true;
                r.add_suffix(new Gtk.Image({icon_name: 'go-next-symbolic'}));
                r.connect('activated', () => app.push(changesPage(app)));
                g.add(r);
            } else if (steps.find(s => s.step === id)) {
                g.add(stepRow(app, steps.find(s => s.step === id)));
            }
        }
    }
    const more = group(page, _('More'));
    if (app.data.get('check')) {   // mbp115-check tests the MacBookPro11,5
        const report = lastReport();
        const check = row(_('System Check'), report ? fmt(_('Last report: %s'), GLib.path_get_basename(report)) : '', 'security-high-symbolic');
        check.add_suffix(button(_('Start'), () => openInTerminal([`${BIN}/mbp115-check`])));
        more.add(check);
    }
    const settings = new Adw.ButtonRow({title: _('Open Settings'), end_icon_name: 'adw-external-link-symbolic'});
    settings.connect('activated', () => app.openSettings());
    more.add(settings);

    const updates = steps.filter(s => s.state === 'update' && !OWN_CHANGES.includes(s.step));
    const banner = new Adw.Banner({title: fmt(updates.length === 1 ? _('%d update') : _('%d updates'), updates.length),
        button_label: _('Update All'), revealed: updates.length > 0});
    banner.connect('button-clicked', () => app.startRun({only: updates.map(s => s.step)}));
    return navPage({title: _('MacBook Pro Setup'), tag: 'manage', content: page, end: [app.menuButton()], banner, help: false});
}

// every single change of the kit, switchable at once (mbp115-ui apply/revert); admin ones open a terminal
export function changesPage(app) {
    const page = new Adw.PreferencesPage({description: _('Off restores your previous setting.')});
    const {groups, texts} = app.titles;
    const made = {}, rows = {};
    let syncing = false;
    const show = (r, c) => {
        if (r instanceof Adw.SwitchRow) {
            syncing = true;
            r.active = IS_ON(c);
            syncing = false;
            r.sensitive = c.state !== 'na';
            r.reset.visible = c.state === 'changed';
        } else {
            r.button.label = c.state === 'kit' ? _('Restore …') : _('Apply …');
        }
        r.subtitle = c.state === 'changed' ? _('Own settings')
            : c.state === 'na' ? c.grp === 'dock' ? _('Needs Ubuntu Dock') : c.id === 'lock-prompt' ? fmt(_('Needs %s'), title('login')) : _('Needs the MacTahoe theme')
                : c.state === 'missing' ? _('Extension missing or off')
                    : `${texts[c.id]?.[1] ?? ''}${c.kind === 'user' ? '' : ` ${c.kind === 'step' ? _('Opens a terminal (quit Thunderbird first)') : _('Opens a terminal (sudo)')}`}`;
    };
    const refresh = async () => {
        app.ui = await uiList();
        app.ui.forEach(c => rows[c.id] && show(rows[c.id], c));
    };
    for (const c of app.ui) {
        if (c.kind !== 'user' && c.state === 'na')
            continue;
        made[c.grp] ??= group(page, groups[c.grp] ?? c.grp);
        let r;
        if (c.kind === 'user') {
            r = new Adw.SwitchRow({title: texts[c.id]?.[0] ?? c.text, use_markup: false});
            r.reset = button(_('Reset …'), () => askReset(_, app.win, UI, run, c.id, r.title, async res => {
                await refresh();
                app.toast(res.ok ? _('Reset to the kit’s values') : lastLines(res.out, 1) || _('That did not work.'));
            }), 'flat');
            r.add_suffix(r.reset);
            r.reset.get_parent().reorder_child_after(r.reset, null);   // left of the switch, so the switches stay in line
            r.connect('notify::active', async () => {
                if (syncing)
                    return;
                const res = await run([UI, r.active ? 'apply' : 'revert', c.id]);
                await refresh();
                app.toast(res.ok ? r.active ? _('Switched on') : _('Previous setting restored') : lastLines(res.out, 1) || _('That did not work.'));
            });
        } else {
            r = new Adw.ActionRow({title: texts[c.id]?.[0] ?? c.text, use_markup: false});
            r.button = button('', () => openInTerminal([UI, app.ui.find(x => x.id === c.id)?.state === 'kit' ? 'revert' : 'apply', c.id]));
            r.add_suffix(r.button);
        }
        show(r, c);
        made[c.grp].add(r);
        rows[c.id] = r;
    }
    const p = navPage({title: _('Single Changes'), content: page});
    const id = app.win.connect('notify::is-active', () => app.win.is_active && refresh());   // a terminal ran
    p.connect('hidden', () => app.win.disconnect(id));
    return p;
}
