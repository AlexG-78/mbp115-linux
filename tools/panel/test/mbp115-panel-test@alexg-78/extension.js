// Headless test driver for the top-bar menu. Run through ../run.sh, never install it.
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Shell from 'gi://Shell';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

Gio._promisify(Shell.Screenshot.prototype, 'screenshot');

const UUID = 'mbp115-panel@alexg-78';
const OUT = GLib.getenv('PANEL_TEST_OUT');

const wait = ms => new Promise(r => GLib.timeout_add(GLib.PRIORITY_DEFAULT, ms, () => {
    r();
    return GLib.SOURCE_REMOVE;
}));

export default class TestExtension extends Extension {
    enable() {
        if (this._failures)
            return;
        this._failures = [];
        if (Main.layoutManager._startingUp)
            Main.layoutManager.connectObject('startup-complete', () => this._start(), this);
        else
            this._start();
    }

    disable() {
        Main.layoutManager.disconnectObject(this);
    }

    _start() {
        this._run().catch(e => this._fail(`exception: ${e}\n${e.stack}`)).finally(() => {
            console.log(this._failures.length ? `PANEL-TEST FAIL ${this._failures.length}` : 'PANEL-TEST PASS');
            global.context.terminate();
        });
    }

    _fail(msg) {
        this._failures.push(msg);
        console.log(`PANEL-TEST fail: ${msg}`);
    }

    async _shot(name) {
        const stream = Gio.File.new_for_path(`${OUT}/${name}.png`).replace(null, false, Gio.FileCreateFlags.NONE, null);
        await new Shell.Screenshot().screenshot(false, stream);
        stream.close(null);
    }

    // the menu must keep one width whatever the texts and the mode say
    async _state(name, ind) {
        await wait(1200);
        const w = ind.menu.box.width;
        this._width ??= w;
        console.log(`PANEL-TEST ${name}: width ${w}`);
        if (w !== this._width)
            this._fail(`${name}: width ${w}, expected ${this._width}`);
        await this._shot(name);
    }

    async _run() {
        await wait(2000);
        const ind = Main.panel.statusArea[UUID];
        if (!ind)
            throw new Error('indicator missing');
        ind.menu.open(false);
        await this._state('simple', ind);
        if (ind._advanced.actor.visible)
            this._fail('advanced items visible in simple mode');
        ind._setPanelConf({auto_screen: 1});   // screen only: the keyboard light is the real one (UPower)
        await this._state('simple-auto-brightness', ind);
        ind._setPanelConf({advanced: 1});
        await this._state('advanced', ind);
        if (!ind._advanced.actor.visible)
            this._fail('advanced items hidden in advanced mode');
        for (const [name, item] of [['trackpad', ind._tpItem], ['keyboard', ind._kbItem], ['kernel', ind._kernelItem]]) {
            item.setSubmenuShown(true);
            await this._state(`advanced-${name}`, ind);
            item.setSubmenuShown(false);
        }
    }
}
