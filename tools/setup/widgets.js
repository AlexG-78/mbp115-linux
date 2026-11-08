// Small libadwaita helpers shared by the pages of MacBook Pro Setup.
import Adw from 'gi://Adw';
import Gtk from 'gi://Gtk?version=4.0';

import {_} from './kit.js';

export function group(parent, title = '', description = '') {
    const g = new Adw.PreferencesGroup({title: title ?? '', description: description ?? ''});
    parent.add(g);
    return g;
}

export function row(title, subtitle = '', icon = null) {
    const r = new Adw.ActionRow({title, subtitle: subtitle ?? '', use_markup: false});
    if (icon)
        r.add_prefix(new Gtk.Image({icon_name: icon}));
    return r;
}

// a step or option of the wizard: a check in front, it takes effect with "Set Up"
export function checkRow(title, subtitle = '', active = true) {
    const check = new Gtk.CheckButton({active, valign: Gtk.Align.CENTER});
    const r = new Adw.ActionRow({title, subtitle, use_markup: false, activatable_widget: check});
    r.add_prefix(check);
    return [r, check];
}

export function label(text, ...classes) {
    return new Gtk.Label({label: text, valign: Gtk.Align.CENTER, css_classes: classes});
}

// a dim, centred sentence under a list
export function note(text, ...classes) {
    return new Gtk.Label({label: text, wrap: true, justify: Gtk.Justification.CENTER, max_width_chars: 64,
        css_classes: ['dim-label', ...classes]});
}

export function button(text, onClick, ...classes) {
    const b = new Gtk.Button({label: text, valign: Gtk.Align.CENTER, use_underline: true, css_classes: classes});
    b.connect('clicked', onClick);
    return b;
}

const STATES = {
    done: ['object-select-symbolic', 'success', () => _('Done')],
    todo: ['radio-symbolic', 'dim-label', () => _('Open')],
    failed: ['dialog-error-symbolic', 'error', () => _('Failed')],
    warn: ['dialog-warning-symbolic', 'warning', () => _('Warning')],
};

// the state of a row as a prefix or suffix, with a tooltip and a label for screen readers
export function stateIcon(kind) {
    if (kind === 'running')
        return Object.assign(new Adw.Spinner({valign: Gtk.Align.CENTER}), {tooltip_text: _('Running')});
    const [icon, cls, text] = STATES[kind];
    const img = new Gtk.Image({icon_name: icon, tooltip_text: text(), css_classes: [cls], valign: Gtk.Align.CENTER});
    img.update_property([Gtk.AccessibleProperty.LABEL], [text()]);
    return img;
}

export function stateRow(kind, title, subtitle = '') {
    const r = row(title, subtitle);
    r.add_prefix(stateIcon(kind));
    return r;
}

// centred icon, title and text at the top of a page (like Adw.StatusPage, but inside a scrolling page)
export function header({icon = null, file = null, title, description = '', size = 64, iconClass = null}) {
    const box = new Gtk.Box({orientation: Gtk.Orientation.VERTICAL, spacing: 12, halign: Gtk.Align.CENTER,
        margin_bottom: 12});
    if (icon || file) {
        const img = file ? Gtk.Image.new_from_file(file) : new Gtk.Image({icon_name: icon});
        img.pixel_size = size;
        if (iconClass)
            img.add_css_class(iconClass);
        box.append(img);
    }
    box.append(new Gtk.Label({label: title, wrap: true, justify: Gtk.Justification.CENTER, css_classes: ['title-1']}));
    if (description)
        box.append(new Gtk.Label({label: description, wrap: true, justify: Gtk.Justification.CENTER, max_width_chars: 52,
            css_classes: ['body', 'dim-label']}));
    return box;
}

export function pills(...buttons) {
    const box = new Gtk.Box({spacing: 12, halign: Gtk.Align.CENTER, homogeneous: true, margin_top: 12});
    for (const b of buttons) {
        b.add_css_class('pill');
        box.append(b);
    }
    return box;
}

// a page with its own header bar: title and subtitle in Adw.WindowTitle, buttons at the end
export function navPage({title, subtitle = '', tag = null, content, end = [], banner = null, help = true}) {
    const tv = new Adw.ToolbarView();
    const hb = new Adw.HeaderBar();
    const wt = new Adw.WindowTitle({title, subtitle});
    hb.title_widget = wt;
    for (const w of end)
        hb.pack_end(w);
    if (help)
        hb.pack_end(new Gtk.Button({icon_name: 'help-browser-symbolic', action_name: 'app.help', tooltip_text: _('Help')}));
    tv.add_top_bar(hb);
    if (banner)
        tv.add_top_bar(banner);
    tv.content = content;
    const page = new Adw.NavigationPage({title, child: tv, ...tag ? {tag} : {}});
    page.windowTitle = wt;
    page.toolbar = tv;
    return page;
}
