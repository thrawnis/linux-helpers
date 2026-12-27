# shellcheck shell=bash
# Native packages where the distro or vendor ships them, Flatpak otherwise.

task app-7zip "Apps" "7-Zip" pkg
task app-audacity "Apps" "Audacity" pkg
task app-bambu "Apps" "Bambu Studio (Flatpak)" pkg
task app-brave "Apps" "Brave Origin" pkg
task app-discover "Apps" "Discover software center" pkg
task app-docker "Apps" "Docker and Docker Compose" pkg
task drive-tools "Apps" "Drive and partition utilities" pkg
task app-libreoffice "Apps" "LibreOffice" pkg
task app-makemkv "Apps" "MakeMKV (Flatpak)" pkg
task app-bedrock "Apps" "Minecraft Bedrock (unofficial launcher, Flatpak)" pkg
task app-minecraft "Apps" "Minecraft Java launcher (Flatpak)" pkg
task app-plex "Apps" "Plex desktop client (Flatpak)" pkg
task app-snapmaker "Apps" "Snapmaker Orca (official GitHub release)" pkg
task app-synology "Apps" "Synology Drive Client (Flatpak)" pkg
task app-discord "Apps" "Discord (Flatpak)" pkg
task app-steam "Apps" "Steam (Flatpak)" pkg
task app-vlc "Apps" "VLC media player" pkg
task app-vscode "Apps" "Visual Studio Code" pkg

# Some Arch-based distros (CachyOS, EndeavourOS) ship AUR-style packages.
_arch_or_flatpak() {
    if ((!LH_DRY)) && pkg_exists "$1"; then pkg_install "$1"; else flatpak_install "$2"; fi
}

task_app_discover() {
    pkg_install "$(pkg_pick plasma-discover discover plasma-discover discover6)"
}

_fetch() {   # _fetch URL SYSTEM_PATH
    local tmp
    if ((LH_DRY)); then info "would download $1 to $2"; return 0; fi
    tmp=$(mktemp)
    curl -fsSL "$1" -o "$tmp"
    write_file "$2" <"$tmp"
    rm -f "$tmp"
}

# Brave Origin comes from the same repository as Brave. There is no Flatpak.
task_app_brave() {
    case $DISTRO_FAMILY in
        debian)
            have curl || pkg_install curl
            local base=https://brave-browser-apt-release.s3.brave.com
            _fetch $base/brave-browser-archive-keyring.gpg /usr/share/keyrings/brave-browser-archive-keyring.gpg
            _fetch $base/brave-browser.sources /etc/apt/sources.list.d/brave-browser-release.sources
            forget apt-update
            pkg_install brave-origin ;;
        fedora)
            _fetch https://brave-browser-rpm-release.s3.brave.com/brave-browser.repo /etc/yum.repos.d/brave-browser.repo
            pkg_install brave-origin ;;
        arch) _brave_origin_arch ;;
        *) skip "no automatic install here; see https://brave.com/origin/linux/" ;;
    esac
}

# CachyOS carries the package; plain Arch only has it in the AUR.
_brave_origin_arch() {
    if ((!LH_DRY)) && pkg_exists brave-origin-bin; then pkg_install brave-origin-bin; return; fi
    local helper
    helper=$(command -v paru || command -v yay) ||
        skip "brave-origin-bin is in the AUR; install paru or yay first"
    # AUR helpers refuse to run as root and ask their own questions.
    if ((LH_GUI)) || [[ ! -t 0 ]]; then
        skip "brave-origin-bin is in the AUR; run this from the terminal menu, or: ${helper##*/} -S brave-origin-bin"
    fi
    as_user "$TARGET_USER" "$helper" -S --needed brave-origin-bin
}

# The distro's own packages: they update with the system and work on every
# release, including Mint, which Docker's repository does not list by name.
task_app_docker() {
    case $DISTRO_FAMILY in
        debian)
            pkg_refresh
            local compose=docker-compose
            pkg_exists docker-compose-v2 && compose=docker-compose-v2
            pkg_install docker.io "$compose" ;;
        arch) pkg_install docker docker-compose docker-buildx ;;
        fedora) pkg_install moby-engine docker-compose ;;
        suse) pkg_install docker docker-compose ;;
    esac
    svc_enable docker
    if [[ $TARGET_USER != root ]] &&
        confirm "Let $TARGET_USER run docker without sudo? This gives that account full administrator power."; then
        as_root usermod -aG docker "$TARGET_USER"
        note "Log out and back in before running docker without sudo."
    fi
    note "Ports that Docker publishes are reachable even when the ufw firewall blocks them."
}

task_app_libreoffice() {
    pkg_install "$(pkg_pick libreoffice libreoffice-fresh libreoffice libreoffice)"
}

task_app_vscode() {
    case $DISTRO_FAMILY in
        debian)
            have curl || pkg_install curl
            have gpg || pkg_install gpg
            if ((LH_DRY)); then
                info "would add Microsoft's signing key and apt repository"
            else
                local tmp
                tmp=$(mktemp)
                curl -fsSL https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor >"$tmp"
                write_file /usr/share/keyrings/microsoft.gpg <"$tmp"
                rm -f "$tmp"
            fi
            # Microsoft's own package also manages vscode.sources; use its name.
            write_file /etc/apt/sources.list.d/vscode.sources <<'SRC'
Types: deb
URIs: https://packages.microsoft.com/repos/code
Suites: stable
Components: main
Architectures: amd64,arm64,armhf
Signed-By: /usr/share/keyrings/microsoft.gpg
SRC
            forget apt-update
            pkg_install code ;;
        fedora)
            write_file /etc/yum.repos.d/vscode.repo <<'REPO'
[code]
name=Visual Studio Code
baseurl=https://packages.microsoft.com/yumrepos/vscode
enabled=1
gpgcheck=1
gpgkey=https://packages.microsoft.com/keys/microsoft.asc
REPO
            pkg_install code ;;
        arch) _arch_or_flatpak visual-studio-code-bin com.visualstudio.code ;;
        *) flatpak_install com.visualstudio.code ;;
    esac
}

task_app_audacity() { pkg_install audacity; }

task_app_7zip() {
    case $DISTRO_FAMILY in
        debian)
            pkg_refresh
            if pkg_exists 7zip; then pkg_install 7zip; else pkg_install p7zip-full; fi ;;
        fedora) pkg_install p7zip p7zip-plugins ;;
        *) pkg_install 7zip ;;
    esac
}

task_app_plex() { flatpak_install tv.plex.PlexDesktop; }
task_app_makemkv() { flatpak_install com.makemkv.MakeMKV; }
task_app_bambu() { flatpak_install com.bambulab.BambuStudio; }
task_app_synology() { flatpak_install com.synology.SynologyDrive; }
task_app_minecraft() { flatpak_install com.mojang.Minecraft; }
task_app_bedrock() {
    flatpak_install io.mrarm.mcpelauncher
    note "Bedrock launcher is unofficial and needs a Google account that owns Minecraft for Android."
}

task_app_snapmaker() {
    local releases=https://github.com/Snapmaker/OrcaSlicer/releases
    if ((LH_DRY)); then info "would download the latest Linux build from $releases"; return 0; fi
    have curl || pkg_install curl
    local urls url arch ubuntu="" VERSION_ID=""
    arch=$(uname -m)
    [[ $arch == x86_64 ]] || skip "no automatic download for $arch; see $releases"
    urls=$(curl -fsSL https://api.github.com/repos/Snapmaker/OrcaSlicer/releases/latest |
        grep -o '"browser_download_url": *"[^"]*"' | cut -d'"' -f4)
    urls=$(grep -Ei '\.(appimage|flatpak)$' <<<"$urls" | grep -Eiv 'aarch64|arm64' || true)
    # Some releases publish one AppImage per Ubuntu version.
    [[ -r /etc/upstream-release/lsb-release ]] && ubuntu=$(sed -n 's/^DISTRIB_RELEASE=//p' /etc/upstream-release/lsb-release)
    [[ -n $ubuntu ]] || ubuntu=$(. /etc/os-release && echo "${VERSION_ID:-}")
    url=""
    [[ -n $ubuntu ]] && url=$(grep -i 'appimage$' <<<"$urls" | grep -F "$ubuntu" | head -1 || true)
    [[ -n $url ]] || url=$(grep -i 'appimage$' <<<"$urls" | tail -1 || true)
    [[ -n $url ]] || url=$(head -1 <<<"$urls")
    [[ -n $url ]] || skip "no Linux build found; download it from $releases"

    local tmp
    tmp=$(mktemp -d)
    info "Downloading $url"
    curl -fL --progress-bar "$url" -o "$tmp/pkg"
    if [[ ${url,,} == *.flatpak ]]; then
        have flatpak || pkg_install flatpak
        as_root flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
        as_root flatpak install -y --noninteractive --bundle "$tmp/pkg"
    else
        # AppImages need the FUSE 2 library.
        pkg_install "$(pkg_pick libfuse2t64 fuse2 fuse-libs libfuse2)" || pkg_install libfuse2 || true
        as_root install -Dm755 "$tmp/pkg" /opt/snapmaker-orca/SnapmakerOrca.AppImage
        write_file /usr/share/applications/snapmaker-orca.desktop <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Snapmaker Orca
Exec=/opt/snapmaker-orca/SnapmakerOrca.AppImage %F
Icon=applications-engineering
Categories=Graphics;Engineering;
DESKTOP
    fi
    rm -rf "$tmp"
}

task_drive_tools() {
    pkg_install gparted gnome-disk-utility smartmontools ncdu exfatprogs "$(pkg_pick ntfs-3g ntfs-3g ntfs-3g ntfs-3g)" dosfstools
}

task_app_discord() { flatpak_install com.discordapp.Discord; }
task_app_steam() { flatpak_install com.valvesoftware.Steam; }
task_app_vlc() {
    pkg_refresh
    pkg_install vlc
    # Arch split VLC's plugins into separate packages.
    if [[ $DISTRO_FAMILY == arch ]] && pkg_exists vlc-plugins-all; then pkg_install vlc-plugins-all; fi
}
