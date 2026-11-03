# Changelog

## Unreleased

| Change | Why |
|---|---|
| Top-bar menu: simple by default (status, Radeon, sensors and fans, automatic brightness, Settings…); kernel details, Radeon settings, trackpad, clicks and gestures, keyboard and diagnostics only with "Show advanced items" in the settings | everyday use needs a calm menu; configuration and logs are rarely needed |
| Menu with one fixed width; status texts on the right are short | turning on automatic brightness made the menu wider |
| One "Automatic brightness" switch for screen and keyboard; the settings still set them one by one | it is used daily and was hidden in a submenu |
| Hints only when something needs attention (SMC brake active, watcher off); no fixed explanations under the switches | less text to read |
| Headless test `tools/panel/test/run.sh`: opens the menu in both modes and checks its width | the width bug must not come back |
| SD card reader and external displays tested | confirmed on the reference machine |
| `mbp115-check` explains a failed logrotate and the base step sets the duplicate `logrotate.d/cloud-init` aside | the release upgrade leaves the obsolete file next to `cloud-init-base`, and logrotate fails on the duplicate |

## 1.0.0 – 2026-11-03 (initial release)

Compared with a stock Ubuntu 26.10 on a MacBookPro11,5. Each line: what the kit changes, and why.

### Kernel

| Change | Why |
|---|---|
| Builds the exact running Ubuntu kernel plus the kit's patches as `…-mbp`, skipping patches already upstream | Ubuntu ships none of these fixes for this model |
| 0001 amdgpu: reset the SI ASIC when VRAM sits at address 0 | the firmware leaves the Radeon's VRAM at MC address 0 after `apple_set_os` (Linux ≥ 6.11), so resume from sleep and hibernate hung |
| 0002 Mac framebuffer workaround for all ASICs | corrupted cursor; already in 7.3 final, skipped there |
| 0003 x86/mtrr: expedite cache init on resume | waking from sleep took 15–23 s, now about 5 s |
| 0004 vga_switcheroo: wait for the GPU after power-up | the driver was called about 20 ms before the PCIe link was up, so the Radeon could not be switched on again |
| `CONFIG_INTEL_IOMMU_DEFAULT_ON` off, `intel_iommu=off` | black screen with Ubuntu kernels |
| Kernel update watcher: notifies, builds only on request | a kernel is never built, installed or rebooted without a yes |
| Kernel source downloaded over https | it came over plain http |

### Graphics and power

| Change | Why |
|---|---|
| Desktop on the Intel GPU via the firmware variable `gpu-power-prefs` | the firmware only sets up the GPU it boots on; Intel runs cooler and longer on battery |
| udev tag `mutter-device-preferred-primary` | GNOME rendered on the Radeon and copied every frame to Intel |
| Radeon off at boot, on demand with `mbp115-gpu` | power and heat |
| Sleep hook switches a powered-off Radeon on before suspend and off after it | the PCI core saved `0xFFFF` as the state of its unpowered HDMI audio function, and the Radeon was broken after sleep |
| Kernel parameter `mbp115.gpu=dgpu` switches back to the Radeon | way out of a black screen after switching to Intel |
| Intel GPU clock floor 650 MHz; the check warns about slow CPU governors | scrolling was choppy because the clock ramped up too late (measured: 23 % → 63 % of samples above idle clock) |
| SMC brake watcher `mbp115-prochot` | after resume the SMC kept PROCHOT asserted and pinned the CPU to 800 MHz |
| mbpfan patched for the hwmon interface | Linux 7.3 moved applesmc there and stock mbpfan found no fans |
| Wi-Fi power save off, module reload around sleep | the BCM43602 was dead after resume |
| USB (XHC1) wake source off | spontaneous wake-ups |
| Sleep guard: s2idle on kernels without fix 0001 | deep sleep hangs on unpatched kernels |

### Devices

| Change | Why |
|---|---|
| FaceTime HD camera: facetimehd (DKMS) and firmware, pinned to tested commits | Ubuntu has no driver for it |
| `hid_apple iso_layout=1` on keyboards with HID country code 13 | ^/° and </> were swapped on ISO keyboards; the automatic mode misses this keyboard |

### Keyboard

| Change | Why |
|---|---|
| Mac keyboard via keyd: ⌘ for app shortcuts, ⌘C/⌘V/⌘X also in terminals, ⌃ a real Control, ⌥ word navigation, ⌘←/→ line start and end | keyboard options can make a key either Ctrl or Super, so ⌘C and ⌃C could not both work |
| GNOME shortcuts ⇧⌘3/4/5, ⌘Space, ⌃⌘Q, ⌃⌘F, ⌃←/→/↑; clashing Ubuntu Dock and tiling bindings freed | the same shortcuts as on macOS |
| tiling-assistant restarted after its keys are freed | otherwise it puts Super+arrows back at the next screen lock |
| Ptyxis: Shift+Insert pastes the clipboard | the terminal widget pastes the selection there, not the clipboard |
| libinput rule for keyd's virtual keyboard | the trackpad pauses while typing only for internal keyboards |

### Trackpad ([maclike-trackpad](https://github.com/AlexG-78/maclike-trackpad))

| Change | Why |
|---|---|
| Three-finger drag | libinput supports it, GNOME never turns it on |
| One global scroll factor (default 0.3) and macOS-like scroll acceleration | scrolling felt too sensitive; the same behavior in every app |
| Correct scroll speed with GNOME's custom pointer curve | with a custom curve, scrolling was about 9× too fast |
| macOS pointer curve | pointer speed like on a Mac |

### Desktop

| Change | Why |
|---|---|
| MacTahoe theme, icons and cursors, elementary sounds, optional Inter, Magic Lamp and Blur my Shell, all at pinned versions | the closest current macOS look under free licenses |
| Colour folder icons in lists | MacTahoe draws small folders as grey outlines |
| Quick Settings and dialogs keep the MacTahoe look, blue accent | Blur my Shell restyled them in the accent colour |
| Boot logo with progress bar (Plymouth) and login screen with the desktop picture (GDM), switched with update-alternatives | Apple's logo can't be shipped; Yaru is never overwritten, so `remove` falls back cleanly |
| Spotlight Search ([spotlight-search](https://github.com/AlexG-78/spotlight-search)) on ⌘Space, its app view on F4 | search like on macOS |

### Top-bar menu and tools

| Change | Why |
|---|---|
| Top-bar menu **MacBook Pro Control**: kernel, Radeon, sensors, fans, trackpad, automatic brightness, Fn keys, diagnostics; German translation | everything without a terminal |
| Fixed root actions through polkit | the menu needs no password for them, and nothing else |
| `mbp115-check` system check; setup runs it without the log analysis | one report for problems; the install output shows only what setup changed |
| Upgrade helpers 24.04 → 26.04 → 26.10, apt sources repair | the supported path to Ubuntu 26.10 |

### Setup

| Change | Why |
|---|---|
| `setup.sh` runs every step only after a yes, continues after reboots and log-outs, notices updates | every change to the system is confirmed |
| Installers list their changes first, Enter confirms, a backup is kept, `remove` restores it | changes can be undone |
| Spotlight and trackpad live in their own repositories; setup clones them at pinned commits | both also work without the kit |
