// Apps with a four-finger pinch, like macOS 26 (thumb and three fingers together; Launchpad before). Part of the
// kit's change `gestures`, so only while Touchpad Gesture Customization is on: without it, four-finger pinches
// belong to the focused app. That extension takes them for Show Desktop and stops them in the stage's
// captured-event phase; a Clutter event filter runs before that, so this one only watches and passes them on.
// After its Show Desktop every window is minimized and the pinch-in brings them back: Apps stays closed then.
import Clutter from 'gi://Clutter';
import Meta from 'gi://Meta';
import Shell from 'gi://Shell';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import {ExtensionState} from 'resource:///org/gnome/shell/misc/extensionUtils.js';

const GESTURES = 'touchpad-gesture-customization@coooolapps.com';
const SPOTLIGHT = 'mbp115-spotlight@alexg-78';
const PINCHED = 0.7;   // scale at the end of the pinch: the fingers 30 % closer together

const active = uuid => Main.extensionManager.lookup(uuid)?.state === ExtensionState.ACTIVE;

export class AppsPinch {
    constructor() {
        this._scale = 1;
        this._id = Clutter.Event.add_filter(global.stage, event => this._event(event));
    }

    _event(event) {
        if (event.type() !== Clutter.EventType.TOUCHPAD_PINCH || event.get_touchpad_gesture_finger_count() !== 4)
            return Clutter.EVENT_PROPAGATE;
        switch (event.get_gesture_phase()) {
        case Clutter.TouchpadGesturePhase.BEGIN:
            this._scale = 1;
            break;
        case Clutter.TouchpadGesturePhase.UPDATE:
            this._scale = event.get_gesture_pinch_scale();   // relative to the start
            break;
        case Clutter.TouchpadGesturePhase.END:   // the scale of END itself is not used: libinput repeats the last one
            if (this._scale < PINCHED && active(GESTURES) && !this._desktopShown() &&
                Main.actionMode & (Shell.ActionMode.NORMAL | Shell.ActionMode.OVERVIEW))
                this._open();
            break;
        }
        return Clutter.EVENT_PROPAGATE;
    }

    _desktopShown() {
        const wins = global.workspace_manager.get_active_workspace().list_windows()
            .filter(w => w.get_window_type() === Meta.WindowType.NORMAL && !w.skip_taskbar);
        return wins.length > 0 && wins.every(w => w.minimized);
    }

    _open() {
        // Spotlight Search's own app view (F4 opens the same), else GNOME's app grid
        const win = active(SPOTLIGHT) ? Main.extensionManager.lookup(SPOTLIGHT).stateObj?._window : null;
        if (win?.toggleView) {
            if (!win.isOpen)
                win.toggleView('apps');
        } else {
            Main.overview.showApps();
        }
    }

    destroy() {
        Clutter.Event.remove_filter(this._id);
    }
}
