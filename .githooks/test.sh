#!/bin/bash
# Sandbox test for the hooks in this folder: a scratch repo and a bare remote, nothing else is touched.
#   bash .githooks/test.sh
set -u
hooks=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
git init -q --bare "$T/remote.git"
git init -q -b main "$T/repo" && cd "$T/repo" || exit 1
git config user.name AlexG-78; git config user.email AlexG-78@users.noreply.github.com
git config core.hooksPath "$hooks"; git remote add origin "$T/remote.git"
fails=0 n=0
check() {   # name, expected (ok|refused), command...
    local name=$1 want=$2; shift 2
    n=$((n + 1))
    if "$@" >/dev/null 2>&1; then got=ok; else got=refused; fi
    [ "$got" = "$want" ] && echo "ok   $name" || { echo "FAIL $name: $got"; fails=$((fails + 1)); }
}
c() { echo "$RANDOM" >> f; git add f; git commit -q "$@"; }
check "plain message"                     ok      c -m "area: change"
check "Co-Authored-By noreply@anthropic"  ok      c -m "area: change" -m "Co-Authored-By: Claude <noreply@anthropic.com>"
check "link only in a comment line"       ok      c --cleanup=strip -m "area: change" -m "# https://claude.ai/code/session_01abc"
check "Claude-Session trailer"            refused c -m "area: change" -m "Claude-Session: https://claude.ai/code/session_01abc"
check "session link in the body"          refused c -m "area: change" -m "see https://claude.ai/code/session_01abc"
check "claude.ai chat link"               refused c -m "area: change" -m "https://claude.ai/chat/0b5e-11aa"
check "foreign e-mail address"            refused c -m "area: change" -m "Co-authored-by: X <x@example.com>"
check "--author not AlexG-78"             refused c -m "area: change" --author "X <x@example.com>"
check "clean push"                        ok      git push -q origin main
c -q --no-verify -m "area: change" -m "Claude-Session: https://claude.ai/code/session_01abc"
check "push of a link made with --no-verify" refused git push -q origin main
git commit -q --amend -m "area: change" --no-verify
check "push after the amend"              ok      git push -q origin main
echo "$n checks, $fails failed"; exit $fails
