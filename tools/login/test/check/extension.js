// Runs inside the headless shell of test/run.sh: drives the login or lock screen and logs what it finds.
import Clutter from 'gi://Clutter';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Shell from 'gi://Shell';
import St from 'gi://St';
import {AuthPrompt} from 'resource:///org/gnome/shell/gdm/authPrompt.js';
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
        (Main.sessionMode.isGreeter ? this.greeter() : this.lock())
            .catch(e => say(false, `exception: ${e}\n${e.stack}`))
            .finally(() => console.log('LOGIN-TEST END'));
    }

    disable() {}

    // LOGIN_CSS: a style sheet on top of the installed login theme, the kit's own as install.sh would add it
    // (install.sh css); LOGIN_AVATAR: the avatar size it asks for; LOGIN_FONT: the font GDM's settings ask for
    // (install.sh dconf, compiled by run.sh); LOGIN_SHOTS: a prefix for the pictures
    async greeter() {
        const css = GLib.getenv('LOGIN_CSS'), want = Number(GLib.getenv('LOGIN_AVATAR')), pre = GLib.getenv('LOGIN_SHOTS') ?? '';
        if (css)
            St.ThemeContext.get_for_stage(global.stage).get_theme().load_stylesheet(Gio.File.new_for_path(css));
        await later(5000);
        const d = Main.screenShield._dialog;
        const users = [...d._userList._items.values()];
        say(!d._authPrompt.visible && d._notListedButton.visible, `${users.length} user(s): the user selection comes first`);
        say(users.every(u => u._userWidget.orientation === Clutter.Orientation.VERTICAL), 'it is laid out like the login screen');
        const font = GLib.getenv('LOGIN_FONT');
        if (font) {
            const got = St.ThemeContext.get_for_stage(global.stage).get_font();
            say(got.to_string() === font, `the login screen's font: ${got.to_string()}, GDM's settings ask for ${font}`);
            const clock = Main.panel.statusArea.dateMenu._clockDisplay.get_theme_node().get_font();
            say(clock.get_family() === got.get_family(), `the clock in the top bar is set in it: ${clock.to_string()}`);
        }
        if (users.length === 0)
            return;
        const shot = name => {
            const st = Gio.File.new_for_path(`${GLib.getenv('LOGIN_OUT')}/${pre}${name}.png`).replace(null, false, 0, null);
            return new Promise(r => new Shell.Screenshot().screenshot(false, st, (o, res) => (o.screenshot_finish(res), st.close(null), r())));
        };
        const avatar = root => {   // the first avatar under root
            for (let c = root.get_first_child(); c; c = c.get_next_sibling()) {
                if (c.has_style_class_name?.('user-icon'))
                    return c;
                const a = avatar(c);
                if (a)
                    return a;
            }
            return null;
        };
        const size = a => `${a.width} x ${a.height}`;
        await shot('list');
        const inList = avatar(d._userSelectionBox), list = inList.get_transformed_position()[1];
        if (want)
            say(size(inList) === `${want} x ${want}`, `avatar in the list: ${size(inList)} px, the style sheet asks for ${want}`);
        d._onUserListActivated(users[0]);
        await later(800);
        d._authPrompt.setQuestion('Password');
        await later(800);
        say(d._authPrompt.visible, 'picking the user shows the password field');
        const onPage = avatar(d._authPrompt), page = onPage.get_transformed_position()[1];
        if (want)
            say(size(onPage) === `${want} x ${want}`, `avatar on the password page: ${size(onPage)} px`);
        if (users.length === 1)   // several users stand one under the other: the first one sits higher
            say(Math.abs(list - page) <= 2, `avatar at the same height: list ${list}, password page ${page}`);
        await shot('login');
        d._authPrompt.cancel();
        await later(1500);
        say(!d._authPrompt.visible && d._notListedButton.visible, 'Cancel goes back to the user selection');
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

        // the failure seen after a real wake-up: no question comes
        const d = Main.screenShield._dialog;
        const ask = AuthPrompt.prototype._onAskQuestion;
        AuthPrompt.prototype._onAskQuestion = () => {};
        let cancels = 0, activates = 0;
        const [cancel, activate] = [d.cancel, d.activate];
        d.cancel = function () {
            cancels++;
            cancel.call(this);
        };
        d.activate = function () {
            activates++;
            activate.call(this);
        };
        manager.emit('prepare-for-sleep', true);
        Main.screenShield.emit('locked-changed');
        await later(2500);
        say(activates === 0, 'nothing starts while going to sleep');
        cancels = 0;   // the shell's own cancel at sleep
        manager.emit('prepare-for-sleep', false);
        say(cancels === 1 && activates === 1, `waking up starts fresh (cancel ${cancels}, activate ${activates})`);
        await later(9000);
        say(cancels === 4 && activates === 4, `no question: three restarts, then it stops (${cancels}, ${activates})`);
        say(prompt(), 'password page after the restarts');
        AuthPrompt.prototype._onAskQuestion = ask;
        manager.emit('prepare-for-sleep', true);
        manager.emit('prepare-for-sleep', false);
        cancels = 0;
        d._authPrompt._queryingService = 'gdm-password';
        await later(2500);
        say(cancels === 0, 'a question ends the waiting');
    }
}
