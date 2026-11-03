// Menu building blocks that look like the rest of GNOME Shell's menus.
import Clutter from 'gi://Clutter';
import GObject from 'gi://GObject';
import Pango from 'gi://Pango';
import St from 'gi://St';

import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';
import {Slider} from 'resource:///org/gnome/shell/ui/slider.js';

import {vbox} from './util.js';

export const RADIO_ON = PopupMenu.Ornament.DOT;
export const RADIO_OFF = PopupMenu.Ornament.NO_DOT ?? PopupMenu.Ornament.NONE;
const DIM = 170;   // opacity for secondary text: works in the light and the dark shell theme
// display-only rows stay reactive with activate and hover off: themes such as MacTahoe grey out non-reactive rows

export const HeaderItem = GObject.registerClass(
class HeaderItem extends PopupMenu.PopupBaseMenuItem {
    _init(gicon) {
        super._init({activate: false, hover: false, can_focus: false, style_class: 'mbp115-header'});
        this.add_child(new St.Icon({gicon, icon_size: 32, style_class: 'mbp115-header-icon'}));
        const texts = vbox({x_expand: true, y_align: Clutter.ActorAlign.CENTER});
        this.title = new St.Label({text: 'MacBook Pro', style_class: 'mbp115-title'});
        this.subtitle = new St.Label({text: '', style_class: 'mbp115-subtitle'});
        this.subtitle.opacity = DIM;
        texts.add_child(this.title);
        texts.add_child(this.subtitle);
        this.add_child(texts);
        this.pill = new St.Label({text: '', style_class: 'mbp115-pill', y_align: Clutter.ActorAlign.CENTER});
        this.add_child(this.pill);
    }

    setPill(text, kind) {
        this.pill.text = text;
        for (const k of ['ok', 'warn', 'info', 'bad'])
            this.pill[k === kind ? 'add_style_class_name' : 'remove_style_class_name'](`mbp115-pill-${k}`);
    }
});

// one or more dim lines under a control
export const CaptionItem = GObject.registerClass(
class CaptionItem extends PopupMenu.PopupBaseMenuItem {
    _init(text = '') {
        super._init({activate: false, hover: false, can_focus: false, style_class: 'mbp115-caption-item'});
        this.label = new St.Label({text, style_class: 'mbp115-caption', x_expand: true});
        this.label.clutter_text.line_wrap = true;
        this.label.clutter_text.ellipsize = Pango.EllipsizeMode.NONE;
        this.label.opacity = DIM;
        this.add_child(this.label);
    }

    set text(t) {
        this.label.text = t;
        this.visible = Boolean(t);
    }
});

// "key    value" line
export const InfoItem = GObject.registerClass(
class InfoItem extends PopupMenu.PopupBaseMenuItem {
    _init(key = '') {
        super._init({activate: false, hover: false, can_focus: false, style_class: 'mbp115-info-item'});
        this.key = new St.Label({text: key, style_class: 'mbp115-info-key', y_align: Clutter.ActorAlign.START});
        this.key.opacity = DIM;
        this.value = new St.Label({text: '', style_class: 'mbp115-info-value', x_expand: true});
        this.value.clutter_text.line_wrap = true;
        this.value.clutter_text.ellipsize = Pango.EllipsizeMode.NONE;
        this.add_child(this.key);
        this.add_child(this.value);
    }
});

// row of value tiles: [{key, caption}]
export const StatsItem = GObject.registerClass(
class StatsItem extends PopupMenu.PopupBaseMenuItem {
    _init(tiles) {
        super._init({activate: false, hover: false, can_focus: false, style_class: 'mbp115-stats-item'});
        this._values = {};
        this._captions = {};
        const row = new St.BoxLayout({x_expand: true, style_class: 'mbp115-stats'});
        for (const {key, caption} of tiles) {
            const tile = vbox({x_expand: true, style_class: 'mbp115-stat'});
            const value = new St.Label({text: '–', style_class: 'mbp115-stat-value', x_align: Clutter.ActorAlign.CENTER});
            const cap = new St.Label({text: caption, style_class: 'mbp115-stat-caption', x_align: Clutter.ActorAlign.CENTER});
            cap.opacity = DIM;
            tile.add_child(value);
            tile.add_child(cap);
            row.add_child(tile);
            this._values[key] = value;
            this._captions[key] = cap;
        }
        this.add_child(row);
    }

    set(key, text, caption = null) {
        this._values[key].text = text;
        if (caption !== null)
            this._captions[key].text = caption;
    }
});

export const SliderItem = GObject.registerClass(
class SliderItem extends PopupMenu.PopupBaseMenuItem {
    _init(label) {
        super._init({activate: false, style_class: 'mbp115-slider-item'});
        this.label = new St.Label({text: label, y_align: Clutter.ActorAlign.CENTER, style_class: 'mbp115-slider-label'});
        this.add_child(this.label);
        this.slider = new Slider(0.5);
        this.slider.x_expand = true;
        this.slider.accessible_name = label;
        this.add_child(this.slider);
        this.value = new St.Label({text: '', y_align: Clutter.ActorAlign.CENTER, style_class: 'mbp115-slider-value'});
        this.add_child(this.value);
    }
});

export function addStatus(subItem) {   // dim text on the right of a submenu item, before the arrow
    const label = new St.Label({text: '', y_align: Clutter.ActorAlign.CENTER, style_class: 'mbp115-sub-status'});
    label.opacity = DIM;
    subItem.insert_child_at_index(label, subItem.get_n_children() - 1);
    return label;
}

export function withIcon(item, gicon) {   // icon in front of a switch row, aligned with the other rows
    item.insert_child_at_index(new St.Icon({gicon, style_class: 'popup-menu-icon'}), 1);
    return item;
}

export function setSwitchBusy(item, text) {   // text replaces the switch (non-reactive); null = switch back
    if (typeof item.setStatus === 'function')
        item.setStatus(text);
    else
        item.reactive = text === null;
}

export function subMenu(menu, label, iconName) {
    const item = new PopupMenu.PopupSubMenuMenuItem(label, true);
    if (iconName)
        item.icon.icon_name = iconName;
    item.status = addStatus(item);
    menu.addMenuItem(item);
    return item;
}

export function radioGroup(menu, entries, onSelect) {   // entries: [[id, label]] -> {id: item}
    const items = {};
    for (const [id, label] of entries)
        items[id] = menu.addAction(label, () => onSelect(id));
    return items;
}

export function setRadio(items, selected) {
    for (const [id, item] of Object.entries(items))
        item.setOrnament(id === selected ? RADIO_ON : RADIO_OFF);
}
