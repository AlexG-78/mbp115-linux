# mbp115-linux

Setup kit for **Ubuntu 26.10** (GNOME 51, Wayland) on the **MacBook Pro Retina 15" Mid 2015 (MacBookPro11,5)**:
hardware fixes, a patched kernel and an optional macOS-style desktop.

![Ubuntu 26.10](https://img.shields.io/badge/Ubuntu-26.10-E95420?logo=ubuntu&logoColor=white)
![GNOME 51](https://img.shields.io/badge/GNOME-51%20Wayland-4A86CF?logo=gnome&logoColor=white)
![MacBookPro11,5](https://img.shields.io/badge/MacBookPro-11%2C5%20only-555555)
![License: MIT](https://img.shields.io/badge/license-MIT%20%2B%20GPL%20parts-blue)

## Contents

| Area | Content |
|---|---|
| Kernel | Ubuntu kernel plus 6 patches: Radeon resume from sleep, faster wake-up, Radeon power-on, cursor, battery charge limit, no false battery percentage |
| Graphics | desktop on the Intel Iris Pro, Radeon R9 M370X on demand, boot GPU switch, video decoding on the GPU in Brave and Chrome |
| Power and thermal | sleep (S3) with the lid closed or open, hibernate, SMC CPU-brake fix, fan control for Linux ≥ 7.3, lower idle power, charge limit (GNOME's battery health option) |
| Devices | Wi-Fi after sleep, FaceTime HD camera, ISO keyboard layout, light sensor |
| Trackpad | macOS pointer curve, scroll acceleration, three-finger drag |
| Top-bar menu | **MacBook Pro Control**: sensors, fans, Radeon and automatic brightness at a glance; a settings window for startup GPU, trackpad, mouse pointer (style, colour, scale in percent), clock on the right (optional), keys, kernel updates and diagnostics, and a list of every desktop change the kit made, each one switchable; log out, restart and power off can reopen your windows at the next login |
| Desktop *(optional)* | Mac keyboard (⌘ for app shortcuts, ⌃ as Control, via keyd), MacTahoe theme with blue accent, icons, cursors and sounds, boot logo and login screen, Spotlight Search, Thunderbird like Mail |
| Tools | `mbp115-check` system check, kernel update watcher |

<p align="center">
  <img src="docs/screenshots/menu.png" alt="MacBook Pro Control menu" width="320">
  <img src="docs/screenshots/spotlight.webp" alt="Spotlight Search, Apps view" width="520">
</p>

## Hardware status

| Component | Status |
|---|---|
| Intel GPU, Wayland | ✅ |
| Radeon R9 M370X | ✅ on demand |
| Video decoding in Brave/Chrome | ✅ H.264 on the GPU · VP8/VP9 on the CPU (not in this GPU) |
| Sleep (S3) | ✅ |
| Hibernate | ✅ Radeon on · 🔍 Radeon off |
| Charge limit | ✅ |
| CPU clock, fans | ✅ |
| Wi-Fi, audio, camera | ✅ |
| Keyboard light, brightness, light sensor | ✅ |
| Bluetooth | ✅ · 🔍 after sleep |
| SD reader | ✅ also after sleep (back ~1 s after the screen) |
| External displays | ✅ |
| Thunderbolt devices | 🔍 |

✅ tested · 🔍 not tested yet

## Limitations

- The whole kit: MacBookPro11,5 with Ubuntu 26.10 only. A MacBook Air 2013 gets a smaller path of its own ([MacBook Air 2013](#macbook-air-2013-the-look-camera-and-trackpad)); the look alone also works on other GNOME desktops ([Other computers](#other-computers-only-the-look)).
- No live GPU switching; the GPU is chosen at boot.
- Not supported: Force Touch, smart zoom, edge swipes.
- No AirDrop. [LocalSend](https://localsend.org) is a free alternative; the kit links to it and does not install it.
- No Apple artwork in the repo. Themes, icons and sounds are downloaded from their authors at install time.

## Requirements

- MacBookPro11,5 with Ubuntu 26.10 (from 24.04 or 26.04: upgrade scripts in `upgrade/`; `tools/mbp115-sources.py` re-enables third-party apt sources afterwards); MacBook Air 2013: Ubuntu 26.04 or 26.10
- 20 GB free disk space, internet, sudo rights
- 1–1.5 h for the kernel build

## Install

```bash
sudo apt install git
git clone https://github.com/AlexG-78/mbp115-linux.git && cd mbp115-linux
./setup.sh --gui     # or ./setup.sh in the terminal
```

Keep this folder: the app and the admin changes run from it.

`setup.sh` and the app first check which computer they run on and offer only the path made for it (`bash tools/model.sh` shows it): the MacBookPro11,5 everything below, a [MacBook Air 2013](#macbook-air-2013-the-look-camera-and-trackpad) the look, the camera and the trackpad, any other computer the look only (`setup.sh` hands over to [`desktop.sh`](#other-computers-only-the-look)).

`--gui` opens **MacBook Pro Setup**: a welcome page with what changes, a check of the Mac, every choice up front with checkboxes (steps, theme extras, Dock, single changes, keyboard mode with the full list of shortcuts), a summary, then the run in a terminal (your password goes only there) with its progress; after the reboot it continues by itself. Afterwards it stays in the app grid and opens on Manage: updates, run a step again, remove a step, switch single changes.

What each step and change does: [docs/HELP.md](docs/HELP.md).

Each step asks before it runs. `--status` and `--dry-run` change nothing and need no password; more options: `--only a,b`, `--again a,b` (run steps that are done), `--skip a,b`, `--yes` (never reboots by itself).
First the steps that need you (questions, GNOME's extension dialogs, about 15 minutes), then the kernel build on its own, then what needs the reboot. More options: `--answers FILE` (answers chosen beforehand), `--list` (state as a table), `--remove STEP`, `--stop` (stop after the current step); only one run at a time, and the Mac does not fall asleep meanwhile.

| Step | Content | Then |
|---|---|---|
| `base` | boot parameters, GRUB menu visible for 3 s, Wi-Fi/USB/sleep fixes, camera, video decoding in Brave/Chrome, both speaker outputs, Bluetooth after a failed start, lid guard (a closed MacBook that stays awake or gets hot goes to sleep, then powers off), a kernel panic restarts the Mac instead of freezing it, ISO keyboard, NMI watchdog off (saves battery), sleep guard, kernel update watcher | – |
| `touchpad` | trackpad library, three-finger drag | log out |
| `panel` | top-bar menu; F3/F4 as Mission Control and Launchpad; notifications no longer turn on the locked screen; a warning when a disk is pulled out without ejecting, like macOS; the Apple menu at the left end of the menu bar; keyboard light off after 10 s without input (adjustable); larger icons and text in the menu bar, its status icons closer together (size, spacing, font and colors adjustable) | log out |
| `keys` ° | Mac keyboard via keyd (⌘⌫ deletes, in Files to the Trash), GNOME shortcuts | – |
| `theme` ° | MacTahoe theme, icons, cursors, sounds, blue accent; slim title bars, Quick Settings like the macOS Control Center, window buttons on the left, a Dock like macOS (Dhruva instead of Ubuntu Dock: icons close together, glass, Launchpad, Downloads and Trash, red badges, Magic Lamp), app menus in the menu bar (Global Menu), notification banners top right, four-finger trackpad gestures (spread: desktop, pinch: apps, tap: notifications), frosted dark menu bar, menus and Quick Settings, sharp desktop picture on the lock screen (Blur my Shell), memory cards and USB disks on the desktop; follows light/dark style. Each change can be switched off in the menu's settings (Changes); setup keeps it off and never overwrites a setting you changed | – |
| `login` ° | boot logo with progress bar (Plymouth; the logo is your shell theme's own, the one the Apple menu shows, or `--logo FILE.png`), login screen with your desktop picture, avatar and password field like the lock screen (GDM); user selection in the same layout, password field first on the lock screen | reboot |
| `spotlight` ° | Spotlight Search (⌘Space, F4) | log out |
| `mail` ° | Thunderbird like Apple's Mail (macOS 26 look, also the compose window, contacts, calendar, every dialog, popup and settings page, and the dock icon): grey sidebar, plain message list with blue unread dots, toolbar in capsules, traffic-light window buttons, Mail-like toolbar icons, quick actions on hover, ⌫ deletes in the message list, pinch zooms the message (zoom level shown, a click resets it), conversations, contact pictures and two-line previews (small kit add-on, turned on once in Thunderbird), light and dark, temporary files out of Downloads; close Thunderbird first | – |
| `mbpfan` | fan control; the SMC controls the fans itself during sleep and whenever the fan daemon is not running | – |
| `prochot` | SMC CPU-brake watcher; a notification when the brake also slows the graphics | – |
| `igpu` ° | boot on the Intel GPU; GPU clock floor for smooth scrolling | reboot |
| `kernel` | patched Ubuntu kernel (`…-mbp`); a driver stuck in sleep or wake-up for 60 s ends in a restart, not a hang | reboot |
| `dgpu-off` ° | Radeon off at boot | – |
| `lookfeel` ° | saved look & feel profile (skipped until `tools/lookfeel/profile/` exists) | log out |
| `check` | system check | – |

° optional

## MacBook Air 2013: the look, camera and trackpad

On a MacBook Air 11" or 13" (Mid 2013 or Early 2014: MacBookAir6,1 or 6,2) with Ubuntu 26.04 or 26.10, `./setup.sh` and `./setup.sh --gui` take a path of their own:

| Step | Content | Then |
|---|---|---|
| `camera` | FaceTime HD camera: the `facetimehd` driver (DKMS) and its firmware (`upgrade/facetimehd.sh`) | – |
| `video` | H.264 video decoding on the Intel GPU in Brave and Chrome: the patched `i965` driver (`upgrade/i965.sh`), as in the MacBook Pro's `base`. The Air's graphics decodes H.264 but neither VP9 nor AV1, so a site that sends those (YouTube, unless an extension asks for H.264) still uses the CPU | log out |
| `charge` | Battery charge limit on Ubuntu's own kernel: the kernel modules `sbs` and `applesmc` with the kit's charge-limit patch, built through DKMS (`upgrade/charge-limit.sh`; Linux 7.0, so Ubuntu 26.04). GNOME Settings › Power then has Battery Charging; Preserve Battery Health stops charging at 80 %. The Mac's SMC keeps the limit, also under macOS. On another kernel series the step is not offered and the limit stays as it was | – |
| `wake` | MacBookAir6,2 only (the 11" has no card reader): the SD card reader is off while the Mac sleeps (`upgrade/sdcard-sleep.sh`, a systemd sleep hook). Without it the reader is gone after the first wake-up, and a later one can keep the screen dark for 30 s. A card in the reader is pulled before sleep and comes back after it | – |
| `touchpad` | as on the MacBook Pro; tuned for the 11,5's trackpad and not yet tested on the Air; the pointer curve needs GNOME 51 | log out |
| `desktop` | mbp115 Desktop, as on [other computers](#other-computers-only-the-look): Apple menu, windows reopen at login, warning for disks pulled out, menu bar size, F3/F4, no banners on the lock screen | log out |
| `keys`, `theme`, `login`, `spotlight`, `mail` | as in the table above; `keys` for the Air's own keyboard and the Apple keyboards attached | as above |

Not on this path: `base` (its camera and video decoding are the first two steps above), `kernel` (its charge limit is the step `charge`), `mbpfan`, `prochot`, `igpu`, `dgpu-off`, `lookfeel` and `check`. Their sleep hooks write to the 11,5's embedded controller and USB ports, the kernel patches and the graphics steps are for its Radeon, `prochot`'s power limits are for its 47 W CPU, and `mbp115-check` tests the 11,5. Wi-Fi (Broadcom BCM4360) works with Ubuntu's `broadcom-sta-dkms`. Tested on a MacBookAir6,2 with Ubuntu 26.04 (GNOME 50).

## Other computers: only the look

`desktop.sh` sets up only the parts of the kit that leave the hardware alone, for a PC or another laptop with GNOME 50 or 51 (Ubuntu 26.04 or 26.10); on such a computer `setup.sh` hands over to it. On a MacBook Air 2013 it does the same steps without the camera and the trackpad; `setup.sh` has those too:

```bash
git clone https://github.com/AlexG-78/mbp115-linux.git && cd mbp115-linux
./desktop.sh --dry-run   # what it would do; changes nothing
./desktop.sh
```

| Step | Content |
|---|---|
| `theme` | as in the table above; the four-finger gestures only when a touchpad is attached |
| `desktop` | **mbp115 Desktop**, the parts of MacBook Pro Control that need no MacBook, without its menu: the Apple menu at the left end of the menu bar; log out, restart and power off can reopen your windows at the next login; a warning when a disk is pulled out without ejecting; larger icons and text in the menu bar, its status icons closer together, and size, spacing, font and colors of the bar adjustable (one click sets macOS's sizes); F3/F4 of an Apple keyboard as Mission Control and Launchpad; no banners on the lock screen. Its settings window (Extensions app, or `gnome-extensions prefs mbp115-desktop@alexg-78`) has the pages General, Menu Bar and Changes |
| `keys` | Mac keyboard via keyd for the Apple keyboards attached (USB or Bluetooth; another one later: `--again keys`); skipped without one |
| `mail` | Thunderbird like Apple's Mail |
| `spotlight` | as in the table above, on GNOME 50 and 51 |
| `login` | as in the table above, on GNOME 50 and 51; shows after a restart. Should the login screen ever not come up: Ctrl+Alt+F3, log in, `bash tools/login/install.sh remove` in the kit folder |

The menu MacBook Pro Control and the hardware steps are not part of it. Where a step points to the menu's settings (page Changes), use mbp115 Desktop's settings; in a terminal, `./desktop.sh --changes` lists the single changes and `mbp115-ui apply ID` / `mbp115-ui revert ID` switches one. Each step asks first; options: `--status`, `--dry-run`, `--only a,b`, `--again a,b`, `--remove STEP`. Log: `~/.local/state/mbp115/desktop.log`.

## Commands

| Command | Purpose |
|---|---|
| `./setup.sh --gui` | MacBook Pro Setup: set up, update, change, remove (also in the app grid) |
| `mbp115-check` | system check; `--sleep` / `--hibernate` test sleep and wake-up |
| `sudo mbp115-gpu status\|on\|off` | Radeon power |
| `sudo mbp115-gpu igpu\|dgpu` | boot GPU (next reboot) |
| `mbp115-touchpad` | trackpad settings |
| `mbp115-ui list\|apply\|revert ID` | the kit's desktop changes, one by one |
| `mbp115-kernel status\|changes\|build` | kernel updates; `changes` shows what a new Ubuntu kernel brings and which kit patches it still needs |
| `bash tools/login/install.sh preview` | show the boot logo for a few seconds |
| `bash tools/login/install.sh --wallpaper FILE` | another picture for the login screen (JPEG, PNG or WebP); it stays through updates |
| `sudo mbp115-prochot status` | SMC CPU-brake state |
| `bash tools/mbp115-cleanup.sh` | list (`--apply`: delete) old kernel build trees, older builds and headers of removed kernels |

## Uninstall

```bash
./setup.sh --remove STEP                         # touchpad, panel, keys, theme, login, spotlight, mail, dgpu-off, mbpfan, prochot
./setup.sh --remove kernel                       # patched kernel (boot the -generic kernel first)
./setup.sh --remove base                         # Wi-Fi/USB/sleep fixes, camera, sleep guard, GRUB pin, kernel watcher, mbp115-check (last)
sudo bash upgrade/grub-params.sh remove          # kernel parameters and the GRUB menu; a stock kernel on the Radeon can black out the screen without them
sudo bash tools/igpu/install.sh remove           # GPU tools (back to the Radeon first: Settings › Graphics)
rm -f ~/.local/share/applications/io.github.alexg78.mbp115.Setup.desktop ~/.local/share/icons/hicolor/scalable/apps/io.github.alexg78.mbp115.Setup.svg   # the app's launcher
```

## Troubleshooting

| Problem | Fix |
|---|---|
| Black screen after switching to Intel | GRUB → `e` → append `mbp115.gpu=dgpu` to the `linux` line → F10 |
| GRUB is black too | NVRAM reset: Cmd+Option+P+R at power-on, then Option → "EFI Boot" |
| Login hangs after the trackpad step | Ctrl+Alt+F3, `touch ~/.config/mbp115/input.disable`, Ctrl+Alt+F1 |
| Patched kernel misbehaves | GRUB → Advanced options → `-generic` kernel |
| Starts on the Radeon after using macOS | macOS resets the startup GPU: "Start on Intel" in the menu's notification or `./setup.sh --only igpu`, then restart |
| Battery drains fast at idle | `top`: gnome-shell above a few % means an extension keeps redrawing (seen: Weather O'Clock without a location) |
| Other | issue with the report of `mbp115-check` (check it for private data first) |

## Credits and licenses

| Project | Used for | License |
|---|---|---|
| [mkucharek/mbp-2015-linux](https://github.com/mkucharek/mbp-2015-linux) | basis of the kernel build script, the sleep guard and the Bluetooth check at boot | MIT |
| Kernel patches | 0001 Maciej Kucharek, 0002 Alex Deucher (AMD), 0003 Chris Paulson-Ellis, 0004 and 0006 this repo, 0005 based on [c---/applesmc-next](https://github.com/c---/applesmc-next) (Chris Osgood) | GPL-2.0 |
| [patjak/facetimehd](https://github.com/patjak/facetimehd), [facetimehd-firmware](https://github.com/patjak/facetimehd-firmware) | camera driver, patched so Chromium-based apps find the camera; firmware extracted from Apple's driver download at install time | GPL-2.0 |
| [intel/intel-vaapi-driver](https://github.com/intel/intel-vaapi-driver) | Intel video driver (i965), patched so Chromium-based browsers decode video on the GPU | MIT |
| [linux-on-mac/mbpfan](https://github.com/linux-on-mac/mbpfan) | fan daemon, patched for Linux ≥ 7.3 | GPL-3.0 |
| [rawneo/3-finger-drag](https://github.com/rawneo/3-finger-drag) | idea for the three-finger drag | MIT |
| [0xbb/gpu-switch](https://github.com/0xbb/gpu-switch) | firmware GPU switch | MIT |
| [rvaiya/keyd](https://github.com/rvaiya/keyd) (Ubuntu `keyd`) | key remapper for the Mac keyboard; config idea from its macOS example | MIT |
| [itsnin/spotlight](https://github.com/itsnin/spotlight) | basis of Spotlight Search (modified, in spotlight-search) | GPL-3.0-or-later |
| [vinceliuice/MacTahoe-gtk-theme](https://github.com/vinceliuice/MacTahoe-gtk-theme) | GTK and shell theme (downloaded) | MIT |
| [vinceliuice/MacTahoe-icon-theme](https://github.com/vinceliuice/MacTahoe-icon-theme) | icons and cursors (downloaded) | GPL-3.0 |
| [ful1e5/apple_cursor](https://github.com/ful1e5/apple_cursor) | classic macOS pointers (downloaded when first chosen) | GPL-3.0 |
| [elementary/sound-theme](https://github.com/elementary/sound-theme) | system sounds (downloaded) | Unlicense, some sounds CC-BY |
| [rsms/inter](https://github.com/rsms/inter) (`fonts-inter`) | optional font | OFL-1.1 |
| [Plymouth](https://gitlab.freedesktop.org/plymouth/plymouth) `two-step`, Ubuntu `plymouth-theme-spinner` | boot splash; the kit ships only the theme file and its own neutral logo, dialog images are copied at install time | GPL-2.0-or-later |
| [Yaru](https://github.com/ubuntu/yaru) GDM theme | login screen, rebuilt locally with a small kit stylesheet | CC-BY-SA-4.0 / GPL-3.0 |
| [Move Clock](https://github.com/kuvaus/moveclock), [Compiz alike magic lamp](https://github.com/hermes83/compiz-alike-magic-lamp-effect), [Blur my Shell](https://github.com/aunetx/blur-my-shell), [User Themes](https://gitlab.gnome.org/GNOME/gnome-shell-extensions), [Dhruva](https://github.com/narkagni/dhruva), [Global Menu](https://github.com/Unmade760/orbit-global-menu), [Notification Configurator](https://github.com/ExposedCat/gnome-notification-configurator), [Touchpad Gesture Customization](https://github.com/HieuTNg/touchpad-gesture-customization) | GNOME extensions from extensions.gnome.org | GPL-3.0 (User Themes: GPL-2.0-or-later) |

**Own repositories:** Spotlight Search ([AlexG-78/spotlight-search](https://github.com/AlexG-78/spotlight-search)) and the trackpad
parts ([AlexG-78/maclike-trackpad](https://github.com/AlexG-78/maclike-trackpad)) are separate repositories. The `spotlight` and
`touchpad` steps clone them at pinned commits into `tools/spotlight/` and `tools/input/`, so these steps need network access.

**License:** MIT ([LICENSE](LICENSE)). Exceptions: `patches/` and the facetimehd patch GPL-2.0, the mbpfan patch GPL-3.0.

**Screenshots** (`docs/screenshots/`): CC BY-SA 4.0. They show the Ubuntu wallpaper "Luce e Ombra" by jacop02169
(CC BY-SA 4.0) and MacTahoe icons (GPL-3.0); an Apple logo on one icon was painted out.

**Trademarks:** Apple, Mac, MacBook, macOS, Finder, Spotlight, Launchpad and Mission Control are trademarks of Apple Inc.,
used here only to name the hardware and the behavior imitated. Not affiliated with or endorsed by Apple. No Apple
software, logos, fonts, wallpapers or sounds are included.

**Changes:** [CHANGELOG.md](CHANGELOG.md).

**Maintainer:** `git config core.hooksPath .githooks` once per clone turns on the identity guard in `.githooks/`:
commits and pushes only as AlexG-78 with GitHub's noreply address, no other e-mail address and no claude.ai session link in commit messages.

Tested on a MacBookPro11,5 (i7-4870HQ, 16 GB, firmware 476.0.0.0.0), Ubuntu 26.10, GNOME 51, kernel 7.3.0-10-mbp.
