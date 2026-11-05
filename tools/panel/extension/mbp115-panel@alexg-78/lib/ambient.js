// Automatic screen and keyboard brightness from the MacBook's own light sensor (applesmc).
//  - Screen: GNOME 49+ has a built-in "auto brightness target" (normally fed by gnome-settings-daemon
//    through iio-sensor-proxy). We feed it from the applesmc sensor; the brightness slider in Quick
//    Settings stays usable and acts as a bias, like on macOS.
//  - Keyboard: UPower's keyboard backlight interface. A manual change (keys or slider) pauses the
//    automatic for 15 minutes.
import GLib from 'gi://GLib';
import Gio from 'gi://Gio';

import * as Main from 'resource:///org/gnome/shell/ui/main.js';

import {PANEL_CONF, readConf, writeConf} from './conf.js';
import {readLight} from './hw.js';

const POLL_S = 3;
const KBD_PAUSE_S = 15 * 60;
const UPOWER = ['org.freedesktop.UPower', '/org/freedesktop/UPower/KbdBacklight', 'org.freedesktop.UPower.KbdBacklight'];

export function screenSupported() {
    return Boolean(Main.brightnessManager) && 'autoBrightnessTarget' in Main.brightnessManager;
}

// light (0-255) -> relative screen brightness 0.15 .. 1 (logarithmic, like the eye)
function screenTarget(light) {
    return 0.15 + 0.85 * Math.min(1, Math.log2(1 + light) / Math.log2(1 + 80));
}

// light -> keyboard backlight share of the maximum (off in daylight)
function kbdShare(light) {
    if (light <= 1)
        return 0.6;
    if (light <= 4)
        return 0.35;
    if (light <= 10)
        return 0.15;
    return 0;
}

async function upower(method, params = null, type = null) {
    const r = await Gio.DBus.system.call(...UPOWER, method, params,
        type ? new GLib.VariantType(type) : null, Gio.DBusCallFlags.NONE, 2000, null);
    return r ? r.deepUnpack() : null;
}

export class Ambient {
    constructor(hw) {
        this._hw = hw;
        this._screen = false;
        this._kbd = false;
        this._timer = 0;
        this._ema = null;
        this._sent = null;
        this._kbdMax = null;
        this._kbdLast = null;
        this._kbdPending = null;
        this._kbdPausedUntil = 0;
        this.light = null;
        this.kbdAvailable = null;   // null = unknown yet
    }

    get available() {
        return Boolean(this._hw.light);
    }

    configure({screen, kbd}) {
        const wasScreen = this._screen;
        this._screen = Boolean(screen) && screenSupported() && this.available;
        this._kbd = Boolean(kbd) && this.available;
        if (wasScreen && !this._screen)
            this._releaseScreen();
        if (this._screen && !wasScreen)
            this._gnomeAmbient(false);
        if ((this._screen || this._kbd) && !this._timer) {
            this._timer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT_IDLE, POLL_S, () => {
                this._tick().catch(e => console.warn(`mbp115-panel: ambient: ${e.message}`));
                return GLib.SOURCE_CONTINUE;
            });
            this._tick().catch(() => {});
        } else if (!this._screen && !this._kbd && this._timer) {
            GLib.Source.remove(this._timer);
            this._timer = 0;
        }
    }

    // GNOME's own automatic brightness (iio-sensor-proxy) would fight with ours: off while ours runs, and back on
    // afterwards if it was on before (remembered in panel.conf, so also across logins)
    _gnomeAmbient(on) {
        try {
            const schema = Gio.SettingsSchemaSource.get_default().lookup('org.gnome.settings-daemon.plugins.power', true);
            if (!schema?.has_key('ambient-enabled'))
                return;
            const s = new Gio.Settings({settings_schema: schema});
            if (!on && s.get_boolean('ambient-enabled')) {
                s.set_boolean('ambient-enabled', false);
                writeConf(PANEL_CONF, {gnome_ambient: 1});
            } else if (on && readConf(PANEL_CONF).gnome_ambient === '1') {
                s.set_boolean('ambient-enabled', true);
                writeConf(PANEL_CONF, {gnome_ambient: 0});
            }
        } catch {}
    }

    _releaseScreen() {
        if (screenSupported())
            Main.brightnessManager.autoBrightnessTarget = -1.0;
        this._sent = null;
        this._gnomeAmbient(true);
    }

    async _tick() {
        const light = await readLight(this._hw);
        if (light === null || this._destroyed)
            return;
        this.light = light;
        this._ema = this._ema === null ? light : this._ema * 0.6 + light * 0.4;

        if (this._screen) {
            const t = screenTarget(this._ema);
            // resend when the light changed, or when something else reset the target (-1)
            if (this._sent === null || Math.abs(t - this._sent) >= 0.04 || Main.brightnessManager.autoBrightnessTarget < 0) {
                Main.brightnessManager.autoBrightnessTarget = t;
                this._sent = t;
            }
        }
        if (this._kbd)
            await this._kbdTick(this._ema);
    }

    async _kbdTick(light) {
        try {
            if (this._kbdMax === null)
                [this._kbdMax] = await upower('GetMaxBrightness', null, '(i)');
            const [cur] = await upower('GetBrightness', null, '(i)');
            this.kbdAvailable = true;
            const now = GLib.get_monotonic_time() / 1e6;
            if (this._kbdLast !== null && cur !== this._kbdLast) {   // changed by the user
                this._kbdPausedUntil = now + KBD_PAUSE_S;
                this._kbdLast = null;
            }
            if (now < this._kbdPausedUntil)
                return;
            const want = Math.round(kbdShare(light) * this._kbdMax);
            if (want === cur) {
                this._kbdPending = null;
                this._kbdLast = cur;
                return;
            }
            if (this._kbdPending !== want) {   // needs the same result twice in a row (no flicker)
                this._kbdPending = want;
                return;
            }
            await upower('SetBrightness', new GLib.Variant('(i)', [want]));
            this._kbdLast = want;
            this._kbdPending = null;
        } catch {
            this.kbdAvailable = false;
        }
    }

    destroy() {
        this._destroyed = true;
        if (this._timer)
            GLib.Source.remove(this._timer);
        this._timer = 0;
        if (this._screen)
            this._releaseScreen();
    }
}
