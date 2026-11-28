// The login screen's user list laid out like the lock screen; password field first on the lock screen.
import Clutter from 'gi://Clutter';
import GLib from 'gi://GLib';

import * as Config from 'resource:///org/gnome/shell/misc/config.js';
import * as LoginManager from 'resource:///org/gnome/shell/misc/loginManager.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {LoginDialog} from 'resource:///org/gnome/shell/gdm/loginDialog.js';
import {Extension, InjectionManager} from 'resource:///org/gnome/shell/extensions/extension.js';

const QUESTION_MS = 2000;   // a healthy start asks for the password within milliseconds
const RESTARTS = 3;

export default class MacBookProLogin extends Extension {
    enable() {
        this._injections = new InjectionManager();
        if (Main.sessionMode.isGreeter)
            this._stackUserList();
        else
            this._promptFirst();
    }

    disable() {
        this._stopWaiting();
        this._injections.clear();
        this._injections = null;
        Main.screenShield.disconnectObject(this);
        LoginManager.getLoginManager().disconnectObject(this);
    }

    // the user list laid out like the password page: avatar and name centred, one under the other
    _stackUserList() {
        const stack = dialog => {
            dialog._userList._items.forEach(item => {
                const widget = item._userWidget;
                widget.orientation = Clutter.Orientation.VERTICAL;
                widget.x_align = Clutter.ActorAlign.CENTER;
                widget.remove_style_class_name('horizontal');
                widget.add_style_class_name('vertical');
                item.style = 'background-color: transparent;';   // no box around a picture this big
            });
            // measured (test/run.sh): the avatar where the password page has it; GNOME 50 lays the list out 20 px higher
            dialog._userSelectionBox.translation_y = Number.parseInt(Config.PACKAGE_VERSION) < 51 ? -6 : -26;
        };
        this._injections.overrideMethod(LoginDialog.prototype, '_showUserList', orig => function () {
            orig.call(this);
            stack(this);
        });
        this._injections.overrideMethod(LoginDialog.prototype, '_loadUserList', orig => function () {
            orig.call(this);
            stack(this);
        });
        if (Main.screenShield._dialog)   // the greeter can be up before extensions load
            stack(Main.screenShield._dialog);
    }

    // the shell opens on the clock page, also after every wake-up (suspending cancels the prompt)
    _promptFirst() {
        const start = () => {
            this._stopWaiting();
            const dialog = Main.screenShield._dialog;
            if (!Main.screenShield.locked || !dialog)
                return;
            dialog.activate();
            this._awaitQuestion(dialog, RESTARTS);
        };
        Main.screenShield.connectObject('locked-changed', () => {
            if (!this._sleeping)   // started as the lid closes, its conversation is gone after the sleep
                start();
        }, this);
        LoginManager.getLoginManager().connectObject('prepare-for-sleep', (_manager, aboutToSuspend) => {
            this._sleeping = aboutToSuspend;
            this._stopWaiting();
            if (!aboutToSuspend && Main.screenShield.locked) {
                Main.screenShield._dialog?.cancel();
                start();
            }
        }, this);
    }

    // After a wake-up the shell can end up without a password conversation: no field, or a field whose answer goes
    // nowhere (GDM: 'non-existent conversation'). Esc and a key helped, so do the same. 'prompted' won't tell: any
    // message emits it, and a message alone shows the field.
    // shortcut: restarts without knowing why the shell lost it, drop this once the cause is found
    _awaitQuestion(dialog, restarts) {
        this._questionTimer = GLib.timeout_add(GLib.PRIORITY_DEFAULT, QUESTION_MS, () => {
            this._questionTimer = 0;
            if (restarts > 0 && Main.screenShield.locked && !dialog._authPrompt?._queryingService) {
                console.log('mbp115-login: no password question, starting over');
                dialog.cancel();
                dialog.activate();
                this._awaitQuestion(dialog, restarts - 1);
            }
            return GLib.SOURCE_REMOVE;
        });
    }

    _stopWaiting() {
        if (this._questionTimer)
            GLib.source_remove(this._questionTimer);
        this._questionTimer = 0;
    }
}
