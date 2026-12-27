# shellcheck shell=bash
# Package manager wrappers.

# pkg_pick DEBIAN ARCH FEDORA SUSE: the names for this distro.
pkg_pick() {
    case $DISTRO_FAMILY in
        debian) echo "$1" ;;
        arch) echo "$2" ;;
        fedora) echo "$3" ;;
        suse) echo "$4" ;;
    esac
}

pkg_refresh() {
    # Arch is deliberately left out: refreshing without upgrading breaks it.
    [[ $DISTRO_FAMILY == debian ]] || return 0
    once apt-update || return 0
    as_root apt-get update
}

pkg_exists() {
    ((LH_DRY)) && return 0
    case $DISTRO_FAMILY in
        debian) apt-cache show "$1" >/dev/null 2>&1 ;;
        arch) pacman -Si "$1" >/dev/null 2>&1 || pacman -Qq "$1" >/dev/null 2>&1 ;;
        fedora) dnf -q list "$1" >/dev/null 2>&1 ;;
        suse) zypper -q info "$1" 2>/dev/null | grep -q '^Version' ;;
        *) return 1 ;;
    esac
}

# Installs what it can, reports what it cannot.
pkg_install() {
    local p want=() missing=()
    pkg_refresh
    for p in "$@"; do
        if pkg_exists "$p"; then want+=("$p"); else missing+=("$p"); fi
    done
    ((${#missing[@]})) && problem "Not in your repositories: ${missing[*]}"
    ((${#want[@]})) || return 1
    case $DISTRO_FAMILY in
        debian) as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y "${want[@]}" ;;
        arch) as_root pacman -S --needed --noconfirm "${want[@]}" ;;
        fedora) as_root dnf install -y "${want[@]}" ;;
        suse) as_root zypper --non-interactive install "${want[@]}" ;;
        *) return 1 ;;
    esac
}

flatpak_install() {
    have flatpak || pkg_install flatpak
    as_root flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    as_root flatpak install -y --noninteractive flathub "$1"
    note "If a new Flatpak app is missing from the menu, run 'Always list Flatpak apps in the app menu', or log out and in."
}

svc_enable() { as_root systemctl enable --now "$1"; }
