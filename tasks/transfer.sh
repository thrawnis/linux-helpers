# shellcheck shell=bash
# Carry your choices to the next distro in one text file.

tool export-setup "Export my setup to a file" "" 0
tool import-setup "Import a setup file"

_SETUP_HEADER="# linux-helpers setup 1"

# Run as the desktop user, so their files stay theirs and root reads nothing extra.
_as_owner() {
    if ((EUID == 0)) && [[ $TARGET_USER != root ]]; then runuser -u "$TARGET_USER" -- "$@"; else "$@"; fi
}

_setup_text() {
    local id name src point type opts
    echo "$_SETUP_HEADER"
    echo "[selection]"
    load_installed
    {
        cat "$TARGET_HOME/$PROFILE_DEFAULT_REL" 2>/dev/null
        for id in "${TASK_IDS[@]}"; do
            ((TASK_TOOL[$id])) || { task_done "$id" && echo "$id"; }
        done
    } | grep -E '^[a-z0-9-]+$' | sort -u
    echo "[config]"
    grep -E '^[A-Z_]+=' "$TARGET_HOME/.config/linux-helpers/config" 2>/dev/null
    echo "[shares]"
    for name in $(share_names); do
        read -r src point type opts _ <<<"$(share_line "$name")"
        local mode=rw
        [[ ,$opts, == *,ro,* ]] && mode=ro
        printf '%s %s %s %s %s\n' "$name" "$type" "$src" "$point" "$mode"
    done
}

task_export_setup() {
    local text file
    ask "Save the setup to" "$TARGET_HOME/linux-helpers-setup.txt" || return 0
    file=$REPLY
    text=$(_setup_text)
    if ((LH_DRY)); then info "would write $file"; return 0; fi
    printf '%s\n' "$text" | _as_owner sh -c 'cat >"$1"' _ "$file" || { problem "could not write $file"; return 0; }
    note "Saved to $file. Copy it to your next install. Share passwords are not in it."
}

task_import_setup() {
    local file text section="" line ids=() config=() shares=()
    ask "Setup file to import" "$TARGET_HOME/linux-helpers-setup.txt" || return 0
    file=$REPLY
    text=$(_as_owner cat -- "$file") || { problem "could not read $file"; return 0; }
    [[ ${text%%$'\n'*} == "$_SETUP_HEADER" ]] || { problem "$file is not a setup file"; return 0; }
    while IFS= read -r line; do
        case $line in
            \[*\]) section=$line; continue ;;
            ""|\#*) continue ;;
        esac
        case $section in
            "[selection]") [[ $line =~ ^[a-z0-9-]+$ && -n ${TASK_TITLE[$line]:-} && ${TASK_TOOL[$line]} == 0 ]] && ids+=("$line") ;;
            "[config]") [[ $line =~ ^[A-Z_]+= ]] && config+=("$line") ;;
            "[shares]") shares+=("$line") ;;
        esac
    done <<<"$text"

    local dir="$TARGET_HOME/.config/linux-helpers"
    ((LH_DRY)) || _as_owner mkdir -p "$TARGET_HOME/$(dirname "$PROFILE_DEFAULT_REL")" "$dir"
    if ((${#ids[@]})); then
        if ((LH_DRY)); then info "would save ${#ids[@]} items as your selection"
        else printf '%s\n' "${ids[@]}" | _as_owner sh -c 'cat >"$1"' _ "$TARGET_HOME/$PROFILE_DEFAULT_REL"; fi
        note "Your ${#ids[@]} items are saved: press 'Load selection' (l in the terminal), review, then run."
    fi
    if ((${#config[@]} && !LH_DRY)); then
        # keep what was there as config.bak
        printf '%s\n' "${config[@]}" |
            _as_owner sh -c '[ ! -e "$1" ] || cp "$1" "$1.bak"; cat >"$1"' _ "$dir/config"
    fi

    local name type src point mode extra
    for line in "${shares[@]}"; do
        read -r name type src point mode extra <<<"$line"
        [[ $name =~ ^[A-Za-z0-9_-]+$ && ($type == nfs || $type == cifs) && -z $extra ]] || continue
        src=$(printf '%b' "${src//\\040/ }"); point=$(printf '%b' "${point//\\040/ }")
        share_names | grep -qx "$name" && continue
        confirm "Add the network share '$name' ($src at $point)?" || continue
        # Every value is offered again as a default, so nothing is added unseen.
        P_TYPE=$type P_NAME=$name P_SOURCE=$src P_POINT=$point P_RO=$([[ $mode == ro ]] && echo y || echo n) \
            share_add || problem "share '$name' was not added"
    done
}
