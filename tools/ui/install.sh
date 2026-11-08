#!/bin/bash
# mbp115-ui (the kit's desktop changes, one by one) and its CSS blocks, for the current user.
# The panel and theme steps call this; the settings window's page Changes runs ~/.local/bin/mbp115-ui.
#   bash tools/ui/install.sh [install|remove|status]
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
BIN=$HOME/.local/bin/mbp115-ui CUR=$HOME/.local/bin/mbp115-cursor SHARE=$HOME/.local/share/mbp115/ui
[ "$(id -u)" -ne 0 ] || { echo "Run without sudo (the desktop changes are per user)"; exit 1; }
case ${1:-install} in
  # kit: where the admin changes' steps are (the settings window runs them in a terminal)
  install) install -Dm755 "$here/mbp115-ui" "$BIN" && install -Dm755 "$here/mbp115-cursor" "$CUR" \
               && install -Dm644 -t "$SHARE" "$here"/*.css && (cd "$here/../.." && pwd) > "$SHARE/kit" ;;
  # the steps undo their own changes first (mbp115-ui undo); this only removes the tools
  remove) rm -f "$BIN" "$CUR"; rm -rf "$SHARE" ;;
  status) cmp -s "$here/mbp115-ui" "$BIN" && cmp -s "$here/mbp115-cursor" "$CUR" \
              && [ "$(cat "$SHARE/kit" 2>/dev/null)" = "$(cd "$here/../.." && pwd)" ] || exit 1
          for f in "$here"/*.css; do cmp -s "$f" "$SHARE/${f##*/}" || exit 1; done ;;
  *) echo "Usage: $0 [install|remove|status]"; exit 2 ;;
esac
