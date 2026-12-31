# shellcheck shell=bash
# System snapshots and automatic updates.

task snapshots "System" "Set up system snapshots (roll back after a bad change)" pkg
task auto-updates "System" "Install updates automatically" pkg 0
tool snapshot-now "Take a system snapshot now" pkg

_TS_CONFIG=/etc/timeshift/timeshift.json

_snapper_ready() { [[ -e $LH_SYSROOT/etc/snapper/configs/root ]]; }

task_snapshots() {
    if _snapper_ready; then
        note "Snapper already takes snapshots on this system (CachyOS sets it up); left as it is."
        return 0
    fi
    pkg_install timeshift
    if [[ $DISTRO_FAMILY == arch ]]; then pkg_install cronie; svc_enable cronie; fi

    if grep -Eqs '"backup_device_uuid" *: *"[^"]+"' "$LH_SYSROOT$_TS_CONFIG"; then
        note "Timeshift is already configured; its settings were not changed."
        return 0
    fi
    local uuid btrfs=false
    uuid=$(findmnt -no UUID /) || true
    if [[ -z $uuid ]]; then
        ((LH_DRY)) || skip "could not identify the system drive; set Timeshift up from the menu"
        uuid=SYSTEM-DRIVE
    fi
    # Btrfs snapshots are instant but need the usual "@" subvolume layout.
    [[ $(findmnt -no FSTYPE /) == btrfs && $(findmnt -no SOURCE /) == *'[/@]' ]] && btrfs=true
    write_file "$_TS_CONFIG" <<JSON
{
  "backup_device_uuid" : "$uuid",
  "do_first_run" : "false",
  "btrfs_mode" : "$btrfs",
  "schedule_weekly" : "true",
  "schedule_daily" : "false",
  "schedule_boot" : "false",
  "count_weekly" : "3"
}
JSON
    write_file /etc/cron.d/timeshift-hourly <<'CRON'
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin
MAILTO=""
0 * * * * root timeshift --check --scripted
CRON
    note "Weekly snapshots are kept (3 of them), on the system drive. Your personal files are not included."
    if confirm "Take the first snapshot now? It can take several minutes and several GB of space."; then
        as_root timeshift --create --scripted --comments "linux-helpers"
    fi
}

task_snapshot_now() {
    if _snapper_ready; then
        as_root snapper -c root create --description "linux-helpers"
    elif have timeshift; then
        as_root timeshift --create --scripted --comments "linux-helpers"
    else
        skip "run 'Set up system snapshots' first"
    fi
}

task_auto_updates() {
    [[ $DISTRO_FAMILY != debian ]] || mark_ours auto-updates
    if [[ $DISTRO_ID == linuxmint ]]; then
        # Mint has its own updater; the Debian package would do nothing here.
        have mintupdate-automation || ((LH_DRY)) || skip "Mint's Update Manager is not installed"
        as_root mintupdate-automation upgrade enable
        note "Mint installs all updates automatically; change this in Update Manager > Preferences > Automation."
    elif [[ $DISTRO_FAMILY == debian ]]; then
        pkg_install unattended-upgrades
        write_file /etc/apt/apt.conf.d/20auto-upgrades <<'APT'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT
        note "Security updates now install automatically."
    else
        skip "not recommended here; use 'Update system' regularly instead"
    fi
}
