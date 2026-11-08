// Reopen windows at the next login: a check box in GNOME's end-session dialog (private shell API), a snapshot
// when the dialog is confirmed, the apps and their window places back at the next login. Also a snapshot at every
// lock and before sleep, dropped again when the session comes back, for a session lost there (crash, empty battery).
// GNOME 51 has no session restore of its own; what is inside a window is up to the app (browsers, terminals and
// editors restore it themselves).
import GLib from 'gi://GLib';
import Meta from 'gi://Meta';
import Shell from 'gi://Shell';

import {InjectionManager, gettext as _} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as LoginManager from 'resource:///org/gnome/shell/misc/loginManager.js';
import {CheckBox} from 'resource:///org/gnome/shell/ui/checkBox.js';
import {EndSessionDialog} from 'resource:///org/gnome/shell/ui/endSessionDialog.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

import {PANEL_CONF, readConf, writeConf} from './conf.js';
import {STATE_DIR} from './proc.js';

const SNAPSHOT = GLib.build_filenamev([STATE_DIR, 'reopen.json']);
const WAIT_S = 120;   // a snap's first start after a boot can take most of a minute

const appId = win => Shell.WindowTracker.get_default().get_window_app(win)?.get_id();
const restorable = win => win.get_window_type() === Meta.WindowType.NORMAL && !win.is_skip_taskbar() && !win.get_transient_for();
const wanted = () => readConf(PANEL_CONF).reopen !== '0';
let firstEnable = true;   // a module outlives disable/enable: the extension comes back after every unlock

function guarded(fn) {   // an error here must never keep the Mac from restarting
    try {
        fn();
    } catch (e) {
        console.warn(`mbp115-panel: reopen: ${e.message}`);
    }
}

function snapshot() {
    const apps = Shell.AppSystem.get_default();
    return global.get_window_actors().map(a => a.meta_window).filter(w => restorable(w) && apps.lookup_app(appId(w)))
        .map(w => {
            const {x, y, width, height} = w.get_frame_rect();
            return {
                app: appId(w), workspace: w.get_workspace()?.index() ?? 0, x, y, width, height,
                maximized: w.is_maximized(), fullscreen: w.is_fullscreen(), minimized: w.minimized,
            };
        });
}

export class Reopen {
    constructor() {
        const self = this;
        this._injections = new InjectionManager();
        this._injections.overrideMethod(EndSessionDialog.prototype, 'OpenAsync', open => function (...args) {
            guarded(() => self._showBox(this));
            return open.apply(this, args);
        });
        this._injections.overrideMethod(EndSessionDialog.prototype, '_confirm', confirm => function (...args) {
            guarded(() => self._save());
            return confirm.apply(this, args);
        });
        LoginManager.getLoginManager().connectObject('prepare-for-sleep', (_manager, sleeping) => guarded(() => {
            if (sleeping)
                this._write();
            else
                GLib.unlink(SNAPSHOT);
        }), this);
        if (!firstEnable)
            GLib.unlink(SNAPSHOT);   // back from the lock screen: the session and its windows are still there
        else if (Main.layoutManager._startingUp)
            Main.layoutManager.connectObject('startup-complete', () => guarded(() => this._restore()), this);
        else   // extensions can finish loading after the startup animation
            guarded(() => this._restore());
        firstEnable = false;
    }

    destroy() {
        if (Main.sessionMode.isLocked)   // the shell disables the extension at every lock
            guarded(() => this._write());
        this._injections.clear();
        Main.layoutManager.disconnectObject(this);
        LoginManager.getLoginManager().disconnectObject(this);
        this._finish();
        this._again?.destroy();
        this._again = null;
    }

    _showBox(dialog) {
        if (!this._again) {
            this._again = new CheckBox(_('Reopen windows when logging back in'));
            dialog._messageDialogContent.add_child(this._again);
        }
        this._again.checked = wanted();
    }

    _save() {
        const reopen = this._again?.checked ?? wanted();
        writeConf(PANEL_CONF, {reopen: reopen ? 1 : 0});
        this._write(reopen);
    }

    _write(reopen = wanted()) {
        GLib.unlink(SNAPSHOT);   // also a log out that was confirmed but never happened
        if (reopen) {
            const windows = snapshot();
            GLib.mkdir_with_parents(STATE_DIR, 0o755);
            GLib.file_set_contents(SNAPSHOT, JSON.stringify(windows));
            console.log(`mbp115-panel: reopen: saved ${windows.length} windows`);
        }
    }

    _restore() {
        if (!GLib.file_test(SNAPSHOT, GLib.FileTest.EXISTS))
            return;
        const text = new TextDecoder().decode(GLib.file_get_contents(SNAPSHOT)[1]);
        GLib.unlink(SNAPSHOT);   // before anything starts: a crash must not repeat it
        this._places = Map.groupBy(JSON.parse(text), p => p.app);
        if (!this._places.size) {   // nothing was open
            this._places = null;
            return;
        }
        console.log(`mbp115-panel: reopen: starting ${[...this._places.keys()].join(' ')}`);

        // Dynamic workspaces would drop the still empty ones in between and shift the rest.
        Main.wm._workspaceTracker.blockUpdates();
        global.window_manager.connectObject('map', (_wm, actor) => this._place(actor.meta_window), this);
        this._timer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, WAIT_S, () => {
            this._timer = 0;
            this._finish();
            return GLib.SOURCE_REMOVE;
        });
        // One start per app: apps with several windows bring them back themselves.
        for (const id of this._places.keys()) {
            const app = Shell.AppSystem.get_default().lookup_app(id);
            if (app?.get_state() === Shell.AppState.STOPPED)
                app.activate();
        }
        global.get_window_actors().forEach(a => this._place(a.meta_window));   // autostart apps can be there first
    }

    // shortcut: windows of one app are matched in order, so two can swap places; upgrade once apps can be told apart
    _place(win) {
        const id = appId(win);
        const p = restorable(win) ? this._places?.get(id)?.shift() : null;
        if (!p)
            return;
        const workspaces = global.workspace_manager;
        while (workspaces.get_n_workspaces() <= p.workspace)
            workspaces.append_new_workspace(false, global.get_current_time());
        win.change_workspace_by_index(p.workspace, false);
        if (p.fullscreen)
            win.make_fullscreen();
        else if (p.maximized)
            win.maximize();
        else
            win.move_resize_frame(true, p.x, p.y, p.width, p.height);
        if (p.minimized)
            win.minimize();

        if (!this._places.get(id).length)
            this._places.delete(id);
        if (!this._places.size)
            this._finish();
    }

    _finish() {
        global.window_manager.disconnectObject(this);
        if (this._timer)
            GLib.source_remove(this._timer);
        this._timer = 0;
        if (this._places) {
            Main.wm._workspaceTracker.unblockUpdates();
            console.log(`mbp115-panel: reopen: done, windows missing from: ${[...this._places.keys()].join(' ') || '-'}`);
        }
        this._places = null;
    }
}
