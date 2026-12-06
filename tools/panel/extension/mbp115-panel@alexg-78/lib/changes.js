// The kit's desktop changes as the settings window (page Changes) and MacBook Pro Setup show them: a title for each
// group of tools/ui/mbp115-ui and a title plus one sentence for each change. _ is the caller's gettext
// (domain mbp115-panel), so both get the same words and the same translation. Not for the shell: it needs Adw.
import Adw from 'gi://Adw';

// a reset writes over what the user set, so it says exactly what first (mbp115-ui diff, then reset); done gets run's result
export async function askReset(_, parent, ui, run, id, title, done) {
    const value = v => v === '-' ? _('default') : v.length > 40 ? `${v.slice(0, 39)}…` : v;
    const lines = (await run([ui, 'diff', id])).out.split('\n').filter(l => l.includes('\t')).map(l => {
        const [name, now, kit] = l.split('\t');
        return `${name}: ${value(now)} → ${value(kit)}`;
    });
    const d = new Adw.AlertDialog({heading: _('Reset “%s”?').replace('%s', title),
        body: `${_('Values to reset:')}\n\n${lines.join('\n')}`});
    d.add_response('cancel', _('_Cancel'));
    d.add_response('reset', _('_Reset'));
    d.set_response_appearance('reset', Adw.ResponseAppearance.DESTRUCTIVE);
    d.default_response = d.close_response = 'cancel';
    d.connect('response', (_d, r) => r === 'reset' && run([ui, 'reset', id]).then(done));
    d.present(parent);
    return d;
}

export function changes(_) {
    const groups = {
        menubar: _('Menu Bar and Menus'), quicksettings: _('Quick Settings'), windows: _('Windows'), dock: _('Dock'), desktop: _('Desktop'),
        notifications: _('Notifications'), lockscreen: _('Lock Screen'), startup: _('Startup and Login'),
        keyboard: _('Keyboard'), trackpad: _('Trackpad'), colours: _('Colors and Sounds'), apps: _('Apps'),
    };
    const texts = {
        'shell-dark': [_('Dark Menus and Quick Settings'), _('MacTahoe-Dark')],
        'menus-glass': [_('Glass Behind Menus'), _('Blur my Shell')],
        'menubar-glass': [_('Frosted Menu Bar'), _('Blur my Shell')],
        'quick-settings': [_('Control Center Layout'), _('Even tiles, rounded corners')],
        'titlebars': [_('Slim Title Bars'), _('36 px instead of 48 px')],
        'buttons': [_('Window Buttons on the Left'), _('Close, minimize, maximize')],
        'dock': [_('Dock at the Bottom'), _('Centered, auto-hide')],
        'global-menu': [_('App Menus in the Menu Bar'), _('Global Menu')],
        'clock-right': [_('Clock on the Right'), _('At the end of the menu bar')],
        'bar-spacing': [_('Status Icons Closer Together'), _('16 px apart at the right of the menu bar')],
        'dhruva': [_('Dhruva Dock'), _('Replaces Ubuntu Dock')],
        'badges': [_('Red Badges'), _('Unread counts on dock icons')],
        'dock-glass': [_('Glass Dock'), _('Blur my Shell')],
        'desk-disks': [_('Disks on the Desktop'), _('Memory cards and USB disks')],
        'banners': [_('Banners Top Right'), _('Hide after 5 s (Notification Configurator)')],
        'lock-notify': [_('No Banners on the Lock Screen'), _('Screen stays off')],
        'lock-prompt': [_('Password Field First'), _('Also after waking up')],
        'lock-sharp': [_('Sharp Desktop Picture'), _('Blur my Shell')],
        'f3f4': [_('Mission Control and Launchpad Keys'), _('F3: overview, F4: all apps')],
        'gestures': [_('Four-Finger Gestures'), _('Spread: desktop, pinch: apps, tap: notifications')],
        'accent': [_('Blue Accent Color'), _('Replaces Ubuntu’s orange only')],
        'sound': [_('elementary Sounds'), _('Replaces the default sounds only')],
        'boot-logo': [_('Boot Logo'), _('Logo and progress bar')],
        'login-screen': [_('Login Screen'), _('Same layout as the lock screen')],
        'mac-keyboard': [_('Mac Keyboard'), _('⌘ shortcuts via keyd')],
        'iso-keys': [_('ISO Keys'), _('Swaps ^/° and </>')],
        'mail': [_('Thunderbird Like Mail'), _('Sidebar, message list, toolbar')],
    };
    return {groups, texts};
}
