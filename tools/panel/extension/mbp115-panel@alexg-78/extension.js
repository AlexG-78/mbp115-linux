// MacBook Pro Control - top-bar menu for MacBook Pro hardware (part of https://github.com/AlexG-78/mbp115-linux)
//
// Like a macOS menu extra: status at a glance, the two everyday switches, and "Settings…" for everything that is
// set once (the preferences window). Hold Option (Alt) while opening for details, like Option-click on Wi-Fi.
// Hints appear only when something needs attention. Root actions go through pkexec:
//   /usr/local/libexec/mbp115/mbp115-ctl      fixed commands, no password for the active local user
//   /usr/local/libexec/mbp115/mbp115-bootgpu  startup GPU, asks for an administrator password
// Reads are sysfs files (async); sensors are polled only while the menu is open.

import Clutter from 'gi://Clutter';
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
import {AppleMenu} from './lib/applemenu.js';
import {AppsPinch} from './lib/apps.js';
import {BarSize} from './lib/bar.js';
import {EjectWatch} from './lib/eject.js';
import {GlobalMenuColour} from './lib/gmenu.js';
import {Reopen} from './lib/reopen.js';
import {discover, readBattery, readFans, readLight, readRadeon, readSmcTemps} from './lib/hw.js';
import {BIN, INPUT_CONF, LIBEXEC, PANEL_CONF, STATE_DIR, fmt, lastLines, minutes,
    readConf, readNumber, readText, run, spawn, openTerminal, writeConf} from './lib/util.js';
import {CaptionItem, HeaderItem, InfoItem, StatsItem, radioGroup, setRadio, setSwitchBusy, subMenu,
    withIcon} from './lib/widgets.js';

const CTL = `${LIBEXEC}/mbp115-ctl`;
const BOOTGPU = `${LIBEXEC}/mbp115-bootgpu`;
const KERNEL_EVERY = 30 * 60;           // seconds between kernel update checks
const RADEON_WARN_AFTER = 10 * 60;      // seconds on battery with the Radeon on before a hint
const BUILD_PHASES = ['prepare', 'build', 'install'];
let bootResetWarned = false;            // once per session: the module outlives the lock screen's disable and enable

// ------------------------------------------------------------------------------- Quick Settings tile
const RadeonTile = GObject.registerClass(
class RadeonTile extends QuickSettings.SystemIndicator {
    _init(gicon, onClick) {
        super._init();
        this.toggle = new QuickSettings.QuickToggle({title: _('Discrete Graphics'), gicon, toggleMode: false});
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
        this._ambient = new Ambient(this._hw);
        this._eject = new EjectWatch(name => this._notify(_('Disk Not Ejected Properly'),
            _('Eject “%s” before you remove it. Data still being written may be lost.').format(name)));
        this._reopen = new Reopen();
        this._bar = new BarSize();
        this._apps = new AppsPinch();
        this._apple = new AppleMenu(_('About This Mac'));
        this._gmenu = new GlobalMenuColour();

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
        m.box.add_style_class_name('mbp115-menu');   // fixed width: changing texts must not resize the menu
        this._header = new HeaderItem(this._ext.icon('mbp115-laptop-symbolic'));
        m.addMenuItem(this._header);

        // hints, only while something needs attention
        this._kAction = new PopupMenu.PopupImageMenuItem('', 'software-update-available-symbolic');
        this._kAction.add_style_class_name('mbp115-update');
        this._kAction.connect('activate', () => this._kernelAction?.());
        this._kAction.visible = false;
        m.addMenuItem(this._kAction);
        this._kCaption = new CaptionItem();
        m.addMenuItem(this._kCaption);
        this._brake = new CaptionItem();
        m.addMenuItem(this._brake);

        m.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        this._stats = new StatsItem([
            {key: 'cpu', caption: _('CPU')}, {key: 'temp', caption: _('Temperature')},
            {key: 'fan', caption: _('Fans rpm')}, {key: 'power', caption: _('Power')}]);
        m.addMenuItem(this._stats);
        this._buildSensors(m);

        m.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        this._gpuSwitch = withIcon(new PopupMenu.PopupSwitchMenuItem(_('Discrete Graphics'), false),
            this._ext.icon('mbp115-gpu-symbolic'));
        // GNOME 51 emits 'toggled' for setToggleState too: act only when the state really changes
        this._gpuSwitch.connect('toggled', (_i, on) => on !== this._gpu.on && this._setGpu(on));
        m.addMenuItem(this._gpuSwitch);
        this._gpuCaption = new CaptionItem();
        m.addMenuItem(this._gpuCaption);
        this._autoLight = withIcon(new PopupMenu.PopupSwitchMenuItem(_('Automatic Brightness'), false),
            Gio.ThemedIcon.new('display-brightness-symbolic'));
        this._autoLight.connect('toggled', (_i, on) => {
            if (on === this._lightOn())
                return;
            const c = readConf(PANEL_CONF);   // off and on again: the same two as before
            const [screen, kbd] = (c.auto_last ?? '1,1').split(',');
            this._setPanelConf(on ? {auto_screen: screen === '1' && screenSupported() ? 1 : 0, auto_kbd: kbd === '1' ? 1 : 0}
                : {auto_screen: 0, auto_kbd: 0, auto_last: `${c.auto_screen ?? 0},${c.auto_kbd ?? 0}`});
        });
        m.addMenuItem(this._autoLight);

        // details while Option (Alt) is held, like Option-click on Wi-Fi; Settings has all of it too
        // GNOME hides a separator at the start of a section, so this one sits in the menu itself
        this._detailsSep = new PopupMenu.PopupSeparatorMenuItem(_('Details'));
        m.addMenuItem(this._detailsSep);
        this._details = new PopupMenu.PopupMenuSection();
        this._dRows = {};
        for (const [key, label] of [['kernel', _('Kernel')], ['boot', _('Startup GPU')], ['light', _('Light Sensor')]]) {
            this._dRows[key] = new InfoItem(label);
            this._details.addMenuItem(this._dRows[key]);
        }
        this._details.addAction(_('System Check…'), () => openTerminal(`${BIN}/mbp115-check`));
        m.addMenuItem(this._details);

        m.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        m.addAction(_('Settings…'), () => this._ext.openPreferences());
    }

    _buildSensors(m) {
        this._sensorsItem = subMenu(m, _('Sensors and Fans'));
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

        this._sensorsItem.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem(_('Fan Profile')));
        this._fanItems = radioGroup(this._sensorsItem.menu, [
            ['quiet', _('Quiet')], ['normal', _('Normal')], ['cool', _('Cool')], ['max', _('Maximum Cooling')],
        ], id => this._privileged(['fan', id], _('Could not change the fan profile'), () => this._refreshFanProfile()));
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
        const [, , mods] = global.get_pointer();
        this.showDetails((mods & Clutter.ModifierType.MOD1_MASK) !== 0);
        this._refreshAll();
        if (Date.now() / 1000 - this._kernel.checked > 300)
            this._refreshKernel();
        this._sensorTimer = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT_IDLE, 2, () => {
            this._refreshSensors();
            if (this._sensorsItem.menu.isOpen)
                this._refreshSensorList();
            return GLib.SOURCE_CONTINUE;
        });
        this._sources.push(this._sensorTimer);
    }

    showDetails(show) {
        this._details.actor.visible = this._detailsSep.visible = show;
        if (show)
            this._refreshDetails();
    }

    // ================================================================================ refresh
    async _refreshAll() {
        await Promise.all([this._refreshQuick(), this._refreshSensors(), this._refreshHeader(),
            this._refreshFanProfile(), this._refreshLight()]);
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
            this._gpuSwitch.visible = false;
            this._gpuCaption.text = '';
            return;
        }
        const [state, bootVga, krel, chosen] = await Promise.all([
            readText(`${hw.dgpu}/power_state`), readText(`${hw.dgpu}/boot_vga`), readText('/proc/sys/kernel/osrelease'),
            readText('/etc/mbp115/boot-gpu')]);
        if (this._destroyed)
            return;
        const patches = (await readText(`/etc/mbp115/patches-${krel}`)) ?? '';
        if (this._destroyed)
            return;
        const g = this._gpu = {on: state === 'D0', drivesPanel: bootVga === '1', canOn: /^0004-/m.test(patches)};
        this._gpuIcon.visible = g.on && !g.drivesPanel;
        this._syncTile();
        if (this._busy)
            return;
        this._gpuSwitch.setToggleState(g.on);
        if (g.drivesPanel) {
            setSwitchBusy(this._gpuSwitch, _('Screen'));
            // Intel was chosen (mbp115-gpu igpu), but macOS or an NVRAM reset set the firmware back to the Radeon
            const reset = chosen === 'intel';
            this._gpuCaption.text = reset ? _('Started on the Radeon: macOS or an NVRAM reset changed the startup GPU.')
                : _('Drives the screen (chosen at startup).');
            if (reset)
                this._warnBootReset();
        } else if (!g.on && !g.canOn) {
            setSwitchBusy(this._gpuSwitch, _('Off'));
            this._gpuCaption.text = _('Turning it on needs the patched kernel.');
        } else {
            setSwitchBusy(this._gpuSwitch, null);
            if (g.on) {
                const r = await readRadeon(hw);
                if (this._destroyed)
                    return;
                const parts = ['Radeon R9 M370X'];
                if (r.temp !== null)
                    parts.push(`${r.temp} °C`);
                if (r.mhz !== null)
                    parts.push(`${r.mhz} MHz`);
                this._gpuCaption.text = parts.join(' · ');
            } else {
                this._gpuCaption.text = '';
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
        let text = null, icon = 'software-update-available-symbolic', caption = '', pill = null, badge = false;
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
        this._header.setPill(...pill ?? ['', null]);
        this._icon.gicon = this._ext.icon(badge ? 'mbp115-laptop-update-symbolic' : 'mbp115-laptop-symbolic');
    }

    async _refreshHeader() {
        const [os, model] = await Promise.all([readText('/etc/os-release'), readText('/sys/class/dmi/id/product_name')]);
        if (this._destroyed)
            return;
        const version = (os ?? '').match(/^VERSION_ID="?([^"\n]+)/m);
        const mm = (model ?? '').match(/^MacBookPro(\d+),(\d+)$/);
        this._header.title.text = mm ? `MacBook Pro ${mm[1]},${mm[2]}` : (model || 'MacBook');
        this._header.subtitle.text = `Ubuntu ${version ? version[1] : '?'} · GNOME ${Config.PACKAGE_VERSION}`;
    }

    async _refreshDetails() {
        const [krel, light] = await Promise.all([readText('/proc/sys/kernel/osrelease'), readLight(this._hw)]);
        if (this._destroyed)
            return;
        this._dRows.kernel.value.text = krel?.endsWith('-mbp') ? _('%s (patched)').format(krel) : krel ?? '–';
        this._dRows.boot.value.text = this._gpu.drivesPanel ? 'Radeon' : 'Intel';
        this._dRows.boot.visible = Boolean(this._hw.dgpu);
        this._dRows.light.value.text = light !== null ? _('%d of 255').format(light) : '–';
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
            this._stats.set('power', `${fmt(bat.watts, 1)} W`, _('On Battery'));
        else if (bat.status === 'Charging' && bat.watts)
            this._stats.set('power', `+${fmt(bat.watts, 0)} W`, _('Charging'));
        else
            this._stats.set('power', _('AC'), _('Power Adapter'));

        // only states that need attention; while the watcher ignores a stuck brake the CPU runs free, the GPU does not
        const s = Object.fromEntries((brake ?? '').split(/\s+/).map(kv => kv.split('=')));
        if (prochot.out !== 'active')
            this._brake.text = _('Performance watcher is off – the CPU can stay slow after sleep.');
        else if (s.smc === '1' && s.ignoring !== '1')
            this._brake.text = _('Performance limited – the Mac is hot.');
        else if (s.ignoring === '1')
            this._brake.text = _('Graphics slowed down – close the lid for a few seconds.');
        else
            this._brake.text = '';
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

    async _refreshFanProfile() {
        const [conf, active] = await Promise.all([readText('/etc/mbp115/mbp115.conf'),
            run(['systemctl', 'is-active', 'mbpfan.service'])]);
        if (this._destroyed)
            return;
        const fanOk = active.out === 'active';
        for (const item of Object.values(this._fanItems))
            item.visible = fanOk;
        const profile = (conf ?? '').match(/^FAN_PROFILE=(\w+)/m)?.[1] ?? 'normal';
        setRadio(this._fanItems, profile);
        this._sensorsItem.status.text = fanOk
            ? {quiet: _('Quiet'), normal: _('Normal'), cool: _('Cool'), max: _('Maximum Cooling')}[profile] ?? '' : '';
    }

    // ---- panel.conf: automatic brightness, size of the top bar
    _applyPanelConf() {
        const c = readConf(PANEL_CONF);
        this._ambient.configure({screen: c.auto_screen === '1', kbd: c.auto_kbd === '1', kbdIdle: Number(c.kbd_idle ?? 10)});
        this._bar.apply(c);
        this._apple.apply(c);
        this._refreshLight();
    }

    _setPanelConf(changes) {
        writeConf(PANEL_CONF, changes);
        this._applyPanelConf();
    }

    _lightOn() {
        const c = readConf(PANEL_CONF);
        return c.auto_screen === '1' || c.auto_kbd === '1';
    }

    _refreshLight() {
        this._autoLight.visible = this._ambient.available;
        this._autoLight.setToggleState(this._lightOn());
    }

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

    // ================================================================================ actions
    async _privileged(args, failTitle, after) {
        const r = await run(['pkexec', CTL, ...args]);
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

    _warnBootReset() {
        if (bootResetWarned)
            return;
        bootResetWarned = true;
        this._notify(_('Started on the Radeon'),
            _('macOS or an NVRAM reset changed the startup GPU.'),
            [[_('Start on Intel'), () => this._bootIntel()]]);
    }

    async _bootIntel() {
        const r = await run(['pkexec', BOOTGPU, 'igpu']);
        if (this._destroyed || r.status === 126)
            return;
        if (r.ok)
            this._notify(_('Startup GPU: Intel'), _('Takes effect after the next restart.'));
        else
            this._notify(_('Startup GPU not changed'), r.status === 127 ? _('Not authorized (polkit).') : lastLines(r.out));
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
        this._sensorTimer = 0;
        this._confMonitor.cancel();
        this._confMonitor = null;
        this._ambient.destroy();
        this._eject.destroy();
        this._reopen.destroy();
        this._bar.destroy();
        this._apps.destroy();
        this._apple.destroy();
        this._gmenu.destroy();
        this._tile?.destroy();
        this._tile = null;
        this._source?.destroy();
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
