# shellcheck shell=bash

task wifi-switch "Hardware" "Turn Wi-Fi off while a network cable is connected"
task touchpad "Hardware" "Disable touchpad while a mouse is connected" cinnamon,gnome,kde
task numlock "Hardware" "Num Lock on at boot"
task usb-wake "Hardware" "Stop USB keyboards and mice waking the computer"
task fonts "Display" "Fix font smoothing"
task heic "Display" "HEIC/HEIF image support" pkg
task drive-tools "Drives" "Drive and partition utilities" pkg

task_wifi_switch() {
    have nmcli || skip "needs NetworkManager"
    local script=/etc/NetworkManager/dispatcher.d/90-linux-helpers-wifi
    write_file "$script" 755 <<'SCRIPT'
#!/bin/sh
# Installed by linux-helpers. Wi-Fi off while wired is connected, on otherwise.
iface=$1
action=$2
case $action in
    up|down|boot) ;;
    *) exit 0 ;;
esac
# React to physical wired adapters only, so VPNs and containers do not flip Wi-Fi.
# (On "down" a USB adapter may already be gone, so a missing device passes.)
if [ "$action" != boot ] && [ -e "/sys/class/net/$iface" ]; then
    [ -e "/sys/class/net/$iface/device" ] || exit 0
    [ -e "/sys/class/net/$iface/wireless" ] && exit 0
fi
if LC_ALL=C nmcli -t -f TYPE,STATE device | grep -qx 'ethernet:connected'; then
    nmcli radio wifi off
else
    nmcli radio wifi on
fi
SCRIPT
    # NetworkManager remembers "off" across reboots, so re-check once at boot.
    write_file /etc/systemd/system/linux-helpers-wifi.service <<UNIT
[Unit]
Description=Match Wi-Fi radio to wired connection state
After=NetworkManager.service

[Service]
Type=oneshot
ExecStartPre=-/usr/bin/nm-online -s -q -t 30
ExecStart=$script none boot

[Install]
WantedBy=multi-user.target
UNIT
    as_root systemctl daemon-reload
    as_root systemctl enable linux-helpers-wifi.service
    as_root systemctl enable --now NetworkManager-dispatcher.service
    note "Undo Wi-Fi switching with: sudo rm $script; sudo systemctl disable linux-helpers-wifi"
}

task_touchpad() {
    case $DESKTOP in
        cinnamon) gset org.cinnamon.desktop.peripherals.touchpad send-events "'disabled-on-external-mouse'" ;;
        gnome) gset org.gnome.desktop.peripherals.touchpad send-events "'disabled-on-external-mouse'" ;;
        kde)
            kset kcminputrc Libinput/Defaults/Touchpad DisableEventsOnExternalMouse true
            note "Log out and in for the touchpad setting to apply." ;;
    esac
}

task_numlock() {
    local done=0
    case $DESKTOP in
        cinnamon)
            gset org.cinnamon.desktop.peripherals.keyboard remember-numlock-state true
            gset org.cinnamon.desktop.peripherals.keyboard numlock-state true
            done=1 ;;
        gnome)
            gset org.gnome.desktop.peripherals.keyboard numlock-state true
            done=1 ;;
        kde)
            kset kcminputrc Keyboard NumLock 0   # 0 means on
            done=1 ;;
    esac
    # The login screen is separate from the desktop.
    if have lightdm || [[ -x /usr/sbin/lightdm ]]; then
        pkg_install numlockx
        write_file /etc/lightdm/lightdm.conf.d/90-linux-helpers-numlock.conf <<'CONF'
[Seat:*]
greeter-setup-script=/usr/bin/numlockx on
CONF
        done=1
    elif have sddm; then
        write_file /etc/sddm.conf.d/90-linux-helpers-numlock.conf <<'CONF'
[General]
Numlock=on
CONF
        done=1
    fi
    ((done)) || skip "no supported desktop or login screen found"
}

task_usb_wake() {
    # Matches HID boot keyboards (protocol 01) and mice (02), including the
    # receivers of wireless sets.
    write_file /etc/udev/rules.d/90-linux-helpers-usb-wake.rules <<'RULES'
ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_interface", ATTR{bInterfaceClass}=="03", ATTR{bInterfaceProtocol}=="01|02", RUN+="/bin/sh -c 'f=/sys$devpath/../power/wakeup; [ -w $$f ] && echo disabled > $$f'"
RULES
    as_root udevadm control --reload-rules
    as_root udevadm trigger --action=add --subsystem-match=usb
    note "If something still wakes the computer, check the BIOS/UEFI wake-on-USB setting."
}

task_fonts() {
    write_file /etc/fonts/local.conf <<'XML'
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
<fontconfig>
  <match target="font">
    <edit name="antialias" mode="assign"><bool>true</bool></edit>
    <edit name="hinting" mode="assign"><bool>true</bool></edit>
    <edit name="hintstyle" mode="assign"><const>hintslight</const></edit>
    <edit name="rgba" mode="assign"><const>rgb</const></edit>
    <edit name="lcdfilter" mode="assign"><const>lcddefault</const></edit>
  </match>
</fontconfig>
XML
    if [[ $DESKTOP == cinnamon ]]; then
        local s=org.cinnamon.settings-daemon.plugins.xsettings
        gset $s antialiasing "'rgba'"
        gset $s hinting "'slight'"
        gset $s rgba-order "'rgb'"
    elif [[ $DESKTOP == gnome ]]; then
        local s=org.gnome.desktop.interface
        gset $s font-antialiasing "'rgba'"
        gset $s font-hinting "'slight'"
        gset $s font-rgba-order "'rgb'"
    elif [[ $DESKTOP == kde ]]; then
        kset kdeglobals General XftAntialias true
        kset kdeglobals General XftHintStyle hintslight
        kset kdeglobals General XftSubPixel rgb
    fi
    as_root fc-cache -f
    note "Font smoothing assumes a normal (RGB stripe) screen; log out to see the change."
}

task_heic() {
    case $DISTRO_FAMILY in
        debian) pkg_install heif-gdk-pixbuf heif-thumbnailer ;;
        arch) pkg_install libheif ;;
        fedora)
            pkg_install libheif heif-pixbuf-loader
            note "Fedora needs RPM Fusion's libheif-freeworld to open iPhone (HEVC) photos." ;;
        suse) pkg_install libheif1 gdk-pixbuf-loader-libheif ;;
    esac
}

task_drive_tools() {
    pkg_install gparted gnome-disk-utility smartmontools ncdu exfatprogs "$(pkg_pick ntfs-3g ntfs-3g ntfs-3g ntfs-3g)" dosfstools
}
