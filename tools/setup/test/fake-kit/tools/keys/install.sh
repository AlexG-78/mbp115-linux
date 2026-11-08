#!/bin/bash
# Fake keys step: only "plan keyd|gnome" (op<TAB>keys  text, drops without keys).
[ "${1:-}" = plan ] || { echo "fake keys: only plan"; exit 2; }
add() { printf 'add\t%s\n' "$1"; }
drop() { printf 'drop\t%s\n' "$1"; }
add '⇧⌘3  screenshot of the whole screen'
add '⇧⌘4  screenshot of an area'
add '⇧⌘5  screenshot tool (screen recording too)'
add '⌘Space  Spotlight Search'
add '⌃⌘F  full screen on/off'
add '⌃⌘Q  lock the screen'
add '⌃←  workspace to the left'
add '⌃→  workspace to the right'
add '⌃↑  Mission Control'
[ "${2:-}" = keyd ] && printf 'set\t%s\n' '⌘V  paste in the terminal (Ptyxis)'
drop '(Ubuntu Dock: frees ⇧⌘3)'
drop '(Ubuntu Dock: frees ⇧⌘4)'
drop '(Ubuntu Dock: frees ⇧⌘5)'
[ "${2:-}" = keyd ] && drop '(frees ⌘Space from switching the keyboard layout)'
drop '(Ubuntu tiling: frees ⌃←)'
drop '(frees ⌃↑ from maximize)'
