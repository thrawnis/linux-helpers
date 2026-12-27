# shellcheck shell=bash
# KDE Plasma helpers: config files, and panel changes through Plasma scripting.

KDE_CLOCK_DATE_FORMAT='ddd yyyy-MM-dd'   # Qt format, not strftime

_kwrite() { command -v kwriteconfig6 || command -v kwriteconfig5 || { ((LH_DRY)) && echo kwriteconfig6; }; }

_backup_user_file() {
    local user=$1 rel=$2
    once "kde-$user-${rel//\//_}" || return 0
    ((LH_DRY)) && return 0
    as_user "$user" sh -c '[ -f "$HOME/$1" ] || exit 0
        mkdir -p "$HOME/.local/state/linux-helpers"
        cp "$HOME/$1" "$HOME/.local/state/linux-helpers/$(basename "$1").$(date +%Y%m%d-%H%M%S)"' _ "$rel" || true
}

# kset FILE GROUP[/SUBGROUP...] KEY VALUE: system default plus every user.
kset() {
    local file=$1 group=$2 key=$3 value=$4 tool user part
    tool=$(_kwrite) || skip "kwriteconfig not found; is KDE Plasma installed?"
    local args=() parts=()
    IFS=/ read -ra parts <<<"$group"
    for part in "${parts[@]}"; do args+=(--group "$part"); done
    args+=(--key "$key" "$value")
    once "xdg-$file" && backup_file "$LH_SYSROOT/etc/xdg/$file"
    as_root mkdir -p "$LH_SYSROOT/etc/xdg"
    as_root "$tool" --file "$LH_SYSROOT/etc/xdg/$file" "${args[@]}"
    for user in $(human_users); do
        _backup_user_file "$user" ".config/$file"
        as_user "$user" "$tool" --file "$file" "${args[@]}" || problem "could not set $key for $user"
    done
}

# plasma_script NAME < javascript
# Panel widgets can only be changed by the running Plasma shell, so the script
# runs now for people who are logged in and at next login for everyone else.
plasma_script() {
    local name=$1
    write_file "/etc/linux-helpers/plasma/$name.js"
    write_file /usr/local/lib/linux-helpers/plasma-apply 755 <"$LH_ROOT/lib/plasma-apply"
    write_file /etc/xdg/autostart/linux-helpers-plasma.desktop <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Linux Helpers panel setup
Exec=/usr/local/lib/linux-helpers/plasma-apply
OnlyShowIn=KDE;
NoDisplay=true
DESKTOP
}

# Called once after the scripts for a task are in place.
plasma_apply_now() {
    local user
    for user in $(human_users); do
        if ((LH_DRY)) || [[ -S /run/user/$(id -u "$user")/bus ]]; then
            as_user "$user" "$LH_SYSROOT/usr/local/lib/linux-helpers/plasma-apply" ||
                problem "could not update $user's panel now; it will retry at next login"
        fi
    done
    note "Panel changes for users who are not logged in apply at their next login."
}

kde_panel_clock() {
    local fmt=$KDE_CLOCK_DATE_FORMAT hours=2
    _clock_12h && hours=0
    plasma_script 10-clock <<JS
panels().forEach(function (panel) {
    panel.widgets("org.kde.plasma.digitalclock").forEach(function (w) {
        w.currentConfigGroup = ["Appearance"];
        w.writeConfig("showDate", true);
        w.writeConfig("dateFormat", "custom");
        w.writeConfig("customDateFormat", "$fmt");
        w.writeConfig("dateDisplayFormat", 1);
        w.writeConfig("use24hFormat", $hours);
        w.reloadConfig();
    });
});
JS
    plasma_apply_now
    note "Plasma's clock tooltip has its own fixed layout and cannot be given a custom format."
}

kde_middle_click() {
    plasma_script 20-middle-click <<'JS'
panels().forEach(function (panel) {
    ["org.kde.plasma.icontasks", "org.kde.plasma.taskmanager"].forEach(function (type) {
        panel.widgets(type).forEach(function (w) {
            w.currentConfigGroup = ["General"];
            w.writeConfig("middleClickAction", 2); // new instance
            w.reloadConfig();
        });
    });
});
JS
    plasma_apply_now
}

kde_panel_center() {
    plasma_script 30-center <"$LH_ROOT/lib/plasma-center-add.js"
    # A separate step: Plasma saves its own order shortly after widgets are added.
    plasma_script 31-center-order <"$LH_ROOT/lib/plasma-center-order.js"
    plasma_apply_now
}

kde_desktop_trash() {
    write_file /etc/skel/Desktop/trash.desktop <<'DESKTOP'
[Desktop Entry]
Type=Link
Name=Trash
Icon=user-trash-full
EmptyIcon=user-trash
URL=trash:/
DESKTOP
    local user
    for user in $(human_users); do
        as_user "$user" sh -c 'd=$(xdg-user-dir DESKTOP 2>/dev/null || echo "$HOME/Desktop")
            mkdir -p "$d" && cp "$1" "$d/trash.desktop"' _ "$LH_SYSROOT/etc/skel/Desktop/trash.desktop" ||
            problem "could not add the Trash icon for $user"
    done
}

kde_list_view() {
    local tool user rel=.local/share/dolphin/view_properties/global/.directory
    tool=$(_kwrite) || skip "kwriteconfig not found; is KDE Plasma installed?"
    kset dolphinrc General GlobalViewProps true
    # 1 = details (list) view. Version stops Dolphin treating the file as outdated.
    printf '[Dolphin]\nVersion=4\nViewMode=1\n' | write_file "/etc/skel/$rel"
    for user in $(human_users); do
        _backup_user_file "$user" "$rel"
        local file
        file="$(getent passwd "$user" | cut -d: -f6)/$rel"
        as_user "$user" mkdir -p "$(dirname "$file")"
        as_user "$user" "$tool" --file "$file" --group Dolphin --key Version 4
        as_user "$user" "$tool" --file "$file" --group Dolphin --key ViewMode 1
    done
    note "Close Dolphin before running this, or it may overwrite the view setting when it closes."
}
