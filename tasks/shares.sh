# shellcheck shell=bash
# NFS and CIFS/SMB shares, kept as tagged lines in /etc/fstab.

tool shares "Network shares (NFS / SMB)"

SHARE_TAG="# linux-helpers:"

share_names() { sed -n "s/^$SHARE_TAG//p" "$LH_SYSROOT/etc/fstab"; }
share_line() { awk -v t="$SHARE_TAG$1" 'found {print; exit} $0 == t {found = 1}' "$LH_SYSROOT/etc/fstab"; }
# fstab writes spaces as \040
fstab_esc() { local s=${1//\\/\\134}; s=${s// /\\040}; printf '%s' "${s//$'\t'/\\011}"; }

_share_reload() {
    as_root systemctl daemon-reload
    as_root systemctl restart remote-fs.target
}

share_add() {
    local type name source point opts user pass domain="" owner uid gid cred
    # P_* are suggestions from an imported setup file.
    if [[ -n ${P_TYPE:-} ]]; then
        type=$P_TYPE
    else
        choose "Share type" "SMB/CIFS (Windows, NAS)" "NFS" || return 0
        [[ $REPLY == NFS ]] && type=nfs || type=cifs
    fi

    ask "Short name for this share (e.g. media)" "${P_NAME:-}" || return 0
    name=$REPLY
    [[ $name =~ ^[A-Za-z0-9_-]+$ ]] || { warn "Use letters, digits, - and _ only"; return 1; }
    share_names | grep -qx "$name" && { warn "'$name' already exists"; return 1; }

    if [[ $type == nfs ]]; then
        ask "Server path (e.g. nas.local:/volume1/media)" "${P_SOURCE:-}" || return 0
        [[ $REPLY == *:/* ]] || { warn "Expected server:/path"; return 1; }
    else
        ask "Share path (e.g. //nas.local/media)" "${P_SOURCE:-}" || return 0
        [[ $REPLY == //*/* ]] || { warn "Expected //server/share"; return 1; }
    fi
    source=$REPLY
    ask "Mount at" "${P_POINT:-/mnt/$name}" || return 0
    point=$REPLY
    [[ $point == /* && $point != / ]] || { warn "Need an absolute folder path"; return 1; }
    awk -v p="$(fstab_esc "$point")" '$1 !~ /^#/ && $2 == p {f = 1} END {exit !f}' "$LH_SYSROOT/etc/fstab" &&
        { warn "$point is already used in /etc/fstab"; return 1; }

    # automount: mounts on first use and never stalls boot if the server is off.
    # x-gvfs-hide: keeps it off the desktop.
    opts="_netdev,nofail,x-systemd.automount,x-systemd.mount-timeout=15,x-gvfs-hide"
    ask "Read-only? (y/n)" "${P_RO:-n}" || return 0
    [[ $REPLY == [yY]* ]] && opts+=",ro" || opts+=",rw"

    if [[ $type == nfs ]]; then
        pkg_install "$(pkg_pick nfs-common nfs-utils nfs-utils nfs-client)"
        note "NFS permissions are set on the server: your user ID here is $(id -u "$TARGET_USER")."
    else
        pkg_install cifs-utils
        ask "User who owns the files here" "$TARGET_USER" || return 0
        owner=$REPLY
        uid=$(id -u "$owner") && gid=$(id -g "$owner") || { warn "No such user"; return 1; }
        ask "Share username (empty for guest)" || return 0
        user=$REPLY
        opts+=",uid=$uid,gid=$gid,file_mode=0660,dir_mode=0770,iocharset=utf8"
        if [[ -z $user ]]; then
            opts+=",guest"
        else
            ask_secret "Password" || return 0
            pass=$REPLY
            ask "Domain/workgroup (usually empty)" || return 0
            domain=$REPLY
            cred="/etc/linux-helpers/credentials/$name"
            if ((LH_DRY)); then
                info "would save the password to $cred (readable by root only)"
            else
                { printf 'username=%s\npassword=%s\n' "$user" "$pass"
                  if [[ -n $domain ]]; then printf 'domain=%s\n' "$domain"; fi; } | write_file "$cred" 600
                as_root chmod 700 "$LH_SYSROOT/etc/linux-helpers/credentials"
            fi
            opts+=",credentials=$cred"
        fi
    fi

    as_root mkdir -p "$LH_SYSROOT$point"
    { cat "$LH_SYSROOT/etc/fstab"
      printf '%s%s\n%s %s %s %s 0 0\n' "$SHARE_TAG" "$name" "$(fstab_esc "$source")" "$(fstab_esc "$point")" "$type" "$opts"
    } | write_file /etc/fstab
    _share_reload
    if as_root mount "$point"; then info "Mounted at $point"
    else warn "Added, but mounting failed; check the server, path and password"; return 1; fi
}

share_pick() {
    local names=()
    mapfile -t names < <(share_names)
    ((${#names[@]})) || { info "No shares added by linux-helpers yet"; return 1; }
    choose "Which share?" "${names[@]}" || return 1
    SHARE_NAME=$REPLY
    local _src
    read -r _src SHARE_POINT _ <<<"$(share_line "$SHARE_NAME")"
    SHARE_POINT=$(printf '%b' "${SHARE_POINT//\\040/ }")
}

share_remove() {
    share_pick || return 0
    confirm "Remove '$SHARE_NAME' ($SHARE_POINT)? Files on the server are not touched." || return 0
    as_root umount "$SHARE_POINT" || warn "Was not mounted, or is busy"
    awk -v t="$SHARE_TAG$SHARE_NAME" '$0 == t {skip = 1; next} skip {skip = 0; next} {print}' \
        "$LH_SYSROOT/etc/fstab" | write_file /etc/fstab
    as_root rm -f "$LH_SYSROOT/etc/linux-helpers/credentials/$SHARE_NAME"
    _share_reload
}

share_list() {
    local name src point type
    for name in $(share_names); do
        read -r src point type _ <<<"$(share_line "$name")"
        local state="not mounted"
        findmnt -rn -t nfs,nfs4,cifs "$(printf '%b' "${point//\\040/ }")" >/dev/null 2>&1 && state=mounted
        info "$name: $src -> $point ($type, $state)"
    done
}

task_shares() {
    while true; do
        choose "Network shares" "List" "Add" "Mount" "Unmount" "Remove" "Finish" || break
        case $REPLY in
            List) share_list ;;
            Add) share_add || problem "adding a share did not finish" ;;
            Mount) if share_pick; then as_root mount "$SHARE_POINT" || problem "could not mount $SHARE_POINT"; fi ;;
            Unmount) if share_pick; then as_root umount "$SHARE_POINT" || problem "could not unmount $SHARE_POINT"; fi ;;
            Remove) share_remove || problem "removing a share did not finish" ;;
            Finish) break ;;
        esac
    done
}
