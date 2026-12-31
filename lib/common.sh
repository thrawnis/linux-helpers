# shellcheck shell=bash
# shellcheck disable=SC2034  # variables are used by the task files
# Distro detection, privilege handling, prompts, file and settings helpers.

LH_DRY=${LH_DRY:-0}
LH_GUI=${LH_GUI:-0}
# Prefix for system paths so tests can use a scratch directory.
LH_SYSROOT=${LH_SYSROOT:-}

# Defaults; override in ~/.config/linux-helpers/config
CLOCK_FORMAT='%a %Y-%m-%d %l:%M %p'
CLOCK_TOOLTIP_FORMAT='%A, %Y-%m-%d %l:%M %p'
LOCK_TIME_FORMAT='%l:%M %p'
LOCK_DATE_FORMAT='%A, %d %b %Y'
THUMBNAIL_LIMIT_BYTES=1073741824
THUMBNAIL_THREADS=4

declare -a TASK_IDS=()
declare -A TASK_CAT=() TASK_TITLE=() TASK_REQ=() TASK_BULK=() TASK_TOOL=() TASK_ROOT=()

# task ID "Category" "Title" [requirement] [bulk: 1|0]
# bulk=0 keeps a task out of "select all" (risky).
task() {
    TASK_IDS+=("$1")
    TASK_CAT[$1]=$2
    TASK_TITLE[$1]=$3
    TASK_REQ[$1]=${4:-}
    TASK_BULK[$1]=${5:-1}
    TASK_TOOL[$1]=0
    TASK_ROOT[$1]=1
}

# tool ID "Title" [requirement] [needs root: 1|0]
# A one-off action with its own button: never ticked, saved or bulk-selected.
tool() {
    task "$1" Tools "$2" "${3:-}" 0
    TASK_TOOL[$1]=1
    TASK_ROOT[$1]=${4:-1}
}

# Checklist IDs as shown on screen: sections in the order they were registered,
# titles alphabetical inside each. Run order stays the registration order,
# because some steps depend on earlier ones.
display_order() {
    local id cat i=0
    local -A rank=()
    for id in "${TASK_IDS[@]}"; do
        ((TASK_TOOL[$id])) && continue
        cat=${TASK_CAT[$id]}
        [[ -n ${rank[$cat]:-} ]] || rank[$cat]=$((++i))
        printf '%02d\t%s\t%s\n' "${rank[$cat]}" "${TASK_TITLE[$id]}" "$id"
    done | LC_ALL=C sort -t $'\t' -k1,1 -k2,2f | cut -f3
}

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
info() { printf '  %s\n' "$*"; }
warn() { printf '  ! %s\n' "$*"; }
# A task calls "skip reason" when there is nothing sensible to do.
skip() {
    warn "Skipped: $*"
    [[ -z ${LH_STATE:-} ]] || printf '%s' "$*" >"$LH_STATE/skip"
    exit 3
}
# Part of a task did not work: carry on, but report the task as failed.
problem() {
    warn "$*"
    [[ -z ${LH_STATE:-} ]] || printf '%s\n' "$*" >>"$LH_STATE/problem"
}
note() {
    info "Note: $*"
    [[ -n ${LH_NOTES:-} ]] && printf '%s\n' "$*" >>"$LH_NOTES"
    return 0
}

# needs_reboot REASON: offer a restart when the run is over.
needs_reboot() {
    [[ -n ${LH_STATE:-} ]] && printf '%s\n' "$1" >>"$LH_STATE/reboot"
    return 0
}

# The distro's own sign that installed updates are waiting for a restart.
reboot_pending() {
    [[ -e $LH_SYSROOT/run/reboot-required || -e $LH_SYSROOT/var/run/reboot-required ]] && return 0
    # Arch and others: a new kernel removes the running kernel's modules.
    [[ -d $LH_SYSROOT/usr/lib/modules && ! -d $LH_SYSROOT/usr/lib/modules/$(uname -r) ]] &&
        ! systemd-detect-virt --container --quiet 2>/dev/null
}

detect_system() {
    local ID="" ID_LIKE="" PRETTY_NAME=""
    local release=${LH_OS_RELEASE:-/etc/os-release}
    # shellcheck disable=SC1090
    [[ -r $release ]] && source "$release"
    DISTRO_ID=${ID:-unknown}
    DISTRO_NAME=${PRETTY_NAME:-$DISTRO_ID}
    case " $DISTRO_ID $ID_LIKE " in
        *" debian "*|*" ubuntu "*) DISTRO_FAMILY=debian ;;
        *" arch "*) DISTRO_FAMILY=arch ;;
        *" fedora "*|*" rhel "*) DISTRO_FAMILY=fedora ;;
        *suse*) DISTRO_FAMILY=suse ;;
        *) DISTRO_FAMILY=unknown ;;
    esac

    local d=${LH_DESKTOP:-${XDG_CURRENT_DESKTOP:-}}
    if [[ -z $d ]]; then
        if have cinnamon-session; then d=cinnamon
        elif have gnome-shell; then d=gnome
        elif have plasmashell; then d=kde
        fi
    fi
    case ${d,,} in
        *cinnamon*) DESKTOP=cinnamon ;;
        *gnome*) DESKTOP=gnome ;;
        *kde*|*plasma*) DESKTOP=kde ;;
        "") DESKTOP=none ;;
        *) DESKTOP=${d,,} ;;
    esac

    # The person whose desktop we are customizing, even when running as root.
    if [[ -n ${PKEXEC_UID:-} ]]; then
        TARGET_USER=$(id -nu "$PKEXEC_UID")
    elif [[ $EUID -eq 0 && -n ${SUDO_USER:-} ]]; then
        TARGET_USER=$SUDO_USER
    else
        TARGET_USER=$(id -nu)
    fi
    TARGET_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)
}

have() { command -v "$1" >/dev/null 2>&1; }

# Only whitelisted KEY=value lines are read. The file is never executed,
# because this script may be running as root.
load_config() {
    local file="$TARGET_HOME/.config/linux-helpers/config" key value
    [[ -r $file ]] || return 0
    while IFS='=' read -r key value; do
        value=${value#[\"\']}; value=${value%[\"\']}
        case $key in
            CLOCK_FORMAT|CLOCK_TOOLTIP_FORMAT|LOCK_TIME_FORMAT|LOCK_DATE_FORMAT)
                [[ $value != *\'* ]] && printf -v "$key" '%s' "$value" ;;
            KDE_CLOCK_DATE_FORMAT)
                [[ $value =~ ^[A-Za-z0-9\ .,:/|_-]*$ ]] && KDE_CLOCK_DATE_FORMAT=$value ;;
            AUTO_UPDATE|THUMBNAIL_LIMIT_BYTES|THUMBNAIL_THREADS)
                [[ $value =~ ^[0-9]+$ ]] && printf -v "$key" '%s' "$value" ;;
        esac
    done <"$file"
}

# turn_off ID REASON: keep an item listed, but greyed out and never run.
declare -A TASK_OFF=()
LH_REVERT=${LH_REVERT:-0}
turn_off() { TASK_OFF[$1]=$2; }

# Prints why a task cannot run here, or nothing if it can.
task_unavailable() {
    if [[ -n ${TASK_OFF[$1]:-} ]] && ((!${LH_REVERT:-0})); then echo "${TASK_OFF[$1]}"; return; fi
    local req=${TASK_REQ[$1]}
    case $req in
        "") ;;
        pkg) [[ $DISTRO_FAMILY != unknown ]] || echo "unsupported package manager" ;;
        *)  # comma separated list of supported desktops
            if [[ ,$req, != *",$DESKTOP,"* ]]; then
                req=${req//cinnamon/Cinnamon}; req=${req//gnome/GNOME}; req=${req//kde/KDE}
                echo "${req//,/\/} only"
            fi ;;
    esac
}

# --- running things ---------------------------------------------------------

# stderr, so that $(as_root ...) captures only the command's own output
show() { printf '  $ %s\n' "$*" >&2; }

as_root() {
    if ((LH_DRY)); then show "[root] $*"; return 0; fi
    show "$*"
    if ((EUID == 0)); then "$@"; else sudo "$@"; fi
}

# as_user USER command...
as_user() {
    local user=$1; shift
    if ((LH_DRY)); then show "[$user] $*"; return 0; fi
    local uid home envs
    uid=$(id -u "$user") || return 1
    home=$(getent passwd "$user" | cut -d: -f6)
    envs=(HOME="$home" USER="$user")
    [[ -S /run/user/$uid/bus ]] && envs+=(DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" XDG_RUNTIME_DIR="/run/user/$uid")
    if [[ $user == "$(id -nu)" ]]; then
        env "${envs[@]}" "$@"
    elif ((EUID == 0)); then
        envs+=(XDG_CONFIG_HOME="$home/.config" XDG_DATA_HOME="$home/.local/share" XDG_STATE_HOME="$home/.local/state")
        runuser -u "$user" -- env "${envs[@]}" "$@"
    else
        envs+=(XDG_CONFIG_HOME="$home/.config" XDG_DATA_HOME="$home/.local/share" XDG_STATE_HOME="$home/.local/state")
        sudo -u "$user" env "${envs[@]}" "$@"
    fi
}

human_users() {
    getent passwd | awk -F: '$3 >= 1000 && $3 < 60000 && $7 !~ /(nologin|false)$/ && $6 != "" {print $1}'
}

backup_file() {
    local path=$1 dir="$LH_SYSROOT/var/backups/linux-helpers"
    [[ -e $path ]] || return 0
    local dest
    dest="$dir/$(printf '%s' "${path#"$LH_SYSROOT"/}" | tr / _).$(date +%Y%m%d-%H%M%S)"
    as_root mkdir -p "$dir"
    as_root cp -a "$path" "$dest"
}

# write_file PATH [MODE] < content
write_file() {
    local path="$LH_SYSROOT$1" mode=${2:-644} tmp
    tmp=$(mktemp)
    cat >"$tmp"
    if [[ -f $path ]] && cmp -s "$tmp" "$path"; then
        info "$path already up to date"
    elif ((LH_DRY)); then
        info "would write $path:"
        sed 's/^/      /' "$tmp"
    else
        backup_file "$path"
        as_root mkdir -p "$(dirname "$path")"
        as_root install -m "$mode" "$tmp" "$path"
    fi
    rm -f "$tmp"
}

# --- prompts ----------------------------------------------------------------
# All set REPLY. A cancelled GUI dialog returns non-zero.

_gui_ask() {
    printf '\036ASK\t%s\t%s\t%s\n' "$1" "$2" "$3" >&3
    IFS= read -r REPLY || return 1
    if [[ $REPLY == $'\030' ]]; then log_only "$2 -> cancelled"; return 1; fi
    case $1 in
        password) log_only "$2 -> (not logged)" ;;
        *) log_only "$2 -> $REPLY" ;;
    esac
}

# ask PROMPT [DEFAULT]
ask() {
    if ((LH_GUI)); then _gui_ask input "$1" "${2:-}"; return; fi
    read -rp "  $1${2:+ [$2]}: " REPLY || return 1
    REPLY=${REPLY:-${2:-}}
    log_only "$1 -> $REPLY"
}

# ask_suggest PROMPT "Label=value"...: free text, with choices that fill it in.
# Empty is a valid answer.
ask_suggest() {
    local prompt=$1; shift
    if ((LH_GUI)); then
        local IFS='|'
        _gui_ask suggest "$prompt" "$*"
        return
    fi
    local i=1 item
    echo "  $prompt"
    for item in "$@"; do echo "    $i) ${item%%=*}: ${item#*=}"; ((i++)); done
    read -rp "  Number, your own entry, or empty: " REPLY || return 1
    if [[ $REPLY =~ ^[0-9]+$ ]] && ((REPLY >= 1 && REPLY <= $#)); then
        item=${!REPLY}
        REPLY=${item#*=}
    fi
    log_only "$prompt -> $REPLY"
}

ask_secret() {
    if ((LH_GUI)); then _gui_ask password "$1" ""; return; fi
    read -rsp "  $1: " REPLY || return 1
    echo
}

confirm() {
    if ((LH_GUI)); then _gui_ask confirm "$1" ""; [[ $REPLY == y ]]; return; fi
    read -rp "  $1 [y/N] " REPLY || return 1
    log_only "$1 -> ${REPLY:-n}"
    [[ $REPLY == [yY]* ]]
}

# choose PROMPT option...
choose() {
    local prompt=$1; shift
    if ((LH_GUI)); then
        local IFS='|'
        _gui_ask choose "$prompt" "$*"
        return
    fi
    local i=1 opt n
    echo "  $prompt"
    for opt in "$@"; do echo "    $i) $opt"; ((i++)); done
    read -rp "  Number: " n || return 1
    [[ $n =~ ^[0-9]+$ ]] && ((n >= 1 && n <= $#)) || return 1
    REPLY=${!n}
    log_only "$prompt -> $REPLY"
}

# once NAME: true only the first time it is called during a run.
once() {
    [[ -n ${LH_STATE:-} ]] || return 0
    [[ ! -e $LH_STATE/$1 ]] && : >"$LH_STATE/$1"
}
forget() { rm -f "${LH_STATE:-/nonexistent}/$1"; }

# --- desktop settings -------------------------------------------------------

gs_has() { gsettings list-keys "$1" 2>/dev/null | grep -qx "$2"; }

_save_dconf() {
    local user=$1 home dir
    once "dconf-$user" || return 0
    have dconf || return 0
    ((LH_DRY)) && return 0
    home=$(getent passwd "$user" | cut -d: -f6)
    dir="$home/.local/state/linux-helpers"
    as_user "$user" sh -c 'mkdir -p "$1" && dconf dump / > "$1/dconf-backup-$(date +%Y%m%d-%H%M%S).ini"' _ "$dir" 2>/dev/null || true
}

# user_gsettings USER args...: works whether or not that user is logged in.
# D-Bus start-up chatter is only shown if the command fails.
user_gsettings() {
    local user=$1 err rc=0; shift
    local run=(gsettings "$@")
    [[ -S /run/user/$(id -u "$user")/bus ]] || run=(dbus-run-session -- "${run[@]}")
    if ((LH_DRY)); then as_user "$user" "${run[@]}"; return; fi
    err=$(mktemp)
    as_user "$user" "${run[@]}" 2>"$err" || rc=$?
    ((rc == 0)) || cat "$err" >&2
    rm -f "$err"
    return $rc
}

# gset SCHEMA KEY GVARIANT: set for every user, and as the default for new ones.
gset() {
    local schema=$1 key=$2 value=$3 user
    if ! gs_has "$schema" "$key"; then
        warn "$schema $key does not exist on this system"
        return 1
    fi
    write_file "/usr/share/glib-2.0/schemas/zz_90_linux-helpers.$schema.$key.gschema.override" <<OVERRIDE
[$schema]
$key=$value
OVERRIDE
    as_root glib-compile-schemas "$LH_SYSROOT/usr/share/glib-2.0/schemas"
    for user in $(human_users); do
        _save_dconf "$user"
        user_gsettings "$user" set "$schema" "$key" "$value" || problem "could not set $key for $user"
    done
}

# applet_set UUID key=JSON...: Cinnamon applet settings for all users.
applet_set() {
    local uuid=$1 user; shift
    have python3 || pkg_install python3
    local helper="$LH_ROOT/lib/applet_settings.py"
    local appdir="$LH_SYSROOT/usr/share/cinnamon/applets/$uuid"
    [[ -d $appdir ]] || skip "$uuid applet is not installed"
    as_root python3 "$helper" system "$appdir" "$@"
    for user in $(human_users); do
        as_user "$user" python3 "$helper" user "$uuid" "$@" || problem "could not update $uuid for $user"
    done
}

# --- running tasks ----------------------------------------------------------

# --- logging ----------------------------------------------------------------

# The log is written as the desktop user, never as root: it sits in a folder
# that user controls.
_as_log_user() {
    if ((EUID == 0)) && [[ $TARGET_USER != root ]]; then
        runuser -u "$TARGET_USER" -- "$@"
    else
        "$@"
    fi
}

# Prefer the folder the utility is in; fall back if that is not writable.
_log_create() {
    local dir stamp name n
    printf -v stamp '%(%Y%m%d-%H%M%S)T' -1
    for dir in "${LH_LOG_DIR:-$LH_ROOT}" "$TARGET_HOME/.local/state/linux-helpers"; do
        _as_log_user mkdir -p "$dir" 2>/dev/null || continue
        for n in "" -2 -3 -4 -5; do
            name="$dir/linux-helpers-$stamp$n.log"
            # noclobber: never write over, or through, something already there
            if _as_log_user sh -c 'set -C; : >"$1"' _ "$name" 2>/dev/null; then
                LH_LOG=$name
                return 0
            fi
        done
    done
    return 1
}

_stamp_lines() {
    local line
    while IFS= read -r line || [[ -n $line ]]; do
        line=${line%$'\r'}
        line=${line##*$'\r'}   # keep only the last state of a progress bar
        printf '%(%Y-%m-%d %H:%M:%S)T %s\n' -1 "$line"
    done
}

_log_writer() {
    trap '' INT TERM HUP   # Ctrl+C must not lose the end of the log
    _stamp_lines | _as_log_user sh -c 'cat >>"$1"' _ "$LH_LOG"
}

log_only() {
    [[ -n ${LH_LOG:-} ]] || return 0
    printf '%s\n' "$*" | _stamp_lines | _as_log_user sh -c 'cat >>"$1"' _ "$LH_LOG"
}

# --- running tasks ----------------------------------------------------------

has_task() { [[ " $SELECTED " == *" $1 "* ]]; }

# Printed when a run ends, including after errors and Ctrl+C.
# Show the finished log in the desktop's text viewer. The GUI does this itself,
# and a text-only session (SSH, console) has nothing to open it with.
_open_log() {
    ((LH_GUI)) && return 0
    [[ -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} && $SELECTED != power-settings ]] || return 0
    have xdg-open || return 0
    local as=()
    if ((EUID == 0)); then   # never open a viewer as root
        [[ $TARGET_USER != root ]] || return 0
        as=(runuser -u "$TARGET_USER" --)
    fi
    "${as[@]}" xdg-open "$LH_LOG" </dev/null >/dev/null 2>&1 8>&- 9>&- &
}

# _offer_reboot REASON EXIT_CODE
_offer_reboot() {
    if ((LH_GUI)); then printf '\036REBOOT\t%s\n' "$1" >&3; return 0; fi
    [[ -t 0 && $2 != 130 ]] || return 0
    if confirm "Restart the computer now? Save your work first."; then
        as_root systemctl reboot
    fi
}

_report() {
    local rc=$? id state done_n=0 failed_n=0
    trap - EXIT
    [[ -z $KEEPALIVE ]] || kill "$KEEPALIVE" 2>/dev/null
    printf '\n---- Results%s ----\n' "$( ((LH_DRY)) && echo ' (dry run, nothing changed)')"
    for id in "${REQUESTED[@]}"; do
        state=${STATUS[$id]:-not run}
        case $state in
            completed) ((done_n++)) ;;
            FAILED*|interrupted) ((failed_n++)) ;;
        esac
        printf '  %-11s %s (%s)%s\n' "$state" "${TASK_TITLE[$id]:-unknown task}" "$id" "${DETAIL[$id]:+: ${DETAIL[$id]}}"
        if ((LH_GUI)); then printf '\036RESULT\t%s\t%s\n' "$id" "${state%% *}" >&3; fi
    done
    echo "Requested: ${#REQUESTED[@]}, completed: $done_n, failed: $failed_n"
    if [[ -s ${LH_NOTES:-} ]]; then
        printf '\nThings to know:\n'
        sort -u "$LH_NOTES" | sed 's/^/  - /'
    fi
    ((rc == 0 && failed_n > 0)) && rc=1
    # Updates may have left a restart waiting, whoever asked for them.
    if ((!LH_DRY)) && { [[ ${STATUS[update]:-} == completed ]] || ((!PENDING_BEFORE)); } && reboot_pending; then
        needs_reboot "Installed updates take effect after a restart."
    fi
    local restart=""
    if ((!LH_DRY)) && [[ -s $LH_STATE/reboot ]]; then
        restart=$(sort -u "$LH_STATE/reboot" | tr '\n' ' ')
        printf '\nRestart needed: %s\n' "$restart"
    fi
    if [[ -n $LH_LOG ]]; then
        printf '\nLog file: %s\n' "$LH_LOG"
        # Close our end and let the log catch up before returning.
        exec 1>&8 2>&9
        wait "$LOGGER" 2>/dev/null
        _open_log
    fi
    [[ -z $restart ]] || _offer_reboot "$restart" "$rc"
    rm -rf "$LH_STATE"
    exit "$rc"
}

# A subshell, so that its traps and redirections end with the run.
run_tasks() (
    (($#)) || { echo "Nothing selected."; exit 0; }
    declare -A STATUS=() DETAIL=()
    REQUESTED=() KEEPALIVE="" LOGGER="" LH_LOG=""
    SELECTED="$*"
    LH_STATE=$(mktemp -d)
    LH_NOTES=$LH_STATE/notes

    local id fn rc reason
    for id in "${TASK_IDS[@]}"; do   # registration order, not click order
        has_task "$id" && REQUESTED+=("$id")
    done
    for id in "$@"; do
        [[ -n ${TASK_TITLE[$id]:-} ]] || REQUESTED+=("$id")
    done

    PENDING_BEFORE=0
    reboot_pending && PENDING_BEFORE=1
    exec 8>&1 9>&2
    if _log_create; then
        exec > >(tee -i >(_log_writer) >&8) 2>&1
        LOGGER=$!
    else
        warn "Could not create a log file; carrying on without one"
    fi
    trap _report EXIT
    trap 'exit 130' INT TERM HUP

    log_only "linux-helpers run on $(uname -n): $DISTRO_NAME, desktop $DESKTOP, user $TARGET_USER$( ((LH_DRY)) && echo ', DRY RUN')"
    log_only "Requested: ${REQUESTED[*]}"

    for id in "$@"; do
        [[ -n ${TASK_TITLE[$id]:-} ]] || die "Unknown task: $id (see --list)"
    done
    if ((!LH_REVERT)) && has_task power-button-off && has_task power-button-hibernate; then
        die "Choose either 'disable physical power button' or 'power button and lid hibernate', not both."
    fi

    # Keep sudo alive so long installs do not stop for a password halfway.
    local need_root=0
    for id in "$@"; do ((TASK_ROOT[$id])) && need_root=1; done
    if ((!LH_DRY && EUID != 0 && need_root)); then
        sudo -v || die "sudo access is required"
        ( while sleep 50; do sudo -n true || exit; done ) >/dev/null 2>&1 3>&- 8>&- 9>&- &
        KEEPALIVE=$!
    fi

    for id in "${REQUESTED[@]}"; do
        printf '\n==> %s%s\n' "$( ((LH_REVERT)) && echo 'Revert: ')" "${TASK_TITLE[$id]}"
        reason=$(task_unavailable "$id")
        if [[ -n $reason ]]; then
            warn "Skipped: $reason"; STATUS[$id]=skipped DETAIL[$id]=$reason; continue
        fi
        # An app installed some other way must not get a second copy.
        if ((!LH_REVERT)) && [[ $id == app-* && $id != app-docker ]] && load_installed && task_done "$id"; then
            info "Already installed; nothing to do."
            STATUS[$id]=completed DETAIL[$id]="already installed"
            continue
        fi
        fn="task_${id//-/_}"
        if ((LH_REVERT)); then
            if ! can_revert "$id"; then
                warn "Skipped: nothing to revert here"; STATUS[$id]=skipped DETAIL[$id]="nothing to revert here"; continue
            fi
            fn="revert_${id//-/_}"
        fi
        rm -f "$LH_STATE/skip" "$LH_STATE/problem"
        STATUS[$id]=interrupted
        ( set -e; "$fn" )
        rc=$?
        case $rc in
            0) STATUS[$id]=completed ;;
            3) STATUS[$id]=skipped DETAIL[$id]=$(cat "$LH_STATE/skip" 2>/dev/null) ;;
            130) exit 130 ;;
            *) STATUS[$id]=FAILED DETAIL[$id]="exit code $rc"; warn "FAILED (exit $rc)" ;;
        esac
        if [[ -s $LH_STATE/problem ]]; then
            STATUS[$id]=FAILED
            DETAIL[$id]=$(paste -sd';' "$LH_STATE/problem")
        fi
    done
    exit 0
)
