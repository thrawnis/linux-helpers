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

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
info() { printf '  %s\n' "$*"; }
warn() { printf '  ! %s\n' "$*"; }
# A task calls "skip reason" when there is nothing sensible to do.
skip() { warn "Skipped: $*"; exit 3; }
note() {
    info "Note: $*"
    [[ -n ${LH_NOTES:-} ]] && printf '%s\n' "$*" >>"$LH_NOTES"
    return 0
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
            THUMBNAIL_LIMIT_BYTES|THUMBNAIL_THREADS)
                [[ $value =~ ^[0-9]+$ ]] && printf -v "$key" '%s' "$value" ;;
        esac
    done <"$file"
}

# Prints why a task cannot run here, or nothing if it can.
task_unavailable() {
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
    [[ $REPLY != $'\030' ]]
}

# ask PROMPT [DEFAULT]
ask() {
    if ((LH_GUI)); then _gui_ask input "$1" "${2:-}"; return; fi
    read -rp "  $1${2:+ [$2]}: " REPLY || return 1
    REPLY=${REPLY:-${2:-}}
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
}

ask_secret() {
    if ((LH_GUI)); then _gui_ask password "$1" ""; return; fi
    read -rsp "  $1: " REPLY || return 1
    echo
}

confirm() {
    if ((LH_GUI)); then _gui_ask confirm "$1" ""; [[ $REPLY == y ]]; return; fi
    read -rp "  $1 [y/N] " REPLY || return 1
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
        user_gsettings "$user" set "$schema" "$key" "$value" || warn "could not set $key for $user"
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
        as_user "$user" python3 "$helper" user "$uuid" "$@" || warn "could not update $uuid for $user"
    done
}

# --- running tasks ----------------------------------------------------------

has_task() { [[ " $SELECTED " == *" $1 "* ]]; }

run_tasks() {
    (($#)) || { echo "Nothing selected."; return 0; }
    local id fn rc ok=() failed=() skipped=()
    for id in "$@"; do
        [[ -n ${TASK_TITLE[$id]:-} ]] || die "Unknown task: $id (see --list)"
    done
    SELECTED="$*"
    if has_task power-button-off && has_task power-button-hibernate; then
        die "Choose either 'disable physical power button' or 'power button and lid hibernate', not both."
    fi
    LH_STATE=$(mktemp -d)
    LH_NOTES=$LH_STATE/notes

    # Keep sudo alive so long installs do not stop for a password halfway.
    local keepalive=""
    local need_root=0
    for id in "$@"; do ((TASK_ROOT[$id])) && need_root=1; done
    if ((!LH_DRY && EUID != 0 && need_root)); then
        sudo -v || die "sudo access is required"
        ( while sleep 50; do sudo -n true 2>/dev/null || exit; done ) &
        keepalive=$!
    fi

    for id in "${TASK_IDS[@]}"; do   # registration order, not click order
        has_task "$id" || continue
        printf '\n==> %s\n' "${TASK_TITLE[$id]}"
        local reason
        reason=$(task_unavailable "$id")
        if [[ -n $reason ]]; then
            warn "Skipped: $reason"; skipped+=("$id"); continue
        fi
        fn="task_${id//-/_}"
        ( set -e; "$fn" )
        rc=$?
        case $rc in
            0) ok+=("$id") ;;
            3) skipped+=("$id") ;;
            *) failed+=("$id"); warn "FAILED (exit $rc)" ;;
        esac
    done

    [[ -n $keepalive ]] && kill "$keepalive" 2>/dev/null
    printf '\n---- Summary%s ----\n' "$( ((LH_DRY)) && echo ' (dry run, nothing changed)')"
    echo "Done:    ${ok[*]:-none}"
    echo "Skipped: ${skipped[*]:-none}"
    echo "Failed:  ${failed[*]:-none}"
    if [[ -s $LH_NOTES ]]; then
        printf '\nThings to know:\n'
        sort -u "$LH_NOTES" | sed 's/^/  - /'
    fi
    rm -rf "$LH_STATE"
    ((${#failed[@]} == 0))
}
