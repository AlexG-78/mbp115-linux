// Size of the top bar's icons and text (panel.conf: bar_icons, bar_text), applied at once through a generated stylesheet.
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import St from 'gi://St';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';

import {BAR_DEFAULTS} from './conf.js';

const CSS_PATH = GLib.build_filenamev([GLib.get_user_runtime_dir(), 'mbp115-panel-bar.css']);
const CSS_FILE = Gio.File.new_for_path(CSS_PATH);
const TRAY = 'org.gnome.shell.extensions.appindicator';

const theme = () => St.ThemeContext.get_for_stage(global.stage).get_theme();

export class BarSize {
    constructor() {
        if (Gio.SettingsSchemaSource.get_default().lookup(TRAY, true))
            this._tray = new Gio.Settings({schema_id: TRAY});
    }

    apply(conf) {
        const icons = Number(conf.bar_icons) || BAR_DEFAULTS.bar_icons;
        const text = Number(conf.bar_text) || BAR_DEFAULTS.bar_text;
        // tray icons ignore CSS and take this key; a size the user set there stays
        if (this._tray && [0, this._icons].includes(this._tray.get_int('icon-size')))
            this._tray.set_int('icon-size', icons);
        this._icons = icons;
        // MacTahoe: #panel 40 px high, 28 px inside the button's border, icons 16 px + 4 px padding
        const css = `#panel { font-size: ${text}pt; }
#panel .panel-button StIcon { icon-size: ${icons}px !important; }
#panel .panel-button .system-status-icon { padding-top: 0 !important; padding-bottom: 0 !important; }
`;
        if (css === this._css)
            return;
        this._css = css;
        theme().unload_stylesheet(CSS_FILE);
        GLib.file_set_contents(CSS_PATH, css);
        theme().load_stylesheet(CSS_FILE);
    }

    destroy() {
        theme().unload_stylesheet(CSS_FILE);
        // the shell also disables the extension at every screen lock
        if (this._tray && !Main.sessionMode.isLocked && this._tray.get_int('icon-size') === this._icons)
            this._tray.reset('icon-size');
    }
}
