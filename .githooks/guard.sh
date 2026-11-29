# shellcheck shell=sh
# Identity guard, sourced by the hooks in this folder. Turn the hooks on once per clone:
#     git config core.hooksPath .githooks
# Allowed: author and committer AlexG-78 with GitHub's noreply address, and GitHub itself as the
# committer of merges and edits made on github.com. E-mail addresses in commit messages: noreply only.
# No claude.ai session links in commit messages (they were taken out of the whole history once).

GUARD_NAME=AlexG-78
GUARD_EMAIL=AlexG-78@users.noreply.github.com

lower() { printf %s "$1" | tr '[:upper:]' '[:lower:]'; }

# guard_ident ROLE "Name <email>" [WHERE]  -> 0 = allowed; ROLE is author or committer
guard_ident() {
    name=${2%% <*}
    email=${2#*<}; email=${email%%>*}
    want=$(lower "$GUARD_EMAIL")
    case $(lower "$email") in
        "$want" | [0-9]*"+$want") [ "$name" = "$GUARD_NAME" ] && return 0 ;;
        noreply@github.com) [ "$1" = committer ] && [ "$name" = GitHub ] && return 0 ;;
    esac
    printf 'identity guard: %s%s is "%s <%s>", not "%s <%s>"\n' \
        "${3:+$3: }" "$1" "$name" "$email" "$GUARD_NAME" "$GUARD_EMAIL" >&2
    return 1
}

# guard_message [WHERE] < message  -> 0 = the message names no e-mail address but noreply ones
# and has no claude.ai session link
guard_message() {
    msg=$(grep -v '^#')
    found=$(printf '%s\n' "$msg" | grep -oiE '[[:alnum:]._%+-]+@[[:alnum:].-]+\.[[:alpha:]]{2,}' |
        grep -viE '@users\.noreply\.github\.com$|^noreply@(github|anthropic)\.com$' | sort -u | tr '\n' ' ')
    link=$(printf '%s\n' "$msg" | grep -oiE '^claude-session:.*|claude\.ai/(code/session_|chat/)[^[:space:]]*' | head -1)
    [ -z "$found$link" ] && return 0
    [ -z "$found" ] || printf 'identity guard: %smessage names %s\n' "${1:+$1: }" "$found" >&2
    [ -z "$link" ] || printf 'identity guard: %smessage has a session link: %s\n' "${1:+$1: }" "$link" >&2
    return 1
}

guard_help() {
    cat >&2 <<HELP

  Set the identity for this clone:
      git config user.name $GUARD_NAME && git config user.email $GUARD_EMAIL
  Then fix the last commit:   git commit --amend --no-edit --reset-author
  or every commit not pushed: git rebase -r --exec 'git commit --amend --no-edit --reset-author' @{upstream}
  A session link or foreign address in a message: git commit --amend, then delete that line
HELP
}
