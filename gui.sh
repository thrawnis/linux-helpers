#!/usr/bin/env bash
# Installs whatever the desktop window needs (if anything), then opens it.
# shellcheck disable=SC1091
set -uo pipefail

LH_ROOT=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)
source "$LH_ROOT/lib/common.sh"
source "$LH_ROOT/lib/pkg.sh"

gtk_ready() {
    python3 -c 'import gi; gi.require_version("Gtk", "3.0"); from gi.repository import Gtk' >/dev/null 2>&1
}

# The window can be shown without pkexec, but it cannot make changes without it.
ready() { gtk_ready && { ((EUID == 0)) || have pkexec; }; }

fail() {
    echo "$1" >&2
    have zenity && zenity --error --text="$1" >/dev/null 2>&1
    exit 1
}

install_requirements() {
    # sudo needs somewhere to ask for your password.
    [[ -t 0 ]] || ((EUID == 0)) || fail "First run needs to install packages. Open a terminal and run: $LH_ROOT/gui.sh"
    echo "Installing what the window needs (you may be asked for your password)..."
    if ! gtk_ready; then
        case $DISTRO_FAMILY in
            debian) pkg_install python3 python3-gi gir1.2-gtk-3.0 ;;
            arch) pkg_install python python-gobject gtk3 ;;
            fedora) pkg_install python3 python3-gobject gtk3 ;;
            suse) pkg_install python3 python3-gobject python3-gobject-Gdk typelib-1_0-Gtk-3_0 ;;
            *) fail "Unsupported distro. Install Python 3, PyGObject and GTK 3, then run this again." ;;
        esac
    fi
    if ((EUID != 0)) && ! have pkexec; then
        case $DISTRO_FAMILY in
            debian) pkg_install pkexec || pkg_install policykit-1 ;;
            *) pkg_install polkit ;;
        esac
    fi
}

detect_system
if ! ready; then
    install_requirements
    hash -r
    if ! ready; then
        hint=""
        [[ $DISTRO_FAMILY == arch ]] && hint=" Update the system first (sudo pacman -Syu), then try again."
        fail "Could not install everything the window needs.$hint"
    fi
fi

exec "$LH_ROOT/linux-helpers" --gui
