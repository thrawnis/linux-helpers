# shellcheck shell=bash
# Each task picks the right settings for Cinnamon, GNOME or KDE Plasma.

task panel-clock "Desktop" "Taskbar clock and date format" cinnamon,gnome,kde
task lock-clock "Desktop" "Screensaver / lock screen clock format" cinnamon,gnome
task panel-center "Desktop" "Center the Start button and taskbar icons" cinnamon,kde
task middle-click "Desktop" "Middle click on a taskbar app opens a new window" cinnamon,gnome,kde
task win-l "Desktop" "Win+L locks the screen" cinnamon,gnome,kde
task no-grouping "Desktop" "Show each window separately on the panel (no grouping)" cinnamon,kde
task pin-order "Desktop" "Allow dragging pinned panel apps into a new order" cinnamon,kde
task snip-key "Desktop" "Super+Shift+S takes a screenshot of a selected area" cinnamon,gnome,kde
task hide-volumes "Desktop" "Hide mounted drives and network shares on desktop/dock" cinnamon,gnome
task desktop-trash "Desktop" "Show Trash icon on desktop" cinnamon,gnome,kde
task nemo-path "Files" "Show full path instead of breadcrumbs" cinnamon,gnome,kde
task nemo-list "Files" "Default to list view" cinnamon,gnome,kde
task nemo-thumbs "Files" "Always show thumbnails, 1 GiB size limit" cinnamon,gnome,kde
task confirm-delete "Files" "Ask before moving to Trash or deleting" cinnamon,kde
task web-search "Privacy" "Disable web/online search providers" cinnamon,gnome,kde

# 12h if the taskbar format asks for it, else 24h.
_clock_12h() { [[ $CLOCK_FORMAT == *%p* || $CLOCK_FORMAT == *%l* || $CLOCK_FORMAT == *%I* ]]; }

task_panel_clock() {
    case $DESKTOP in
        cinnamon)
            local fmt tip
            fmt=$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$CLOCK_FORMAT")
            tip=$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$CLOCK_TOOLTIP_FORMAT")
            applet_set calendar@cinnamon.org use-custom-format=true "custom-format=$fmt" "custom-tooltip-format=$tip" ;;
        gnome)
            local s=org.gnome.desktop.interface
            gset $s clock-format "$(_clock_12h && echo "'12h'" || echo "'24h'")"
            gset $s clock-show-weekday true
            gset $s clock-show-date true
            note "GNOME picks the date order from your language; a fully custom format needs an extension." ;;
        kde) kde_panel_clock ;;
    esac
}

task_lock_clock() {
    case $DESKTOP in
        cinnamon)
            local s=org.cinnamon.desktop.screensaver
            gset $s use-custom-format true
            gset $s time-format "'$LOCK_TIME_FORMAT'"
            gset $s date-format "'$LOCK_DATE_FORMAT'" ;;
        gnome)
            gset org.gnome.desktop.interface clock-format "$(_clock_12h && echo "'12h'" || echo "'24h'")"
            note "GNOME's lock screen only follows the 12/24 hour choice; its date format is fixed." ;;
    esac
}

task_panel_center() {
    case $DESKTOP in
        cinnamon) cinnamon_panel_center ;;
        kde) kde_panel_center ;;
    esac
}

cinnamon_panel_center() {
    gs_has org.cinnamon enabled-applets || skip "Cinnamon settings not found"
    local current new user
    # Each user keeps their own applets; only the left zone moves to center.
    for user in $(human_users); do
        _save_dconf "$user"
        if ((LH_DRY)); then info "would center $user's left-side panel items"; continue; fi
        current=$(user_gsettings "$user" get org.cinnamon enabled-applets) ||
            { problem "could not read $user's panel"; continue; }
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

task_middle_click() {
    case $DESKTOP in
        cinnamon) applet_set grouped-window-list@cinnamon.org middle-click-action=2 ;;
        gnome) info "GNOME's dash already opens a new window on middle click; nothing to change." ;;
        kde) kde_middle_click ;;
    esac
}

task_win_l() {
    case $DESKTOP in
        cinnamon)
            # Cinnamon gives Super+L to its "Looking Glass" debugger by default.
            gset org.cinnamon.desktop.keybindings looking-glass-keybinding "@as []"
            gset org.cinnamon.desktop.keybindings.media-keys screensaver "['<Super>l', '<Control><Alt>l', 'XF86ScreenSaver']" ;;
        gnome) gset org.gnome.settings-daemon.plugins.media-keys screensaver "['<Super>l']" ;;
        kde) info "KDE Plasma already locks with Win+L; nothing to change. (System Settings > Shortcuts > Session Management)" ;;
    esac
}

task_no_grouping() {
    case $DESKTOP in
        cinnamon) applet_set grouped-window-list@cinnamon.org group-apps=false ;;
        kde)
            plasma_script 40-no-grouping <<'JS'
panels().forEach(function (panel) {
    ["org.kde.plasma.icontasks", "org.kde.plasma.taskmanager"].forEach(function (type) {
        panel.widgets(type).forEach(function (w) {
            w.currentConfigGroup = ["General"];
            w.writeConfig("groupingStrategy", 0);
            w.reloadConfig();
        });
    });
});
JS
            plasma_apply_now ;;
    esac
}

task_pin_order() {
    case $DESKTOP in
        cinnamon)
            # "Pin to panel" and the menu's "Add to panel" use different applets.
            local pair found=0
            for pair in grouped-window-list@cinnamon.org=enable-app-button-dragging \
                panel-launchers@cinnamon.org=allow-dragging; do
                [[ -d $LH_SYSROOT/usr/share/cinnamon/applets/${pair%=*} ]] || continue
                applet_set "${pair%=*}" "${pair#*=}=true"
                found=1
            done
            ((found)) || skip "neither panel applet was found"
            note "Drag an icon along the panel to move it. Turn off the panel's Edit mode first." ;;
        kde)
            plasma_script 30-pin-order <<'JS'
panels().forEach(function (panel) {
    ["org.kde.plasma.icontasks", "org.kde.plasma.taskmanager"].forEach(function (type) {
        panel.widgets(type).forEach(function (w) {
            w.currentConfigGroup = ["General"];
            w.writeConfig("sortingStrategy", 1);
            w.reloadConfig();
        });
    });
});
JS
            plasma_apply_now ;;
    esac
}

# Each list keeps the desktop's own shortcut and adds the Windows one.
task_snip_key() {
    case $DESKTOP in
        cinnamon)
            gset org.cinnamon.desktop.keybindings.media-keys area-screenshot "['<Shift>Print', '<Super><Shift>s']" ;;
        gnome)
            # GNOME's Shift+Print takes the whole screen, so open the area picker.
            gset org.gnome.shell.keybindings show-screenshot-ui "['Print', '<Super><Shift>s']" ;;
        kde)
            kset kglobalshortcutsrc services/org.kde.spectacle.desktop \
                RectangularRegionScreenShot $'Meta+Shift+Print\tMeta+Shift+S'
            note "Log out and in for Super+Shift+S to start working." ;;
    esac
}

# GNOME has no desktop icons of its own; these come from the DING and dock
# extensions that Ubuntu and others ship.
_gnome_ext_set() {
    local schema=$1 key=$2 value=$3
    gs_has "$schema" "$key" || return 1
    gset "$schema" "$key" "$value"
}

task_hide_volumes() {
    case $DESKTOP in
        cinnamon)
            gset org.nemo.desktop volumes-visible false
            note "Hiding mounted volumes on the desktop also hides USB drives there; they still show in Files." ;;
        gnome)
            local found=0
            _gnome_ext_set org.gnome.shell.extensions.ding show-network-volumes false && found=1
            _gnome_ext_set org.gnome.shell.extensions.ding show-volumes false && found=1
            _gnome_ext_set org.gnome.shell.extensions.dash-to-dock show-mounts false && found=1
            ((found)) || skip "no desktop icon or dock extension, so GNOME shows no drives there" ;;
    esac
}

task_desktop_trash() {
    case $DESKTOP in
        cinnamon) gset org.nemo.desktop trash-icon-visible true ;;
        gnome)
            _gnome_ext_set org.gnome.shell.extensions.ding show-trash true ||
                skip "GNOME needs the 'Desktop Icons NG' extension for desktop icons" ;;
        kde) kde_desktop_trash ;;
    esac
}

task_nemo_path() {
    case $DESKTOP in
        cinnamon) gset org.nemo.preferences show-location-entry true ;;
        gnome) gset org.gnome.nautilus.preferences always-use-location-entry true ;;
        kde)
            kset dolphinrc General EditableUrl true
            kset dolphinrc General ShowFullPath true ;;
    esac
}

task_nemo_list() {
    case $DESKTOP in
        cinnamon) gset org.nemo.preferences default-folder-viewer "'list-view'" ;;
        gnome) gset org.gnome.nautilus.preferences default-folder-viewer "'list-view'" ;;
        kde) kde_list_view ;;
    esac
}

task_nemo_thumbs() {
    case $DESKTOP in
        cinnamon)
            local s=org.nemo.preferences
            gset $s show-image-thumbnails "'always'"
            gset $s inherit-show-thumbnails true
            gset $s thumbnail-limit "$THUMBNAIL_LIMIT_BYTES"
            if gs_has $s thumbnail-threads; then gset $s thumbnail-threads "$THUMBNAIL_THREADS"; fi ;;
        gnome)
            gset org.gnome.nautilus.preferences show-image-thumbnails "'always'"
            # Nautilus counts this one in megabytes, not bytes.
            gset org.gnome.nautilus.preferences thumbnail-limit $((THUMBNAIL_LIMIT_BYTES / 1048576)) ;;
        kde)
            kset dolphinrc PreviewSettings MaximumSize "$THUMBNAIL_LIMIT_BYTES"
            kset kdeglobals PreviewSettings MaximumRemoteSize "$THUMBNAIL_LIMIT_BYTES" ;;
    esac
}

task_confirm_delete() {
    case $DESKTOP in
        cinnamon)
            local s=org.nemo.preferences
            gset $s confirm-trash true
            if gs_has $s confirm-move-to-trash; then
                gset $s confirm-move-to-trash true
            else
                note "This Nemo version cannot ask before moving to Trash; it asks before permanent deletion."
            fi ;;
        kde)
            kset kiorc Confirmations ConfirmTrash true
            kset kiorc Confirmations ConfirmDelete true ;;
    esac
}

task_web_search() {
    case $DESKTOP in
        cinnamon) gset org.cinnamon enabled-search-providers "@as []" ;;
        gnome) gset org.gnome.desktop.search-providers disable-external true ;;
        kde) kset krunnerrc Plugins krunner_webshortcutsEnabled false ;;
    esac
}
