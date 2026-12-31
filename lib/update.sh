# shellcheck shell=bash
# Self-update from the git repository this copy was cloned from.

AUTO_UPDATE=1   # AUTO_UPDATE=0 in the config file turns this off

# Never stop to ask for a password, and never hang on a bad network.
_git() {
    GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND='ssh -oBatchMode=yes -oConnectTimeout=5' \
        timeout 15 git -C "$LH_ROOT" "$@" </dev/null
}

# Returns 0 only if new code was brought in, so the caller can restart.
# Anything unusual (offline, local edits, diverged history) leaves it alone.
self_update() {
    ((AUTO_UPDATE)) || return 1
    [[ -d $LH_ROOT/.git ]] && have git || return 1
    # Running git as root in someone else's folder is unsafe, so don't.
    [[ $(stat -c %u "$LH_ROOT") == "$EUID" ]] || return 1
    _git rev-parse --abbrev-ref '@{upstream}' >/dev/null 2>&1 || return 1
    if ! _git fetch --quiet 2>/dev/null; then
        echo "Could not check for updates; continuing with this version." >&2
        return 1
    fi
    local behind ahead
    behind=$(_git rev-list --count 'HEAD..@{upstream}') || return 1
    ((behind > 0)) || return 1
    ahead=$(_git rev-list --count '@{upstream}..HEAD') || return 1
    if ((ahead > 0)) || [[ -n $(_git status --porcelain --untracked-files=no) ]]; then
        LH_UPDATE_MSG="An update is available, but this copy has local changes, so it was left alone."
    else
        local from to
        from=$(_git rev-parse --short HEAD)
        if _git merge --ff-only --quiet '@{upstream}' 2>/dev/null; then
            to=$(_git rev-parse --short HEAD)
            LH_UPDATE_MSG="Updated linux-helpers ($from -> $to):"$'\n'"$(_git log --format='  - %s' "$from..$to")"
            export LH_UPDATE_MSG
            echo "$LH_UPDATE_MSG"
            # Keep the list of changes where the Logs button can find it.
            if declare -F _log_create >/dev/null; then
                # shellcheck disable=SC2034  # an empty LH_LOG makes _log_create start a new file
                ( LH_LOG=""; _log_create && log_only "$LH_UPDATE_MSG" ) || true
            fi
            return 0
        fi
        LH_UPDATE_MSG="An update is available but could not be applied; try: git pull"
    fi
    export LH_UPDATE_MSG
    echo "$LH_UPDATE_MSG" >&2
    return 1
}
