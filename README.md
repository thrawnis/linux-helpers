# linux-helpers

Tick the things you want, and it sets up a fresh Linux install for you.
Made for distro hopping: save your selection once and reload it next time.

**Targets:** Debian family (Debian, Ubuntu, Mint) and Arch family (Arch, CachyOS).
Fedora and openSUSE package names are included but are the least certain.

## Get it

```bash
git clone https://github.com/thrawnis/linux-helpers.git
```

```bash
cd linux-helpers
```

## Use it

Terminal checklist (works on a bare install, needs only Bash):

```bash
./linux-helpers
```

Desktop window (installs Python and GTK first if they are missing, so run it
from a terminal the first time):

```bash
./gui.sh
```

To add it to your applications menu:

```bash
./linux-helpers --install-launcher
```

Preview without changing anything:

```bash
./linux-helpers --dry-run
```

Everything starts unticked. "Select all" leaves off the risky tasks (root SSH,
hibernation and power button behaviour).

**Tools** are one-off actions with their own buttons (in the terminal menu,
move to one and press Enter): update the system, change the computer name,
time sync and time zone, network shares, and open your desktop's power settings.

Run it as your normal user, not with `sudo`; it asks for your password when needed.

| Option | Does |
| --- | --- |
| `--list` | show every task ID and whether it applies here |
| `--run panel-clock,win-l` | run just those |
| `--profile FILE` | run the IDs listed in a file |
| `--all` | run everything that is safe to bulk-select |

"Save selection" writes to `~/.config/linux-helpers/profile`. Copy that file
to your next install.

## Desktop differences

| Task | Cinnamon | GNOME | KDE Plasma |
| --- | --- | --- | --- |
| Taskbar clock | custom format | 12/24h, weekday, date | custom date, 12/24h |
| Clock tooltip | yes | no | no |
| Lock screen clock | custom format | 12/24h only | no |
| Center taskbar icons | yes | no taskbar | yes |
| Hide drives on desktop | yes | needs DING or dock extension | not shown anyway |
| Trash on desktop | yes | needs DING extension | yes |
| Ask before trash/delete | yes | no setting | yes |

## Shortcuts and pinning

- **Flatpak apps in the menu:** installs a small watcher that lists Flatpak apps
  in your app menu as soon as they are installed, and removes them when they go.
- **Pinning:** your desktop already does this from the menu's right-click:
  *Add to panel* (Cinnamon), *Pin to Dash* (GNOME), *Pin to Task Manager* (KDE).
- **Files in `/mnt`:** Flatpak apps are sandboxed and cannot normally see
  `/mnt`, where network shares are mounted by default. One item grants all your
  Flatpak apps read and write access to it. It does not fix drag and drop in
  Wayland sessions with X11-only apps; use the app's Import or Open instead.
  To undo: `sudo flatpak override --nofilesystem=/mnt`, and the same with
  `--user` (without `sudo`).
- **File and folder shortcuts:** turns on *Make Link* (Nemo) or *Create Link*
  (GNOME Files), and adds *Create Shortcut* to Dolphin. A shortcut is a
  symbolic link: move it anywhere, but it breaks if the original is moved.

## Reverting

An undo button (**r** in the terminal menu, or `--revert ID`) appears next to a
setting only when undoing it is safe: the tool made the change and it is still
in place. It returns the setting to your distro's default, not to whatever you
had before. Installed programs, the firewall, the SSH server, snapshots and
hibernation have no revert.

## Moving to another distro

**Export my setup to a file** writes your saved selection, everything detected
as already set up, your settings file and the list of network shares to
`~/linux-helpers-setup.txt`. Share passwords are never included. On the new
install, copy the file over, choose **Import a setup file**, then **Load
selection**, review and run.

## Snapshots, drivers and other extras

- *Set up system snapshots* keeps three weekly Timeshift snapshots on the system
  drive (an existing Timeshift or Snapper setup is left alone).
- *Install the NVIDIA driver* and *Install updates automatically* are never
  ticked by **Select all**.

## Updates

When you open the menu or the GUI, the tool checks the repository it was cloned
from and, if there is a newer version, pulls it and restarts. It leaves your
copy alone if you have edited it, and carries on if you are offline. Scripted
runs (`--run`, `--profile`, `--all`) never update.

Because the tool runs with administrator rights, automatic updates mean anyone
who can push to that repository can run code on your machine. To turn them off,
add `AUTO_UPDATE=0` to the config file, or start with `--no-update`.

## Descriptions

Point at an item (or tab to it) in the GUI, or highlight it in the terminal
menu, to see a short explanation below the list. The texts are in
`lib/descriptions.sh`.

## What is already done

A ✓ marks steps that are already in place, in the GUI, the terminal menu and
`--list`. It is checked for your own account (not other users), updates after
each run, and reflects the values this tool would set. Tools have no ✓.

## Logs

Every run, dry runs included, writes `linux-helpers-DATE-TIME.log` in the
folder the utility is in (or `~/.local/state/linux-helpers/` if that folder is
read-only). Each line is timestamped, and the log ends with every requested
step marked `completed`, `FAILED`, `skipped` or `not run`. Passwords are never
logged. In the GUI, completed steps are unticked after the run, so
failed and skipped ones stay ticked for another try. A dry run unticks nothing.

The window keeps the log hidden unless something fails (or you are using the
network shares tool). **Logs** at the bottom opens the latest log file in your
text editor.

The log file opens in your text viewer when a run finishes, from the GUI or a
terminal on the desktop (not over SSH, and not for *Open power settings*).

If something you ran needs a restart (hibernation, the power button, a new
computer name or some updates), you are offered *Restart now* or *Cancel*.

While a run is in progress the GUI greys out the selections, then shows a large
*Successful!* or *Error* message.

## Change the defaults

Create `~/.config/linux-helpers/config` with any of these:

```ini
CLOCK_FORMAT=%a %Y-%m-%d %l:%M %p
CLOCK_TOOLTIP_FORMAT=%A, %Y-%m-%d %l:%M %p
KDE_CLOCK_DATE_FORMAT=ddd yyyy-MM-dd
LOCK_TIME_FORMAT=%l:%M %p
LOCK_DATE_FORMAT=%A, %d %b %Y
THUMBNAIL_LIMIT_BYTES=1073741824
THUMBNAIL_THREADS=4
AUTO_UPDATE=1
```

## Good to know

- **Desktops:** Cinnamon, GNOME and KDE Plasma 6. Tasks your desktop cannot do
  are shown as unavailable. See the table below.
- **"All users"** means every existing login account, plus the default for new ones.
- **Backups:** changed system files are copied to `/var/backups/linux-helpers/`,
  and each user's desktop settings to `~/.local/state/linux-helpers/`.
  There is no automatic undo. To restore desktop settings:
  `dconf load / < ~/.local/state/linux-helpers/dconf-backup-DATE.ini`
- **Arch / CachyOS:** use the "Update system" tool before installing apps,
  so the package lists are current.
- **Hibernation** (and *Power button and lid close hibernate*) is turned off
  for now because it did not work reliably. When it returns, note that it depends on your hardware and boot loader. It will not work
  with Secure Boot on. Test it with nothing unsaved open.
- **Minecraft Bedrock** has no official Linux version; this installs an
  unofficial launcher that needs the Android version of the game.

## Add your own task

In any file under `tasks/`:

```bash
task my-thing "Apps" "What the checkbox says"
task_my_thing() { pkg_install cowsay; }
```

## Tests

```bash
tests/run-tests.sh
```

This uses a temporary directory and stand-in commands, so it changes nothing.
