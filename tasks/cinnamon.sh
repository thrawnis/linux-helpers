# shellcheck shell=bash

task panel-clock "Cinnamon" "Taskbar clock and tooltip date format" cinnamon
task lock-clock "Cinnamon" "Screensaver clock format" cinnamon
task panel-center "Cinnamon" "Center the Start button and taskbar icons" cinnamon
task middle-click "Cinnamon" "Middle click on a taskbar app opens a new window" cinnamon
task win-l "Cinnamon" "Win+L locks the screen" cinnamon
task hide-volumes "Cinnamon" "Hide mounted drives and network shares on desktop" cinnamon
task desktop-trash "Cinnamon" "Show Trash icon on desktop" cinnamon
task nemo-path "Files (Nemo)" "Show full path instead of breadcrumbs" cinnamon
task nemo-list "Files (Nemo)" "Default to list view" cinnamon
task nemo-thumbs "Files (Nemo)" "Always show thumbnails, 1 GiB limit, 4 threads" cinnamon
task confirm-delete "Files (Nemo)" "Ask before moving to Trash or deleting" cinnamon
task web-search "Privacy" "Disable web/online search providers" desktop

task_panel_clock() {
    local fmt tip
    fmt=$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$CLOCK_FORMAT")
    tip=$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$CLOCK_TOOLTIP_FORMAT")
    applet_set calendar@cinnamon.org use-custom-format=true "custom-format=$fmt" "custom-tooltip-format=$tip"
}

task_lock_clock() {
    local s=org.cinnamon.desktop.screensaver
    gset $s use-custom-format true
    gset $s time-format "'$LOCK_TIME_FORMAT'"
    gset $s date-format "'$LOCK_DATE_FORMAT'"
}

task_panel_center() {
    gs_has org.cinnamon enabled-applets || skip "Cinnamon settings not found"
    local current new user
    # Each user keeps their own applets; only the left zone moves to center.
    for user in $(human_users); do
        _save_dconf "$user"
        if ((LH_DRY)); then info "would center $user's left-side panel items"; continue; fi
        current=$(user_gsettings "$user" get org.cinnamon enabled-applets) || continue
        new=${current//:left:/:center:}
        [[ $new == "$current" ]] && { info "$user: nothing on the left to move"; continue; }
        user_gsettings "$user" set org.cinnamon enabled-applets "$new"
    done
    # Default for users created later.
    local def
    def=$(XDG_CONFIG_HOME=/nonexistent GSETTINGS_BACKEND=memory gsettings get org.cinnamon enabled-applets)
    write_file /usr/share/glib-2.0/schemas/zz_90_linux-helpers.panel-center.gschema.override <<OVERRIDE
[org.cinnamon]
enabled-applets=${def//:left:/:center:}
OVERRIDE
    as_root glib-compile-schemas "$LH_SYSROOT/usr/share/glib-2.0/schemas"
}

task_middle_click() { applet_set grouped-window-list@cinnamon.org middle-click-action=2; }

task_win_l() {
    # Cinnamon gives Super+L to its "Looking Glass" debugger by default.
    gset org.cinnamon.desktop.keybindings looking-glass-keybinding "@as []"
    gset org.cinnamon.desktop.keybindings.media-keys screensaver "['<Super>l', '<Control><Alt>l', 'XF86ScreenSaver']"
}

task_hide_volumes() {
    gset org.nemo.desktop volumes-visible false
    note "Hiding mounted volumes on the desktop also hides USB drives there; they still show in Files."
}

task_desktop_trash() { gset org.nemo.desktop trash-icon-visible true; }
task_nemo_path() { gset org.nemo.preferences show-location-entry true; }
task_nemo_list() { gset org.nemo.preferences default-folder-viewer "'list-view'"; }

task_nemo_thumbs() {
    local s=org.nemo.preferences
    gset $s show-image-thumbnails "'always'"
    gset $s inherit-show-thumbnails true
    gset $s thumbnail-limit "$THUMBNAIL_LIMIT_BYTES"
    if gs_has $s thumbnail-threads; then gset $s thumbnail-threads "$THUMBNAIL_THREADS"; fi
}

task_confirm_delete() {
    local s=org.nemo.preferences
    gset $s confirm-trash true
    if gs_has $s confirm-move-to-trash; then
        gset $s confirm-move-to-trash true
    else
        note "This Nemo version cannot ask before moving to Trash; it asks before permanent deletion."
    fi
}

task_web_search() {
    case $DESKTOP in
        cinnamon) gset org.cinnamon enabled-search-providers "@as []" ;;
        gnome) gset org.gnome.desktop.search-providers disable-external true ;;
        *) skip "only Cinnamon and GNOME are handled" ;;
    esac
}
