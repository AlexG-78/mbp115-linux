// The login screen's user list laid out like the lock screen; password field first on the lock screen.
import Clutter from 'gi://Clutter';

import * as LoginManager from 'resource:///org/gnome/shell/misc/loginManager.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {LoginDialog} from 'resource:///org/gnome/shell/gdm/loginDialog.js';
import {Extension, InjectionManager} from 'resource:///org/gnome/shell/extensions/extension.js';

export default class MacBookProLogin extends Extension {
    enable() {
        this._injections = new InjectionManager();
        if (Main.sessionMode.isGreeter)
            this._stackUserList();
        else
            this._promptFirst();
    }

    disable() {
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
            dialog._userSelectionBox.translation_y = -26;   // measured: the avatar where the password page has it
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
        const show = () => Main.screenShield.locked && Main.screenShield._dialog?.activate();
        Main.screenShield.connectObject('locked-changed', show, this);
        LoginManager.getLoginManager().connectObject('prepare-for-sleep', (_manager, aboutToSuspend) => {
            if (!aboutToSuspend)
                show();
        }, this);
    }
}
