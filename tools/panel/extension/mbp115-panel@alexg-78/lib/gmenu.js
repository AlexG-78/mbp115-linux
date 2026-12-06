// The app menus in the menu bar (Global Menu, the kit's change `global-menu`) readable beside Blur my Shell.
// Global Menu colours its popup each time it opens: it clears the popup's own style and takes the background in
// effect at that moment, with its own opacity. Blur my Shell puts its popup style on the whole stage and gives a
// popup it does not blur the shell theme's background as the popup's own style: the one Global Menu clears. What
// is in effect then is Blur my Shell's dark fallback. With MacTahoe's light shell theme (the kit's dark menus
// switched off) that was dark text on dark glass. This puts the theme's background back, as on every other
// unblurred menu. Without Blur my Shell, or where it blurs the menus, nothing happens here.
import St from 'gi://St';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

const UNBLURRED = 'bms-popup-unblurred';   // Blur my Shell's mark on a popup it leaves unblurred

// Blur my Shell's styles only reach inside Main.uiGroup: a copy outside of it shows what the shell theme gives
function themeBackground(actor) {
    const style_class = actor.get_style_class_name().split(/\s+/).filter(name => !name.startsWith('bms-')).join(' ');
    const copy = new St.Widget({style_class, visible: false});
    global.stage.add_child(copy);
    const {red, green, blue, alpha} = copy.get_theme_node().get_background_color();
    copy.destroy();
    return alpha > 0 ? {rgb: `${red}, ${green}, ${blue}`, alpha: (alpha / 255).toFixed(2)} : null;
}

export class GlobalMenuColour {
    constructor() {
        this._buttons = new Map();   // button -> [its menu's handler, its own]
        this._box = Main.panel._leftBox;
        this._addedId = this._box.connect('child-added', (_box, child) => this._track(child));
        this._box.get_children().forEach(child => this._track(child));
    }

    _track(container) {
        const button = container.first_child;
        if (!button?._globalMenuButton || !button.menu || this._buttons.has(button))
            return;
        // Global Menu connects its own handler when it makes the button: this one runs after it
        const openId = button.menu.connect('open-state-changed', (_menu, open) => {
            if (open)
                this._colour(button);
        });
        const destroyId = button.connect('destroy', () => this._buttons.delete(button));
        this._buttons.set(button, [openId, destroyId]);
    }

    _colour(button) {
        const box = button.menu.box;
        if (!box.has_style_class_name(UNBLURRED))
            return;
        const theme = themeBackground(box);
        if (!theme)
            return;
        const style = box.get_style() ?? '';
        // its own blur (Global Menu's settings) needs its opacity to show through
        const own = button._globalMenuBlur ? style.match(/background-color: rgba\([^)]*, ([\d.]+)\)/)?.[1] : null;
        box.set_style(`${style.replace(/background(-color)?:[^;]*;?/g, '').trim()} ` +
            `background-color: rgba(${theme.rgb}, ${own ?? theme.alpha});`);
    }

    destroy() {
        this._box.disconnect(this._addedId);
        for (const [button, [openId, destroyId]] of this._buttons) {
            button.menu?.disconnect(openId);
            button.disconnect(destroyId);
        }
        this._buttons.clear();
    }
}
