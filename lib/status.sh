# shellcheck shell=bash
# "Is this already done?" One check_* function per task. Read-only, no sudo,
# and judged for the current desktop user. A task with no check gets no mark.

# task_done ID: true only when everything the task sets up is already in place.
task_done() {
    local fn="check_${1//-/_}"
    declare -F "$fn" >/dev/null || return 1
    [[ -z $(task_unavailable "$1") ]] || return 1
    # shellcheck disable=SC2034
    ( LH_DRY=0; "$fn" ) >/dev/null 2>&1
}

# --- helpers ----------------------------------------------------------------

_INSTALLED="" _FLATPAKS="" _MENU=""
# Listed once up front: asking the package manager per task is slow.
load_installed() {
    case $DISTRO_FAMILY in
        debian) _INSTALLED=$(dpkg-query -W -f='${db:Status-Abbrev} ${Package}\n' 2>/dev/null | awk '$1 == "ii" {print $2}') ;;
        arch) _INSTALLED=$(pacman -Qq 2>/dev/null) ;;
        fedora|suse) _INSTALLED=$(rpm -qa --qf '%{NAME}\n' 2>/dev/null) ;;
    esac
    have flatpak && _FLATPAKS=$(flatpak list --app --columns=application 2>/dev/null)
    # Menu entries catch apps installed any other way: vendor .deb, AUR, snap...
    local dir file
    _MENU=""
    for dir in "$LH_SYSROOT"/usr/share/applications "$LH_SYSROOT"/usr/local/share/applications \
        "$LH_SYSROOT"/var/lib/snapd/desktop/applications "$TARGET_HOME/.local/share/applications"; do
        for file in "$dir"/*.desktop; do
            [[ -e $file ]] && file=${file##*/} && _MENU+="${file,,}"$'\n'
        done
    done
    return 0
}

_pkg() {   # every name installed
    local p
    for p in "$@"; do [[ $'\n'$_INSTALLED$'\n' == *$'\n'"$p"$'\n'* ]] || return 1; done
}
_flatpak() { [[ $'\n'$_FLATPAKS$'\n' == *$'\n'"$1"$'\n'* ]]; }
_menu() { grep -Eq -- "$1" <<<"$_MENU"; }   # a lower-case menu entry file name
_file_has_user() { grep -Eqs -- "$2" "$1"; }
_file_has() { grep -Eqs -- "$2" "$LH_SYSROOT$1"; }

# Current value of a desktop setting, without the uint32/uint64 prefix.
_gs() {
    local value
    if [[ $TARGET_USER == "$(id -un)" ]]; then value=$(gsettings get "$1" "$2" 2>/dev/null)
    else value=$(user_gsettings "$TARGET_USER" get "$1" "$2" 2>/dev/null); fi || return 1
    printf '%s' "${value#uint?? }"
}
_gs_is() { [[ $(_gs "$1" "$2") == "$3" ]]; }

_kread() {   # FILE GROUP[/SUBGROUP] KEY
    local tool part parts=() args=()
    tool=$(command -v kreadconfig6 || command -v kreadconfig5) || return 1
    IFS=/ read -ra parts <<<"$2"
    for part in "${parts[@]}"; do args+=(--group "$part"); done
    XDG_CONFIG_HOME="$TARGET_HOME/.config" "$tool" --file "$1" "${args[@]}" --key "$3"
}
_k_is() { [[ $(_kread "$1" "$2" "$3") == "$4" ]]; }

_panel_file() { echo "$TARGET_HOME/.config/plasma-org.kde.plasma.desktop-appletsrc"; }

# _applet UUID KEY JSON: a Cinnamon applet setting (saved value, else default).
_applet() {
    python3 - "$TARGET_HOME" "$LH_SYSROOT/usr/share/cinnamon/applets/$1" "$@" <<'PY'
import json, sys
from pathlib import Path
home, appdir, uuid, key, want = sys.argv[1:]
want = json.loads(want)
values = []
for base in (".config/cinnamon/spices", ".cinnamon/configs"):
    for path in Path(home, base, uuid).glob("*.json"):
        data = json.loads(path.read_text())
        if key in data:
            values.append(data[key].get("value"))
if not values:  # never loaded yet: what would the default be?
    data = json.loads(Path(appdir, "settings-override.json").read_text())
    values.append(data[key]["default"])
sys.exit(0 if all(v == want for v in values) else 1)
PY
}
_json() { python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$1"; }

# --- system -----------------------------------------------------------------

check_common_tools() {
    _pkg net-tools curl wget git htop vim nano zip unzip rsync tree lsof pciutils usbutils \
        "$(pkg_pick dnsutils bind bind-utils bind-utils)"
}
check_needrestart() { _pkg needrestart; }
check_ssh_server() {
    _pkg "$(pkg_pick openssh-server openssh openssh-server openssh)" &&
        systemctl is-enabled --quiet "$(_ssh_service)"
}
check_ssh_root() { _file_has /etc/ssh/sshd_config.d/00-linux-helpers.conf '^PermitRootLogin (yes|prohibit-password)'; }
check_firewall() { _file_has /etc/ufw/ufw.conf '^ENABLED=yes'; }
check_guest_agent() {
    case $(systemd-detect-virt 2>/dev/null) in
        kvm|qemu) _pkg qemu-guest-agent ;;
        vmware) _pkg open-vm-tools ;;
        oracle) _pkg "$(pkg_pick virtualbox-guest-utils virtualbox-guest-utils virtualbox-guest-additions virtualbox-guest-tools)" ;;
        microsoft) _pkg "$(pkg_pick hyperv-daemons hyperv hyperv-daemons hyper-v)" ;;
        *) return 1 ;;
    esac
}

# --- power ------------------------------------------------------------------

check_suspend() {
    local t state
    for t in sleep.target suspend.target; do
        state=$(systemctl is-enabled "$t" 2>/dev/null)
        [[ -n $state && $state != masked* ]] || return 1
    done
}
# Asks systemd whether hibernating would actually work right now.
check_hibernate() {
    [[ $(busctl call org.freedesktop.login1 /org/freedesktop/login1 \
        org.freedesktop.login1.Manager CanHibernate 2>/dev/null) == 's "yes"' ]]
}
_logind_has() { _file_has /etc/systemd/logind.conf.d/90-linux-helpers.conf "^$1\$"; }
check_power_button_hibernate() {
    _logind_has HandlePowerKey=hibernate && _logind_has HandleLidSwitch=hibernate
}
check_power_button_off() {
    _logind_has HandlePowerKey=ignore || return 1
    case $DESKTOP in
        cinnamon) _gs_is org.cinnamon.settings-daemon.plugins.power button-power "'nothing'" ;;
        gnome) _gs_is org.gnome.settings-daemon.plugins.power power-button-action "'nothing'" ;;
        kde) _k_is powerdevilrc AC/SuspendAndShutdown PowerButtonAction 0 ;;
    esac
}

# --- desktop ----------------------------------------------------------------

check_panel_clock() {
    case $DESKTOP in
        cinnamon)
            _applet calendar@cinnamon.org use-custom-format true &&
            _applet calendar@cinnamon.org custom-format "$(_json "$CLOCK_FORMAT")" &&
            _applet calendar@cinnamon.org custom-tooltip-format "$(_json "$CLOCK_TOOLTIP_FORMAT")" ;;
        gnome)
            _gs_is org.gnome.desktop.interface clock-format "$(_clock_12h && echo "'12h'" || echo "'24h'")" &&
            _gs_is org.gnome.desktop.interface clock-show-weekday true &&
            _gs_is org.gnome.desktop.interface clock-show-date true ;;
        kde) grep -qxF "customDateFormat=$KDE_CLOCK_DATE_FORMAT" "$(_panel_file)" ;;
    esac
}
check_lock_clock() {
    case $DESKTOP in
        cinnamon)
            local s=org.cinnamon.desktop.screensaver
            _gs_is $s use-custom-format true && _gs_is $s time-format "'$LOCK_TIME_FORMAT'" &&
            _gs_is $s date-format "'$LOCK_DATE_FORMAT'" ;;
        gnome) _gs_is org.gnome.desktop.interface clock-format "$(_clock_12h && echo "'12h'" || echo "'24h'")" ;;
    esac
}
check_panel_center() {
    case $DESKTOP in
        cinnamon)
            local v
            v=$(_gs org.cinnamon enabled-applets) && [[ $v == *:center:* && $v != *:left:* ]] ;;
        kde) (($(grep -c '^plugin=org.kde.plasma.panelspacer$' "$(_panel_file)") >= 2)) ;;
    esac
}
check_middle_click() {
    case $DESKTOP in
        cinnamon) _applet grouped-window-list@cinnamon.org middle-click-action 2 ;;
        gnome) return 0 ;;   # built in
        kde) ! grep -E '^middleClickAction=' "$(_panel_file)" | grep -qvE '=(2|NewInstance)$' ;;
    esac
}
check_win_l() {
    case $DESKTOP in
        cinnamon)
            [[ $(_gs org.cinnamon.desktop.keybindings.media-keys screensaver) == *"'<Super>l'"* &&
               $(_gs org.cinnamon.desktop.keybindings looking-glass-keybinding) != *"'<Super>l'"* ]] ;;
        gnome) [[ $(_gs org.gnome.settings-daemon.plugins.media-keys screensaver) == *"'<Super>l'"* ]] ;;
        kde)
            local v
            v=$(_kread kglobalshortcutsrc ksmserver "Lock Session")
            [[ -z $v || ${v%%,*} == *Meta+L* ]] ;;
    esac
}
check_no_grouping() {
    case $DESKTOP in
        cinnamon) _applet grouped-window-list@cinnamon.org group-apps false ;;
        kde) _file_has_user "$(_panel_file)" '^groupingStrategy=0$' ;;
    esac
}
check_pin_order() {
    [[ $DESKTOP == cinnamon ]] &&
        _applet grouped-window-list@cinnamon.org enable-app-button-dragging true &&
        _applet panel-launchers@cinnamon.org allow-dragging true
}
check_snip_key() {
    case $DESKTOP in
        cinnamon) [[ $(_gs org.cinnamon.desktop.keybindings.media-keys area-screenshot) == *"'<Super><Shift>s'"* ]] ;;
        gnome) [[ $(_gs org.gnome.shell.keybindings show-screenshot-ui) == *"'<Super><Shift>s'"* ]] ;;
        kde) [[ $(_kread kglobalshortcutsrc services/org.kde.spectacle.desktop RectangularRegionScreenShot) == *Meta+Shift+S* ]] ;;
    esac
}
check_hide_volumes() {
    case $DESKTOP in
        cinnamon) _gs_is org.nemo.desktop volumes-visible false ;;
        gnome)
            local pair found=1
            for pair in ding:show-network-volumes ding:show-volumes dash-to-dock:show-mounts; do
                local schema=org.gnome.shell.extensions.${pair%:*} key=${pair#*:}
                gs_has "$schema" "$key" || continue
                _gs_is "$schema" "$key" false || return 1
                found=0
            done
            return $found ;;
    esac
}
check_desktop_trash() {
    case $DESKTOP in
        cinnamon) _gs_is org.nemo.desktop trash-icon-visible true ;;
        gnome) _gs_is org.gnome.shell.extensions.ding show-trash true ;;
        kde)
            local dir
            dir=$(HOME=$TARGET_HOME xdg-user-dir DESKTOP 2>/dev/null || echo "$TARGET_HOME/Desktop")
            grep -qsx 'URL=trash:/' "$dir"/*.desktop ;;
    esac
}

# --- files and privacy ------------------------------------------------------

check_nemo_path() {
    case $DESKTOP in
        cinnamon) _gs_is org.nemo.preferences show-location-entry true ;;
        gnome) _gs_is org.gnome.nautilus.preferences always-use-location-entry true ;;
        kde) _k_is dolphinrc General EditableUrl true && _k_is dolphinrc General ShowFullPath true ;;
    esac
}
check_nemo_list() {
    case $DESKTOP in
        cinnamon) _gs_is org.nemo.preferences default-folder-viewer "'list-view'" ;;
        gnome) _gs_is org.gnome.nautilus.preferences default-folder-viewer "'list-view'" ;;
        kde) grep -qsx 'ViewMode=1' "$TARGET_HOME/.local/share/dolphin/view_properties/global/.directory" ;;
    esac
}
check_nemo_thumbs() {
    case $DESKTOP in
        cinnamon)
            local s=org.nemo.preferences
            _gs_is $s show-image-thumbnails "'always'" && _gs_is $s inherit-show-thumbnails true &&
            _gs_is $s thumbnail-limit "$THUMBNAIL_LIMIT_BYTES" &&
            { ! gs_has $s thumbnail-threads || _gs_is $s thumbnail-threads "$THUMBNAIL_THREADS"; } ;;
        gnome)
            _gs_is org.gnome.nautilus.preferences show-image-thumbnails "'always'" &&
            _gs_is org.gnome.nautilus.preferences thumbnail-limit $((THUMBNAIL_LIMIT_BYTES / 1048576)) ;;
        kde) _k_is dolphinrc PreviewSettings MaximumSize "$THUMBNAIL_LIMIT_BYTES" ;;
    esac
}
check_confirm_delete() {
    case $DESKTOP in
        cinnamon)
            local s=org.nemo.preferences
            _gs_is $s confirm-trash true &&
            { ! gs_has $s confirm-move-to-trash || _gs_is $s confirm-move-to-trash true; } ;;
        kde) _k_is kiorc Confirmations ConfirmTrash true && _k_is kiorc Confirmations ConfirmDelete true ;;
    esac
}
check_web_search() {
    case $DESKTOP in
        cinnamon) _gs_is org.cinnamon enabled-search-providers "@as []" ;;
        gnome) _gs_is org.gnome.desktop.search-providers disable-external true ;;
        kde) _k_is krunnerrc Plugins krunner_webshortcutsEnabled false ;;
    esac
}

# --- shortcuts --------------------------------------------------------------

check_flatpak_menu() {
    [[ -x $LH_SYSROOT$_FLATPAK_SYNC ]] && systemctl is-enabled --quiet linux-helpers-flatpak-menu.path
}
# --- protection, media and extra apps ---------------------------------------

check_snapshots() {
    _snapper_ready || _file_has "$_TS_CONFIG" '"schedule_(weekly|daily|monthly)" *: *"true"'
}
check_auto_updates() {
    if [[ $DISTRO_ID == linuxmint ]]; then
        [[ -e $LH_SYSROOT/var/lib/linuxmint/mintupdate-automatic-upgrades-enabled ]]
    else
        _file_has /etc/apt/apt.conf.d/20auto-upgrades 'Unattended-Upgrade "1"'
    fi
}
check_codecs() {
    _pkg mint-meta-codecs || _pkg gstreamer1.0-libav gstreamer1.0-plugins-ugly ||
        _pkg gst-libav gst-plugins-ugly
}
check_nvidia() { _has_nvidia && [[ -d $LH_SYSROOT/sys/module/nvidia ]]; }
check_printing() { _pkg cups && systemctl is-enabled --quiet cups; }
check_night_light() {
    case $DESKTOP in
        cinnamon) _gs_is org.cinnamon.settings-daemon.plugins.color night-light-enabled true ;;
        gnome) _gs_is org.gnome.settings-daemon.plugins.color night-light-enabled true ;;
        kde) _k_is kwinrc NightColor Active true ;;
    esac
}
check_app_vlc() { _pkg vlc || _flatpak org.videolan.VLC || _menu '^(vlc|org\.videolan\.vlc|vlc_vlc)\.desktop$'; }
check_app_steam() {
    _flatpak com.valvesoftware.Steam || _pkg steam || _pkg steam-installer || _menu '^(steam|steam_steam)\.desktop$'
}
check_app_discord() { _flatpak com.discordapp.Discord || _pkg discord || _menu '^(discord|discord_discord)\.desktop$'; }

check_flatpak_mnt() {
    _file_has /var/lib/flatpak/overrides/global '^filesystems=(.*;)?/mnt(;|$)'
}
check_file_shortcuts() {
    case $DESKTOP in
        cinnamon) _gs_is org.nemo.preferences.menu-config selection-menu-make-link true ;;
        gnome) _gs_is org.gnome.nautilus.preferences show-create-link true ;;
        kde) [[ -f $LH_SYSROOT/usr/local/share/kio/servicemenus/linux-helpers-shortcut.desktop ]] ;;
    esac
}

# --- hardware and display ---------------------------------------------------

check_wifi_switch() {
    [[ -x $LH_SYSROOT/etc/NetworkManager/dispatcher.d/90-linux-helpers-wifi ]] &&
        systemctl is-enabled --quiet linux-helpers-wifi.service
}
check_touchpad() {
    case $DESKTOP in
        cinnamon) _gs_is org.cinnamon.desktop.peripherals.touchpad send-events "'disabled-on-external-mouse'" ;;
        gnome) _gs_is org.gnome.desktop.peripherals.touchpad send-events "'disabled-on-external-mouse'" ;;
        kde) _k_is kcminputrc Libinput/Defaults/Touchpad DisableEventsOnExternalMouse true ;;
    esac
}
check_numlock() {
    case $DESKTOP in
        cinnamon) _gs_is org.cinnamon.desktop.peripherals.keyboard numlock-state true || return 1 ;;
        gnome) _gs_is org.gnome.desktop.peripherals.keyboard numlock-state true || return 1 ;;
        kde) _k_is kcminputrc Keyboard NumLock 0 || return 1 ;;
    esac
    # and the login screen, where we know how to set it
    if have lightdm || [[ -x /usr/sbin/lightdm ]]; then
        grep -rqs 'numlockx on' "$LH_SYSROOT/etc/lightdm"
    elif have sddm; then
        grep -rqsx 'Numlock=on' "$LH_SYSROOT/etc/sddm.conf" "$LH_SYSROOT/etc/sddm.conf.d"
    else
        [[ $DESKTOP != none ]]
    fi
}
check_usb_wake() { [[ -f $LH_SYSROOT/etc/udev/rules.d/90-linux-helpers-usb-wake.rules ]]; }
check_fonts() {
    _file_has /etc/fonts/local.conf '<const>hintslight</const>' &&
        _file_has /etc/fonts/local.conf '<const>rgb</const>'
}
check_heic() {
    case $DISTRO_FAMILY in
        debian) _pkg heif-gdk-pixbuf heif-thumbnailer ;;
        arch) _pkg libheif ;;
        fedora) _pkg libheif heif-pixbuf-loader ;;
        suse) _pkg libheif1 gdk-pixbuf-loader-libheif ;;
        *) return 1 ;;
    esac
}

# --- apps -------------------------------------------------------------------

check_drive_tools() { _pkg gparted gnome-disk-utility smartmontools ncdu exfatprogs ntfs-3g dosfstools; }
check_app_docker() {
    { _pkg docker.io || _pkg docker || _pkg docker-ce || _pkg moby-engine; } &&
        systemctl is-enabled --quiet docker
}
check_app_discover() {
    _pkg "$(pkg_pick plasma-discover discover plasma-discover discover6)" || _menu '^org\.kde\.discover\.desktop$'
}
check_app_brave() {
    _pkg brave-origin || _pkg brave-origin-bin || _menu '^(brave-origin|com\.brave\.origin)(-stable)?\.desktop$'
}
check_app_libreoffice() {
    _pkg libreoffice || _pkg libreoffice-fresh || _pkg libreoffice-still ||
        _flatpak org.libreoffice.LibreOffice || _menu 'libreoffice'
}
check_app_vscode() {
    _pkg code || _pkg visual-studio-code-bin || _flatpak com.visualstudio.code ||
        _menu '^(code|code_code|visual-studio-code|com\.visualstudio\.code)\.desktop$'
}
check_app_audacity() { _pkg audacity || _flatpak org.audacityteam.Audacity || _menu 'audacity'; }
check_app_7zip() { _pkg 7zip || _pkg p7zip-full || _pkg p7zip p7zip-plugins || have 7z || have 7zz; }
check_app_plex() { _flatpak tv.plex.PlexDesktop || _menu 'plex[-_. ]?desktop|tv\.plex'; }
check_app_makemkv() { _flatpak com.makemkv.MakeMKV || have makemkv || _menu 'makemkv'; }
check_app_bambu() { _flatpak com.bambulab.BambuStudio || _menu 'bambu[-_. ]?studio'; }
check_app_synology() {
    _flatpak com.synology.SynologyDrive || _pkg synology-drive || _pkg synology-drive-client ||
        [[ -d $LH_SYSROOT/opt/Synology/SynologyDrive ]] || _menu 'synology[-_. ]?drive'
}
check_app_minecraft() {
    _flatpak com.mojang.Minecraft || _pkg minecraft-launcher ||
        _menu '^(minecraft-launcher|minecraft|com\.mojang\.minecraft)\.desktop$'
}
check_app_bedrock() { _flatpak io.mrarm.mcpelauncher || _menu 'mcpelauncher'; }
check_app_snapmaker() {
    [[ -x $LH_SYSROOT/opt/snapmaker-orca/SnapmakerOrca.AppImage ]] ||
        _menu 'snapmaker' || grep -qi 'snapmaker' <<<"$_FLATPAKS"
}
