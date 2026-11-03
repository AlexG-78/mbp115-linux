// Confirmation dialog for the firmware GPU switch (takes effect after a restart).
import GObject from 'gi://GObject';
import Clutter from 'gi://Clutter';

import * as Dialog from 'resource:///org/gnome/shell/ui/dialog.js';
import * as ModalDialog from 'resource:///org/gnome/shell/ui/modalDialog.js';
import {gettext as _} from 'resource:///org/gnome/shell/extensions/extension.js';

export const BootGpuDialog = GObject.registerClass(
class BootGpuDialog extends ModalDialog.ModalDialog {
    // target: 'igpu' | 'dgpu'; onChoice(restartNow: boolean) is called after a confirming click
    _init(target, onChoice) {
        super._init({styleClass: 'mbp115-dialog', destroyOnClose: true});
        const toRadeon = target === 'dgpu';
        const content = new Dialog.MessageDialogContent({
            title: toRadeon ? _('Boot on the Radeon?') : _('Boot on Intel?'),
            description: toRadeon
                ? _('After a restart the Radeon drives the screen. It then cannot be turned off, uses more power and makes the Mac warmer. Switch back here or with: sudo mbp115-gpu igpu')
                : _('After a restart Intel drives the screen: cooler and longer battery life, the Radeon stays available on demand. If the screen stays black: in the GRUB menu press e, add mbp115.gpu=dgpu to the linux line and press F10.'),
        });
        this.contentLayout.add_child(content);
        this.setButtons([
            {label: _('Cancel'), action: () => this.close(), key: Clutter.KEY_Escape},
            {label: _('Switch, restart later'), action: () => this._choose(onChoice, false)},
            {label: _('Switch and restart'), action: () => this._choose(onChoice, true), default: true},
        ]);
    }

    _choose(onChoice, restart) {
        this.close();
        onChoice(restart);
    }
});
