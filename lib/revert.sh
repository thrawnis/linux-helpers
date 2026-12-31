# shellcheck shell=bash
# "Put it back": one revert_<id> per settings item, returning it to the
# distro's default. Installed programs are never removed.

# revertible ID [DESKTOPS]: the item gets a revert button (on these desktops).
declare -A REVERT_ON=()
revertible() { REVERT_ON[$1]=${2:-any}; }

# A revert is offered only when it is safe: the change is one this tool made
# (not something you set up yourself), and it is still in place. Items whose
# undoing would drop protection or cut access (firewall, SSH server,
# snapshots) have no revert at all.
can_revert() {
    local on=${REVERT_ON[$1]:-}
    [[ -n $on && ($on == any || ,$on, == *",$DESKTOP,"*) ]] || return 1
    # shellcheck disable=SC2034
    (LH_REVERT=1; [[ -z $(task_unavailable "$1") ]] && task_done "$1") && _ours "$1"
}

# Evidence that the tool set this up.
_has_override() {   # SCHEMA KEY
    [[ -e $LH_SYSROOT/usr/share/glib-2.0/schemas/zz_90_linux-helpers.$1.$2.gschema.override ]]
}
_has_applet() { _file_has "/usr/share/cinnamon/applets/$1/settings-override.json" "\"$2\""; }
_has_xdg() { _file_has "/etc/xdg/$1" "^$2="; }
_has_file() { [[ -e $LH_SYSROOT$1 ]]; }
_marked() { _has_file "/var/lib/linux-helpers/applied/$1"; }

# For settings that leave no file of our own: remember that we switched it on,
# but not if it already was.
mark_ours() {
    task_done "$1" && return 0
    as_root mkdir -p "$LH_SYSROOT/var/lib/linux-helpers/applied"
    as_root touch "$LH_SYSROOT/var/lib/linux-helpers/applied/$1"
}

_ours() {
    local cin=org.cinnamon gnome=org.gnome
    case $1:$DESKTOP in
        panel-clock:cinnamon) _has_applet calendar@cinnamon.org custom-format ;;
        panel-clock:gnome) _has_override $gnome.desktop.interface clock-show-weekday ;;
        panel-clock:kde) _has_file /etc/linux-helpers/plasma/10-clock.js ;;
        lock-clock:cinnamon) _has_override $cin.desktop.screensaver time-format ;;
        panel-center:cinnamon) _has_file /usr/share/glib-2.0/schemas/zz_90_linux-helpers.panel-center.gschema.override ;;
        middle-click:cinnamon) _has_applet grouped-window-list@cinnamon.org middle-click-action ;;
        win-l:cinnamon) _has_override $cin.desktop.keybindings.media-keys screensaver ;;
        win-l:gnome) _has_override $gnome.settings-daemon.plugins.media-keys screensaver ;;
        no-grouping:cinnamon) _has_applet grouped-window-list@cinnamon.org group-apps ;;
        no-grouping:kde) _has_file /etc/linux-helpers/plasma/40-no-grouping.js ;;
        snip-key:cinnamon) _has_override $cin.desktop.keybindings.media-keys area-screenshot ;;
        snip-key:gnome) _has_override $gnome.shell.keybindings show-screenshot-ui ;;
        snip-key:kde) _has_xdg kglobalshortcutsrc RectangularRegionScreenShot ;;
        hide-volumes:cinnamon) _has_override org.nemo.desktop volumes-visible ;;
        hide-volumes:gnome) _has_override $gnome.shell.extensions.ding show-volumes ||
            _has_override $gnome.shell.extensions.dash-to-dock show-mounts ;;
        desktop-trash:cinnamon) _has_override org.nemo.desktop trash-icon-visible ;;
        desktop-trash:gnome) _has_override $gnome.shell.extensions.ding show-trash ;;
        desktop-trash:kde) _has_file /etc/skel/Desktop/trash.desktop ;;
        nemo-path:cinnamon) _has_override org.nemo.preferences show-location-entry ;;
        nemo-path:gnome) _has_override $gnome.nautilus.preferences always-use-location-entry ;;
        nemo-path:kde) _has_xdg dolphinrc EditableUrl ;;
        nemo-list:cinnamon) _has_override org.nemo.preferences default-folder-viewer ;;
        nemo-list:gnome) _has_override $gnome.nautilus.preferences default-folder-viewer ;;
        nemo-list:kde) _has_file /etc/skel/.local/share/dolphin/view_properties/global/.directory ;;
        nemo-thumbs:cinnamon) _has_override org.nemo.preferences thumbnail-limit ;;
        nemo-thumbs:gnome) _has_override $gnome.nautilus.preferences thumbnail-limit ;;
        nemo-thumbs:kde) _has_xdg dolphinrc MaximumSize ;;
        confirm-delete:cinnamon) _has_override org.nemo.preferences confirm-trash ;;
        confirm-delete:kde) _has_xdg kiorc ConfirmTrash ;;
        web-search:cinnamon) _has_override $cin enabled-search-providers ;;
        web-search:gnome) _has_override $gnome.desktop.search-providers disable-external ;;
        web-search:kde) _has_xdg krunnerrc krunner_webshortcutsEnabled ;;
        night-light:cinnamon) _has_override $cin.settings-daemon.plugins.color night-light-enabled ;;
        night-light:gnome) _has_override $gnome.settings-daemon.plugins.color night-light-enabled ;;
        night-light:kde) _has_xdg kwinrc Active ;;
        file-shortcuts:cinnamon) _has_override org.nemo.preferences.menu-config selection-menu-make-link ;;
        file-shortcuts:gnome) _has_override $gnome.nautilus.preferences show-create-link ;;
        file-shortcuts:kde) _has_file /usr/local/share/kio/servicemenus/linux-helpers-shortcut.desktop ;;
        touchpad:cinnamon) _has_override $cin.desktop.peripherals.touchpad send-events ;;
        touchpad:gnome) _has_override $gnome.desktop.peripherals.touchpad send-events ;;
        touchpad:kde) _has_xdg kcminputrc DisableEventsOnExternalMouse ;;
        numlock:cinnamon) _has_override $cin.desktop.peripherals.keyboard numlock-state ;;
        numlock:gnome) _has_override $gnome.desktop.peripherals.keyboard numlock-state ;;
        numlock:kde) _has_xdg kcminputrc NumLock ;;
        flatpak-menu:*) _has_file "$_FLATPAK_SYNC" ;;
        wifi-switch:*) _has_file /etc/NetworkManager/dispatcher.d/90-linux-helpers-wifi ;;
        usb-wake:*) _has_file /etc/udev/rules.d/90-linux-helpers-usb-wake.rules ;;
        fonts:*) _file_has /etc/fonts/local.conf lcddefault && _file_has /etc/fonts/local.conf hintslight ;;
        power-button-off:*) _file_has /etc/systemd/logind.conf.d/90-linux-helpers.conf '^HandlePowerKey=ignore' ;;
        power-button-hibernate:*) _file_has /etc/systemd/logind.conf.d/90-linux-helpers.conf '^HandlePowerKey=hibernate' ;;
        ssh-root:*) _has_file /etc/ssh/sshd_config.d/00-linux-helpers.conf ;;
        flatpak-mnt:*|auto-updates:*) _marked "$1" ;;
        *) return 1 ;;
    esac
}

revertible panel-clock cinnamon,gnome,kde
revertible lock-clock cinnamon   # GNOME shares the key with the taskbar clock
revertible panel-center cinnamon
revertible middle-click cinnamon
revertible win-l cinnamon,gnome
revertible no-grouping cinnamon,kde
for _id in snip-key desktop-trash nemo-path nemo-list nemo-thumbs web-search night-light; do
    revertible "$_id" cinnamon,gnome,kde
done
revertible hide-volumes cinnamon,gnome
revertible confirm-delete cinnamon,kde
for _id in flatpak-menu flatpak-mnt file-shortcuts wifi-switch touchpad numlock usb-wake fonts \
    power-button-off power-button-hibernate ssh-root auto-updates; do
    revertible "$_id"
done
unset _id

# --- helpers ----------------------------------------------------------------

remove_file() {   # PATH (a file, under the system root)
    local path="$LH_SYSROOT${1:?}"
    [[ -f $path || -L $path ]] || return 0
    backup_file "$path"
    as_root rm -f -- "$path"
}

# greset SCHEMA KEY...: drop our default and each user's value.
greset() {
    local schema=$1 key user; shift
    for key in "$@"; do
        gs_has "$schema" "$key" || continue
        remove_file "/usr/share/glib-2.0/schemas/zz_90_linux-helpers.$schema.$key.gschema.override"
        as_root glib-compile-schemas "$LH_SYSROOT/usr/share/glib-2.0/schemas"
        for user in $(human_users); do
            _save_dconf "$user"
            user_gsettings "$user" reset "$schema" "$key" || problem "could not reset $key for $user"
        done
    done
}

applet_reset() {   # UUID KEY...
    local uuid=$1 user; shift
    local helper="$LH_ROOT/lib/applet_settings.py"
    local appdir="$LH_SYSROOT/usr/share/cinnamon/applets/$uuid"
    [[ -d $appdir ]] || return 0
    as_root python3 "$helper" unsystem "$appdir" "$@"
    for user in $(human_users); do
        as_user "$user" python3 "$helper" reset "$uuid" "$appdir" "$@" || problem "could not reset $uuid for $user"
    done
}

# kreset FILE GROUP[/SUBGROUP...] KEY
kreset() {
    local file=$1 group=$2 key=$3 tool user part
    tool=$(_kwrite) || skip "kwriteconfig not found; is KDE Plasma installed?"
    local args=() parts=()
    IFS=/ read -ra parts <<<"$group"
    for part in "${parts[@]}"; do args+=(--group "$part"); done
    args+=(--key "$key" --delete)
    if [[ -e $LH_SYSROOT/etc/xdg/$file ]] || ((LH_DRY)); then
        as_root "$tool" --file "$LH_SYSROOT/etc/xdg/$file" "${args[@]}"
    fi
    for user in $(human_users); do
        _backup_user_file "$user" ".config/$file"
        as_user "$user" "$tool" --file "$file" "${args[@]}" || problem "could not reset $key for $user"
    done
}

# _plasma_widgets NAME TYPE_LIST GROUP KEY=JSVALUE...: rewrite widget settings.
_plasma_widgets() {
    local name=$1 types=$2 group=$3 pair body=""; shift 3
    for pair in "$@"; do body+="        w.writeConfig(\"${pair%%=*}\", ${pair#*=});"$'\n'; done
    plasma_script "$name" <<JS
panels().forEach(function (panel) {
    [$types].forEach(function (type) {
        panel.widgets(type).forEach(function (w) {
            w.currentConfigGroup = ["$group"];
$body        w.reloadConfig();
        });
    });
});
JS
    plasma_apply_now
}

# --- desktop ----------------------------------------------------------------

revert_panel_clock() {
    case $DESKTOP in
        cinnamon) applet_reset calendar@cinnamon.org use-custom-format custom-format custom-tooltip-format ;;
        gnome) greset org.gnome.desktop.interface clock-format clock-show-weekday clock-show-date ;;
        kde) _plasma_widgets 10-clock '"org.kde.plasma.digitalclock"' Appearance showDate=true \
            'dateFormat="shortDate"' 'customDateFormat="ddd d"' dateDisplayFormat=0 use24hFormat=1 ;;
    esac
}

revert_lock_clock() {
    case $DESKTOP in
        cinnamon) greset org.cinnamon.desktop.screensaver use-custom-format time-format date-format ;;
        gnome) greset org.gnome.desktop.interface clock-format ;;
    esac
}

# Moves centred items back to the left. Resetting the whole list would also
# throw away any applets the user added.
revert_panel_center() {
    local user current new
    for user in $(human_users); do
        _save_dconf "$user"
        if ((LH_DRY)); then info "would move $user's centred panel items to the left"; continue; fi
        current=$(user_gsettings "$user" get org.cinnamon enabled-applets) ||
            { problem "could not read $user's panel"; continue; }
        new=${current//:center:/:left:}
        [[ $new == "$current" ]] || user_gsettings "$user" set org.cinnamon enabled-applets "$new"
    done
    remove_file /usr/share/glib-2.0/schemas/zz_90_linux-helpers.panel-center.gschema.override
    as_root glib-compile-schemas "$LH_SYSROOT/usr/share/glib-2.0/schemas"
}

revert_middle_click() { applet_reset grouped-window-list@cinnamon.org middle-click-action; }

revert_win_l() {
    case $DESKTOP in
        cinnamon)
            greset org.cinnamon.desktop.keybindings looking-glass-keybinding
            greset org.cinnamon.desktop.keybindings.media-keys screensaver ;;
        gnome) greset org.gnome.settings-daemon.plugins.media-keys screensaver ;;
    esac
}

revert_no_grouping() {
    case $DESKTOP in
        cinnamon) applet_reset grouped-window-list@cinnamon.org group-apps ;;
        kde) _plasma_widgets 40-no-grouping '"org.kde.plasma.icontasks", "org.kde.plasma.taskmanager"' \
            General groupingStrategy=1 ;;
    esac
}

revert_snip_key() {
    case $DESKTOP in
        cinnamon) greset org.cinnamon.desktop.keybindings.media-keys area-screenshot ;;
        gnome) greset org.gnome.shell.keybindings show-screenshot-ui ;;
        kde) kreset kglobalshortcutsrc services/org.kde.spectacle.desktop RectangularRegionScreenShot ;;
    esac
}

revert_hide_volumes() {
    case $DESKTOP in
        cinnamon) greset org.nemo.desktop volumes-visible ;;
        gnome)
            greset org.gnome.shell.extensions.ding show-network-volumes show-volumes
            greset org.gnome.shell.extensions.dash-to-dock show-mounts ;;
    esac
}

revert_desktop_trash() {
    case $DESKTOP in
        cinnamon) greset org.nemo.desktop trash-icon-visible ;;
        gnome) greset org.gnome.shell.extensions.ding show-trash ;;
        kde)
            local user
            remove_file /etc/skel/Desktop/trash.desktop
            for user in $(human_users); do
                as_user "$user" sh -c 'rm -f "$(xdg-user-dir DESKTOP 2>/dev/null || echo "${HOME:?}/Desktop")/trash.desktop"'
            done ;;
    esac
}

revert_nemo_path() {
    case $DESKTOP in
        cinnamon) greset org.nemo.preferences show-location-entry ;;
        gnome) greset org.gnome.nautilus.preferences always-use-location-entry ;;
        kde) kreset dolphinrc General EditableUrl; kreset dolphinrc General ShowFullPath ;;
    esac
}

revert_nemo_list() {
    case $DESKTOP in
        cinnamon) greset org.nemo.preferences default-folder-viewer ;;
        gnome) greset org.gnome.nautilus.preferences default-folder-viewer ;;
        kde)
            local user
            kreset dolphinrc General GlobalViewProps
            remove_file /etc/skel/.local/share/dolphin/view_properties/global/.directory
            for user in $(human_users); do
                _backup_user_file "$user" .local/share/dolphin/view_properties/global/.directory
                as_user "$user" sh -c 'rm -f "${HOME:?}/.local/share/dolphin/view_properties/global/.directory"'
            done ;;
    esac
}

revert_nemo_thumbs() {
    case $DESKTOP in
        cinnamon) greset org.nemo.preferences show-image-thumbnails inherit-show-thumbnails \
            thumbnail-limit thumbnail-threads ;;
        gnome) greset org.gnome.nautilus.preferences show-image-thumbnails thumbnail-limit ;;
        kde)
            kreset dolphinrc PreviewSettings MaximumSize
            kreset kdeglobals PreviewSettings MaximumRemoteSize ;;
    esac
}

revert_confirm_delete() {
    case $DESKTOP in
        cinnamon) greset org.nemo.preferences confirm-trash confirm-move-to-trash ;;
        kde) kreset kiorc Confirmations ConfirmTrash; kreset kiorc Confirmations ConfirmDelete ;;
    esac
}

revert_web_search() {
    case $DESKTOP in
        cinnamon) greset org.cinnamon enabled-search-providers ;;
        gnome) greset org.gnome.desktop.search-providers disable-external ;;
        kde) kreset krunnerrc Plugins krunner_webshortcutsEnabled ;;
    esac
}

# --- shortcuts --------------------------------------------------------------

revert_flatpak_menu() {
    as_root systemctl disable --now linux-helpers-flatpak-menu.path linux-helpers-flatpak-menu.service ||
        warn "The watcher was not running"
    as_root systemctl --global disable linux-helpers-flatpak-menu.path linux-helpers-flatpak-menu.service || true
    local unit
    for unit in path service; do
        remove_file "/etc/systemd/system/linux-helpers-flatpak-menu.$unit"
        remove_file "/etc/systemd/user/linux-helpers-flatpak-menu.$unit"
    done
    remove_file "$_FLATPAK_SYNC"
    as_root systemctl daemon-reload
    # Remove only the links that point into Flatpak's own folders.
    as_root find "$LH_SYSROOT/usr/local/share" -type l -lname '/var/lib/flatpak/exports/*' -delete
    local user
    for user in $(human_users); do
        as_user "$user" sh -c '[ ! -d "${HOME:?}/.local/share" ] ||
            find "${HOME:?}/.local/share" -type l -lname "$HOME/.local/share/flatpak/exports/*" -delete'
    done
}

revert_flatpak_mnt() {
    have flatpak || ((LH_DRY)) || return 0
    remove_file /var/lib/linux-helpers/applied/flatpak-mnt
    as_root flatpak override --nofilesystem=/mnt
    local user
    for user in $(human_users); do
        as_user "$user" flatpak override --user --nofilesystem=/mnt || problem "could not reset access for $user"
    done
}

revert_file_shortcuts() {
    case $DESKTOP in
        cinnamon) greset org.nemo.preferences.menu-config selection-menu-make-link ;;
        gnome) greset org.gnome.nautilus.preferences show-create-link ;;
        kde)
            remove_file /usr/local/share/kio/servicemenus/linux-helpers-shortcut.desktop
            remove_file /usr/local/lib/linux-helpers/make-shortcut ;;
    esac
}

# --- hardware and display ---------------------------------------------------

revert_wifi_switch() {
    local script=/etc/NetworkManager/dispatcher.d/90-linux-helpers-wifi
    [[ -e $LH_SYSROOT$script ]] || { info "Not set up; nothing to remove"; return 0; }
    as_root systemctl disable linux-helpers-wifi.service || true
    remove_file "$script"
    remove_file /etc/systemd/system/linux-helpers-wifi.service
    as_root systemctl daemon-reload
    if have nmcli; then as_root nmcli radio wifi on; fi
}

revert_touchpad() {
    case $DESKTOP in
        cinnamon) greset org.cinnamon.desktop.peripherals.touchpad send-events ;;
        gnome) greset org.gnome.desktop.peripherals.touchpad send-events ;;
        kde) kreset kcminputrc Libinput/Defaults/Touchpad DisableEventsOnExternalMouse ;;
    esac
}

revert_numlock() {
    case $DESKTOP in
        cinnamon) greset org.cinnamon.desktop.peripherals.keyboard remember-numlock-state numlock-state ;;
        gnome) greset org.gnome.desktop.peripherals.keyboard numlock-state ;;
        kde) kreset kcminputrc Keyboard NumLock ;;
    esac
    remove_file /etc/lightdm/lightdm.conf.d/90-linux-helpers-numlock.conf
    remove_file /etc/sddm.conf.d/90-linux-helpers-numlock.conf
}

revert_usb_wake() {
    remove_file /etc/udev/rules.d/90-linux-helpers-usb-wake.rules
    as_root udevadm control --reload-rules
    needs_reboot "USB devices can wake the computer again after a restart."
}

revert_fonts() {
    local conf="$LH_SYSROOT/etc/fonts/local.conf" old
    # Only touch the file if it is the one we wrote.
    if grep -qs 'lcddefault' "$conf" && grep -qs 'hintslight' "$conf"; then
        old=$(find "$LH_SYSROOT/var/backups/linux-helpers" -name 'etc_fonts_local.conf.*' 2>/dev/null |
            sort | head -1) || true
        if [[ -n $old ]] && ! grep -q lcddefault "$old"; then as_root cp "$old" "$conf"
        else remove_file /etc/fonts/local.conf; fi
    fi
    case $DESKTOP in
        cinnamon) greset org.cinnamon.settings-daemon.plugins.xsettings antialiasing hinting rgba-order ;;
        gnome) greset org.gnome.desktop.interface font-antialiasing font-hinting font-rgba-order ;;
        kde)
            local key
            for key in XftAntialias XftHintStyle XftSubPixel; do kreset kdeglobals General "$key"; done ;;
    esac
    as_root fc-cache -f
}

revert_night_light() {
    case $DESKTOP in
        cinnamon) greset org.cinnamon.settings-daemon.plugins.color night-light-enabled ;;
        gnome) greset org.gnome.settings-daemon.plugins.color night-light-enabled ;;
        kde) kreset kwinrc NightColor Active ;;
    esac
}

# --- power ------------------------------------------------------------------

_revert_power() {   # LOGIND_ACTION
    local conf=/etc/systemd/logind.conf.d/90-linux-helpers.conf
    if grep -qs "^HandlePowerKey=$1\$" "$LH_SYSROOT$conf"; then
        remove_file "$conf"
        needs_reboot "The power button change is undone after a restart."
    fi
    case $DESKTOP in
        cinnamon) greset org.cinnamon.settings-daemon.plugins.power button-power \
            lid-close-ac-action lid-close-battery-action ;;
        gnome) greset org.gnome.settings-daemon.plugins.power power-button-action ;;
        kde)
            local profile
            for profile in AC Battery LowBattery; do
                kreset powerdevilrc "$profile/SuspendAndShutdown" PowerButtonAction
                kreset powerdevilrc "$profile/SuspendAndShutdown" LidAction
            done ;;
    esac
}
revert_power_button_off() { _revert_power ignore; }
revert_power_button_hibernate() { _revert_power hibernate; }

# --- system -----------------------------------------------------------------

revert_ssh_root() {
    remove_file /etc/ssh/sshd_config.d/00-linux-helpers.conf
    as_root systemctl try-restart "$(_ssh_service)"
}

revert_auto_updates() {
    remove_file /var/lib/linux-helpers/applied/auto-updates
    if [[ $DISTRO_ID == linuxmint ]]; then
        as_root mintupdate-automation upgrade disable
    elif [[ -e $LH_SYSROOT/etc/apt/apt.conf.d/20auto-upgrades ]]; then
        write_file /etc/apt/apt.conf.d/20auto-upgrades <<'APT'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "0";
APT
    fi
}
