# shellcheck shell=bash
# Getting Flatpak apps into the app menu, and "create a shortcut" on right-click.

task flatpak-menu "Shortcuts" "Always list Flatpak apps in the app menu (then right-click to pin)" cinnamon,gnome,kde
task flatpak-mnt "Shortcuts" "Let Flatpak apps open files in /mnt (e.g. network shares)" pkg 0
task file-shortcuts "Shortcuts" "Right-click a file or folder to create a shortcut to it" cinnamon,gnome,kde

_FLATPAK_SYNC=/usr/local/lib/linux-helpers/flatpak-menu-sync

# _flatpak_units DIR EXPORTS DEST WANTED_BY
_flatpak_units() {
    write_file "$1/linux-helpers-flatpak-menu.service" <<UNIT
[Unit]
Description=List Flatpak apps in the application menu
StartLimitIntervalSec=0

[Service]
Type=oneshot
ExecStart=$_FLATPAK_SYNC $2 $3

[Install]
WantedBy=$4
UNIT
    write_file "$1/linux-helpers-flatpak-menu.path" <<UNIT
[Unit]
Description=Watch for Flatpak apps being added or removed

[Path]
PathChanged=$2/share/applications
PathModified=$2/share/applications

[Install]
WantedBy=paths.target
UNIT
}

task_flatpak_menu() {
    write_file "$_FLATPAK_SYNC" 755 <"$LH_ROOT/lib/flatpak-menu-sync"
    # Apps installed for everyone, and apps a single user installed.
    _flatpak_units /etc/systemd/system /var/lib/flatpak/exports /usr/local/share multi-user.target
    _flatpak_units /etc/systemd/user %h/.local/share/flatpak/exports %h/.local/share default.target
    as_root systemctl daemon-reload
    as_root systemctl enable --now linux-helpers-flatpak-menu.path linux-helpers-flatpak-menu.service
    as_root systemctl --global enable linux-helpers-flatpak-menu.path linux-helpers-flatpak-menu.service
    case $DESKTOP in
        cinnamon) note "To pin an app: right-click it in the menu > Add to panel, Add to desktop or Add to favorites." ;;
        gnome) note "To pin an app: right-click it in the app grid > Pin to Dash." ;;
        kde) note "To pin an app: right-click it in the menu > Pin to Task Manager or Add to Desktop." ;;
    esac
}

# Flatpak apps are sandboxed and normally cannot see /mnt, so opening or
# dragging in a file from a share mounted there fails.
task_flatpak_mnt() {
    have flatpak || ((LH_DRY)) || skip "Flatpak is not installed"
    mark_ours flatpak-mnt
    # Apps installed for everyone...
    as_root flatpak override --filesystem=/mnt
    # ...and apps a single user installed.
    local user
    for user in $(human_users); do
        as_user "$user" flatpak override --user --filesystem=/mnt || problem "could not set access for $user"
    done
    note "Restart any open Flatpak app. Every Flatpak app can now read and change files in /mnt."
}

task_file_shortcuts() {
    case $DESKTOP in
        cinnamon)
            gset org.nemo.preferences.menu-config selection-menu-make-link true
            note "Right-click a file or folder > Make Link, then move the link wherever you like." ;;
        gnome)
            gset org.gnome.nautilus.preferences show-create-link true
            note "Right-click a file or folder > Create Link, then move the link wherever you like." ;;
        kde)
            write_file /usr/local/lib/linux-helpers/make-shortcut 755 <"$LH_ROOT/lib/make-shortcut"
            write_file /usr/local/share/kio/servicemenus/linux-helpers-shortcut.desktop 755 <<'DESKTOP'
[Desktop Entry]
Type=Service
MimeType=application/octet-stream;inode/directory;all/allfiles;
X-KDE-Priority=TopLevel
Actions=makeShortcut

[Desktop Action makeShortcut]
Name=Create Shortcut
Icon=emblem-symbolic-link
Exec=/usr/local/lib/linux-helpers/make-shortcut %F
DESKTOP
            note "Right-click a file or folder > Create Shortcut, then move it wherever you like." ;;
    esac
}
