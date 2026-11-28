// The Apple menu at the left end of the top bar, like macOS, in place of Activities (the overview stays on F3,
// Super and the hot corner). panel.conf: apple_menu=0 switches it off. The logo is the shell theme's own
// (assets/activities.svg: MacTahoe and WhiteSur draw the Apple logo there), copied as a symbolic icon so it takes
// the top bar's colour; without one, the distribution's logo. Restart, Shut Down and Log Out open GNOME's dialog.
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import GObject from 'gi://GObject';
import Shell from 'gi://Shell';
import St from 'gi://St';

import {gettext as _, pgettext} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as SystemActions from 'resource:///org/gnome/shell/misc/systemActions.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';

const ROLE = 'mbp115-apple-menu';
const ABOUT = ['gnome-about-panel.desktop'];
const SETTINGS = ['org.gnome.Settings.desktop'];
const STORE = ['snap-store_snap-store.desktop', 'org.gnome.Software.desktop'];
const MONITOR = ['net.nokyan.Resources.desktop', 'io.missioncenter.MissionCenter.desktop', 'org.gnome.SystemMonitor.desktop'];
const FALLBACK = ['distributor-logo-symbolic', 'start-here-symbolic'];

const findApp = ids => ids.map(id => Shell.AppSystem.get_default().lookup_app(id)).find(Boolean) ?? null;
const theme = () => St.ThemeContext.get_for_stage(global.stage);

function logo() {
    const css = theme().get_theme().application_stylesheet?.get_path();   // null: GNOME's own theme
    const svg = css && GLib.build_filenamev([GLib.path_get_dirname(css), 'assets', 'activities.svg']);
    if (!svg || !GLib.file_test(svg, GLib.FileTest.EXISTS))
        return Gio.ThemedIcon.new_from_names(FALLBACK);
    // one file per theme: the icon cache keeps a file's first content
    const sum = GLib.compute_checksum_for_string(GLib.ChecksumType.MD5, svg, -1).slice(0, 8);
    const copy = GLib.build_filenamev([GLib.get_user_runtime_dir(), `mbp115-logo-${sum}-symbolic.svg`]);
    try {
        if (!GLib.file_test(copy, GLib.FileTest.EXISTS))
            GLib.file_set_contents(copy, GLib.file_get_contents(svg)[1]);
        return Gio.FileIcon.new(Gio.File.new_for_path(copy));
    } catch {
        return Gio.ThemedIcon.new_from_names(FALLBACK);
    }
}

const AppleButton = GObject.registerClass(
class AppleButton extends PanelMenu.Button {
    _init(about) {
        super._init(0.0, _('Apple Menu'));
        this._icon = new St.Icon({gicon: logo(), style_class: 'system-status-icon'});
        this.add_child(this._icon);
        theme().connectObject('changed', () => (this._icon.gicon = logo()), this);   // light or dark theme

        const m = this.menu, sys = SystemActions.getDefault();
        this._bindings = [];
        const app = (label, ids) => {
            const a = findApp(ids);
            if (a)
                m.addAction(label ?? `${a.get_name()}…`, () => a.activate());
        };
        const action = (label, can, activate) => {
            const item = m.addAction(label, () => sys[activate]());
            this._bindings.push(sys.bind_property(can, item, 'visible', GObject.BindingFlags.SYNC_CREATE));
        };
        app(about, ABOUT);
        m.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        app(_('System Settings…'), SETTINGS);
        app(null, STORE);
        m.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        app(_('Force Quit…'), MONITOR);
        m.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        action(_('Sleep'), 'can-suspend', 'activateSuspend');
        action(_('Restart…'), 'can-restart', 'activateRestart');
        action(_('Shut Down…'), 'can-power-off', 'activatePowerOff');
        m.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        action(pgettext('action', 'Lock Screen'), 'can-lock-screen', 'activateLockScreen');
        action(_('Log Out %s…').format(GLib.get_real_name()), 'can-logout', 'activateLogout');
    }

    destroy() {
        this._bindings.forEach(b => b.unbind());
        theme().disconnectObject(this);
        super.destroy();
    }
});

export class AppleMenu {
    constructor(about) {   // about: "About This Mac" or "About This Computer"
        this._about = about;
    }

    apply(conf) {
        const on = conf.apple_menu !== '0';
        if (on && !this._button && !Main.panel.statusArea[ROLE]) {
            this._button = new AppleButton(this._about);
            Main.panel.addToStatusArea(ROLE, this._button, 0, 'left');
            const activities = Main.panel.statusArea.activities?.container;
            this._activities = activities?.visible ? activities : null;   // another extension may hide it already
            this._activities?.hide();
        } else if (!on) {
            this.destroy();
        }
    }

    destroy() {
        this._activities?.show();
        this._activities = null;
        this._button?.destroy();
        this._button = null;
    }
}
