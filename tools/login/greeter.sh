#!/bin/bash
# Login and lock screen: installs extension/ and lets GDM's shell load it. GDM's own mode allows no extensions, so
# the login screen starts in the kit's mode (mbp115-gdm.json, parent: gdm). Both live in /usr/share/gnome-shell: the
# greeter's XDG_DATA_DIRS has no /usr/local. Called by install.sh, with sudo for everything but *-ok.
#   greeter.sh ext | remove-ext | ext-ok | mode | remove-mode | mode-ok      MBP115_ROOT prefixes every path (tests)
set -uo pipefail
KIT=$(cd "$(dirname "$0")" && pwd)
R=${MBP115_ROOT:-}
SHELL_DIR=$R/usr/share/gnome-shell
EXT=$SHELL_DIR/extensions/mbp115-login@alexg-78
MODE=$SHELL_DIR/modes/mbp115-gdm.json
DROPIN=gnome-session@gnome-login.target.d/gnome-login.session.conf
VENDOR=$R/usr/lib/systemd/user/$DROPIN
OVERRIDE=$R/etc/systemd/user/$DROPIN   # the same name replaces the vendor's file: a drop-in cannot remove a Requires=
FROM=org.gnome.Shell@gdm.service TO=org.gnome.Shell@mbp115-gdm.service

# from the vendor's file, so a GNOME update that changes it shows up as "not installed"
override() { grep -q "$FROM" "$VENDOR" 2>/dev/null && sed "s/$FROM/$TO/" "$VENDOR"; }

case ${1:-} in
    ext) rm -rf "$EXT" && install -Dm644 -t "$EXT" "$KIT"/extension/* ;;
    remove-ext) rm -rf "$EXT" ;;
    ext-ok) diff -rq "$KIT/extension" "$EXT" >/dev/null 2>&1 ;;
    mode)   # the mode first: GNOME Shell falls back to a user session for a mode it cannot find
        text=$(override) || { echo "$VENDOR does not start $FROM: login screen left as it is"; exit 1; }
        install -Dm644 "$KIT/mbp115-gdm.json" "$MODE" && mkdir -p "${OVERRIDE%/*}" && printf '%s\n' "$text" > "$OVERRIDE" ;;
    remove-mode)   # the other way round, for the same reason
        rm -f "$OVERRIDE"; rmdir "${OVERRIDE%/*}" 2>/dev/null; rm -f "$MODE"; true ;;
    mode-ok) cmp -s "$KIT/mbp115-gdm.json" "$MODE" && text=$(override) && [ "$text" = "$(cat "$OVERRIDE" 2>/dev/null)" ] ;;
    *) sed -n '2,5s/^# \?//p' "$0"; exit 2 ;;
esac
