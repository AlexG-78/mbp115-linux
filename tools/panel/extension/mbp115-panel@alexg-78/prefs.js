// MacBook Pro Control - preferences window (Extensions app / Extension Manager).
// Writes the same key=value files as the menu; the menu applies panel.conf changes at once,
// the trackpad library re-reads input.conf by itself.
import Adw from 'gi://Adw';
import Gtk from 'gi://Gtk';

import {ExtensionPreferences, gettext as _} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';
import {INPUT_CONF, PANEL_CONF, readConf, writeConf} from './lib/conf.js';

function switchRow(group, title, subtitle, path, key, defaultOn) {
    const row = new Adw.SwitchRow({title, subtitle: subtitle ?? ''});
    const v = readConf(path)[key];
    row.active = v === undefined ? defaultOn : v !== '0';
    row.connect('notify::active', () => writeConf(path, {[key]: row.active ? 1 : 0}));
    group.add(row);
}

export default class MacBookProControlPrefs extends ExtensionPreferences {
    fillPreferencesWindow(window) {
        const page = new Adw.PreferencesPage({title: _('General'), icon_name: 'preferences-system-symbolic'});
        window.add(page);

        const menu = new Adw.PreferencesGroup({title: _('Menu')});
        switchRow(menu, _('Show advanced items'), _('Kernel details, Radeon settings, trackpad, keyboard and diagnostics'),
            PANEL_CONF, 'advanced', false);
        page.add(menu);

        const light = new Adw.PreferencesGroup({title: _('Automatic brightness'),
            description: _('Follows the light sensor of the Mac.')});
        switchRow(light, _('Screen'), _('Needs GNOME 49 or newer.'), PANEL_CONF, 'auto_screen', false);
        switchRow(light, _('Keyboard backlight'), null, PANEL_CONF, 'auto_kbd', false);
        page.add(light);

        const radeon = new Adw.PreferencesGroup({title: 'Radeon'});
        switchRow(radeon, _('Hint after 10 min on battery'), _('When the Radeon is on while running on battery.'),
            PANEL_CONF, 'radeon_battery_warn', true);
        page.add(radeon);

        const tp = new Adw.PreferencesGroup({title: _('Trackpad'),
            description: _('Same for every app. Chrome and Electron apps scroll a bit farther by design.')});
        const scroll = new Adw.SpinRow({
            title: _('Scroll factor'),
            digits: 2,
            adjustment: new Gtk.Adjustment({lower: 0.1, upper: 1.5, step_increment: 0.05, page_increment: 0.1}),
        });
        scroll.value = Number(readConf(INPUT_CONF).scroll ?? '1') || 1;
        scroll.connect('notify::value', () => writeConf(INPUT_CONF, {scroll: scroll.value.toFixed(2)}));
        tp.add(scroll);
        switchRow(tp, _('macOS scroll acceleration'), _('Slow movements scroll precisely, fast ones go farther.'),
            INPUT_CONF, 'scroll_accel', true);
        page.add(tp);
    }
}
