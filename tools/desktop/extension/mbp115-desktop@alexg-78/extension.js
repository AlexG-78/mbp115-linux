// mbp115 Desktop - the parts of MacBook Pro Control that need no MacBook, for any GNOME desktop
// (part of https://github.com/AlexG-78/mbp115-linux). No menu: the settings window is in the Extensions app.
// lib/ holds MacBook Pro Control's own modules (symlinks in the kit, copies once installed):
//   reopen.js  check box in the end-session dialog, windows back at the next login
//   eject.js   "Disk Not Ejected Properly"
//   bar.js     the top bar's size, spacing, font and colours (panel.conf, set in the settings window)
//   apps.js    all apps with a four-finger pinch, while Touchpad Gesture Customization is on
//   applemenu.js  the Apple menu at the left end of the top bar (panel.conf)
//   gmenu.js   the app menus in the menu bar (Global Menu) in the shell theme's colour beside Blur my Shell
import Gio from 'gi://Gio';

import {Extension, gettext as _} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as MessageTray from 'resource:///org/gnome/shell/ui/messageTray.js';

import {AppleMenu} from './lib/applemenu.js';
import {AppsPinch} from './lib/apps.js';
import {BarSize} from './lib/bar.js';
import {PANEL_CONF, readConf} from './lib/conf.js';
import {EjectWatch} from './lib/eject.js';
import {GlobalMenuColour} from './lib/gmenu.js';
import {Reopen} from './lib/reopen.js';

export default class Mbp115DesktopExtension extends Extension {
    enable() {
        this._eject = new EjectWatch(name => this._notify(_('Disk Not Ejected Properly'),
            _('Eject “%s” before you remove it. Data still being written may be lost.').format(name)));
        this._reopen = new Reopen();
        this._bar = new BarSize();
        this._apps = new AppsPinch();
        this._apple = new AppleMenu(_('About This Computer'));
        this._gmenu = new GlobalMenuColour();
        // the settings window writes panel.conf (atomic rename): the top bar follows at once
        this._applyConf();
        this._confMonitor = Gio.File.new_for_path(PANEL_CONF).monitor_file(Gio.FileMonitorFlags.WATCH_MOVES, null);
        this._confMonitor.connect('changed', () => this._applyConf());
    }

    _applyConf() {
        const c = readConf(PANEL_CONF);
        this._bar.apply(c);
        this._apple.apply(c);
    }

    _notify(title, body) {
        if (!this._source) {
            this._source = new MessageTray.Source({title: this.metadata.name,
                icon: Gio.ThemedIcon.new('drive-removable-media-symbolic')});
            this._source.connect('destroy', () => {
                this._source = null;
            });
            Main.messageTray.add(this._source);
        }
        this._source.addNotification(new MessageTray.Notification({source: this._source, title, body}));
    }

    disable() {
        this._confMonitor?.cancel();
        this._confMonitor = null;
        for (const part of ['_eject', '_reopen', '_bar', '_apps', '_apple', '_gmenu']) {
            this[part]?.destroy();
            this[part] = null;
        }
        this._source?.destroy();
    }
}
