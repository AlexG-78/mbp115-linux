# MacBook Pro Setup: help

The app only names things. The explanations are here. Overview and commands: [README](../README.md).

The kit is built and tested for the MacBookPro11,5. Other MacBooks may work, but they are untested. Monterey is the last macOS for this model; with Ubuntu it stays an up-to-date computer.

On a MacBook Air 2013 (MacBookAir6,1 or 6,2) the app offers a shorter path: the look, the FaceTime camera, video decoding, the battery charge limit, a fast wake-up and the trackpad. What is written below about the kernel build, the graphics, the fans and the Radeon is for the MacBookPro11,5 and does not show there.

## Order and duration

| Part | How | Contains |
|---|---|---|
| 1 | with you, about 15 min. | all questions, your password in the terminal (the app never sees it), GNOME's extension dialogs |
| 2 | without you, 1–1.5 h | fan control, CPU-brake watcher, boot GPU, kernel build (needs the power adapter and 20 GB free) |
| 3 | after the restart | Radeon off, look and feel profile, system check |

- The Mac does not go to sleep during a run. The kernel build makes it warm and loud; a notification comes when it is done.
- Nothing restarts or logs out without your click. After the restart or login the app opens by itself and continues.
- **Stop …** ends after the current step, and the next run continues there. Closing the window, or ⌃C in the terminal, stops the current step at once and can leave it half done.
- Connect the power adapter before part 2: the kernel build only starts with it.
- The kernel build folder takes 10–15 GB. Deleting it afterwards means the next build takes the full time again.
- MacBook Air 2013: only part 1, about 15 min. Logging out once at the end loads the extensions, the trackpad library and the video driver; the boot logo and the login screen show at the next restart.

## Log out of the desktop

This means your desktop session on this Mac, not an online account. GNOME loads new extensions and the trackpad library only when you log in again. Open apps close, so save your work first.

## If something goes wrong

| Situation | What to do |
|---|---|
| A patched kernel does not start | Pick the normal Ubuntu kernel in the GRUB menu. |
| Dock and animations stutter while the CPU is idle ("Graphics Slowed Down") | Close the lid for a few seconds and open it again. |
| Black screen after switching to Intel | In GRUB press `e`, add `mbp115.gpu=dgpu` to the `linux` line, press F10. |
| GRUB is black too | NVRAM reset: ⌘⌥P R at power-on, then hold ⌥ and choose "EFI Boot". |
| Bluetooth is missing after a start | The kit resets the chip by itself within about 30 s. If it stays missing: sleep and wake the Mac. Log: `journalctl -u mbp115-bt-check -b`. |
| MacBook Air: the battery stops at 80 % and Settings › Power has no Battery Charging any more | A kernel of another series than Linux 7.0 is running. The kit's charge limit modules are not built for it, and the Mac keeps its last limit. Start the earlier kernel (GRUB menu: Esc at startup) and choose Maximize Charge, or reset the SMC: Mac off, hold ⇧⌃⌥ on the left and the power button for 10 seconds. |
| The Mac was off after it had been closed | The lid guard powered it off: closed, and still awake 3 min after a sleep that did not work, or the battery at 60 °C. With an external display it only notifies. Log: `journalctl -u mbp115-lid-guard -b -1`. |
| The Mac restarted by itself | A kernel panic: the Mac restarts after 20 s instead of freezing, and a closed Mac then goes to sleep at the login screen. The message is kept: `sudo ls -R /var/lib/systemd/pstore`; `mbp115-check` points to it. |
| The kernel build failed | Everything else stays set up. Until the patched kernel runs, the sleep guard allows sleep only as s2idle. |
| No login screen | Press ⌃⌥F3, log in, run `sudo rm /etc/systemd/user/gnome-session@gnome-login.target.d/gnome-login.session.conf`, then `sudo systemctl restart gdm3`. |
| You want a part gone | The ⋮ menu in the app, or `./setup.sh --remove STEP`. System Fixes, Patched Kernel, Fan Control and Performance Guard: ⋮ › Copy Command, then run it in a terminal. Startup GPU: settings window, page Graphics. |

## macOS next to Ubuntu

macOS sets the startup graphics back to the Radeon. The menu and the app then offer **Start on Intel**. The Radeon drives the screen until then: it cannot be turned off, uses more power and makes the Mac warmer.

## Steps

| Step | What it does | Why |
|---|---|---|
| System Fixes | boot parameters, GRUB menu for 3 s, Wi-Fi, USB, sleep, camera, video decoding in Brave and Chrome, ISO keyboard, kernel watcher | the hardware works and survives sleep; the menu is the way back to another kernel or the Radeon |
| FaceTime Camera | MacBook Air 2013, in place of System Fixes: the camera's driver (facetimehd) and its firmware | Linux has no driver of its own for this camera |
| Video Decoding | MacBook Air 2013, in place of System Fixes: Brave and Chrome decode H.264 video on the Intel graphics, from the next log-out | less CPU load and heat in video calls and many web videos. The Air's graphics decodes neither VP9 nor AV1, so YouTube stays on the CPU unless an extension asks it for H.264 |
| Charge Limit | MacBook Air 2013, in place of the Patched Kernel's: GNOME Settings › Power gets **Battery Charging**. Choose **Preserve Battery Health** there and charging stops at 80 % | A battery that sits at 100 % on the power adapter ages faster. The Mac itself keeps the limit (in its SMC), so it also holds under macOS and after a restart. The step swaps two kernel modules (`sbs`, `applesmc`) for patched builds, made for Linux 7.0 (Ubuntu 26.04) and rebuilt at every kernel update. Removing the step sets 100 % again |
| Fast Wake-Up | MacBook Air 13-inch: the SD card reader is switched off before sleep and on again after it. A card in the reader is pulled before sleep, as if you took it out, and comes back at wake-up | left on, the reader is gone after the first sleep until a restart, and a later wake-up can keep the screen dark for 30 seconds |
| Trackpad | pointer curve, scroll speed, three-finger drag | feels like macOS |
| Apple Menu and Menu Bar | MacBook Air 2013 and other computers, in place of MacBook Pro Control: Apple menu, windows reopen at login, a warning for a disk pulled out without ejecting, the look of the menu bar | also brings the F3/F4 keys and "No Banners on the Lock Screen"; it has no menu of its own, its settings window opens from the Extensions app |
| MacBook Pro Control | sensors, fans, Radeon and brightness in the menu bar, settings window | also brings the F3/F4 keys and "No Banners on the Lock Screen" |
| Mac Keyboard | ⌘C, ⌘V, ⌘Q and the Mac shortcuts; with keyd in every app (⌘⌫ is the Delete key: Files moves the selection to the Trash, in text it deletes the character to the right; ⌥⌫ deletes a word), ⌃ stays Control; without keyd ⌘ is Super (or Control with the option from Tweaks) and copy stays ⌃C | Your previous shortcuts are saved. |
| macOS Look | MacTahoe windows, icons, mouse pointer, sounds; optional Inter (similar to San Francisco) and Blur my Shell | pointer style, colour and scale (100 % = GNOME's default size) are in the settings window, page Trackpad; the classic macOS pointers are downloaded when first chosen |
| Boot Logo and Login Screen | black boot logo with a progress bar; login screen with your desktop picture, avatar and field as on the lock screen | The logo is the one of your shell theme, the same as in the Apple menu (with the macOS Look: MacTahoe's). **Logo** on the page Appearance takes a PNG of your own instead. The kit itself contains only a neutral logo, for a desktop without such a theme. |
| Spotlight Search | ⌘Space for apps, files, settings, calculator; F4 shows all apps | |
| Thunderbird Like Mail | grey sidebar, plain message list with blue dots, toolbar, quick actions | Turn on the add-on "Mail Quick Actions" in Thunderbird once afterwards. Quit Thunderbird before you start. |
| LocalSend (link only) | sends files between nearby phones and computers, an alternative to AirDrop; the kit does not install it, see [localsend.org](https://localsend.org) | |
| Fan Control | mbpfan for the new applesmc interface | stock mbpfan finds no fans on Linux 7.3. Before every sleep the fans go back to the Mac's own controller (SMC), so they still speed up if the Mac hangs while waking |
| Performance Guard | releases the SMC brake after waking up; says so when the graphics stays slow | otherwise the CPU stays at 800 MHz; the graphics only speeds up again after a short sleep |
| Intel Graphics at Startup | sets a firmware variable; the GPU that drives the screen | cooler, longer battery life, like macOS |
| Patched Kernel | sleep with the Radeon, fast wake-up, charge limit, battery percent, mouse pointer | |
| Radeon Off at Startup | needs Intel graphics and the kernel | saves power; turn it on in the menu when needed |
| System Check | checks graphics, sleep, Wi-Fi, sound and camera | |

## Look of the menu bar

Settings window › **Menu Bar**: the Apple menu's switch and the size, spacing, font and colors of the menu bar, applied at once.

| Value | What it sets | Kit | macOS |
|---|---|---|---|
| Height (px) | height of the menu bar; the highlight of an item follows | the theme's own (MacTahoe: 40) | 24 |
| Icon Size (px) | every icon in the bar | 20 | 16 |
| Spacing (px) | room between two status items on the right: icons, the clock, text such as a network speed | 16 | 16 |
| Text Size (pt) | menus, clock and other text | 13 | 10 |
| Font | family and style (weight, italic) of the bar's text | the theme's own (MacTahoe: the desktop's font, medium) | San Francisco, regular |
| Background | color of the bar | the theme's own (with Blur my Shell: dark glass) | none: the desktop picture |
| Transparency (%) | how far the desktop shows through the background: 0 is solid, 100 clear | 50, once a background is set | – |
| Text and Icons | color of text, symbolic icons and the highlight of an item | the theme's own (MacTahoe: white) | white, black on a light desktop picture |

- **Like macOS** sets the four sizes of the last column: the menu bar of a Mac without a notch. Font and colors stay. **Reset** goes back to the kit's sizes and the theme's font and colors.
- Font and colors are the theme's own until you choose one. The arrow beside a chosen one goes back to the theme's.
- Background and Transparency belong together: changing one sets both, the arrow takes both away. With Blur my Shell the blurred desktop picture stays behind the color, which replaces Blur my Shell's dark tint: at 100 % only the blur is left, at 0 % nothing of it.
- The overview keeps the theme's bar: clear, with white text. Colored app icons in the tray keep their colors.
- Spacing: the MacTahoe theme alone leaves 28 to 46 px between two icons; 32 comes close to that. The app menus on the left keep their spacing (Global Menu has its own setting).
- Tray icons follow, unless you set a size in the tray extension (AppIndicator). For the spacing the kit switches that extension's Compact Mode off: with it the tray icons keep their own 20 px. Compact Mode switched on by you stays.
- App menus follow (Global Menu's own font size is set to 0).

## Trackpad

- Scroll speed and acceleration are the same for every app. Chrome and Electron apps scroll a bit farther.
- With acceleration on, slow movements scroll precisely, fast ones go farther.
- Tracking speed applies to the macOS curve; GNOME's curve has its own speed in GNOME Settings.

## Reopen windows at login

The dialog for Log Out, Restart and Power Off has a box for reopening your windows at the next login. It keeps its last state. Settings window › General › **Reopen Windows at Login** is the same setting.

- Apps start again. Windows go back to their workspace, place and size.
- The content is up to each app. Firefox needs *Open previous windows and tabs*, Brave *Continue where you left off*.
- Files opens one window in its start folder. Apps without their own restore start empty.
- Two windows of one app can swap places.
- Windows are also saved at every lock and before sleep, so they come back if the session is lost there.
- Nothing is saved if an unlocked desktop crashes, or after `systemctl reboot`.

## Single changes

Each change has a switch in **MacBook Pro Setup › Single Changes** and in the settings window (page Changes).

- **Off** restores your previous setting. Values you changed yourself stay.
- **Own settings**: you changed a parameter after the kit set it. The change stays on.
- **Reset…** goes back to the kit's values. A dialog lists every value first.
- Without a check in the assistant, a change stays as it is now.

| Change | What it does | Through |
|---|---|---|
| Dark Menus and Quick Settings | white text on dark glass, in the light and the dark style. Off: the menus follow the style, so in the light style menus, the calendar, banners and dialogs are light and only Quick Settings keep the dark glass | MacTahoe-Dark or MacTahoe-Light, User Themes |
| Glass Behind Menus | keeps the theme's look and uses dark glass | Blur my Shell |
| Frosted Menu Bar | dark and blurred; no blur behind app windows | Blur my Shell |
| App Menus in the Menu Bar | File, Edit, View… of the active app, like macOS | Global Menu |
| Clock on the Right | at the end of the menu bar, like macOS; off until you switch it on, not part of the setup | Move Clock, or Top Bar Organizer if you use it |
| Control Center Layout | even tiles with rounded corners | kit CSS |
| Slim Title Bars | 36 instead of 48 pixels; apps pick it up after a restart | kit CSS |
| Window Buttons on the Left | close, minimize, maximize | GNOME setting |
| Dhruva Dock | replaces Ubuntu Dock: like the macOS Dock, magnifies under the pointer, icons close together, own lamp animation; spacing, size and magnification in Dhruva's settings; hidden until the pointer reaches the bottom edge | Dhruva |
| Dock at the Bottom, Red Badges, Glass Dock | centred, hides when a window needs the room; unread counts in red; blurs the windows behind it. Only with Ubuntu Dock | Ubuntu Dock, Blur my Shell |
| Magic Lamp | windows shrink into the dock like the genie effect. Only with Ubuntu Dock: beside Dhruva it blocks all windows after the second unlock (closed ones stay, new ones do not show), so leave it off there | Magic Lamp |
| Disks on the Desktop | memory cards and USB disks show up on the desktop, like in the Finder; right-click to eject | Desktop Icons |
| Banners Top Right | gone after 5 seconds, also when you were away | Notification Configurator |
| Four-Finger Gestures | spread thumb and three fingers: desktop, pinch them together: windows back, otherwise all apps (Spotlight's app view, without Spotlight GNOME's app grid); tap with four fingers: notifications; four fingers up: overview, again: all apps; sideways: workspaces. Three fingers drag. Its own defaults close a window or tab on a pinch: the kit sets them to the above | Touchpad Gesture Customization, MacBook Pro Control |
| No Banners on the Lock Screen | banners turned the screen back on; they wait in the list until you unlock | GNOME setting |
| Sharp Desktop Picture | on the lock screen, instead of blurred and darkened | Blur my Shell |
| Mission Control and Launchpad Keys | F3 opens the overview, F4 all apps | GNOME shortcuts |
| Blue Accent Color | only replaces Ubuntu's orange | GNOME setting |
| elementary Sounds | only replaces the default sounds | GNOME setting |
| Boot Logo | black with your shell theme's logo (the one in the Apple menu) and a thin progress bar, at startup, restart and shutdown | Plymouth |
| Login Screen | your desktop picture, avatar and field as on the lock screen, the avatar as big as your shell theme shows it there, the text in your interface font and size; the user selection comes first, in the same layout, the password field after a click. Another picture: `bash tools/login/install.sh --wallpaper FILE` | GDM, kit extension |
| Password Field First | the lock screen opens on the password field, also after waking up (GNOME opens on the clock). Fingerprint check off: this Mac has no sensor. If no password question comes after waking up, the screen starts over by itself | kit extension, GNOME setting |
| Mac Keyboard | ⌘ for app shortcuts and copy and paste, Mac shortcuts in GNOME | keyd |
| ISO Keys | ^/° and </> where they are printed | hid_apple |
| Thunderbird Like Mail | grey sidebar, plain message list with blue dots, icon toolbar | userChrome, add-on |
