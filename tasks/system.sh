# shellcheck shell=bash

tool update "Update system" pkg
task common-tools "System" "Install common utilities (net-tools, curl, git, htop...)" pkg
task needrestart "System" "Install needrestart" pkg
task ssh-server "System" "Install and enable SSH server" pkg
task ssh-root "System" "Allow root login over SSH (security risk)" pkg 0
task firewall "System" "Install and enable firewall (ufw)" pkg
tool hostname "Change computer name"
tool ntp "Time sync and time zone"
task guest-agent "System" "Install VM guest agent (Proxmox/QEMU, VMware...)" pkg

task_update() {
    case $DISTRO_FAMILY in
        debian) pkg_refresh; as_root env DEBIAN_FRONTEND=noninteractive apt-get upgrade -y ;;
        arch) as_root pacman -Syu --noconfirm ;;
        fedora) as_root dnf upgrade -y ;;
        suse)
            if [[ $DISTRO_ID == *tumbleweed* ]]; then as_root zypper --non-interactive dup
            else as_root zypper --non-interactive update; fi ;;
    esac
    if have flatpak; then as_root flatpak update -y --noninteractive; fi
}

task_common_tools() {
    local dns
    dns=$(pkg_pick dnsutils bind bind-utils bind-utils)
    pkg_install net-tools curl wget git htop vim nano zip unzip rsync tree lsof pciutils usbutils "$dns"
}

task_needrestart() { pkg_install needrestart; }

_ssh_service() { [[ $DISTRO_FAMILY == debian ]] && echo ssh || echo sshd; }

task_ssh_server() {
    pkg_install "$(pkg_pick openssh-server openssh openssh-server openssh)"
    svc_enable "$(_ssh_service)"
}

task_ssh_root() {
    have sshd || [[ -x /usr/sbin/sshd ]] || ((LH_DRY)) || skip "no SSH server; also select 'ssh-server'"
    local mode
    choose "How may root log in over SSH?" "SSH keys only (safer)" "Password or keys" || skip "cancelled"
    if [[ $REPLY == "SSH keys only (safer)" ]]; then mode=prohibit-password; else mode=yes; fi

    local main="$LH_SYSROOT/etc/ssh/sshd_config"
    local dropin="/etc/ssh/sshd_config.d/00-linux-helpers.conf"
    # sshd keeps the first value it reads, hence "00-" and the Include on top.
    if [[ -f $main ]] && ! grep -Eq '^\s*Include\s+.*sshd_config\.d/' "$main"; then
        { echo "Include /etc/ssh/sshd_config.d/*.conf"; cat "$main"; } | write_file /etc/ssh/sshd_config
    fi
    write_file "$dropin" <<CONF
PermitRootLogin $mode
CONF
    if ! as_root sshd -t; then
        as_root rm -f "$LH_SYSROOT$dropin"
        warn "sshd rejected the config; change reverted"
        return 1
    fi
    as_root systemctl try-restart "$(_ssh_service)"
    if [[ $mode == yes ]] && ((!LH_DRY)); then
        note "Root needs a password for this to work. Set one with: sudo passwd root"
    fi
}

task_firewall() {
    if systemctl is-active --quiet firewalld 2>/dev/null; then
        skip "firewalld is already running; two firewalls would conflict"
    fi
    pkg_install ufw
    # Allow SSH first so enabling the firewall cannot lock you out.
    if has_task ssh-server || have sshd || [[ -x /usr/sbin/sshd ]]; then
        local port ports
        ports=$(as_root sshd -T 2>/dev/null | awk '$1 == "port" {print $2}') || ports=""
        ((LH_DRY)) && ports=""
        for port in ${ports:-22}; do as_root ufw allow "$port/tcp"; done
    fi
    as_root ufw --force enable
    as_root systemctl enable ufw
}

task_hostname() {
    local old new
    old=$(hostname 2>/dev/null || cat /etc/hostname)
    ask "New computer name" "$old" || skip "cancelled"
    new=$REPLY
    [[ $new != "$old" ]] || skip "name unchanged"
    [[ $new =~ ^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$ ]] || { warn "Letters, digits and hyphens only"; return 1; }
    as_root hostnamectl set-hostname "$new"
    local hosts="$LH_SYSROOT/etc/hosts"
    if grep -q '^127\.0\.1\.1' "$hosts"; then
        sed "s/^127\.0\.1\.1.*/127.0.1.1\t$new/" "$hosts" | write_file /etc/hosts
    else
        { cat "$hosts"; printf '127.0.1.1\t%s\n' "$new"; } | write_file /etc/hosts
    fi
    needs_reboot "The new computer name shows everywhere after a restart."
    note "Log out or reboot for the new name to show everywhere."
}

task_ntp() {
    local zone servers
    zone=$(timedatectl show -p Timezone --value 2>/dev/null || echo UTC)
    ask "Time zone (e.g. America/Chicago)" "$zone" || skip "cancelled"
    if [[ $REPLY != "$zone" ]]; then
        [[ -f /usr/share/zoneinfo/$REPLY ]] || { warn "Unknown time zone: $REPLY"; return 1; }
        as_root timedatectl set-timezone "$REPLY"
    fi
    ask_suggest "NTP servers, space separated (empty keeps the distro defaults)" \
        "NTP Pool=0.pool.ntp.org 1.pool.ntp.org 2.pool.ntp.org 3.pool.ntp.org" \
        "Cloudflare=time.cloudflare.com" \
        "Google=time.google.com" \
        "NIST (US)=time.nist.gov" \
        "Microsoft=time.windows.com" || skip "cancelled"
    servers=$REPLY
    [[ $servers =~ ^[a-zA-Z0-9.:\ -]*$ ]] || { warn "Invalid server list"; return 1; }
    if systemctl is-active --quiet chronyd 2>/dev/null || systemctl is-active --quiet chrony 2>/dev/null; then
        if [[ -n $servers ]]; then
            local dir=/etc/chrony/conf.d s
            [[ $DISTRO_FAMILY == debian ]] || { warn "chrony is in use: add your servers to /etc/chrony.conf"; return 1; }
            for s in $servers; do echo "server $s iburst prefer"; done | write_file "$dir/linux-helpers.conf"
            as_root systemctl restart chrony
        fi
    else
        if ! systemctl list-unit-files systemd-timesyncd.service 2>/dev/null | grep -q timesyncd; then
            pkg_install systemd-timesyncd
        fi
        if [[ -n $servers ]]; then
            write_file /etc/systemd/timesyncd.conf.d/linux-helpers.conf <<CONF
[Time]
NTP=$servers
CONF
        fi
        svc_enable systemd-timesyncd
        as_root systemctl restart systemd-timesyncd
    fi
    as_root timedatectl set-ntp true
}

task_guest_agent() {
    local virt
    virt=$(systemd-detect-virt 2>/dev/null) || true
    case ${virt:-none} in
        kvm|qemu)
            pkg_install qemu-guest-agent
            as_root systemctl start qemu-guest-agent || true
            note "Proxmox: also enable VM > Options > QEMU Guest Agent, then shut down and start the VM." ;;
        vmware)
            pkg_install open-vm-tools
            svc_enable "$([[ $DISTRO_FAMILY == debian ]] && echo open-vm-tools || echo vmtoolsd)" ;;
        oracle) pkg_install "$(pkg_pick virtualbox-guest-utils virtualbox-guest-utils virtualbox-guest-additions virtualbox-guest-tools)" ;;
        microsoft) pkg_install "$(pkg_pick hyperv-daemons hyperv hyperv-daemons hyper-v)" ;;
        *) skip "not a supported virtual machine (detected: ${virt:-none})" ;;
    esac
}
