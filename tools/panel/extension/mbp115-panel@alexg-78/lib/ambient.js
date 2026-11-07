// Automatic screen and keyboard brightness from the MacBook's own light sensor (applesmc).
//  - Screen: GNOME 49+ has a built-in "auto brightness target" (normally fed by gnome-settings-daemon
//    through iio-sensor-proxy). We feed it from the applesmc sensor; the brightness slider in Quick
//    Settings stays usable and acts as a bias, like on macOS.
//  - Keyboard: UPower's keyboard backlight interface. A manual change (keys or slider) pauses the
//    automatic for 15 minutes.
//  - Keyboard off after inactivity, like macOS (also without the automatic): off after N s without input,
//    back on with the next input. GNOME dims it itself at idle-dim (gsd-power) and restores its own value then.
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
        this._idleSec = 0;
        this._idleId = 0;
        this._activeId = 0;
        this._kbdSaved = null;   // the brightness before the inactivity switched it off
        this.light = null;
        this.kbdAvailable = null;   // null = unknown yet
    }

    get available() {
        return Boolean(this._hw.light);
    }

    configure({screen, kbd, kbdIdle = 0}) {
        this._setIdle(kbdIdle);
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
        if (this._kbdSaved !== null)   // switched off for inactivity
            return;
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

    _setIdle(sec) {
        if (sec === this._idleSec)
            return;
        this._idleSec = sec;
        this._armIdle();
    }

    // A timer on the idle time, not Mutter's idle watch: that one stays silent while an app inhibits idle
    // (video, the Claude app; seen 2026-11-07), macOS's keyboard timer only counts keys and trackpad.
    _armIdle(waitMs = this._idleSec * 1000) {
        if (this._idleId)
            GLib.Source.remove(this._idleId);
        this._idleId = 0;
        if (this._idleSec <= 0 || this._destroyed || this._activeId)
            return;
        this._idleId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, Math.max(100, waitMs), () => {
            this._idleId = 0;
            const left = this._idleSec * 1000 - global.backend.get_core_idle_monitor().get_idletime();
            if (left > 0)
                this._armIdle(left);
            else
                this._kbdOff().catch(() => {});
            return GLib.SOURCE_REMOVE;
        });
    }

    async _kbdOff() {
        this._activeId = global.backend.get_core_idle_monitor().add_user_active_watch(() => {
            this._activeId = 0;
            this._kbdOn().catch(() => {}).finally(() => this._armIdle());
        });
        const [cur] = await upower('GetBrightness', null, '(i)');
        if (cur <= 0 || this._destroyed || !this._activeId)   // already dark, or input came meanwhile
            return;
        this._kbdSaved = cur;
        await upower('SetBrightness', new GLib.Variant('(i)', [0]));
    }

    // gsd-power may restore its own value at the same moment (it had dimmed after us): then that one stays
    async _kbdOn() {
        const saved = this._kbdSaved;
        if (saved === null)
            return;
        try {
            await new Promise(r => GLib.timeout_add(GLib.PRIORITY_DEFAULT, 300, () => {
                r();
                return GLib.SOURCE_REMOVE;
            }));
            const [cur] = await upower('GetBrightness', null, '(i)');
            if (cur === 0)
                await upower('SetBrightness', new GLib.Variant('(i)', [saved]));
            this._kbdLast = cur === 0 ? saved : cur;   // not a change by the user for the automatic
        } finally {
            this._kbdSaved = null;
        }
    }

    destroy() {
        this._destroyed = true;
        if (this._idleId)
            GLib.Source.remove(this._idleId);
        this._idleId = 0;
        // The shell disables us when the screen locks after idle: the keyboard stays dark and the input watch
        // turns it back on with the first key or touch on the lock screen, like macOS (it lit up a black screen)
        const keepDark = this._kbdSaved !== null && this._activeId && Main.sessionMode.isLocked;
        if (this._activeId && !keepDark)
            global.backend.get_core_idle_monitor().remove_watch(this._activeId);
        if (this._kbdSaved !== null && !keepDark)   // never leave the keyboard dark
            upower('SetBrightness', new GLib.Variant('(i)', [this._kbdSaved])).catch(() => {});
        if (this._timer)
            GLib.Source.remove(this._timer);
        this._timer = 0;
        if (this._screen)
            this._releaseScreen();
    }
}
