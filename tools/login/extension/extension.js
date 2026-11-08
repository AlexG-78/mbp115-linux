// Password field first on the login screen and the lock screen.
import Clutter from 'gi://Clutter';

import * as LoginManager from 'resource:///org/gnome/shell/misc/loginManager.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {LoginDialog} from 'resource:///org/gnome/shell/gdm/loginDialog.js';
import {Extension, InjectionManager} from 'resource:///org/gnome/shell/extensions/extension.js';

export default class MacBookProLogin extends Extension {
    enable() {
        this._injections = new InjectionManager();
        if (Main.sessionMode.isGreeter)
            this._skipUserList();
        else
            this._promptFirst();
    }

    disable() {
        this._injections.clear();
        this._injections = null;
        Main.screenShield.disconnectObject(this);
        LoginManager.getLoginManager().disconnectObject(this);
    }

    // one user: straight to the password, without _onUserListActivated, which fades a clone of the list over the screen.
    // Cancel or several users: the list, laid out like the login screen. "Not listed?" stays reachable
    _skipUserList() {
        const extension = this;
        const skip = dialog => {
            if (dialog._mbp115Back === undefined) {
                dialog._mbp115Back = false;
                dialog._authPrompt.connectObject('cancelled', () => (dialog._mbp115Back = true), extension);
            }
            const users = [...dialog._userList._items.values()];
            if (users.length !== 1 || dialog._mbp115Back) {
                users.forEach(item => {
                    const widget = item._userWidget;
                    widget.orientation = Clutter.Orientation.VERTICAL;
                    widget.x_align = Clutter.ActorAlign.CENTER;
                    widget.remove_style_class_name('horizontal');
                    widget.add_style_class_name('vertical');
                    item.style = 'background-color: transparent;';   // no box around a picture this big
                });
                dialog._userSelectionBox.translation_y = -26;   // measured: the avatar where the password page has it
                return;
            }
            dialog._user = users[0].user;
            dialog._updateSessions();
            dialog._updateCancelButton();
            dialog._hideUserList();
            dialog._beginVerificationForItem(users[0]);
        };
        this._injections.overrideMethod(LoginDialog.prototype, '_showUserList', orig => function () {
            orig.call(this);
            skip(this);
        });
        this._injections.overrideMethod(LoginDialog.prototype, '_loadUserList', orig => function () {
            orig.call(this);
            if (!this._authPrompt.visible)
                skip(this);
        });
        const dialog = Main.screenShield._dialog;   // the greeter can be up before extensions load
        if (dialog && !dialog._authPrompt.visible)
            skip(dialog);
    }

    // the shell opens on the clock page, also after every wake-up (suspending cancels the prompt)
    _promptFirst() {
        const show = () => Main.screenShield.locked && Main.screenShield._dialog?.activate();
        Main.screenShield.connectObject('locked-changed', show, this);
        LoginManager.getLoginManager().connectObject('prepare-for-sleep', (_manager, aboutToSuspend) => {
            if (!aboutToSuspend)
                show();
        }, this);
    }
}
