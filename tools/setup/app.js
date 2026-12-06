// MacBook Pro Setup: the window, where it opens (welcome, assistant, a running setup, manage) and what all pages share.
import Adw from 'gi://Adw';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import Gtk from 'gi://Gtk?version=4.0';

import {ANSWERS, KIT, LOG, PANEL_UUID, REPO, SETUP, UI, _, answersSteps, changeTitles, fmt, lastLines, list, readRun, run, uiList,
    writeAnswers} from './kit.js';
import {managePage} from './manage.js';
import {RunView} from './run.js';
import {Wizard, welcomePage} from './wizard.js';
import {navPage, pills, button} from './widgets.js';

export const APP_ID = 'io.github.alexg78.mbp115.Setup';

export const App = GObject.registerClass(class App extends Adw.Application {
    constructor(resume = false) {
        super({application_id: APP_ID});
        this.resume = resume;
    }

    vfunc_activate() {
        if (this.win) {
            this.win.present();
            return;
        }
        for (const [name, cb] of [['again', () => this.startWizard(true)], ['log', () => this.openLog()],
            ['welcome', () => this.push(welcomePage(() => this.nav.pop()))], ['help', () => this.openFile(`${REPO}/docs/HELP.md`)], ['about', () => this.about()]]) {
            const a = new Gio.SimpleAction({name});
            a.connect('activate', cb);
            this.add_action(a);
        }
        Gtk.Window.set_default_icon_name(APP_ID);
        this.win = new Adw.ApplicationWindow({application: this, default_width: 740, default_height: 650, title: _('MacBook Pro Setup')});
        this.toasts = new Adw.ToastOverlay();
        this.nav = new Adw.NavigationView();
        this.toasts.child = this.nav;
        this.win.content = this.toasts;
        this.win.connect('close-request', () => this.runView?.closeRequest() ?? false);
        this.win.connect('notify::is-active', () => {   // a Remove ran in a terminal
            if (this.win.is_active && this.reloadOnFocus) {
                this.reloadOnFocus = false;
                this.reload();
            }
        });
        this.win.present();
        this.reload(true);
    }

    show(page) {
        this.runView?.dispose();
        this.runView = null;
        this.nav.replace([page]);
    }

    push(page) {
        this.nav.push(page);
    }

    toast(title) {
        this.toasts.add_toast(new Adw.Toast({title}));
    }

    notify(title, body) {   // only when the window is not in front
        if (this.win?.is_active)
            return;
        const n = new Gio.Notification();
        n.set_title(title);
        n.set_body(body);
        this.send_notification('setup', n);
    }

    menuButton() {
        const menu = new Gio.Menu();
        menu.append(_('Set Up Again …'), 'app.again');
        menu.append(_('Open Log'), 'app.log');
        menu.append(_('Welcome'), 'app.welcome');
        menu.append(_('Help'), 'app.help');
        menu.append(_('About MacBook Pro Setup'), 'app.about');
        return new Gtk.MenuButton({icon_name: 'open-menu-symbolic', menu_model: menu, tooltip_text: _('Main Menu'), primary: true});
    }

    status(title, description, extra = null, icon = null) {
        const sp = new Adw.StatusPage({title, description, icon_name: icon, child: extra});
        if (!icon)
            sp.paintable = new Adw.SpinnerPaintable({widget: sp});
        return navPage({title: _('MacBook Pro Setup'), content: sp});
    }

    // read the kit's state, then open where it makes sense
    async reload(first = false) {
        this.show(this.status(_('Checking the Mac …'), ''));
        if (!GLib.file_test(SETUP, GLib.FileTest.EXISTS)) {
            this.show(this.status(_('Kit Not Found'), fmt(_('%s/setup.sh is missing.'), KIT),
                null, 'dialog-error-symbolic'));
            return;
        }
        try {
            [this.data, this.ui] = await Promise.all([list(), uiList()]);
            this.titles = changeTitles();
        } catch (e) {
            this.show(this.status(_('Cannot Read the State of the Mac'), e.message,
                pills(button(_('Try Again'), () => this.reload(first), 'suggested-action')), 'dialog-error-symbolic'));
            return;
        }
        const now = readRun();
        if (now.alive && !['stopped', 'failed', 'done', 'reboot', 'logout'].includes(now.phase)) {   // a run is going on (started here, by the command line or before the app was closed)
            this.runView = null;
            const view = new RunView(this, {resume: this.resume});
            this.show(view.page);
            this.runView = view;
        } else if (first && this.resume) {
            this.startRun({resume: true});
        } else if (this.data.steps.some(s => s.step !== 'check' && !['todo', 'n/a'].includes(s.state))) {
            this.show(managePage(this));
        } else if (first && !GLib.file_test(ANSWERS, GLib.FileTest.EXISTS)) {
            this.show(welcomePage(() => this.startWizard(true)));
        } else {
            this.startWizard();
        }
    }

    startWizard(stacked = false) {
        this.wizard = new Wizard(this);
        const page = this.wizard.page('thisMac');
        if (stacked)
            this.push(page);
        else
            this.show(page);
    }

    // "Set Up" and every action that runs steps: answers to setup.conf, choices to ui-choices, then setup.sh
    async startRun({values = null, choices = [], only = null, again = [], ask = false, resume = false} = {}) {
        if (values)
            writeAnswers(values);
        if (only) {   // the module asks no question for steps in the answers file
            const want = new Set([...answersSteps(), ...only]);
            writeAnswers({steps: this.data.steps.map(s => s.step).filter(s => want.has(s)).join(',')});
        }
        for (const [id, on] of choices) {
            const r = await run([UI, 'choose', id, on ? 'on' : 'off']);
            if (!r.ok) {   // setup would apply a change the user switched off: do not start
                this.toast(fmt(_('Could not save the choice for “%s”: %s'), id, lastLines(r.out, 1)));
                return;
            }
        }
        const view = new RunView(this, {only, again, ask, resume, since: Math.floor(Date.now() / 1000)});
        this.show(view.page);
        this.runView = view;
        const answers = !ask && GLib.file_test(ANSWERS, GLib.FileTest.EXISTS) ? ['--answers', ANSWERS] : [];   // ask: the step lists its changes and asks in the terminal
        view.launch([SETUP, ...resume ? ['--resume'] : [], ...answers, ...only ? ['--only', only.join(',')] : [], ...again.length ? ['--again', again.join(',')] : []]);
    }

    openFile(path) {
        this._open(new Gtk.FileLauncher({file: Gio.File.new_for_path(path)}));
    }

    openUri(uri) {
        this._open(new Gtk.UriLauncher({uri}));
    }

    _open(launcher) {
        launcher.launch(this.win, null, (l, res) => {
            try {
                l.launch_finish(res);
            } catch (e) {
                this.toast(e.message);
            }
        });
    }

    openLog() {
        this.openFile(readRun().log || LOG);
    }

    // MacBook Pro Control's settings window, or mbp115 Desktop's on a path without it (the MacBook Air)
    openSettings() {
        run(['gnome-extensions', 'prefs', this.data?.get('panel') ? PANEL_UUID : 'mbp115-desktop@alexg-78']).then(r => r.ok || this.toast(lastLines(r.out, 1) || _('That did not work.')));
    }

    about() {
        new Adw.AboutDialog({application_name: _('MacBook Pro Setup'), application_icon: APP_ID, developer_name: 'AlexG-78',
            license_type: Gtk.License.MIT_X11, website: 'https://github.com/AlexG-78/mbp115-linux',
            comments: _('Setup kit for Ubuntu on the MacBookPro11,5')}).present(this.win);
    }
});
