// MacBook Pro Control - top-bar menu for MacBook Pro hardware (part of https://github.com/AlexG-78/mbp115-linux)
//
// Kernel state and updates (with build progress), Radeon on/off (also as a Quick Settings tile) with
// temperature and clock, boot GPU, sensors, fan profile, automatic screen/keyboard brightness from the
// Mac's light sensor, macOS-like trackpad options incl. global scroll factor and scroll acceleration, Fn keys, Mission
// Control/Launchpad keys and diagnostics.
// The kit's command-line tools do the work; root actions go through pkexec:
//   /usr/local/libexec/mbp115/mbp115-ctl      fixed commands, no password for the active local user
//   /usr/local/libexec/mbp115/mbp115-bootgpu  firmware GPU switch, administrator password
// Reads are sysfs files (async); sensors are polled only while the menu is open.

import GLib from 'gi://GLib';
import Gio from 'gi://Gio';
import GObject from 'gi://GObject';
import St from 'gi://St';

import {Extension, gettext as _} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Config from 'resource:///org/gnome/shell/misc/config.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as MessageTray from 'resource:///org/gnome/shell/ui/messageTray.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';
import * as QuickSettings from 'resource:///org/gnome/shell/ui/quickSettings.js';

import {Ambient, screenSupported} from './lib/ambient.js';
import {BootGpuDialog} from './lib/dialogs.js';
import {discover, readBattery, readFans, readLight, readRadeon, readSmcTemps} from './lib/hw.js';
import {BIN, INPUT_CONF, LIBEXEC, PANEL_CONF, STATE_DIR, fmt, lastLines, minutes,
    readConf, readNumber, readText, run, spawn, openTerminal, writeConf} from './lib/util.js';
import {CaptionItem, HeaderItem, InfoItem, SliderItem, StatsItem, radioGroup, setRadio, setSwitchBusy, subMenu,
    withIcon} from './lib/widgets.js';

const CTL = `${LIBEXEC}/mbp115-ctl`;
const BOOTGPU = `${LIBEXEC}/mbp115-bootgpu`;
const TOUCHPAD = 'org.gnome.desktop.peripherals.touchpad';
const KEYS = 'org.gnome.shell.keybindings';
const SPOTLIGHT = 'mbp115-spotlight@alexg-78';
const KERNEL_EVERY = 30 * 60;           // seconds between kernel update checks
const RADEON_WARN_AFTER = 10 * 60;      // seconds on battery with the Radeon on before a hint
const SCROLL = [0.1, 1.5];              // slider ranges; 0.3 feels right on the MacBookPro11,5 with acceleration on
const SPEED = [0.5, 2.0];
const BUILD_PHASES = ['prepare', 'build', 'install'];

const toSlider = (v, [a, b]) => (Math.min(b, Math.max(a, v)) - a) / (b - a);
const fromSlider = (s, [a, b]) => a + s * (b - a);

// ------------------------------------------------------------------------------- Quick Settings tile
const RadeonTile = GObject.registerClass(
class RadeonTile extends QuickSettings.SystemIndicator {
    _init(gicon, onClick) {
        super._init();
        this.toggle = new QuickSettings.QuickToggle({title: 'Radeon', gicon, toggleMode: false});
        this.toggle.connect('clicked', () => onClick(!this.toggle.checked));
        this.quickSettingsItems.push(this.toggle);
    }

    destroy() {
        this.quickSettingsItems.forEach(item => item.destroy());
        super.destroy();
    }
});

// ------------------------------------------------------------------------------------- indicator
const Indicator = GObject.registerClass(
class Indicator extends PanelMenu.Button {
    _init(ext) {
        super._init(0.5, 'MacBook Pro');
        this._ext = ext;
        this._hw = discover();
        this._sources = [];
        this._busy = false;
        this._kernel = {update: false, line: '', checked: 0};
        this._gpu = {on: false, drivesPanel: false, canOn: false};
        this._build = null;
        this._radeonBatterySince = 0;
        this._radeonWarned = false;
        this._tp = new Gio.Settings({schema_id: TOUCHPAD});
        this._keys = new Gio.Settings({schema_id: KEYS});
        this._ambient = new Ambient(this._hw);

        // panel: laptop (badge when a kernel update/restart waits) + chip while the Radeon is on
        const panel = new St.BoxLayout({style_class: 'panel-status-indicators-box'});
        this._icon = new St.Icon({gicon: ext.icon('mbp115-laptop-symbolic'), style_class: 'system-status-icon'});
        this._gpuIcon = new St.Icon({gicon: ext.icon('mbp115-gpu-symbolic'), style_class: 'system-status-icon', visible: false});
        panel.add_child(this._icon);
        panel.add_child(this._gpuIcon);
        this.add_child(panel);

        this._buildMenu();
        this.menu.connect('open-state-changed', (_m, open) => this._menuOpened(open));

        if (this._hw.dgpu) {
            this._tile = new RadeonTile(ext.icon('mbp115-gpu-symbolic'), on => this._setGpu(on));
            Main.panel.statusArea.quickSettings.addExternalIndicator(this._tile);
        }

        this._cleanupPerApp();
        this._applyPanelConf();
        // the preferences window writes panel.conf (atomic rename): apply its changes right away
        this._confMonitor = Gio.File.new_for_path(PANEL_CONF).monitor_file(Gio.FileMonitorFlags.WATCH_MOVES, null);
        this._confMonitor.connect('changed', () => this._applyPanelConf());

        this._every(10, () => this._refreshQuick());
        this._every(KERNEL_EVERY, () => this._refreshKernel());
        this._once(4, () => {
            this._refreshQuick();
            this._refreshKernel();
        });
    }

    // ================================================================================ menu
    _buildMenu() {
        const m = this.menu;
        this._header = new HeaderItem(this._ext.icon('mbp115-laptop-symbolic'));
        m.addMenuItem(this._header);
        m.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        this._buildKernel(m);
        m.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        this._buildGraphics(m);
        m.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        this._buildPerformance(m);
        m.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        this._buildTrackpad(m);
        this._buildTrackpadOptions(m);
        this._buildKeyboard(m);
        m.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        this._buildDiagnostics(m);
    }

    _buildKernel(m) {
        this._kernelItem = subMenu(m, _('Kernel'), 'application-x-firmware-symbolic');
        this._kinfo = {};
        for (const [key, label] of [['running', _('Running')], ['patched', _('Patched')], ['ubuntu', _('Ubuntu')],
            ['archive', _('Available')], ['changes', _('Changes')]]) {
            this._kinfo[key] = new InfoItem(label);
            this._kernelItem.menu.addMenuItem(this._kinfo[key]);
        }
        this._watchSwitch = new PopupMenu.PopupSwitchMenuItem(_('Update notifications'), true);
        this._watchSwitch.connect('toggled', (_i, on) => run([`${BIN}/mbp115-kernel`, 'watch', on ? 'on' : 'off']));
        this._kernelItem.menu.addMenuItem(this._watchSwitch);

        // one action row: update available / building / restart needed / build failed
        this._kAction = new PopupMenu.PopupImageMenuItem('', 'software-update-available-symbolic');
        this._kAction.add_style_class_name('mbp115-update');
        this._kAction.connect('activate', () => this._kernelAction?.());
        this._kAction.visible = false;
        m.addMenuItem(this._kAction);
        this._kCaption = new CaptionItem();
        this._kCaption.visible = false;
        m.addMenuItem(this._kCaption);
    }

    _buildGraphics(m) {
        this._gpuSwitch = withIcon(new PopupMenu.PopupSwitchMenuItem('Radeon R9 M370X', false),
            this._ext.icon('mbp115-gpu-symbolic'));
        this._gpuSwitch.connect('toggled', (_i, on) => this._setGpu(on));
        m.addMenuItem(this._gpuSwitch);
        this._gpuCaption = new CaptionItem();
        m.addMenuItem(this._gpuCaption);

        this._gpuMore = subMenu(m, _('Radeon settings'), 'preferences-system-symbolic');
        this._autoOff = new PopupMenu.PopupSwitchMenuItem(_('Off at startup'), true);
        this._autoOff.connect('toggled', (_i, on) => this._privileged(['auto-off', on ? 'on' : 'off'],
            _('Could not change the startup setting'), () => this._refreshQuick()));
        this._gpuMore.menu.addMenuItem(this._autoOff);
        this._batteryWarn = new PopupMenu.PopupSwitchMenuItem(_('Hint after 10 min on battery'), true);
        this._batteryWarn.connect('toggled', (_i, on) => writeConf(PANEL_CONF, {radeon_battery_warn: on ? 1 : 0}));
        this._gpuMore.menu.addMenuItem(this._batteryWarn);
        this._gpuMore.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem(_('Boot GPU (after a restart)')));
        this._bootItems = radioGroup(this._gpuMore.menu, [
            ['igpu', _('Intel – cooler, longer battery life')],
            ['dgpu', _('Radeon – drives the screen')],
        ], id => this._askBootGpu(id));
    }

    _buildPerformance(m) {
        this._stats = new StatsItem([
            {key: 'cpu', caption: _('CPU')}, {key: 'temp', caption: _('Package')},
            {key: 'fan', caption: _('Fans rpm')}, {key: 'power', caption: _('Power')}]);
        m.addMenuItem(this._stats);
        this._brake = new CaptionItem();
        m.addMenuItem(this._brake);

        this._sensorsItem = subMenu(m, _('Sensors and fans'));
        this._sensorsItem.icon.gicon = this._ext.icon('mbp115-thermometer-symbolic');
        this._sensorRows = [];
        for (let i = 0; i < 5; i++) {
            const row = new InfoItem('');
            this._sensorRows.push(row);
            this._sensorsItem.menu.addMenuItem(row);
        }
        this._sensorsItem.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        this._fanRow = new InfoItem(_('Fans'));
        this._batRow = new InfoItem(_('Battery'));
        this._sensorsItem.menu.addMenuItem(this._fanRow);
        this._sensorsItem.menu.addMenuItem(this._batRow);
        this._sensorsItem.menu.connect('open-state-changed', (_s, open) => open && this._refreshSensorList());

        this._sensorsItem.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem(_('Fan profile')));
        this._fanItems = radioGroup(this._sensorsItem.menu, [
            ['quiet', _('Quiet – fans start later')],
            ['normal', _('Normal')],
            ['cool', _('Cool – fans start earlier')],
            ['max', _('Maximum cooling')],
        ], id => this._privileged(['fan', id], _('Could not change the fan profile'), () => this._refreshFanProfile()));
        this._fanCaption = new CaptionItem(_('Thresholds for mbpfan; the CPU still protects itself at 100 °C.'));
        this._sensorsItem.menu.addMenuItem(this._fanCaption);
    }

    _buildLight(menu) {
        this._lightSep = new PopupMenu.PopupSeparatorMenuItem(_('Automatic brightness'));
        menu.addMenuItem(this._lightSep);
        this._autoScreen = new PopupMenu.PopupSwitchMenuItem(_('Screen'), false);
        this._autoScreen.connect('toggled', (_i, on) => this._setPanelConf({auto_screen: on ? 1 : 0}));
        this._autoKbd = new PopupMenu.PopupSwitchMenuItem(_('Keyboard backlight'), false);
        this._autoKbd.connect('toggled', (_i, on) => this._setPanelConf({auto_kbd: on ? 1 : 0}));
        menu.addMenuItem(this._autoScreen);
        menu.addMenuItem(this._autoKbd);
        this._lightCaption = new CaptionItem();
        menu.addMenuItem(this._lightCaption);
    }

    _buildTrackpad(m) {
        this._tpItem = subMenu(m, _('Trackpad'), 'input-touchpad-symbolic');
        const menu = this._tpItem.menu;
        this._speed = new SliderItem(_('Tracking speed'));
        this._speed.slider.connect('notify::value', () => this._sliderChanged('speed'));
        menu.addMenuItem(this._speed);
        this._curveItems = radioGroup(menu, [['mac', _('macOS acceleration')], ['default', _('GNOME acceleration')]],
            id => this._setCurve(id));
        menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        this._scroll = new SliderItem(_('Scroll factor'));
        this._scroll.slider.addMark?.(toSlider(1.0, SCROLL));
        this._scroll.slider.connect('notify::value', () => this._sliderChanged('scroll'));
        menu.addMenuItem(this._scroll);
        this._scrollAccel = new PopupMenu.PopupSwitchMenuItem(_('macOS scroll acceleration'), true);
        this._scrollAccel.connect('toggled', (_i, on) => {
            writeConf(INPUT_CONF, {scroll_accel: on ? 1 : 0});
            this._refreshInput();
        });
        menu.addMenuItem(this._scrollAccel);
        menu.addMenuItem(new CaptionItem(_('Same for every app: slow two-finger movements scroll precisely, fast ones go farther. Chrome and Electron apps (e.g. Claude, VS Code) scroll a bit farther by design.')));
    }

    _buildTrackpadOptions(m) {
        this._tpOpt = subMenu(m, _('Clicks and gestures'), 'input-touchpad-symbolic');
        const menu = this._tpOpt.menu;
        this._gsSwitches = [];
        const gsSwitch = (label, key, on = 'true', off = 'false') => {
            if (!this._tp.settings_schema.has_key(key))
                return null;
            const item = new PopupMenu.PopupSwitchMenuItem(label, false);
            item.connect('toggled', (_i, state) => {
                const v = state ? on : off;
                if (v === 'true' || v === 'false')
                    this._tp.set_boolean(key, v === 'true');
                else
                    this._tp.set_string(key, v);
            });
            item._sync = () => {
                const t = this._tp.settings_schema.get_key(key).get_value_type().dup_string();
                item.setToggleState(t === 'b' ? this._tp.get_boolean(key) : this._tp.get_string(key) === on);
            };
            menu.addMenuItem(item);
            this._gsSwitches.push(item);
            return item;
        };
        gsSwitch(_('Natural scrolling'), 'natural-scroll');
        gsSwitch(_('Tap to click'), 'tap-to-click');
        this._drag = new PopupMenu.PopupSwitchMenuItem(_('3-finger drag'), true);
        this._drag.connect('toggled', (_i, on) => this._user(['mbp115-touchpad', 'drag', on ? 'on' : 'off']));
        menu.addMenuItem(this._drag);
        gsSwitch(_('Drag lock (tap and drag keeps going)'), 'tap-and-drag-lock');
        gsSwitch(_('Ignore while typing'), 'disable-while-typing');
        gsSwitch(_('Ignore when a mouse is connected'), 'send-events', 'disabled-on-external-mouse', 'enabled');
        if (this._tp.settings_schema.has_key('click-method')) {
            menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem(_('Secondary click')));
            this._clickItems = radioGroup(menu, [['fingers', _('Click with two fingers')], ['areas', _('Click in the bottom right corner')]],
                id => this._tp.set_string('click-method', id));
        }
        menu.addMenuItem(new CaptionItem(_('Gestures: 4 fingers left/right switch workspaces, 4 fingers up opens the overview, pinch zooms in apps. With 3-finger drag on, GNOME uses 4 fingers.')));
    }

    _buildKeyboard(m) {
        this._kbItem = subMenu(m, _('Keyboard and brightness'), 'input-keyboard-symbolic');
        const menu = this._kbItem.menu;
        this._buildLight(menu);
        menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem(_('Function keys')));
        this._fnItems = radioGroup(menu, [
            ['1', _('Media keys first (Fn + F1 for F1)')],
            ['2', _('F1–F12 first (Fn + F1 for brightness)')],
            ['3', _('Automatic')],
        ], id => this._privileged(['fnmode', id], _('Could not change the Fn keys'), () => this._refreshKeyboard()));
        menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        this._launchKeys = new PopupMenu.PopupSwitchMenuItem(_('Mission Control (F3) and Launchpad (F4)'), false);
        this._launchKeys.connect('toggled', (_i, on) => this._setLaunchKeys(on));
        menu.addMenuItem(this._launchKeys);
        menu.addMenuItem(new CaptionItem(_('F3 opens the overview, F4 shows all apps. With F1–F12 first: Fn + F3 / Fn + F4.')));
    }

    _buildDiagnostics(m) {
        const d = subMenu(m, _('Diagnostics'), 'utilities-terminal-symbolic');
        d.menu.addAction(_('System check…'), () => openTerminal(`${BIN}/mbp115-check`));
        d.menu.addAction(_('Suspend test…'), () => openTerminal(`${BIN}/mbp115-check --sleep`));
        d.menu.addAction(_('Hibernate test…'), () => openTerminal(`${BIN}/mbp115-check --hibernate`));
        d.menu.addAction(_('Logs of the previous boot…'), () => openTerminal(`${BIN}/mbp115-check --logs -b -1`));
        d.menu.addAction(_('Kernel status…'), () => openTerminal(`${BIN}/mbp115-kernel status`));
    }

    // ================================================================================ timers
    _every(seconds, fn) {
        this._sources.push(GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT_IDLE, seconds, () => {
            fn();
            return GLib.SOURCE_CONTINUE;
        }));
    }

    _once(seconds, fn) {
        const id = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT_IDLE, seconds, () => {
            this._sources = this._sources.filter(s => s !== id);
            fn();
            return GLib.SOURCE_REMOVE;
        });
        this._sources.push(id);
    }

    _removeSource(name) {
        if (this[name]) {
            GLib.Source.remove(this[name]);
            this._sources = this._sources.filter(s => s !== this[name]);
            this[name] = 0;
        }
    }

    _menuOpened(open) {
        if (this._destroyed)
            return;
        this._removeSource('_sensorTimer');
        if (!open)
            return;
        this._refreshAll();
        if (Date.now() / 1000 - this._kernel.checked > 300)
            this._refreshKernel();
        this._sensorTimer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT_IDLE, 2, () => {
            this._refreshSensors();
            if (this._sensorsItem.menu.isOpen)
                this._refreshSensorList();
            if (this._kbItem.menu.isOpen)
                this._refreshLight();
            return GLib.SOURCE_CONTINUE;
        });
        this._sources.push(this._sensorTimer);
    }

    // ================================================================================ refresh
    async _refreshAll() {
        await Promise.all([this._refreshQuick(), this._refreshSensors(), this._refreshInput(), this._refreshKernelInfo(),
            this._refreshFanProfile(), this._refreshLight(), this._refreshKeyboard()]);
    }

    // every 10 s: Radeon state, battery hint, build progress, panel icons
    async _refreshQuick() {
        await Promise.all([this._refreshGpu(), this._refreshBuild()]);
        if (this._destroyed)
            return;
        this._applyKernel();
        await this._checkRadeonBattery();
    }

    async _refreshGpu() {
        const hw = this._hw;
        if (!hw.dgpu) {
            this._gpuSwitch.visible = this._gpuMore.visible = false;
            this._gpuCaption.text = _('No Radeon found.');
            return;
        }
        const [state, bootVga, autoOff, krel] = await Promise.all([
            readText(`${hw.dgpu}/power_state`), readText(`${hw.dgpu}/boot_vga`),
            run(['systemctl', 'is-enabled', 'mbp115-dgpu-off.service']), readText('/proc/sys/kernel/osrelease')]);
        if (this._destroyed)
            return;
        const patches = (await readText(`/etc/mbp115/patches-${krel}`)) ?? '';
        const g = this._gpu = {on: state === 'D0', drivesPanel: bootVga === '1', canOn: /^0004-/m.test(patches)};
        this._gpuIcon.visible = g.on && !g.drivesPanel;
        this._autoOff.setToggleState(autoOff.out === 'enabled');
        this._autoOff.visible = !g.drivesPanel;
        setRadio(this._bootItems, g.drivesPanel ? 'dgpu' : 'igpu');
        const pending = readText(`${STATE_DIR}/bootgpu-pending`, {root: false});
        pending.then(p => {
            this._gpuMore.status.text = p ? _('%s after restart').format(p === 'dgpu' ? 'Radeon' : 'Intel')
                : g.drivesPanel ? _('boots on Radeon') : _('boots on Intel');
        });
        this._syncTile();
        if (this._busy)
            return;
        this._gpuSwitch.setToggleState(g.on);
        if (g.drivesPanel) {
            setSwitchBusy(this._gpuSwitch, _('Screen'));
            this._gpuCaption.text = _('Drives the screen (the firmware boots on the Radeon).');
        } else if (!g.on && !g.canOn) {
            setSwitchBusy(this._gpuSwitch, _('Off'));
            this._gpuCaption.text = _('Turning it on needs the patched kernel (patch 0004).');
        } else {
            setSwitchBusy(this._gpuSwitch, null);
            if (g.on) {
                const r = await readRadeon(hw);
                if (this._destroyed)
                    return;
                const parts = [_('On')];
                if (r.temp !== null)
                    parts.push(`${r.temp} °C`);
                if (r.mhz !== null)
                    parts.push(`${r.mhz} MHz`);
                this._gpuCaption.text = parts.join(' · ');
            } else {
                this._gpuCaption.text = _('Needed for HDMI/Thunderbolt displays and games.');
            }
        }
    }

    _syncTile() {
        if (!this._tile)
            return;
        const g = this._gpu;
        const t = this._tile.toggle;
        t.visible = !g.drivesPanel;
        t.checked = g.on;
        t.subtitle = this._busy ? _('Switching…') : g.on ? _('On') : _('Off');
        t.reactive = !this._busy && (g.on || g.canOn);
    }

    async _checkRadeonBattery() {
        const g = this._gpu;
        if (!g.on || g.drivesPanel || readConf(PANEL_CONF).radeon_battery_warn === '0') {
            this._radeonBatterySince = 0;
            this._radeonWarned = false;
            return;
        }
        const bat = await readBattery(this._hw);
        if (!bat?.onBattery) {
            this._radeonBatterySince = 0;
            this._radeonWarned = false;
            return;
        }
        const now = GLib.get_monotonic_time() / 1e6;
        if (!this._radeonBatterySince)
            this._radeonBatterySince = now;
        if (this._radeonWarned || now - this._radeonBatterySince < RADEON_WARN_AFTER)
            return;
        this._radeonWarned = true;
        const body = bat.watts ? _('The Mac draws %s W. Turn the Radeon off if you do not need it.').format(fmt(bat.watts, 1))
            : _('Turn the Radeon off if you do not need it.');
        this._notify(_('Radeon on while on battery'), body, [[_('Turn off'), () => this._setGpu(false)]]);
    }

    async _refreshBuild() {
        const text = await readText(`${STATE_DIR}/kernel-build`, {root: false});
        if (this._destroyed)
            return;
        if (!text) {
            this._build = null;
            return;
        }
        const b = Object.fromEntries(text.split('\n').map(l => l.split('=')).filter(p => p.length >= 2)
            .map(([k, ...v]) => [k, v.join('=')]));
        const running = BUILD_PHASES.includes(b.phase) && GLib.file_test(`/proc/${b.pid}`, GLib.FileTest.EXISTS);
        b.state = running ? 'running' : BUILD_PHASES.includes(b.phase) ? 'failed' : b.phase;
        b.elapsed = minutes((running ? Date.now() / 1000 : Number(b.changed)) - Number(b.started));
        b.age = Date.now() / 1000 - Number(b.changed);
        if (running && b.log) {
            const log = await readText(b.log, {root: false});
            const steps = (log ?? '').split('\n').filter(l => l.startsWith('==='));
            b.step = steps.length ? steps[steps.length - 1].replace(/^=+\s*/, '').replace(/\s*(\(~|Log:|\.\s*$).*$/, '') : '';
        }
        this._build = b;
    }

    async _refreshKernel() {
        const r = await run([`${BIN}/mbp115-kernel`, 'check']);
        if (this._destroyed)
            return;
        this._kernel = {update: r.status === 10, line: r.out.split('\n').pop() ?? '', checked: Date.now() / 1000};
        this._applyKernel();
    }

    // one action row + header pill + panel badge, by priority: building > restart > failed > update
    _applyKernel() {
        const k = this._kernel, b = this._build;
        let text = null, icon = 'software-update-available-symbolic', caption = '', pill = [_('OK'), 'ok'], badge = false;
        this._kernelAction = null;
        if (b?.state === 'running') {
            text = _('Building %s-mbp · %d of ~%d min').format(b.version, b.elapsed, Number(b.estimate) || 75);
            icon = 'emblem-synchronizing-symbolic';
            caption = b.step ?? '';
            pill = [_('Building'), 'info'];
            this._kernelAction = () => b.log && openTerminal(`tail -n 30 -f '${b.log}'`);
        } else if (/reboot to use it/.test(k.line)) {
            const v = k.line.match(/^(\S+-mbp)/)?.[1] ?? '';
            text = _('Restart to use %s…').format(v);
            icon = 'system-reboot-symbolic';
            pill = [_('Restart'), 'warn'];
            badge = true;
            this._kernelAction = () => spawn(['gnome-session-quit', '--reboot']);
        } else if (b?.state === 'failed' && b.age < 86400) {
            text = _('Kernel build %s failed – show the log…').format(b.version);
            icon = 'dialog-warning-symbolic';
            pill = [_('Build failed'), 'bad'];
            badge = true;
            this._kernelAction = () => b.log && openTerminal(`less +G '${b.log}'`);
        } else if (k.update) {
            const v = k.line.match(/kernel (\d+\.\d+\.\d+-\d+)/)?.[1] ?? '';
            const cve = k.line.match(/fixes (\d+) CVEs/)?.[1];
            const security = /security update/.test(k.line);
            text = /patches changed/.test(k.line) ? _('Kernel patches changed – rebuild the kernel…')
                : `${_('Update %s').format(v)}${security ? ` (${_('security')})` : ''}${cve ? ` · ${_('%s CVEs').format(cve)}` : ''} – ${_('Build…')}`;
            pill = [_('Update'), 'warn'];
            badge = true;
            this._kernelAction = () => openTerminal(`${BIN}/mbp115-kernel build`);
        }
        this._kAction.visible = text !== null;
        if (text !== null) {
            this._kAction.label.text = text;
            this._kAction.setIcon(icon);
        }
        this._kCaption.text = caption;
        this._header.setPill(...pill);
        this._icon.gicon = this._ext.icon(badge ? 'mbp115-laptop-update-symbolic' : 'mbp115-laptop-symbolic');
    }

    async _refreshKernelInfo() {
        const [krel, os, model, st] = await Promise.all([
            readText('/proc/sys/kernel/osrelease'), readText('/etc/os-release'),
            readText('/sys/class/dmi/id/product_name'), run([`${BIN}/mbp115-kernel`, 'status'])]);
        if (this._destroyed)
            return;
        const version = (os ?? '').match(/^VERSION_ID="?([^"\n]+)/m);
        const mm = (model ?? '').match(/^MacBookPro(\d+),(\d+)$/);
        this._header.title.text = mm ? `MacBook Pro ${mm[1]},${mm[2]}` : (model || 'MacBook');
        this._header.subtitle.text = `Ubuntu ${version ? version[1] : '?'} · GNOME ${Config.PACKAGE_VERSION}`;
        this._kernelItem.label.text = `${_('Kernel')} ${(krel ?? '').replace(/-mbp$/, '')}`;
        this._kernelItem.status.text = (krel ?? '').endsWith('-mbp') ? _('patched') : _('stock');
        const rows = {};
        for (const line of st.out.split('\n'))
            rows[line.slice(0, 20).trim()] = line.slice(20).trim();
        this._kinfo.running.value.text = rows.running ?? krel ?? '';
        this._kinfo.patched.value.text = (rows['patched (-mbp)'] ?? '').replace(/\s+\(/, ' · ').replace(/\)$/, '');
        this._kinfo.ubuntu.value.text = rows['Ubuntu installed'] ?? '';
        this._kinfo.archive.value.text = rows['Ubuntu archive'] ?? '';
        this._kinfo.changes.value.text = rows.changes ?? '';
        this._kinfo.changes.visible = Boolean(rows.changes);
        this._watchSwitch.setToggleState(!/notifications off/.test(rows.watcher ?? ''));
    }

    async _refreshSensors() {
        const hw = this._hw;
        const freqs = (await Promise.all(hw.cpus.map(p => readNumber(p)))).filter(f => f !== null);
        const [temp, fans, bat, brake, prochot] = await Promise.all([
            hw.coretemp ? readNumber(`${hw.coretemp}/temp1_input`) : null, readFans(hw), readBattery(hw),
            readText('/run/mbp115-prochot.state'), run(['systemctl', 'is-active', 'mbp115-prochot.service'])]);
        if (this._destroyed)
            return;
        this._stats.set('cpu', freqs.length ? `${fmt(freqs.reduce((a, b) => a + b, 0) / freqs.length / 1e6, 1)} GHz` : '–');
        this._stats.set('temp', temp !== null ? `${Math.round(temp / 1000)} °C` : '–');
        this._stats.set('fan', fans.length ? fmt(Math.round(Math.max(...fans.map(f => f.now)) / 100) * 100) : '–');
        if (!bat)
            this._stats.set('power', '–', _('Power'));
        else if (bat.onBattery && bat.watts)
            this._stats.set('power', `${fmt(bat.watts, 1)} W`, _('On battery'));
        else if (bat.status === 'Charging' && bat.watts)
            this._stats.set('power', `+${fmt(bat.watts, 0)} W`, _('Charging'));
        else
            this._stats.set('power', _('AC'), _('Power adapter'));

        let text;
        if (prochot.out !== 'active') {
            text = _('SMC brake watcher off – the CPU can get stuck at 800 MHz.');
        } else {
            const s = Object.fromEntries((brake ?? '').split(/\s+/).map(kv => kv.split('=')));
            if (s.smc === '1' && s.ignoring === '1')
                text = _('SMC brake stuck on – ignored by the watcher, full speed.');
            else if (s.smc === '1')
                text = _('SMC brake active (hot) – the CPU is slowed down.');
            else
                text = _('SMC brake off – full speed.');
        }
        this._brake.text = text;
        // Radeon temperature/clock in the graphics caption while it is on
        if (this._gpu.on && !this._busy && !this._gpu.drivesPanel)
            this._refreshGpu();
    }

    async _refreshSensorList() {
        const [temps, fans, bat] = await Promise.all([readSmcTemps(this._hw, this._sensorRows.length),
            readFans(this._hw), readBattery(this._hw)]);
        if (this._destroyed)
            return;
        this._sensorRows.forEach((row, i) => {
            const t = temps[i];
            row.visible = Boolean(t);
            if (t) {
                row.key.text = t.name;
                row.value.text = `${Math.round(t.c)} °C`;
            }
        });
        this._hottest = temps.length ? `${Math.round(temps[0].c)} °C` : '';
        this._sensorStatus();
        this._fanRow.value.text = fans.length ? `${fans.map(f => fmt(f.now)).join(' · ')} rpm` : '–';
        const parts = [];
        if (bat?.health !== null && bat?.health !== undefined)
            parts.push(`${bat.health} % ${_('health')}`);
        if (bat?.cycles)
            parts.push(_('%d cycles').format(bat.cycles));
        if (bat?.temp !== null && bat?.temp !== undefined)
            parts.push(`${fmt(bat.temp, 1)} °C`);
        this._batRow.value.text = parts.join(' · ') || '–';
    }

    _sensorStatus() {
        this._sensorsItem.status.text = [this._hottest, this._fanStatus].filter(Boolean).join(' · ');
    }

    async _refreshFanProfile() {
        const [conf, active] = await Promise.all([readText('/etc/mbp115/mbp115.conf'),
            run(['systemctl', 'is-active', 'mbpfan.service'])]);
        if (this._destroyed)
            return;
        const fanOk = active.out === 'active';
        for (const item of [...Object.values(this._fanItems), this._fanCaption])
            item.visible = fanOk;
        const profile = (conf ?? '').match(/^FAN_PROFILE=(\w+)/m)?.[1] ?? 'normal';
        setRadio(this._fanItems, profile);
        this._fanStatus = fanOk ? {quiet: _('Quiet'), normal: _('Normal'), cool: _('Cool'), max: _('Maximum')}[profile] ?? '' : '';
        this._sensorStatus();
    }

    // ---- automatic brightness
    _applyPanelConf() {
        const c = readConf(PANEL_CONF);
        this._ambient.configure({screen: c.auto_screen === '1', kbd: c.auto_kbd === '1'});
    }

    _setPanelConf(changes) {
        writeConf(PANEL_CONF, changes);
        this._applyPanelConf();
        this._refreshLight();
    }

    async _refreshLight() {
        const c = readConf(PANEL_CONF);
        const light = this._ambient.light ?? await readLight(this._hw);
        if (this._destroyed)
            return;
        this._lightSep.visible = this._autoKbd.visible = this._lightCaption.visible = this._ambient.available;
        this._autoScreen.setToggleState(c.auto_screen === '1');
        this._autoKbd.setToggleState(c.auto_kbd === '1');
        this._autoScreen.visible = this._ambient.available && screenSupported();
        const lines = [light !== null ? _('Light sensor: %d (0–255)').format(light) : _('Light sensor not readable.')];
        if (!screenSupported())
            lines.push(_('Automatic screen brightness needs GNOME 49 or newer.'));
        else
            lines.push(_('The brightness slider still works and shifts the automatic level.'));
        if (this._ambient.kbdAvailable === false)
            lines.push(_('Keyboard backlight not reachable (UPower).'));
        this._lightCaption.text = lines.join('\n');
        const on = [c.auto_screen === '1' && screenSupported() ? _('screen') : null, c.auto_kbd === '1' ? _('keyboard') : null].filter(Boolean);
        this._lightStatus = on.length ? `${_('auto')} ${on.join(' + ')}` : '';
        this._kbStatus();
    }

    // ---- trackpad
    // earlier versions had per-app scroll factors: remove their leftovers once
    _cleanupPerApp() {
        const stale = Object.keys(readConf(INPUT_CONF)).filter(k => k.startsWith('scroll@'));
        if (stale.length)
            writeConf(INPUT_CONF, Object.fromEntries(stale.map(k => [k, null])));
        const old = GLib.build_filenamev([GLib.get_user_runtime_dir(), 'mbp115-scroll']);
        try {
            if (GLib.file_test(old, GLib.FileTest.EXISTS))
                GLib.unlink(old);
        } catch {}
    }

    async _refreshInput() {
        const conf = readConf(INPUT_CONF);
        const custom = this._tp.get_string('accel-profile') === 'custom';
        const curve = custom ? 'mac' : 'default';
        setRadio(this._curveItems, curve);
        this._ignoreSliders = true;
        if (custom) {
            const f = Number(conf.pointer_factor ?? '') || {'mac-slow': 0.8, 'mac-fast': 1.25}[conf.pointer] || 1.0;
            this._speed.slider.value = toSlider(f, SPEED);
            this._speed.value.text = `${fmt(f, 2)}×`;
        } else {
            const sp = this._tp.get_double('speed');
            this._speed.slider.value = (sp + 1) / 2;
            this._speed.value.text = `${sp >= 0 ? '+' : ''}${fmt(sp, 2)}`;
        }
        const scroll = Number(conf.scroll ?? '1') || 1;
        this._scroll.slider.value = toSlider(scroll, SCROLL);
        this._scroll.value.text = `${fmt(scroll, 2)}×`;
        this._scrollAccel.setToggleState(conf.scroll_accel !== '0');
        this._ignoreSliders = false;
        this._tpItem.status.text = `${curve === 'mac' ? 'macOS' : 'GNOME'} · ${_('scroll')} ${fmt(scroll, 2)}×${conf.scroll_accel !== '0' ? ' ↗' : ''}`;

        this._drag.setToggleState(conf.drag3 !== '0');
        for (const item of this._gsSwitches)
            item._sync();
        if (this._clickItems) {
            const cm = this._tp.get_string('click-method');
            setRadio(this._clickItems, cm === 'areas' ? 'areas' : 'fingers');
        }
        this._tpOpt.status.text = this._tp.get_boolean('tap-to-click') ? _('tap to click') : '';
    }

    _sliderChanged(which) {
        if (this._ignoreSliders)
            return;
        const custom = this._tp.get_string('accel-profile') === 'custom';
        let apply;
        if (which === 'speed' && custom) {
            const f = fromSlider(this._speed.slider.value, SPEED);
            this._speed.value.text = `${fmt(f, 2)}×`;
            apply = () => this._user(['mbp115-touchpad', 'pointer', 'mac', f.toFixed(2)]);
        } else if (which === 'speed') {
            const sp = this._speed.slider.value * 2 - 1;
            this._speed.value.text = `${sp >= 0 ? '+' : ''}${fmt(sp, 2)}`;
            apply = () => this._tp.set_double('speed', Math.round(sp * 100) / 100);
        } else {
            const v = fromSlider(this._scroll.slider.value, SCROLL);
            this._scroll.value.text = `${fmt(v, 2)}×`;
            apply = () => this._user(['mbp115-touchpad', 'scroll', v.toFixed(2)]);
        }
        const timer = `_sliderTimer_${which}`;   // one debounce timer per slider
        this._removeSource(timer);
        this[timer] = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 400, () => {
            this._sources = this._sources.filter(s => s !== this[timer]);
            this[timer] = 0;
            apply();
            return GLib.SOURCE_REMOVE;
        });
        this._sources.push(this[timer]);
    }

    _setCurve(id) {
        const f = Number(readConf(INPUT_CONF).pointer_factor ?? '') || 1.0;
        this._user(id === 'mac' ? ['mbp115-touchpad', 'pointer', 'mac', f.toFixed(2)] : ['mbp115-touchpad', 'pointer', 'default']);
    }

    // ---- keyboard
    async _refreshKeyboard() {
        const fn = await readText('/sys/module/hid_apple/parameters/fnmode');
        if (this._destroyed)
            return;
        setRadio(this._fnItems, fn);
        const on = this._launchPairs().every(([key, sym]) => this._keys.get_strv(key).includes(sym));
        this._launchKeys.setToggleState(on);
        this._fnStatus = {1: _('media keys'), 2: 'F1–F12', 3: _('automatic'), 0: _('disabled')}[fn] ?? '';
        this._kbStatus();
    }

    _kbStatus() {
        this._kbItem.status.text = [this._fnStatus, this._lightStatus].filter(Boolean).join(' · ');
    }

    _launchPairs() {   // F4 belongs to Spotlight Search (its own app view) while that extension is enabled
        const spotlight = global.settings.get_strv('enabled-extensions').includes(SPOTLIGHT);
        return [['toggle-overview', 'XF86LaunchA'], ...spotlight ? [] : [['toggle-application-view', 'XF86LaunchB']]];
    }

    _setLaunchKeys(on) {
        for (const [key, sym] of this._launchPairs()) {
            const cur = this._keys.get_strv(key).filter(s => s !== sym);
            this._keys.set_strv(key, on ? [...cur, sym] : cur);
        }
    }

    // ================================================================================ actions
    async _user(argv) {
        const r = await run([`${BIN}/${argv[0]}`, ...argv.slice(1)]);
        if (this._destroyed)
            return;
        if (!r.ok)
            this._notify(_('Setting failed'), lastLines(r.out));
        this._refreshInput();
    }

    async _privileged(args, failTitle, after, helper = CTL) {
        const r = await run(['pkexec', helper, ...args]);
        if (this._destroyed)
            return r;
        // 126: the authentication dialog was dismissed, 127: not authorized
        if (!r.ok && r.status !== 126)
            this._notify(failTitle, r.status === 127 ? _('Not authorized (polkit).') : lastLines(r.out));
        after?.(r);
        return r;
    }

    async _setGpu(on) {
        if (this._busy)
            return;
        this._busy = true;
        setSwitchBusy(this._gpuSwitch, on ? _('Turning on…') : _('Turning off…'));
        this._gpuCaption.text = on ? _('Powering up the Radeon (a few seconds)…') : _('Powering down the Radeon…');
        this._syncTile();
        await this._privileged(['gpu', on ? 'on' : 'off'], on ? _('Radeon did not come up') : _('Radeon did not turn off'));
        this._busy = false;
        if (!this._destroyed)
            this._refreshGpu();
    }

    _askBootGpu(target) {
        const current = this._gpu.drivesPanel ? 'dgpu' : 'igpu';
        setRadio(this._bootItems, current);
        const dialog = new BootGpuDialog(target, async restart => {
            const r = await this._privileged([target], _('Could not change the boot GPU'), null, BOOTGPU);
            if (!r.ok || this._destroyed)
                return;
            try {
                GLib.mkdir_with_parents(STATE_DIR, 0o755);
                if (target === current)
                    GLib.unlink(`${STATE_DIR}/bootgpu-pending`);
                else
                    GLib.file_set_contents(`${STATE_DIR}/bootgpu-pending`, target);
            } catch {}
            if (restart)
                spawn(['gnome-session-quit', '--reboot']);
            else
                this._notify(_('Boot GPU changed'), _('Takes effect after the next restart.'));
            this._refreshGpu();
        });
        dialog.open();
    }

    _notify(title, body, actions = []) {
        if (!this._source) {
            this._source = new MessageTray.Source({title: 'MacBook', icon: this._ext.icon('mbp115-laptop-symbolic')});
            this._source.connect('destroy', () => {
                this._source = null;
            });
            Main.messageTray.add(this._source);
        }
        const n = new MessageTray.Notification({source: this._source, title, body});
        for (const [label, cb] of actions)
            n.addAction(label, cb);
        this._source.addNotification(n);
    }

    destroy() {
        this._destroyed = true;
        for (const id of this._sources)
            GLib.Source.remove(id);
        this._sources = [];
        this._sensorTimer = this._sliderTimer_speed = this._sliderTimer_scroll = 0;
        this._confMonitor.cancel();
        this._confMonitor = null;
        this._ambient.destroy();
        this._tile?.destroy();
        this._tile = null;
        this._source?.destroy();
        this._tp = this._keys = null;
        super.destroy();
    }
});

export default class Mbp115PanelExtension extends Extension {
    icon(name) {
        return Gio.icon_new_for_string(`${this.path}/icons/${name}.svg`);
    }

    enable() {
        this._indicator = new Indicator(this);
        Main.panel.addToStatusArea(this.uuid, this._indicator);
    }

    disable() {
        this._indicator?.destroy();
        this._indicator = null;
    }
}
