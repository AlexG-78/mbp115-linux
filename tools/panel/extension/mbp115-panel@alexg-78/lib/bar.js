// The top bar's look (panel.conf), applied at once through a generated stylesheet: size and spacing (bar_height,
// bar_icons, bar_text, bar_gap), font (bar_font) and colours (bar_bg with bar_transparency, bar_fg). The settings
// window writes the values (lib/pages.js).
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Pango from 'gi://Pango';
import St from 'gi://St';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';

import {BAR_DEFAULTS} from './conf.js';

const CSS_PATH = GLib.build_filenamev([GLib.get_user_runtime_dir(), 'mbp115-panel-bar.css']);
const CSS_FILE = Gio.File.new_for_path(CSS_PATH);
const TRAY = 'org.gnome.shell.extensions.appindicator';
const COMPACT = 'compact-mode-enabled';

const theme = () => St.ThemeContext.get_for_stage(global.stage).get_theme();

// "#1e1e21" -> [30, 30, 33], anything else -> null
const rgb = text => /^#[0-9a-f]{6}$/i.test(text ?? '') ? [1, 3, 5].map(i => parseInt(text.slice(i, i + 2), 16)) : null;

// "Inter Semi-Bold Italic" -> {family, weight, style}: what GNOME Shell's CSS knows of a font (no width)
function fontOf(text) {
    if (!text)
        return null;
    const d = Pango.FontDescription.from_string(text);
    return {family: (d.get_family() ?? '').replace(/["\\;{}]/g, ''), weight: d.get_weight(),
        style: {[Pango.Style.ITALIC]: 'italic', [Pango.Style.OBLIQUE]: 'oblique'}[d.get_style()] ?? 'normal'};
}

// The highlight of a button under the pointer (hover) and of one that is open (lit), in a colour "r, g, b": themes
// draw it white, as an inset shadow. MacTahoe draws the clock's on the label inside the button.
function highlights(panel, colour, hover, lit) {
    const b = `${panel} .panel-button`, open = [':active', ':overview', ':focus', ':checked'];
    const shadow = alpha => `box-shadow: inset 0 0 0 1000px rgba(${colour}, ${alpha}) !important;`;
    return `${b}:hover, ${b}:hover.clock-display .clock { ${shadow(hover)} }
${open.map(s => `${b}${s}, ${b}${s}.clock-display .clock`).join(', ')} { ${shadow(lit)} }
${[':hover', ...open].map(s => `${b}${s}.clock-display`).join(', ')} { box-shadow: none !important; }
`;
}

// The stylesheet for {icons, text, gap, height, trayCompact, font, bg, fg}. Written against MacTahoe (#panel 40 px
// high, every button 12 px padding and a 6 px transparent border the highlight stays inside, icons 16 px + 4 px
// padding, the clock 16 px more), with !important where MacTahoe or Blur my Shell use it; the selectors are GNOME
// Shell's own.
//   gap     px between what one sees of two status items at the right: an icon or a text keeps 4 px inside its
//           highlight, the rest lies between the highlights. The app menus on the left keep their own spacing.
//   height  px, 0 = the theme's own. The highlight is 28 px high, in a low bar 1 px from its edges.
//   font    {family, weight, style}, null = the theme's own. A bold application name stays bold.
//   bg      [red, green, blue, alpha], null = the theme's own. Above Blur my Shell's blur of the wallpaper, in
//           place of its tint. The overview keeps its bar: clear, with white text.
//   fg      [red, green, blue] of text, symbolic icons and highlights, null = the theme's own. Status icons get it
//           by name: Ubuntu's own stylesheet (Yaru), which the shell keeps below every theme, sets theirs with
//           !important. The icons that say the microphone, the camera or the screen is in use stay orange.
export function barCss({icons, text, gap, height, trayCompact, font, bg, fg}) {
    const pad = Math.max(0, Math.round(gap / 2) - 4);
    const right = '#panel #panelRight .panel-button';
    let css = `#panel { font-size: ${text}pt; }
#panel .panel-button StIcon { icon-size: ${icons}px !important; }
#panel .panel-button .system-status-icon { padding-top: 0 !important; padding-bottom: 0 !important; }
${right} { -natural-hpadding: ${pad}px; -minimum-hpadding: ${pad}px; border-left-width: ${pad}px !important; border-right-width: ${pad}px !important; }
${right} > StLabel { padding: 0 4px; }
${right} .appindicator-box { margin: ${trayCompact ? '0' : '0 4px'}; }
${right}.clock-display .clock { padding: 0 4px !important; border-left-width: 0 !important; border-right-width: 4px !important; }
#panel #panelRight Gjs_status_keyboard_InputSourceIndicator.panel-button { -natural-hpadding: ${pad + 4}px !important; -minimum-hpadding: ${pad + 4}px !important; }
${right}.screen-recording-indicator, ${right}.screen-sharing-indicator { -natural-hpadding: ${pad + 6}px; -minimum-hpadding: ${pad + 6}px; }
`;
    if (height) {
        const inset = Math.max(1, Math.round((height - 28) / 2));
        css += `#panelBox #panel { height: ${height}px !important; }
#panelBox #panel .panel-button, #panelBox #panel .panel-button.clock-display .clock { border-top-width: ${inset}px !important; border-bottom-width: ${inset}px !important; }
`;
    }
    if (font)
        css += `#panelBox #panel { ${font.family ? `font-family: "${font.family}"; ` : ''}font-weight: ${font.weight}; font-style: ${font.style}; }\n`;
    const overview = ['#panelBox #panel:overview', ...['unlock', 'login', 'lock'].map(s => `#panelBox #panel.${s}-screen`)];
    if (bg) {
        css += `#panelBox #panel { background-color: rgba(${bg.join(', ')}) !important; }
${overview.join(', ')} { background-color: transparent !important; }
`;
    }
    if (fg) {
        const dot = '.panel-button#panelActivities .workspace-dot', icon = '.system-status-icon';
        const inUse = ['screencast', 'remote-access', 'privacy'].map(s => `.${s}-indicator`);
        css += `#panelBox #panel .panel-button, #panelBox #panel ${icon} { color: rgb(${fg.join(', ')}) !important; }
#panelBox #panel ${dot} { background-color: rgb(${fg.join(', ')}) !important; }
${highlights('#panelBox #panel', fg.join(', '), 0.15, 0.28)}${overview.map(p => `${p} .panel-button, ${p} ${icon}`).join(', ')} { color: rgba(255, 255, 255, 0.85) !important; }
${overview.map(p => `${p} ${dot}`).join(', ')} { background-color: #ffffff !important; }
${overview.map(p => highlights(p, '255, 255, 255', 0.1, 0.16)).join('')}${['#panelBox #panel', ...overview].flatMap(p => inUse.map(i => `${p} ${i}`)).join(', ')} { color: #e9873a !important; }
`;
    }
    return css;
}

export class BarSize {
    constructor() {
        if (Gio.SettingsSchemaSource.get_default().lookup(TRAY, true))
            this._tray = new Gio.Settings({schema_id: TRAY});
    }

    apply(conf) {
        const num = key => Number(conf[key]) || 0;
        const size = {icons: num('bar_icons') || BAR_DEFAULTS.bar_icons, text: num('bar_text') || BAR_DEFAULTS.bar_text,
            gap: num('bar_gap') || BAR_DEFAULTS.bar_gap, height: num('bar_height'),
            font: fontOf(conf.bar_font), bg: rgb(conf.bar_bg), fg: rgb(conf.bar_fg)};
        if (size.bg) {   // 0 % is solid, 100 % clear
            const see = conf.bar_transparency === undefined || isNaN(Number(conf.bar_transparency))
                ? BAR_DEFAULTS.bar_transparency : Number(conf.bar_transparency);
            size.bg.push((1 - Math.min(100, Math.max(0, see)) / 100).toFixed(2));
        }
        if (this._tray) {
            // tray icons ignore CSS and take this key; a size the user set there stays
            if ([0, this._icons].includes(this._tray.get_int('icon-size')))
                this._tray.set_int('icon-size', size.icons);
            // Ubuntu's tray buttons put their own 10 px beside each icon in compact mode, its default, past any
            // stylesheet: off while the kit spaces the bar. Compact mode switched on by the user stays
            if (this._tray.settings_schema.has_key(COMPACT)) {
                if (this._tray.get_user_value(COMPACT) === null)
                    this._tray.set_boolean(COMPACT, false);
                size.trayCompact = this._tray.get_boolean(COMPACT);
            }
        }
        this._icons = size.icons;
        const css = barCss(size);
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
        if (!this._tray || Main.sessionMode.isLocked)
            return;
        if (this._tray.get_int('icon-size') === this._icons)
            this._tray.reset('icon-size');
        // as with the size: a value that is the kit's goes back to the default, also one the user set to the same
        if (this._tray.settings_schema.has_key(COMPACT) && this._tray.get_boolean(COMPACT) === false)
            this._tray.reset(COMPACT);
    }
}
