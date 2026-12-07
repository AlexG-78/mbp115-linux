// The setup assistant: welcome (0), this Mac (1), the steps with checks (2-5, 4a Customize) and the summary (6).
// Nothing changes before "Set Up": then the answers go to setup.conf and the single changes to ui-choices.
import Adw from 'gi://Adw';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk?version=4.0';

import {ANSWERS, ICON, STEPS, _, answersText, fmt, keysPlan, minutes, readAnswers, run, title} from './kit.js';
import {button, checkRow, group, header, label, navPage, note, pills, row, stateIcon} from './widgets.js';

const FINISHED = ['done', 'pending-reboot', 'pending-logout'];   // a run skips these; Manage can run them again
const INSTALLED = [...FINISHED, 'update'];
const on = c => c.active && c.sensitive;
const yn = b => b ? 'yes' : 'no';
const cap = s => s.charAt(0).toUpperCase() + s.slice(1);
const nextButton = (text, cb) => button(text, cb, 'suggested-action');

const readText = path => {
    try {
        return new TextDecoder().decode(GLib.file_get_contents(path)[1]);
    } catch {
        return '';
    }
};

// page 0: what the kit does, once on the first start and later from the main menu
export function welcomePage(onNext) {
    const box = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: 12, margin_top: 0, margin_bottom: 18,
        margin_start: 12, margin_end: 12});
    box.append(header({file: ICON, size: 64, title: _('MacBook Pro Setup')}));
    const list = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: 10});
    for (const [icon, t, d] of [
        ['input-keyboard-symbolic', _('Keyboard'), _('⌘C, ⌘V, ⌘Q and the Mac shortcuts')],
        ['input-touchpad-symbolic', _('Trackpad'), _('Pointer speed, scrolling, three-finger drag')],
        ['preferences-desktop-appearance-symbolic', _('Appearance'), _('Windows, icons, menu bar, dock')],
        ['system-search-symbolic', _('Spotlight and Mail'), _('⌘Space search, Thunderbird theme')],
        ['battery-level-60-symbolic', _('Hardware'), _('Sleep, fans, camera, charge limit')]]) {
        const line = new Gtk.Box({spacing: 14});
        line.append(new Gtk.Image({icon_name: icon, pixel_size: 24, valign: Gtk.Align.START, css_classes: ['accent']}));
        const words = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL});
        words.append(new Gtk.Label({label: t, xalign: 0, css_classes: ['heading']}));
        words.append(new Gtk.Label({label: d, xalign: 0, wrap: true, css_classes: ['dim-label']}));
        line.append(words);
        list.append(line);
    }
    box.append(list);
    box.append(note(_('Built for the MacBookPro11,5, with a path of its own for the MacBook Air 2013. Other computers get the look only (desktop.sh).')));
    box.append(pills(nextButton(_('_Next'), onNext)));
    const page = navPage({title: _('Welcome'), content: new Gtk.ScrolledWindow({hscrollbar_policy: Gtk.PolicyType.NEVER,
        child: new Adw.Clamp({maximum_size: 460, child: box})})});
    page.windowTitle.title = '';   // like the welcome window of a Mac app
    return page;
}

export class Wizard {
    constructor(app) {
        this.app = app;
        this.data = app.data;
        this.ui = Object.fromEntries(app.ui.map(c => [c.id, c]));
        const prev = readAnswers();
        this.prev = prev.steps ? prev.steps.split(',') : null;
        this.prevOffered = prev.offered ? prev.offered.split(',') : null;   // what the wizard showed then
        this.prevConf = prev;
        this.checks = {};
        this.changes = {};
        this.pages = {};
        this.logo = prev['login.logo'] ?? '';
        this.wallpaper = prev['login.wallpaper'] ?? '';
    }

    state(step) {
        return this.data.get(step)?.state ?? 'n/a';
    }

    // n/a until the Intel boot and the kernel are there, but it can be chosen together with them, for after the restart
    waits(step) {
        return step === 'dgpu-off' && this.state(step) === 'n/a';
    }

    // checked: what still needs doing (or what the last answers chose), not what is set up already. A step the kit
    // has added since those answers was never declined: it is checked like on a first run
    defaultOn(step) {
        const st = this.state(step);
        if (st === 'update')
            return true;
        if (st !== 'todo' && !this.waits(step))
            return false;
        if (!this.prev || this.prev.includes(step))
            return true;
        return !!this.prevOffered && !this.prevOffered.includes(step);
    }

    on(step) {
        if (step === 'login')
            return [this.boot, this.loginScreen].some(c => c && on(c));
        return !!this.checks[step] && on(this.checks[step]);
    }

    // a step the selection can rely on: chosen now or set up before
    have(step) {
        return this.on(step) || INSTALLED.includes(this.state(step));
    }

    meta(step) {
        const s = this.data.get(step);
        if (!s)
            return '';
        if (s.state === 'n/a' && !this.waits(step))
            return _(s.detail) || _('Not possible on this Mac.');
        if (s.state === 'done' || s.state.startsWith('pending'))
            return _('Installed');
        const parts = [];
        if (s.after === 'reboot')
            parts.push(_('Restart Needed'));
        else if (s.after === 'logout')
            parts.push(_('Desktop Log-Out Needed'));
        if (s.minutes >= 3)
            parts.push(minutes(s.minutes));
        parts.push({1: _('Part 1'), 2: _('Part 2, runs without you'), 3: _('After the restart')}[s.part] ?? '');
        return parts.filter(Boolean).join(' · ');
    }

    suffix(r, step) {
        const st = this.state(step);
        const text = {'done': _('Set Up'), 'pending-reboot': _('After Restart'), 'pending-logout': _('After Desktop Login'), 'update': _('Update')}[st];
        if (text)
            r.add_suffix(label(text, ...st === 'update' ? ['accent'] : ['dim-label']));
    }

    // a check row for a step; extra = children shown in an expander row; nothing for a step that is not on this Mac's path
    stepRow(g, step, {text = null, subtitle = null, extra = null, active = null} = {}) {
        if (!this.data.get(step))
            return [null, null];
        const sub = `${subtitle ?? _(STEPS[step][1])}\n${this.meta(step)}`;
        let r, check;
        if (extra) {
            check = new Gtk.CheckButton({active: active ?? this.defaultOn(step), valign: Gtk.Align.CENTER});
            check.update_property([Gtk.AccessibleProperty.LABEL], [text ?? title(step)]);
            r = new Adw.ExpanderRow({title: text ?? title(step), subtitle: sub, use_markup: false, expanded: true});
            r.add_prefix(check);
            for (const kid of extra)
                r.add_row(kid);
        } else {
            [r, check] = checkRow(text ?? title(step), sub, active ?? this.defaultOn(step));
        }
        this.suffix(r, step);
        check.connect('notify::active', () => this.sync());
        this.checks[step] = check;
        g.add(r);
        return [r, check];
    }

    option(text, subtitle, active) {
        const [r, check] = checkRow(text, subtitle, active);
        check.connect('notify::active', () => this.sync());
        return [r, check];
    }

    // greys out what cannot work with the current selection; the reason stays readable in the subtitle
    sync() {
        for (const s of this.data.steps) {
            const c = this.checks[s.step];
            if (c)
                c.sensitive = (s.state !== 'n/a' || this.waits(s.step)) && !FINISHED.includes(s.state) && s.needs.every(n => this.have(n));
        }
        if (this.cleanup)
            this.cleanup.sensitive = this.on('kernel');
        for (const c of [this.inter, this.blur, this.lamp])
            c && (c.sensitive = this.on('theme'));
        if (this.lampRow)
            this.lampRow.visible = this.dock.selected === 1;
        if (this.mode)
            this.mode.sensitive = this.on('keys');
        if (this.logoRow)
            [this.logoRow.sensitive, this.wallRow.sensitive] = [on(this.boot), on(this.loginScreen)];
        for (const [id, [r, c, dep]] of Object.entries(this.changes)) {
            c.sensitive = this.depOk(dep);
            r.subtitle = this.changeText(id, dep);
        }
        if (this.customRow)
            this.customRow.subtitle = this.customText();
    }

    depOk(dep) {
        return {blur: () => this.on('theme') && on(this.blur), panel: () => this.have('panel') || this.have('desktop'), login: () => this.have('login'),
            udock: () => this.on('theme') && this.dock.selected === 1, '': () => this.on('theme')}[dep]();
    }

    changeText(id, dep) {
        const text = this.app.titles.texts[id]?.[1] ?? '';
        if (this.depOk(dep))
            return text;
        return {blur: _('Needs Blur my Shell'), panel: this.data.get('panel') ? _('Needs MacBook Pro Control') : fmt(_('Needs %s'), title('desktop')),
            login: fmt(_('Needs %s'), title('login')),
            udock: this.on('theme') ? _('Needs Ubuntu Dock') : fmt(_('Needs %s'), title('theme')), '': fmt(_('Needs %s'), title('theme'))}[dep];
    }

    chosenChanges() {
        return Object.entries(this.changes).filter(([, [, c]]) => on(c));
    }

    customText() {
        const n = Object.values(this.changes).filter(([, c]) => c.sensitive).length;
        return fmt(_('%d of %d on'), this.chosenChanges().length, n);
    }

    // ---- pages: built once, so going back and forth keeps the checks ----
    page(name) {
        this.pages[name] ??= this[name]();
        return this.pages[name];
    }

    // the Mac and its path (setup.sh --list, from tools/model.sh): the MacBookPro11,5, the MacBook Air 2013, or a computer
    // without a path, which desktop.sh sets up
    thisMac() {
        const {info} = this.data;
        const path = info.path ?? (info.model === 'MacBookPro11,5' ? 'mbp115' : 'other');
        const page = new Adw.PreferencesPage();
        const g = group(page, _('This Mac'));
        const ok = (r, good) => (r.add_suffix(stateIcon(good ? 'done' : 'warn')), g.add(r));
        const cpu = readText('/proc/cpuinfo').match(/model name\s*:.*?(i\d-\w+)/)?.[1];
        const mem = Math.round(Number(readText('/proc/meminfo').match(/MemTotal:\s*(\d+)/)?.[1] ?? 0) / 1048576);
        const facts = [info.model, cpu, mem && `${mem} GB`].filter(Boolean).join(' · ');
        if (path === 'other')
            ok(row(info.model || _('This Computer'), _('No setup path for this computer'), 'computer-symbolic'), false);
        else
            ok(row(path === 'mbp115' ? _('MacBook Pro (Retina, 15-inch, Mid 2015)') : _(info.title),
                path === 'mba6' ? `${facts}\n${_('Path: appearance, camera, video decoding, charge limit and trackpad')}` : facts, 'computer-symbolic'), true);
        const linux = readText('/proc/sys/kernel/osrelease').trim().split('.').slice(0, 2).join('.');
        const ubuntuOk = info.ubuntu_ok ? info.ubuntu_ok === 'yes' : info.ubuntu === '26.10';
        ok(row(fmt(_('Ubuntu %s'), info.ubuntu || '?'), [info.gnome === 'yes' ? 'GNOME' : _('GNOME is missing'),
            GLib.getenv('XDG_SESSION_TYPE') === 'wayland' ? 'Wayland' : GLib.getenv('XDG_SESSION_TYPE'), `Linux ${linux}`].filter(Boolean).join(' · '),
        'applications-system-symbolic'), ubuntuOk && info.gnome === 'yes');
        const ac = info.ac === 'yes';
        if (this.data.get('kernel')) {   // only the kernel build needs the adapter and the space
            ok(row(info.battery ? fmt(ac ? _('Battery %s, power adapter connected') : _('Battery %s, no power adapter'), `${info.battery} %`)
                : ac ? _('Power adapter connected') : _('No power adapter'),
            _('Needed for the kernel build'), ac ? 'ac-adapter-symbolic' : 'battery-level-60-symbolic'), ac);
            const free = Number(info.free_gb);
            ok(row(fmt(_('%s GB free'), info.free_gb || '?'), _('Kernel build: 20 GB'), 'drive-harddisk-symbolic'), free >= 20);
        }
        const net = Gio.NetworkMonitor.get_default().network_available;
        ok(row(net ? _('Internet Connection') : _('No Internet Connection'), _('Needed for downloads'),
            'network-wireless-symbolic'), net);

        const todo = this.data.steps.filter(s => s.state === 'todo' || s.state === 'update');
        const sum = p => todo.filter(s => s.part === p).reduce((a, s) => a + s.minutes, 0);
        if (path !== 'other')
            group(page, _('Duration')).add(row(cap(sum(2) ? fmt(_('%s with you, then %s without you'), minutes(sum(1)), minutes(sum(2))) : minutes(sum(1))), '', 'dialog-information-symbolic'));

        const next = nextButton(_('_Next'), () => this.app.push(this.page('system')));
        const banner = new Adw.Banner({revealed: path === 'other' || !ubuntuOk,
            title: path === 'other' ? _('Only the look on this computer: ./desktop.sh in the kit folder')
                : fmt(_('Needs Ubuntu %s, found %s (see README)'), info.ubuntu_need || '26.10', info.ubuntu || '?')});
        next.sensitive = path !== 'other' && ubuntuOk;
        return navPage({title: _('This Mac'), subtitle: fmt(_('Step %d of %d'), 1, 6), content: page, end: [next], banner});
    }

    system() {
        const page = new Adw.PreferencesPage();
        const g = group(page, _('Foundation'));
        this.stepRow(g, 'base');
        const [cleanRow, clean] = this.option(_('Delete Old Kernel Files'), _('Before and after the build · frees 10–15 GB'),
            this.prevConf['kernel.cleanup'] !== 'no');
        this.cleanup = clean;
        this.stepRow(g, 'kernel', {extra: [cleanRow]});
        this.stepRow(g, 'mbpfan');
        this.stepRow(g, 'prochot');
        this.stepRow(g, 'camera');
        this.stepRow(g, 'video');
        this.stepRow(g, 'charge');
        this.stepRow(g, 'wake');
        if (this.data.get('igpu') || this.data.get('dgpu-off')) {
            const gfx = group(page, _('Graphics'));
            this.stepRow(gfx, 'igpu');
            this.stepRow(gfx, 'dgpu-off');
        }
        this.sync();
        return this.wizardPage(_('System'), 2, page, () => this.page('controls'));
    }

    controls() {
        const page = new Adw.PreferencesPage();
        const g = group(page, _('Trackpad and Menu'));
        this.stepRow(g, 'touchpad');
        this.stepRow(g, 'panel');
        this.stepRow(g, 'desktop');
        const kb = group(page, _('Keyboard'));
        const modes = [['keyd', _('Mac Keyboard (keyd)'), _('⌘C, ⌘V, ⌘Q in all apps')],
            ['gnome', _('GNOME Shortcuts Only'), _('⌘ is Super, copy stays ⌃C')]];
        this.mode = new Adw.ComboRow({title: _('Keyboard Mode'), model: Gtk.StringList.new(modes.map(m => m[1])), use_markup: false});
        this.mode.selected = this.prevConf['keys.mode'] === 'gnome' ? 1 : 0;
        this.modes = modes;
        kb.add(this.mode);
        const [keysRow] = this.stepRow(kb, 'keys', {text: _('Mac Shortcuts in GNOME'), subtitle: '…', extra: []});
        let kids = [];
        const loadPlan = async () => {
            this.mode.subtitle = modes[this.mode.selected][2];
            const plan = await keysPlan(modes[this.mode.selected][0]);
            kids.forEach(k => keysRow.remove(k));
            const add = plan.filter(p => p.op !== 'drop'), drop = plan.filter(p => p.op === 'drop');
            kids = [];
            for (const [head, items] of [[_('New'), add], [_('Freed'), drop]]) {
                if (!items.length)
                    continue;
                kids.push(new Gtk.ListBoxRow({activatable: false, selectable: false,
                    child: new Gtk.Label({label: head, xalign: 0, css_classes: ['heading'], margin_start: 12, margin_top: 10, margin_bottom: 4})}));
                for (const p of items) {
                    const r = row(p.text);
                    r.add_prefix(new Gtk.Label({label: p.keys, width_chars: 8, xalign: 0, css_classes: ['monospace']}));
                    kids.push(r);
                }
            }
            kids.forEach(k => keysRow.add_row(k));
            this.shortcuts = add.length;
            keysRow.subtitle = `${fmt(_('%d new, %d freed'), add.length, drop.length)}\n${this.meta('keys')}`;
        };
        this.mode.connect('notify::selected', loadPlan);
        loadPlan();
        this.stepRow(kb, 'spotlight');
        this.sync();
        return this.wizardPage(_('Controls'), 3, page, () => this.page('appearance'));
    }

    appearance() {
        const page = new Adw.PreferencesPage();
        const g = group(page, _('Design'));
        const [interRow, inter] = this.option(_('Inter Font'), '', this.prevConf['theme.inter'] !== 'no');
        const [blurRow, blur] = this.option(_('Blur my Shell'), _('Blur behind menus and the menu bar'),
            this.prevConf['theme.blur'] !== 'no');
        [this.inter, this.blur] = [inter, blur];
        this.stepRow(g, 'theme', {text: _('macOS Look (MacTahoe)'), subtitle: _('Windows, icons, mouse pointer and sounds'), extra: [interRow, blurRow]});

        const dock = group(page, _('Dock'));
        const docks = [_('Magnification, minimize animation'),
            _('Bottom, centered')];
        this.dock = new Adw.ComboRow({title: _('Dock'), model: Gtk.StringList.new([_('Dhruva'), _('Ubuntu Dock')]), use_markup: false});
        this.dock.selected = this.ui.dhruva?.choice === 'off' ? 1 : 0;
        const dockSub = () => (this.dock.subtitle = docks[this.dock.selected]);
        this.dock.connect('notify::selected', () => (dockSub(), this.sync()));
        dockSub();
        dock.add(this.dock);
        const [lampRow, lamp] = this.option(_('Magic Lamp'), _('Minimize animation'), this.prevConf['theme.lamp'] !== 'no');
        [this.lampRow, this.lamp] = [lampRow, lamp];
        dock.add(lampRow);

        this.customRow = row(_('Single Changes'), '');
        this.customRow.add_suffix(button(_('Customize …'), () => this.app.push(this.page('custom'))));
        group(page).add(this.customRow);
        this.buildChanges();

        const st = group(page, _('Startup and Login'));
        const loginOn = this.defaultOn('login');
        const [bootRow, boot] = this.option(_('Boot Logo'), `${_('Logo and progress bar')}\n${this.meta('login')}`,
            loginOn && this.ui['boot-logo']?.choice !== 'off');
        const [screenRow, screen] = this.option(_('Login Screen'), _('Same layout as the lock screen'),
            loginOn && this.ui['login-screen']?.choice !== 'off');
        [this.boot, this.loginScreen] = [boot, screen];
        boot.sensitive = screen.sensitive = this.state('login') !== 'n/a' && !FINISHED.includes(this.state('login'));
        this.suffix(bootRow, 'login');
        st.add(bootRow);
        st.add(screenRow);
        this.logoRow = this.fileRow(st, _('Logo'), _('Square PNG'), 'logo', ['image/png']);
        this.wallRow = this.fileRow(st, _('Background'), _('JPG or PNG'), 'wallpaper', ['image/png', 'image/jpeg']);
        this.sync();
        return this.wizardPage(_('Appearance'), 4, page, () => this.page('apps'));
    }

    fileRow(g, text, empty, key, types) {
        const r = row(text, this[key] ? GLib.path_get_basename(this[key]) : empty, key === 'logo' ? 'computer-symbolic' : 'image-x-generic-symbolic');
        r.add_suffix(button(_('Change …'), () => {
            const filter = new Gtk.FileFilter({name: text});
            types.forEach(t => filter.add_mime_type(t));
            const store = new Gio.ListStore({item_type: Gtk.FileFilter});
            store.append(filter);
            new Gtk.FileDialog({filters: store, modal: true}).open(this.app.win, null, (d, res) => {
                try {
                    this[key] = d.open_finish(res).get_path();
                    r.subtitle = GLib.path_get_basename(this[key]);
                } catch {}   // cancelled
            });
        }));
        g.add(r);
        return r;
    }

    // the single changes: same titles and groups as the page "Changes" of MacBook Pro Control
    buildChanges() {
        const DEPS = {'menus-glass': 'blur', 'menubar-glass': 'blur', 'lock-sharp': 'blur', 'lock-notify': 'panel', 'f3f4': 'panel', 'lock-prompt': 'login'};
        for (const c of this.app.ui) {
            if (c.kind !== 'user' || c.id === 'dhruva' || c.id === 'clock-right')   // the clock: a setting, not part of the setup
                continue;
            const dep = c.grp === 'dock' ? 'udock' : DEPS[c.id] ?? '';
            const [r, check] = this.option(this.app.titles.texts[c.id]?.[0] ?? c.text, '', c.choice !== 'off');
            this.changes[c.id] = [r, check, dep, c.grp];
        }
    }

    custom() {
        const page = new Adw.PreferencesPage();
        const groups = {};
        for (const [r, , , grp] of Object.values(this.changes)) {
            groups[grp] ??= group(page, this.app.titles.groups[grp] ?? grp);
            groups[grp].add(r);
        }
        this.sync();
        return navPage({title: _('Single Changes'), subtitle: _('Customize the Appearance'), content: page,
            end: [nextButton(_('_Done'), () => this.app.nav.pop())]});
    }

    apps() {
        const page = new Adw.PreferencesPage();
        this.stepRow(group(page, _('Mail')), 'mail');
        const warn = row(_('Thunderbird Is Open'), _('Quit it before you start'));
        warn.add_prefix(stateIcon('warn'));
        const tb = group(page);
        tb.add(warn);
        const check = async () => (tb.visible = (await run(['pgrep', '-u', GLib.get_user_name(), '-x', 'thunderbird|thunderbird-bin'])).ok);
        warn.add_suffix(button(_('Check Again'), check));
        check();
        const send = row('LocalSend', _('AirDrop alternative for nearby devices. Not installed.'));
        send.activatable = true;
        send.add_suffix(new Gtk.Image({icon_name: 'adw-external-link-symbolic'}));
        send.connect('activated', () => this.app.openUri('https://localsend.org'));
        group(page, _('File Sharing')).add(send);
        if (this.data.get('check'))
            this.stepRow(group(page, _('At the End')), 'check');
        this.sync();
        return this.wizardPage(_('Apps'), 5, page, () => this.summary());
    }

    wizardPage(text, n, page, next) {
        return navPage({title: text, subtitle: fmt(_('Step %d of %d'), n, 6), content: page,
            end: [nextButton(_('_Next'), () => this.app.push(next()))]});
    }

    // ---- what "Set Up" sends ----
    selected() {
        return this.data.steps.map(s => s.step).filter(s => s !== 'lookfeel' && this.on(s));
    }

    answers() {
        return {
            'steps': this.selected().join(','),
            'offered': this.data.steps.map(s => s.step).filter(s => s !== 'lookfeel').join(','),
            'kernel.cleanup': yn(on(this.cleanup)),
            'keys.mode': this.modes[this.mode.selected][0],
            'theme.inter': yn(on(this.inter)),
            'theme.blur': yn(on(this.blur)),
            'theme.lamp': yn(this.dock.selected === 1 && on(this.lamp)),
            'login.logo': this.logo,
            'login.wallpaper': this.wallpaper,
        };
    }

    // ui-choices: only what the selection can apply; greyed changes keep their recorded choice. The panel and login steps apply theirs without the theme
    choices() {
        const out = Object.entries(this.changes).filter(([, [, c]]) => c.sensitive).map(([id, [, c]]) => [id, c.active]);
        if (this.on('theme'))
            out.push(['dhruva', this.dock.selected === 0]);
        if (this.on('login'))
            out.push(['boot-logo', this.boot.active], ['login-screen', this.loginScreen.active]);
        return out;
    }

    summary() {
        const sel = this.selected(), steps = sel.map(s => this.data.get(s));
        const part = p => steps.filter(s => s.part === p);
        const total = steps.reduce((a, s) => a + s.minutes, 0);
        const page = new Adw.PreferencesPage();
        group(page).add(header({title: _('Ready to Set Up'), description: sel.length
            ? fmt(_('Steps: %d · Parts: %d · %s'), sel.length, new Set(steps.map(s => s.part)).size, minutes(total))
            : _('Nothing selected')}));

        const know = group(page, _('Needed'));
        if (steps.some(s => s.sudo))
            know.add(row(_('Password'), _('In the terminal'), 'dialog-password-symbolic'));
        const exts = this.on('theme') ? [[true, 'User Themes'], [this.dock.selected === 0, 'Dhruva'],
            [this.changes.banners?.[1].active, 'Notification Configurator'], [this.changes['global-menu']?.[1].active, 'Global Menu'],
            [this.changes.gestures?.[1].active, 'Touchpad Gesture Customization'],
            [on(this.blur), 'Blur my Shell'], [this.dock.selected === 1 && on(this.lamp), 'Magic Lamp']].filter(e => e[0]).map(e => e[1]) : [];
        if (exts.length)
            know.add(row(fmt(_('Extension Dialogs: Up to %d'), exts.length),
                exts.join(', '), 'application-x-addon-symbolic'));
        if (sel.includes('kernel') && this.data.info.ac !== 'yes')
            know.add(row(_('Connect the Power Adapter'), '', 'ac-adapter-symbolic'));
        if (steps.some(s => s.after === 'reboot'))
            know.add(row(_('Restart at the End'), '', 'system-reboot-symbolic'));
        else if (steps.some(s => s.after === 'logout'))
            know.add(row(_('Log Out of the Desktop at the End'), _('Open apps close'), 'system-log-out-symbolic'));

        const text = s => ({
            keys: fmt(this.mode.selected === 0 ? _('Mac Keyboard (keyd) and %d Shortcuts') : _('%d Mac Shortcuts in GNOME'), this.shortcuts ?? 0),
            theme: fmt(_('macOS Look, %s, %d Changes'), this.dock.selected === 0 ? _('Dhruva Dock') : _('Ubuntu Dock'), this.chosenChanges().length),
            kernel: on(this.cleanup) ? _('Patched Kernel, Build Folder Deleted Afterwards') : title('kernel'),
        }[s] ?? title(s));
        const heads = {1: _('Part 1 · With You · %s'), 2: _('Part 2 · Without You · %s'), 3: _('After the Restart')};
        for (const p of [1, 2, 3]) {
            if (!part(p).length)
                continue;
            const pg = group(page, fmt(heads[p], minutes(part(p).reduce((a, s) => a + s.minutes, 0))));
            for (const s of part(p))
                pg.add(row(text(s.step), '', STEPS[s.step]?.[2]));
        }
        const file = row(_('Your Answers'), ANSWERS.replace(GLib.get_home_dir(), '~'), 'text-x-generic-symbolic');
        file.add_suffix(button(_('Show'), () => {
            const d = new Adw.AlertDialog({heading: _('Your Answers'), body: ANSWERS});
            d.extra_child = new Gtk.Label({label: answersText(this.answers()), selectable: true, xalign: 0, css_classes: ['monospace']});
            d.add_response('close', _('Close'));
            d.present(this.app.win);
        }));
        group(page).add(file);
        const go = nextButton(_('_Set Up'), () => this.app.startRun({values: this.answers(), choices: this.choices()}));
        go.sensitive = sel.length > 0;
        return navPage({title: _('Summary'), subtitle: fmt(_('Step %d of %d'), 6, 6), content: page, end: [go]});
    }
}
