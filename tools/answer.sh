# tools/answer.sh - sourced by the step installers. setup.sh --answers FILE exports MBP115_ANSWERS=FILE: the user
# chose this step and its options in MacBook Pro Setup (or in the file) already, so the installer lists what it does
# but does not ask "Apply?" again. Without the file everything stays as before: ask on a terminal, else exit 3.
answered() { [ -n "${MBP115_ANSWERS:-}" ] && [ -r "$MBP115_ANSWERS" ]; }
answer() {   # answer KEY -> the value from the file ('' when unset); setup.sh checked the values already
    answered || return 0
    sed -n "s/^[[:space:]]*${1//./\\.}[[:space:]]*=[[:space:]]*//p" "$MBP115_ANSWERS" | sed 's/[[:space:]]*#.*//; s/[[:space:]]*$//' | tail -1
}
