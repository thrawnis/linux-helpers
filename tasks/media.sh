# shellcheck shell=bash
# Codecs, graphics driver, printing and night light.

task codecs "Display" "Media codecs (MP3, H.264 video, DVDs)" pkg
task nvidia "Hardware" "Install the NVIDIA graphics driver" pkg 0
task printing "Hardware" "Printer and scanner support" pkg
task night-light "Display" "Night light (warmer colours in the evening)" cinnamon,gnome,kde

task_codecs() {
    pkg_refresh
    case $DISTRO_FAMILY in
        debian)
            if [[ $DISTRO_ID == linuxmint ]]; then
                pkg_install mint-meta-codecs
            else
                pkg_install gstreamer1.0-libav gstreamer1.0-plugins-bad gstreamer1.0-plugins-ugly libavcodec-extra
                if ((LH_DRY)) || pkg_exists libdvd-pkg; then
                    pkg_install libdvd-pkg
                    as_root env DEBIAN_FRONTEND=noninteractive dpkg-reconfigure libdvd-pkg
                fi
            fi ;;
        arch) pkg_install ffmpeg gst-libav gst-plugins-good gst-plugins-bad gst-plugins-ugly libdvdcss ;;
        *) skip "codecs need extra repositories here; see your distro's instructions" ;;
    esac
}

_has_nvidia() {
    local dev
    for dev in "$LH_SYSROOT"/sys/bus/pci/devices/*; do
        [[ $(cat "$dev/vendor" 2>/dev/null) == 0x10de && $(cat "$dev/class" 2>/dev/null) == 0x03* ]] && return 0
    done
    return 1
}

task_nvidia() {
    _has_nvidia || skip "no NVIDIA graphics card found"
    confirm "Install the NVIDIA driver? If the screen stays black afterwards you will need a snapshot or recovery mode." ||
        skip "you chose not to install it"
    case $DISTRO_FAMILY in
        debian)
            pkg_refresh
            if have ubuntu-drivers || pkg_exists ubuntu-drivers-common; then
                pkg_install ubuntu-drivers-common
                as_root ubuntu-drivers install
            elif pkg_exists nvidia-driver; then
                pkg_install linux-headers-amd64 nvidia-driver
            else
                skip "enable the contrib and non-free repositories first"
            fi ;;
        arch)
            have chwd || skip "the right package depends on your card; see the Arch wiki page 'NVIDIA'"
            as_root chwd -a ;;   # CachyOS hardware detection
        *) skip "not automated on this distro" ;;
    esac
    needs_reboot "The graphics driver loads after a restart."
    note "If Secure Boot is on, you may be asked to set a password now and confirm it during the restart."
}

task_printing() {
    pkg_refresh
    case $DISTRO_FAMILY in
        debian) pkg_install cups system-config-printer sane-utils simple-scan avahi-daemon ;;
        arch) pkg_install cups system-config-printer sane simple-scan avahi ;;
        fedora|suse) pkg_install cups system-config-printer sane-backends simple-scan avahi ;;
    esac
    svc_enable cups
    svc_enable avahi-daemon
}

task_night_light() {
    case $DESKTOP in
        cinnamon)
            gs_has org.cinnamon.settings-daemon.plugins.color night-light-enabled ||
                skip "this Cinnamon version has no Night Light"
            gset org.cinnamon.settings-daemon.plugins.color night-light-enabled true ;;
        gnome) gset org.gnome.settings-daemon.plugins.color night-light-enabled true ;;
        kde)
            kset kwinrc NightColor Active true
            note "Log out and in for Night Light to start." ;;
    esac
}
