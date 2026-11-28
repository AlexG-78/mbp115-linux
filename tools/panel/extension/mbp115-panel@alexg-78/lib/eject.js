// "Disk not ejected properly", like macOS: GNOME says nothing when a mounted card or stick is pulled out.
// An eject from Files or the desktop announces itself (mount-pre-unmount); a pull does not, and its device node
// is gone soon after the mount (udev removes it, udisks cleans up the mount; on 2026-11-07 the node was once
// still there when the mount went, so it is checked a second later). A umount in a terminal keeps the node.
// The kit's sleep hook 63-mbp115-sdcard (MacBook only) pulls the SD card on every suspend, so removals around
// sleep stay quiet where it is installed. Without it (mbp115 Desktop on other computers) a disk pulled out during
// sleep is a real pull and is reported after waking up, like macOS.
import GLib from 'gi://GLib';
import Gio from 'gi://Gio';

const SD_HOOK = '/usr/lib/systemd/system-sleep/63-mbp115-sdcard';
const QUIET_AFTER_WAKE_S = 15;   // the shell is frozen during the sleep hooks and sees their removals after thaw

export class EjectWatch {
    constructor(onPulled) {
        this._onPulled = onPulled;
        this._mounts = new Map();   // root uri -> {name, dev, ejecting}
        this._timers = new Set();
        this._quietUntil = 0;
        this._monitor = Gio.VolumeMonitor.get();
        for (const m of this._monitor.get_mounts())
            this._add(m);
        this._ids = [
            this._monitor.connect('mount-added', (_m, mount) => this._add(mount)),
            this._monitor.connect('mount-pre-unmount', (_m, mount) => {
                const m = this._mounts.get(mount.get_root().get_uri());
                if (m)
                    m.ejecting = true;
            }),
            this._monitor.connect('mount-removed', (_m, mount) => this._removed(mount)),
        ];
        if (!GLib.file_test(SD_HOOK, GLib.FileTest.EXISTS))
            return;
        this._sleepId = Gio.DBus.system.signal_subscribe('org.freedesktop.login1', 'org.freedesktop.login1.Manager',
            'PrepareForSleep', '/org/freedesktop/login1', null, Gio.DBusSignalFlags.NONE, (_c, _s, _p, _i, _n, params) => {
                const [start] = params.deepUnpack();
                this._quietUntil = start ? Infinity : GLib.get_monotonic_time() + QUIET_AFTER_WAKE_S * 1e6;
            });
    }

    _add(mount) {
        const drive = mount.get_drive();
        const dev = mount.get_volume()?.get_identifier('unix-device');
        if (dev && drive && (drive.is_removable() || drive.is_media_removable()))
            this._mounts.set(mount.get_root().get_uri(), {name: mount.get_name(), dev, ejecting: false});
    }

    _removed(mount) {
        const uri = mount.get_root().get_uri();
        const m = this._mounts.get(uri);
        this._mounts.delete(uri);
        if (!m || m.ejecting)
            return;
        const id = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 1, () => {
            this._timers.delete(id);
            if (!GLib.file_test(m.dev, GLib.FileTest.EXISTS) && GLib.get_monotonic_time() > this._quietUntil)
                this._onPulled(m.name);
            return GLib.SOURCE_REMOVE;
        });
        this._timers.add(id);
    }

    destroy() {
        this._ids.forEach(id => this._monitor.disconnect(id));
        if (this._sleepId)
            Gio.DBus.system.signal_unsubscribe(this._sleepId);
        this._timers.forEach(id => GLib.Source.remove(id));
        this._timers.clear();
        this._mounts.clear();
    }
}
