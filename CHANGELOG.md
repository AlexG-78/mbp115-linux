# Changelog

## Unreleased

Update with `./setup.sh`; the top-bar menu needs one log-out.

- `panel`: like macOS, the keyboard light goes off after 10 seconds without typing or touching the trackpad and comes back with the next input. Saves power; Settings → Keyboard sets 5 s to 5 min or never.
- `panel`: like macOS, a warning when a memory card or USB disk is pulled out without ejecting it first ("Disk Not Ejected Properly"). It stays quiet around sleep, when the kit's SD card fix disconnects the card itself.
- `theme`: memory cards and USB disks show up on the desktop, like in the Finder (Desktop Icons); right-click to eject. Switchable on the Changes page.
- `theme`: app menus in the menu bar like macOS (Global Menu, extensions.gnome.org): File, Edit, View… of the active app. Most apps get a menu that sends their keyboard shortcuts, because GNOME apps have no menu bar and Wayland apps export none (LibreOffice does). Switch it off on the Changes page.
- `theme`: the Dock is now Dhruva (extensions.gnome.org) instead of Ubuntu Dock: like the macOS Dock, icons 4 px apart instead of 12 px, dark glass like the menu bar, magnifies under the pointer, Launchpad first, Downloads and Trash at the end, its own Magic Lamp into the dock icon (the Magic Lamp extension and Blur my Shell's dock blur go off while it runs); spacing, size and the rest in Dhruva's own settings. Switch it off on the Changes page to get Ubuntu Dock back.
- `base`: the SD card reader works after sleep; it was gone after every wake-up. Its port is switched off before sleep and the USB controller restarted on wake, after the screen is back on: the screen comes first, keyboard and trackpad right after, the reader ~1 s later. Skipped while other USB devices are plugged in.
- Settings window, new page Changes: every change the kit made to your desktop (menu bar, Quick Settings, title bars, Dock, banners, lock screen, F3/F4, accent, sounds), each with a switch. Off brings back your previous setting, and setup then leaves it off; a setting you changed yourself is never overwritten, also not by remove. The login screen, boot logo and keyd still go with their setup steps.
- Changes page: also the boot logo, the login screen, the Mac keyboard (keyd) and the ISO keys, each on its own. They need administrator rights, so their button opens a terminal that shows what happens and asks; setup then leaves a part you switched off alone. `tools/login/install.sh remove boot|login` removes one of the two.
- Changes page: a change whose extension is missing or switched off (Blur my Shell, User Themes, Notification Configurator) says so; switching it on installs the extension (GNOME asks) or turns it on. setup still never installs Blur my Shell by itself and leaves an extension you switched off alone.
- Top-bar menu: rows that only show something (header, sensor tiles, values, hints) no longer light up under the pointer.
- `theme`: the light/dark service no longer forces the MacTahoe shell theme or icons over a theme you picked.
- `panel`: switching the menu's automatic screen brightness off turns GNOME's own back on if it was on before.
- `touchpad`: an update keeps the pointer curve, tracking speed and three-finger drag you chose; only the first install sets them.
- Top-bar menu like a macOS menu extra: sensors, fans, Discrete Graphics and Automatic Brightness; hold Alt while opening for details; hints only when something needs attention; one fixed width.
- New settings window (Settings… in the menu) with General, Graphics, Trackpad, Keyboard, Updates and Diagnostics; these left the menu.
- `theme`: MacTahoe follows the Dark Style switch (light and dark variant for apps and icons).
- `base`: sets the duplicate `/etc/logrotate.d/cloud-init` left by the release upgrade aside, so logrotate runs again.
- `base`: sleep with the lid open works: the Mac no longer wakes up again after 3 s; a key press or a trackpad click wakes it. `mbp115-check --sleep` now reports a wake-up that comes too early.
- `igpu`: no udev warning at boot any more (the GPU clock rule skips the early framebuffer device).
- `kernel`: battery charge limit like AlDente: patch 0005 lets GNOME's battery health option stop charging at 80 % (SMC key BCLM, based on applesmc-next). Needs a kernel rebuild.
- `base`: turns off the NMI watchdog (`/etc/sysctl.d/60-mbp115-power.conf`); idle on battery 0.5-1.6 W less in our measurements.
- After a macOS session the Mac starts on the Radeon again (macOS resets the startup GPU). The menu now says so once and offers "Start on Intel"; `mbp115-gpu igpu|dgpu` records the choice for that.
- `theme`: slimmer title bars (36 instead of 48 px) and compact Quick Settings with rounded tiles, closer to macOS.
- `theme`: Quick Settings tiles all 52 px tall with more room around icons and text, like the macOS Control Center; they looked squeezed and rows had different heights.
- `theme`: window buttons on the left; Ubuntu Dock at the bottom and centred, out of the way when a window needs the room; notification banners top right and gone after 5 s (Notification Configurator).
- `theme`: works around a MacTahoe bug (a missing comma in `color-mix()`) that made GTK 4 apps drop six border colours and log warnings at every start.
- `base`: the camera works in Chrome, Brave and other Chromium-based apps; they skipped it ("Requested device not found") because the driver only reported a size range. A kit patch for facetimehd lists fixed sizes.
- `check`: shows whether the Thunderbolt controller sleeps; a failed sudo password no longer counts as a warning.
- `theme`: the dock's glass blurs the windows behind it, not only the desktop picture.
- `theme`: red badges on dock icons like macOS (MacTahoe drew them in the accent colour).
- `theme`: frosted dark menu bar in light and dark mode, like macOS before Tahoe (Blur my Shell); text and icons stay white throughout.
- `theme`: menus and Quick Settings are dark glass with light text in both modes too; in light mode their text was dark on dark or white on light.
- `theme`: the lock screen shows the desktop picture sharp, like macOS 14+ and the login screen (GNOME blurred and darkened it).
- `login`: the password screen looks like the lock screen: same avatar, name and field, same size and height; the login screen now uses your display scale (it chose 200 % on its own).
- `theme`: reloading the shell theme can no longer leave it unset (the menu bar fell back to the default theme once).
- `theme`: an accent colour you picked stays; setup only replaces Ubuntu's default orange with blue.
- `theme`: a sound theme you picked stays; setup only replaces Ubuntu's default (Yaru) with elementary.
- `kernel`: the install no longer reports a failure because the initramfs holds no GPU driver (normal on Ubuntu 26.10).
- `panel`: notifications no longer turn the locked screen back on (GNOME does that for every one); they wait in the notification list until you unlock. On the lock screen GNOME plays no notification sound anyway.

## 1.0.0 – 2026-11-03

Initial release.
