# shellcheck shell=bash
# Hibernation is registered first: the lid and power button tasks rely on it.

task suspend "Power" "Enable standby/suspend"
task hibernate "Power" "Enable hibernation (edits swap and boot loader)" "" 0
tool power-settings "Open power settings" cinnamon,gnome,kde 0
task power-button-hibernate "Power" "Power button and lid close hibernate" "" 0
task power-button-off "Power" "Disable physical power button" "" 0

# Did not work on real hardware (Mint, kernel 7.0); off until it does.
# The power button item goes with it, as it would set the lid to hibernate.
turn_off hibernate "turned off until it works reliably"
turn_off power-button-hibernate "turned off along with hibernation"

task_suspend() {
    as_root systemctl unmask sleep.target suspend.target
    if [[ -r /sys/power/state ]] && ! grep -Eq 'mem|freeze|standby' /sys/power/state; then
        warn "The kernel reports no suspend support on this hardware"
    fi
}

_swap_on_disk() { swapon --show=NAME,TYPE,SIZE --noheadings --bytes 2>/dev/null | grep -v zram; }

# Names of running programs holding "secret memory" (memfd_secret). While any
# does, the kernel refuses to hibernate. Password managers are the usual ones.
_secretmem_users() {
    local proc="$LH_SYSROOT/proc" path
    # Other users' programs cannot be read without root; that is not a failure.
    {
        grep -ls secretmem "$proc"/[0-9]*/maps || true
        find "$proc"/[0-9]*/fd -lname '*secretmem*' 2>/dev/null || true
    } | while IFS= read -r path; do
        path=${path#"$proc"/}
        cat "$proc/${path%%/*}/comm" 2>/dev/null || true
    done | sort -u | paste -sd, -
}

# Sets the kernel command line so the next boot finds the hibernation image.
_set_resume_args() {
    local args=$1 grub="$LH_SYSROOT/etc/default/grub"
    local limine="$LH_SYSROOT/etc/default/limine" sdboot="$LH_SYSROOT/etc/sdboot-manage.conf"
    # Limine and sdboot-manage are CachyOS defaults; check them before GRUB,
    # whose config file can exist without GRUB being the boot loader.
    if [[ -f $limine ]]; then
        { grep -v 'linux-helpers-resume' "$limine"
          echo "KERNEL_CMDLINE[default]+=\" $args\" # linux-helpers-resume"
        } | write_file /etc/default/limine
        if have limine-mkinitcpio; then as_root limine-mkinitcpio
        elif have limine-update; then as_root limine-update
        else warn "Run your Limine update command so the new options apply"; fi
    elif [[ -f $sdboot ]] && have sdboot-manage; then
        sed -E '/^LINUX_OPTIONS=/{
            s/ *resume(_offset)?=[^ "]*//g
            s/ *secretmem\.enable=[^ "]*//g
            s/"$/ '"$args"'"/
        }' "$sdboot" | write_file /etc/sdboot-manage.conf
        grep -q '^LINUX_OPTIONS="' "$sdboot" || { warn "No LINUX_OPTIONS in $sdboot; add: $args"; return 1; }
        as_root sdboot-manage gen
    elif [[ -f $grub ]]; then
        # Drop any earlier resume settings, then add ours.
        sed -E '/^GRUB_CMDLINE_LINUX_DEFAULT=/{
            s/ *resume(_offset)?=[^ "'\'']*//g
            s/ *secretmem\.enable=[^ "'\'']*//g
            s/(["'\''])$/ '"$args"'\1/
        }' "$grub" | write_file /etc/default/grub
        grep -q '^GRUB_CMDLINE_LINUX_DEFAULT=' "$grub" || { warn "No GRUB_CMDLINE_LINUX_DEFAULT in $grub; add: $args"; return 1; }
        if have update-grub; then as_root update-grub
        elif have grub-mkconfig; then as_root grub-mkconfig -o /boot/grub/grub.cfg
        else as_root grub2-mkconfig -o /boot/grub2/grub.cfg
        fi
    else
        note "No supported boot loader config was found. Add this to your boot loader's kernel options yourself: $args"
    fi
}

_rebuild_initramfs() {
    local uuid=$1
    if have update-initramfs; then
        echo "RESUME=UUID=$uuid" | write_file /etc/initramfs-tools/conf.d/resume
        as_root update-initramfs -u
    elif have mkinitcpio; then
        local conf="$LH_SYSROOT/etc/mkinitcpio.conf"
        # The systemd hook handles resume already; busybox setups need "resume".
        if grep -q '^HOOKS=' "$conf" && ! grep -Eq '^HOOKS=.*\b(systemd|resume)\b' "$conf"; then
            sed -E '/^HOOKS=/s/\bfilesystems\b/filesystems resume/' "$conf" | write_file /etc/mkinitcpio.conf
        fi
        as_root mkinitcpio -P
    elif have dracut; then
        echo 'add_dracutmodules+=" resume "' | write_file /etc/dracut.conf.d/linux-helpers-resume.conf
        as_root dracut --regenerate-all --force
    else
        warn "Unknown initramfs tool; resume may not work"
    fi
}

task_hibernate() {
    if have mokutil && mokutil --sb-state 2>/dev/null | grep -q enabled; then
        skip "Secure Boot is on, and the kernel then blocks hibernation"
    fi
    local holders
    holders=$(_secretmem_users)
    # Those programs hide hibernation support while they run.
    if [[ -z $holders && -r /sys/power/state ]] && ! grep -q disk /sys/power/state; then
        skip "the kernel reports no hibernation support (common in VMs and containers)"
    fi
    confirm "Hibernation changes swap, boot loader and initramfs. Continue?" || skip "cancelled"

    local ram need dev="" name type size uuid offset="" args swapfile=/swapfile replace=0
    ram=$(awk '/^MemTotal:/ {print $2 * 1024}' /proc/meminfo)
    need=$((ram * 95 / 100))

    while read -r name type size; do
        [[ $type == partition ]] && ((size >= need)) && { dev=$name; break; }
    done < <(_swap_on_disk || true)

    if [[ -n $dev ]]; then
        uuid=$(as_root blkid -s UUID -o value "$dev")
        ((LH_DRY)) && uuid=DRY-RUN-UUID
        args="resume=UUID=$uuid"
    else
        local fstype gib
        fstype=$(findmnt -no FSTYPE /)
        gib=$(((ram + 1073741823) / 1073741824 + 1))
        [[ $fstype == btrfs ]] && swapfile=/swap/swapfile
        if ! swapon --show=NAME --noheadings | grep -qx "$swapfile"; then
            [[ ! -e $swapfile ]] || { warn "$swapfile exists but is not active; check it first"; return 1; }
            (($(df --output=avail -B1G / | tail -1) > gib + 2)) || skip "not enough free disk space for a ${gib}G swap file"
        elif (($(stat -c %s "$swapfile") < need)); then
            confirm "$swapfile is smaller than your RAM. Replace it with a ${gib}G one?" ||
                skip "the swap file is too small to hibernate"
            (($(df --output=avail -B1G / | tail -1) + $(stat -c %s "$swapfile") / 1073741824 > gib + 2)) ||
                skip "not enough free disk space for a ${gib}G swap file"
            as_root swapoff "$swapfile"
            as_root rm "$swapfile"
            replace=1
        fi
        if [[ ! -e $swapfile ]] || ((replace)); then
            info "Creating a ${gib}G swap file (size of RAM plus 1G)"
            if [[ $fstype == btrfs ]]; then
                [[ -d /swap ]] || as_root btrfs subvolume create /swap
                as_root btrfs filesystem mkswapfile --size "${gib}g" "$swapfile"
            else
                as_root dd if=/dev/zero of="$swapfile" bs=1M count=$((gib * 1024)) status=none
                as_root chmod 600 "$swapfile"
                as_root mkswap "$swapfile"
            fi
            as_root swapon "$swapfile"
        fi
        if ! grep -Eq "^${swapfile}[[:space:]]" "$LH_SYSROOT/etc/fstab"; then
            { cat "$LH_SYSROOT/etc/fstab"; echo "$swapfile none swap defaults 0 0"; } | write_file /etc/fstab
        fi
        uuid=$(findmnt -no UUID -T /)
        if ((LH_DRY)); then
            offset=DRY-RUN-OFFSET
        elif [[ $fstype == btrfs ]]; then
            offset=$(as_root btrfs inspect-internal map-swapfile -r "$swapfile" | tail -1)
        else
            offset=$(as_root filefrag -v "$swapfile" | awk '$1 == "0:" {sub(/\.\./, "", $4); print $4}' | tail -1)
        fi
        [[ -n $offset ]] || { warn "Could not find the swap file offset"; return 1; }
        args="resume=UUID=$uuid resume_offset=$offset"
    fi

    if grep -qs 'secretmem\.enable=0' "$LH_SYSROOT/proc/cmdline"; then
        args+=" secretmem.enable=0"   # chosen on an earlier run
    elif [[ -n $holders ]]; then
        if confirm "$holders uses protected memory, which blocks hibernation. Turn that feature off at startup? Passwords and keys in memory lose some protection."; then
            args+=" secretmem.enable=0"
        else
            note "Hibernation will not work while $holders is running; quit it first."
        fi
    fi
    _set_resume_args "$args"
    _rebuild_initramfs "$uuid"
    write_file /etc/polkit-1/rules.d/10-linux-helpers-hibernate.rules <<'RULES'
// Show "Hibernate" to users who are logged in at the machine.
polkit.addRule(function(action, subject) {
    if ((action.id == "org.freedesktop.login1.hibernate" ||
         action.id == "org.freedesktop.login1.hibernate-multiple-sessions") &&
        subject.local && subject.active) {
        return polkit.Result.YES;
    }
});
RULES
    # Older polkit (Mint 21, Ubuntu 22.04) ignores rules.d and reads these.
    if [[ -d $LH_SYSROOT/etc/polkit-1/localauthority ]]; then
        write_file /etc/polkit-1/localauthority/50-local.d/linux-helpers-hibernate.pkla <<'PKLA'
[Show Hibernate to logged-in users]
Identity=unix-user:*
Action=org.freedesktop.login1.hibernate;org.freedesktop.login1.hibernate-multiple-sessions
ResultActive=yes
PKLA
    fi
    as_root systemctl unmask hibernate.target
    needs_reboot "Hibernation is set up at the next start."
    note "Reboot, then test once with 'systemctl hibernate' while nothing unsaved is open."
}

# Opens the desktop's own Power Management window, as the desktop's user.
task_power_settings() {
    local cmd=()
    case $DESKTOP in
        cinnamon) cmd=(cinnamon-settings power) ;;
        gnome) cmd=(gnome-control-center power) ;;
        kde) cmd=(systemsettings kcm_powerdevilprofilesconfig) ;;
    esac
    if ((!LH_DRY)); then
        [[ -n ${DISPLAY:-}${WAYLAND_DISPLAY:-} ]] || skip "no graphical session; open it from your desktop"
        have "${cmd[0]}" || skip "${cmd[0]} is not installed"
    fi
    # Detached, with every output closed, so we do not wait for the window.
    as_user "$TARGET_USER" sh -c 'setsid "$@" >/dev/null 2>&1 3>&- </dev/null &' _ "${cmd[@]}"
}

# _logind ACTION_FOR_BUTTON [ACTION_FOR_LID]
_logind() {
    {
        echo "[Login]"
        echo "HandlePowerKey=$1"
        if [[ -n ${2:-} ]]; then
            echo "HandleLidSwitch=$2"
            echo "HandleLidSwitchExternalPower=$2"
        fi
    } | write_file /etc/systemd/logind.conf.d/90-linux-helpers.conf
    needs_reboot "The power button and lid change needs a restart."
    note "Reboot for the power button / lid change to take full effect."
}

task_power_button_hibernate() {
    if ! has_task hibernate && [[ -z $(_swap_on_disk || true) ]] && ((!LH_DRY)); then
        skip "there is no disk swap, so hibernation would fail; select 'hibernate' too"
    fi
    _logind hibernate hibernate
    case $DESKTOP in
        cinnamon)
            local s=org.cinnamon.settings-daemon.plugins.power
            gset $s button-power "'hibernate'"
            gset $s lid-close-ac-action "'hibernate'"
            gset $s lid-close-battery-action "'hibernate'" ;;
        gnome)
            # GNOME leaves the lid to logind, which is configured above.
            gset org.gnome.settings-daemon.plugins.power power-button-action "'hibernate'" ;;
        kde)
            local profile
            for profile in AC Battery LowBattery; do
                kset powerdevilrc "$profile/SuspendAndShutdown" PowerButtonAction 2
                kset powerdevilrc "$profile/SuspendAndShutdown" LidAction 2
            done ;;
    esac
}

task_power_button_off() {
    _logind ignore
    case $DESKTOP in
        cinnamon) gset org.cinnamon.settings-daemon.plugins.power button-power "'nothing'" ;;
        gnome) gset org.gnome.settings-daemon.plugins.power power-button-action "'nothing'" ;;
        kde)
            local profile
            for profile in AC Battery LowBattery; do
                kset powerdevilrc "$profile/SuspendAndShutdown" PowerButtonAction 0
            done ;;
    esac
    note "Holding the power button still forces power off; that is done by the hardware."
}
