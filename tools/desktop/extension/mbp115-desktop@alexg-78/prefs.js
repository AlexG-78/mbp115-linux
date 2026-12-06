// mbp115 Desktop - settings window (Extensions app / Extension Manager): MacBook Pro Control's pages General, Menu
// Bar and Changes without the hardware, from the same module (lib/pages.js) and the same panel.conf.
import Adw from 'gi://Adw';

import {ExtensionPreferences, gettext as _} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';
import * as Config from 'resource:///org/gnome/Shell/Extensions/js/misc/config.js';
import {PANEL_CONF, readConf, writeConf} from './lib/conf.js';
import {barPage, changesPage, sessionGroups} from './lib/pages.js';

// as ./desktop.sh --changes: the MacBook's ISO keys and the login step's lock screen part are not for this computer
const HIDE = ['lock-prompt', 'iso-keys'];
const LOGIN_STEP = ['boot-logo', 'login-screen'];   // the login step needs GNOME 51

export default class Mbp115DesktopPrefs extends ExtensionPreferences {
    fillPreferencesWindow(window) {
        window.set_default_size(720, 720);
        window.search_enabled = true;
        const general = new Adw.PreferencesPage({name: 'general', title: _('General'), icon_name: 'preferences-system-symbolic'});
        sessionGroups(_, general);
        window.add(general);
        window.add(barPage(_));
        const hide = parseInt(Config.PACKAGE_VERSION) >= 51 ? HIDE : [...HIDE, ...LOGIN_STEP];
        window.add(changesPage(_, window, {hide, missing: _('Run ./desktop.sh first.')}));
        // open on the page used last, like macOS settings
        const last = readConf(PANEL_CONF).prefs_page;
        if (['general', 'bar', 'changes'].includes(last))
            window.visible_page_name = last;
        window.connect('notify::visible-page-name', () => writeConf(PANEL_CONF, {prefs_page: window.visible_page_name}));
    }
}
