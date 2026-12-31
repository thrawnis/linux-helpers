#!/usr/bin/env bash
# Safe to run anywhere: everything happens in a temporary directory with
# stand-in commands. Nothing on the machine is changed.
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export LH_LOG_DIR="$T/logs"
fails=0
check() { if "${@:2}" >/dev/null 2>&1; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails+1)); fi; }

# distro detection
for d in debian:debian linuxmint:debian arch:arch cachyos:arch fedora:fedora; do
    like=""; [[ ${d%:*} == cachyos ]] && like=arch; [[ ${d%:*} == linuxmint ]] && like="ubuntu debian"
    printf 'ID=%s\nID_LIKE="%s"\n' "${d%:*}" "$like" >"$T/os"
    out=$(LH_OS_RELEASE="$T/os" "$ROOT/linux-helpers" --porcelain | head -1 | cut -f3)
    check "detects ${d%:*} as ${d#*:}" test "$out" = "${d#*:}"
done

check "conflicting power tasks are refused" bash -c \
    "! '$ROOT/linux-helpers' --dry-run --run power-button-off,power-button-hibernate"
check "unknown task is refused" bash -c "! '$ROOT/linux-helpers' --dry-run --run nope"

# Stand-ins: sudo runs the command unprivileged; system commands only log.
mkdir -p "$T/bin" "$T/sys/etc/default"
printf '#!/bin/sh\n[ "$1" = -v ] && exit 0\n[ "$1" = -n ] && exit 0\nexec "$@"\n' >"$T/bin/sudo"
for c in systemctl mount umount apt-get apt-cache update-grub update-initramfs sdboot-manage limine-mkinitcpio; do
    printf '#!/bin/sh\necho "%s $*" >>"%s/calls"\n' "$c" "$T" >"$T/bin/$c"
done
chmod +x "$T/bin/"*
echo "UUID=abc / ext4 defaults 0 1" >"$T/sys/etc/fstab"

gui() { PATH="$T/bin:$PATH" LH_SYSROOT="$T/sys" LH_GUI=1 "$ROOT/linux-helpers" --run "$1"; }

# Add an SMB share with a space in its path, answering prompts as the GUI would.
printf '%s\n' Add "SMB/CIFS (Windows, NAS)" media "//nas/My Media" /mnt/media n "$(id -un)" bob 'p@ss word' '' Finish |
    gui shares >"$T/out" 2>&1
check "share is written to fstab with escaped space" grep -qF '//nas/My\040Media /mnt/media cifs ' "$T/sys/etc/fstab"
check "password is kept out of fstab" bash -c "! grep -q 'p@ss' '$T/sys/etc/fstab'"
check "credentials file is private" test "$(stat -c %a "$T/sys/etc/linux-helpers/credentials/media" 2>/dev/null)" = 600
printf '%s\n' Remove media y Finish | gui shares >"$T/out" 2>&1
check "share removal restores fstab" test "$(cat "$T/sys/etc/fstab")" = "UUID=abc / ext4 defaults 0 1"

# Kernel options for hibernation on each supported boot loader.
resume_test() {
    PATH="$T/bin:$PATH" LH_SYSROOT="$T/sys" bash -c '
        LH_ROOT=$1
        source "$1/lib/common.sh"; source "$1/lib/pkg.sh"; source "$1/tasks/power.sh"
        _set_resume_args "resume=UUID=new resume_offset=42"' _ "$ROOT"
}
echo 'GRUB_CMDLINE_LINUX_DEFAULT="quiet resume=UUID=old splash"' >"$T/sys/etc/default/grub"
resume_test >/dev/null 2>&1
check "GRUB options replaced" grep -qxF 'GRUB_CMDLINE_LINUX_DEFAULT="quiet splash resume=UUID=new resume_offset=42"' "$T/sys/etc/default/grub"
echo 'LINUX_OPTIONS="quiet"' >"$T/sys/etc/sdboot-manage.conf"
resume_test >/dev/null 2>&1
check "sdboot-manage options added" grep -qxF 'LINUX_OPTIONS="quiet resume=UUID=new resume_offset=42"' "$T/sys/etc/sdboot-manage.conf"
echo 'KERNEL_CMDLINE[default]+="quiet"' >"$T/sys/etc/default/limine"
resume_test >/dev/null 2>&1; resume_test >/dev/null 2>&1
check "Limine options added once" test "$(grep -c resume=UUID=new "$T/sys/etc/default/limine")" = 1

# Wi-Fi dispatcher logic with a fake nmcli.
sed -n "/<<'SCRIPT'/,/^SCRIPT$/p" "$ROOT/tasks/hardware.sh" | sed '1d;$d' >"$T/wifi.sh"
wifi_test() {   # wifi_test ETHERNET_STATE
    printf '#!/bin/sh\ncase "$*" in *device*) echo ethernet:%s;; *) echo "$3" >"%s/radio";; esac\n' "$1" "$T" >"$T/bin/nmcli"
    chmod +x "$T/bin/nmcli"
    PATH="$T/bin:$PATH" sh "$T/wifi.sh" none up
    cat "$T/radio"
}
check "Wi-Fi off when wired" test "$(wifi_test connected)" = off
check "Wi-Fi on when unplugged" test "$(wifi_test unavailable)" = on

# KDE panel centering, if Node is available to run it.
if command -v node >/dev/null; then
    check "KDE centering orders the panel" node "$ROOT/tests/plasma-mock.js" "$ROOT/lib"
fi

# Plasma login script: runs each panel script once, restarting after a reorder.
mkdir -p "$T/plasma" "$T/state"
echo 'one' >"$T/plasma/10-a.js"; echo 'two' >"$T/plasma/31-center-order.js"
for c in busctl systemctl sleep; do
    printf '#!/bin/sh\necho "%s $*" >>"%s/plasma-calls"\n' "$c" "$T" >"$T/bin/$c"; chmod +x "$T/bin/$c"
done
apply() { PATH="$T/bin:$PATH" LH_PLASMA_DIR="$T/plasma" XDG_STATE_HOME="$T/state" bash "$ROOT/lib/plasma-apply"; }
apply; apply
check "Plasma scripts run once each" test "$(grep -c evaluateScript "$T/plasma-calls")" = 2
check "panel restarts once after reorder" test "$(grep -c 'restart plasma' "$T/plasma-calls")" = 1

# Desktop-specific tasks are only offered where they work.
unavailable() { LH_DESKTOP=$1 "$ROOT/linux-helpers" --porcelain | awk -F'\t' -v id="$2" '$2 == id {print $6}'; }
check "lock clock is off on KDE" test -n "$(unavailable kde lock-clock)"
check "panel centering is off on GNOME" test -n "$(unavailable gnome panel-center)"
check "panel clock is on for GNOME" test -z "$(unavailable gnome panel-clock)"

# Menu layout
rows() { "$ROOT/linux-helpers" --porcelain | awk -F'\t' '$1 == "TASK" {print $3}'; }
check "each section heading appears once" test -z "$(rows | uniq | sort | uniq -d)"
check "tools are not in the checklist" bash -c "! '$ROOT/linux-helpers' --porcelain | grep -qP '^TASK\t(update|hostname|ntp|shares|power-settings)\t'"
printf 'update\nscreen-timeout\nneedrestart\n' >"$T/profile"
check "old profiles still load" "$ROOT/linux-helpers" --dry-run --profile "$T/profile"

# A numbered suggestion fills in its value; anything else is used as typed.
suggest() { printf '%s\n' "$1" | bash -c 'source "$1/lib/common.sh"; ask_suggest P "A=a.example" "B=b.example c.example" >/dev/null; printf %s "$REPLY"' _ "$ROOT"; }
check "suggestion number fills in servers" test "$(suggest 2)" = "b.example c.example"
check "typed server is kept" test "$(suggest my.ntp.lan)" = my.ntp.lan
check "empty keeps defaults" test -z "$(suggest '')"

# Logs and results, using made-up tasks that succeed, fail and skip.
report_run() {
    rm -rf "$T/logs"
    LH_LOG_DIR="$T/logs" bash -c '
        LH_ROOT=$1; exec 3>&1
        source "$1/lib/common.sh"; source "$1/lib/pkg.sh"
        DISTRO_NAME=test DISTRO_FAMILY=debian DESKTOP=none LH_DRY=1
        TARGET_USER=$(id -un) TARGET_HOME=$HOME
        for t in good bad partial skipper; do task $t Test "$t task"; done
        task_good() { echo hello; }
        task_bad() { false; echo never; }
        task_partial() { problem "half done"; }
        task_skipper() { skip "not needed"; }
        run_tasks $2' _ "$ROOT" "$1" >"$T/out" 2>&1
}
report_run "good bad partial skipper"; rc=$?
logfile=$(ls "$T"/logs/*.log)
check "failed run exits non-zero" test "$rc" = 1
check "log lines are timestamped" bash -c "! grep -vqE '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8} ' '$logfile'"
check "log records completed step" grep -q 'completed *good task' "$logfile"
check "log records failed step" grep -q 'FAILED *bad task' "$logfile"
check "log records partial failure" grep -q 'FAILED *partial task (partial): half done' "$logfile"
check "log records skip reason" grep -q 'skipped *skipper task (skipper): not needed' "$logfile"
check "log has the totals" grep -q 'Requested: 4, completed: 1, failed: 2' "$logfile"
report_run "good nope"
check "errors still produce a report" bash -c "grep -q 'not run *good task' '$T'/logs/*.log && grep -q 'Unknown task: nope' '$T'/logs/*.log"

# "Already set up" marks, against a scratch system folder.
mkdir -p "$T/st/etc/ufw" "$T/st/etc/udev/rules.d"
state() { LH_SYSROOT="$T/st" "$ROOT/linux-helpers" --porcelain | awk -F'\t' -v id="$1" '$2 == id {print $7}'; }
check "not marked before it is set up" test -z "$(state firewall)$(state usb-wake)"
echo ENABLED=yes >"$T/st/etc/ufw/ufw.conf"; touch "$T/st/etc/udev/rules.d/90-linux-helpers-usb-wake.rules"
check "marked once set up" test "$(state firewall)$(state usb-wake)" = donedone

# Self-update, between two throwaway repositories.
g() { git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=main "$@" >/dev/null 2>&1; }
mkdir "$T/src"; cp -r "$ROOT/linux-helpers" "$ROOT/lib" "$ROOT/tasks" "$T/src/"
g -C "$T/src" init; g -C "$T/src" add -A; g -C "$T/src" commit -m first
g clone "$T/src" "$T/copy"
update() { bash -c 'LH_ROOT=$1; have() { command -v "$1" >/dev/null; }; source "$1/lib/update.sh"; self_update' _ "$T/copy"; }
no_update() { ! update; }
check "no update when current" no_update
echo new >"$T/src/new-file"; g -C "$T/src" add -A; g -C "$T/src" commit -m second
check "newer version is pulled" update
check "new file arrived" test -f "$T/copy/new-file"
echo two >>"$T/src/new-file"; g -C "$T/src" commit -am third; echo mine >>"$T/copy/linux-helpers"
update >/dev/null 2>&1
check "edited copy is left alone" bash -c "grep -qx mine '$T/copy/linux-helpers' && ! grep -qx two '$T/copy/new-file'"

# Flatpak menu linking: adds, removes, and never overwrites.
mkdir -p "$T/fp/share/applications" "$T/fp/share/icons/hicolor/48x48/apps" "$T/data/applications"
touch "$T/fp/share/applications/a.App.desktop" "$T/fp/share/applications/b.Mine.desktop" "$T/fp/share/icons/hicolor/48x48/apps/a.App.png"
echo custom >"$T/data/applications/b.Mine.desktop"
sh "$ROOT/lib/flatpak-menu-sync" "$T/fp" "$T/data"
check "Flatpak app is listed" test -L "$T/data/applications/a.App.desktop"
check "Flatpak icon is linked" test -L "$T/data/icons/hicolor/48x48/apps/a.App.png"
check "your own menu entry is kept" grep -qx custom "$T/data/applications/b.Mine.desktop"
rm "$T/fp/share/applications/a.App.desktop"; sh "$ROOT/lib/flatpak-menu-sync" "$T/fp" "$T/data"
check "removed app is delisted" test ! -L "$T/data/applications/a.App.desktop"
mkdir "$T/files"; echo hi >"$T/files/my doc"
sh "$ROOT/lib/make-shortcut" "$T/files/my doc"; sh "$ROOT/lib/make-shortcut" "$T/files/my doc"
check "shortcuts never overwrite each other" test "$(cat "$T/files/my doc - shortcut 2")" = hi

titles() { "$ROOT/linux-helpers" --porcelain | awk -F'\t' '$1 == "TASK" {print $3 "\t" $4}'; }
sorted_within_sections() {
    local section
    while read -r section; do
        diff <(titles | awk -F'\t' -v s="$section" '$1 == s {print $2}') \
             <(titles | awk -F'\t' -v s="$section" '$1 == s {print $2}' | LC_ALL=C sort -f) || return 1
    done < <(titles | cut -f1 | uniq)
}
check "every section is alphabetical" sorted_within_sections

missing=$("$ROOT/linux-helpers" --porcelain | awk -F'\t' '($1 == "TASK" && $8 == "") || ($1 == "TOOL" && $6 == "") {print $2}')
check "every item has a description" test -z "$missing"

# Apps installed outside the package manager's usual name are still found.
mkdir -p "$T/st/usr/share/applications" "$T/st/opt/Synology/SynologyDrive"
check "Synology Drive .deb install is detected" test "$(state app-synology)" = "done"
touch "$T/st/usr/share/applications/bambu-studio.desktop"
check "app with only a menu entry is detected" test "$(state app-bambu)" = "done"

# The log opens after a run on a desktop, and not in a text-only session.
mkdir -p "$T/ob"; printf '#!/bin/sh\necho "$1" >>"%s/opened"\n' "$T" >"$T/ob/xdg-open"; chmod +x "$T/ob/xdg-open"
opened() {
    rm -f "$T/opened"
    env -u DISPLAY -u WAYLAND_DISPLAY "$@" PATH="$T/ob:$PATH" LH_LOG_DIR="$T/openlog" SUDO_USER=nobody \
        "$ROOT/linux-helpers" --dry-run --run needrestart >/dev/null 2>&1
    sleep 1; cat "$T/opened" 2>/dev/null
}
if ((EUID != 0)); then
    check "log opens after a run" grep -q '\.log$' <<<"$(opened DISPLAY=:0)"
    check "no viewer without a desktop" test -z "$(opened LH_X=1)"
fi

# A setup file carries choices to another machine, and only known ones.
mkdir -p "$T/ex/.config/linux-helpers"
printf 'numlock\napp-vlc\n' >"$T/ex/.config/linux-helpers/profile"
printf 'CLOCK_FORMAT=%%H\n' >"$T/ex/.config/linux-helpers/config"
# shellcheck disable=SC1090,SC2034
in_ex() {   # HOME ANSWER TASK: run one tool with a fake home folder
    ( LH_ROOT=$ROOT; LH_DRY=0 LH_GUI=0 LH_SYSROOT="$T/st"
      for f in common pkg menu status; do source "$ROOT/lib/$f.sh"; done
      for f in protect shares transfer media apps system; do source "$ROOT/tasks/$f.sh"; done
      DISTRO_FAMILY=debian DISTRO_ID=ubuntu DESKTOP=none TARGET_USER=$(id -un) TARGET_HOME=$1
      ask() { REPLY=$2; }; confirm() { return 1; }; "$3" ) >/dev/null 2>&1
}
mkdir -p "$T/im"
in_ex "$T/ex" "" task_export_setup
check "export lists the saved selection" grep -qx app-vlc "$T/ex/linux-helpers-setup.txt"
cp "$T/ex/linux-helpers-setup.txt" "$T/im/"
sed -i 's/^app-vlc$/app-vlc\nnot-a-task\nupdate/' "$T/im/linux-helpers-setup.txt"
in_ex "$T/im" "" task_import_setup
check "import restores the selection" grep -qx app-vlc "$T/im/.config/linux-helpers/profile"
check "import ignores unknown items and tools" test -z "$(grep -xE 'not-a-task|update' "$T/im/.config/linux-helpers/profile")"
check "import restores settings" grep -qx 'CLOCK_FORMAT=%H' "$T/im/.config/linux-helpers/config"

# A program holding secret memory is named (it blocks hibernation).
mkdir -p "$T/sm/proc/42/fd" "$T/sm/proc/43/fd"
echo bitwarden-app >"$T/sm/proc/42/comm"; echo '7f00-7f01 rw-s 0 00:0f 1 /secretmem (deleted)' >"$T/sm/proc/42/maps"
echo bash >"$T/sm/proc/43/comm"; echo '7f00-7f01 r-xp 0 00:0f 2 /usr/bin/bash' >"$T/sm/proc/43/maps"
holders=$( task() { :; }; tool() { :; }; turn_off() { :; }; LH_SYSROOT="$T/sm"; source "$ROOT/tasks/power.sh"; _secretmem_users )
check "names the program blocking hibernation" test "$holders" = bitwarden-app
# Run as tasks are (set -e, pipefail), with processes we are not allowed to read.
unreadable() (
    set -eo pipefail
    task() { :; }; tool() { :; }; turn_off() { :; }; LH_SYSROOT="$1"; source "$ROOT/tasks/power.sh"
    x=$(_secretmem_users); echo "ok$x"
)
mkdir -p "$T/sm0/proc/7/fd"; : >"$T/sm0/proc/7/maps"; chmod 000 "$T/sm0/proc/7/fd" "$T/sm0/proc/7/maps"
check "unreadable processes do not stop the step" test "$(unreadable "$T/sm0")" = ok
chmod 700 "$T/sm0/proc/7/fd"

why() { "$ROOT/linux-helpers" --porcelain | awk -F'\t' -v id="$1" '$1 == "TASK" && $2 == id {print $6}'; }
check "hibernation is turned off" test -n "$(why hibernate)"
check "lid/button hibernate is turned off" test -n "$(why power-button-hibernate)"

missing_revert=$( task() { :; }; tool() { :; }; turn_off() { :; }; about() { :; }
    source "$ROOT/lib/revert.sh"
    for f in "$ROOT"/tasks/*.sh; do
        # shellcheck disable=SC1090
        source "$f"; done
    for id in "${!REVERT_ON[@]}"; do declare -F "revert_${id//-/_}" >/dev/null || echo "$id"; done )
check "every revert button has a revert step" test -z "$missing_revert"

revertable() { LH_SYSROOT="$T/rv" "$ROOT/linux-helpers" --porcelain | awk -F'\t' -v id="$1" '$1 == "TASK" && $2 == id {print $9}'; }
mkdir -p "$T/rv"
check "no revert offered for what was never set up" test "$(revertable usb-wake)" = 0
mkdir -p "$T/rv/etc/udev/rules.d"; : >"$T/rv/etc/udev/rules.d/90-linux-helpers-usb-wake.rules"
check "revert offered once the tool set it up" test "$(revertable usb-wake)" = 1
check "no revert for the firewall" test "$(revertable firewall)" = 0

echo; echo "$fails failure(s)"; exit $((fails > 0))
