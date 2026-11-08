// Runs inside the headless shell of test/run.sh: drives the login or lock screen and logs what it finds.
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Shell from 'gi://Shell';
import * as LoginManager from 'resource:///org/gnome/shell/misc/loginManager.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';

const later = ms => new Promise(r => GLib.timeout_add(GLib.PRIORITY_DEFAULT, ms, () => (r(), GLib.SOURCE_REMOVE)));
const say = (ok, what) => console.log(`LOGIN-TEST ${ok ? 'ok  ' : 'FAIL'} ${what}`);
const prompt = () => Main.screenShield._dialog?._activePage === Main.screenShield._dialog?._promptBox;
let started = false;

export default class Check extends Extension {
    enable() {
        if (started)
            return;
        started = true;
        this._clones = 0;   // the fade GNOME uses when a user is picked: a clone of the list in uiGroup
        Main.uiGroup.connect('child-added', (_group, child) => (this._clones += child instanceof Clutter.Clone));
        (Main.sessionMode.isGreeter ? this.greeter() : this.lock())
            .catch(e => say(false, `exception: ${e}\n${e.stack}`))
            .finally(() => console.log('LOGIN-TEST END'));
    }

    disable() {}

    async greeter() {
        await later(5000);
        const d = Main.screenShield._dialog;
        const users = d._userList.numItems();
        say(d._authPrompt.visible === (users === 1), `${users} user(s): password field ${d._authPrompt.visible ? 'shown' : 'not shown'}`);
        if (users !== 1)
            return;
        d._authPrompt.setQuestion('Password');
        await later(800);
        say(this._clones === 0, 'no faded copy of the user list over the screen');
        const shot = name => {
            const st = Gio.File.new_for_path(`${GLib.getenv('LOGIN_OUT')}/${name}.png`).replace(null, false, 0, null);
            return new Promise(r => new Shell.Screenshot().screenshot(false, st, (o, res) => (o.screenshot_finish(res), st.close(null), r())));
        };
        await shot('login');
        const avatarY = root => {   // the first avatar under root
            for (let c = root.get_first_child(); c; c = c.get_next_sibling()) {
                if (c.has_style_class_name?.('user-icon'))
                    return c.get_transformed_position()[1];
                const y = avatarY(c);
                if (y !== null)
                    return y;
            }
            return null;
        };
        const before = avatarY(d._authPrompt);
        d._authPrompt.cancel();
        await later(1500);
        say(!d._authPrompt.visible && d._notListedButton.visible, 'Cancel shows the user list');
        const after = avatarY(d._userSelectionBox);
        say(Math.abs(before - after) <= 2, `avatar at the same height: password page ${before}, list ${after}`);
        say([...d._userList._items.values()][0]._userWidget.orientation === Clutter.Orientation.VERTICAL, 'the list is laid out like the login screen');
        await shot('list');
    }

    async lock() {
        await later(3000);
        Main.screenShield.lock(false);
        await later(4000);
        say(prompt(), 'password field after locking');
        const manager = LoginManager.getLoginManager();
        manager.emit('prepare-for-sleep', true);
        await later(1500);
        manager.emit('prepare-for-sleep', false);
        await later(1500);
        say(prompt(), 'password field after waking up');
    }
}
