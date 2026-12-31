# shellcheck shell=bash
# One or two plain sentences for every checklist item and tool.

# shellcheck disable=SC2034
declare -A TASK_ABOUT=()
# shellcheck disable=SC2034
about() { TASK_ABOUT[$1]=$2; }

about common-tools "Everyday command line tools: ping and netstat style network tools, curl, git, htop, zip and similar."
about needrestart "After updates, tells you which programs or services must restart to use the new versions."
about ssh-server "Lets you log in to this computer from another one over the network and get a command line."
about ssh-root "Allows the all-powerful root account to log in over SSH. Only turn this on if you know you need it."
about firewall "Blocks unwanted incoming connections. SSH stays open if you have it, so you are not locked out."
about guest-agent "For virtual machines: lets Proxmox, VMware and others shut the machine down cleanly and see its IP address."

about snapshots "Saves restore points of the system, so you can undo a bad update or tweak. Does not back up your own files."
about auto-updates "Installs updates in the background without asking (security updates only on Debian and Ubuntu)."
about snapshot-now "Makes a restore point right now, for example before trying something risky."
about codecs "Adds what is needed to play common music and video files and DVDs."
about nvidia "For NVIDIA graphics cards: the maker's driver, usually much faster for games and video."
about printing "Lets you add printers and scan documents."
about night-light "Reduces blue light in the evening, which is easier on the eyes."
about app-discord "Voice, video and text chat."
about app-steam "Valve's game store and launcher."
about app-vlc "Plays almost any video or audio file."
about export-setup "Writes your ticked and already-set-up items, clock formats and network shares to one file."
about import-setup "Reads that file on a new install, so you can load the same choices."

about suspend "Makes sure the computer is allowed to sleep (standby)."
about hibernate "Saves everything to disk and powers off, then resumes where you left off. Changes swap and boot settings."
about power-button-hibernate "Pressing the power button or closing the laptop lid hibernates. Needs hibernation to work."
about power-button-off "Pressing the power button does nothing, so it cannot be bumped by accident. Holding it still forces power off."

about panel-clock "Shows the day, date and 12-hour time on the taskbar clock."
about lock-clock "Sets the time and date shown on the screensaver or lock screen."
about panel-center "Moves the Start button and open app icons to the middle of the taskbar."
about middle-click "Clicking an app on the taskbar with the middle button (wheel) opens another window of it."
about no-grouping "Every open window gets its own button on the panel, instead of one button per app."
about pin-order "Lets you drag the app icons pinned on the panel to rearrange them."
about snip-key "Like Windows: press Super (Windows key), Shift and S, then drag over the part of the screen to capture."
about win-l "Press the Windows key and L to lock the screen, as on Windows."
about hide-volumes "Stops drives and network shares appearing as icons on the desktop or dock. They stay visible in Files."
about desktop-trash "Puts a Trash (recycle bin) icon on the desktop."

about nemo-path "The file manager's address bar shows the full folder path, which you can edit or copy."
about nemo-list "Folders open as a detailed list instead of large icons."
about nemo-thumbs "Shows picture and video previews, including large files up to 1 GiB and files on the network."
about confirm-delete "Asks \"are you sure?\" before files are trashed or permanently deleted."
about web-search "Stops the menu's search from sending what you type to web or online search add-ons."

about flatpak-menu "Makes newly installed Flatpak apps show up in the app menu straight away, so you can pin them."
about flatpak-mnt "Lets Flatpak apps open and save files on shares mounted under /mnt."
about file-shortcuts "Adds a right-click option that creates a shortcut to a file or folder, which you can move anywhere."

about wifi-switch "Turns Wi-Fi off when a network cable is plugged in, and back on when it is unplugged."
about touchpad "Turns the laptop touchpad off while a mouse is plugged in, to avoid accidental taps."
about numlock "Num Lock is already on at the login screen and desktop."
about usb-wake "Bumping a USB mouse or keyboard no longer wakes the computer from sleep."

about fonts "Smoother, sharper text on ordinary LCD screens."
about heic "Lets you view iPhone photos (HEIC format) and see their thumbnails."

about app-7zip "Opens and creates 7z, zip, rar and other compressed files."
about app-audacity "Records and edits audio."
about app-bambu "Prepares 3D models for printing on Bambu Lab printers."
about app-brave "Brave's stripped-down browser: blocks ads and trackers, without the extra features. Free on Linux."
about app-discover "An app store window for browsing and installing software (from KDE)."
about app-docker "Runs software in isolated containers, often used for self-hosted services."
about drive-tools "Partition editor, disk health checker, disk usage viewer and support for Windows and USB drive formats."
about app-libreoffice "Free office suite: documents, spreadsheets and presentations; opens Microsoft Office files."
about app-makemkv "Converts your DVDs and Blu-rays into video files."
about app-bedrock "Unofficial launcher for the Bedrock edition. Needs the Android version of Minecraft on Google Play."
about app-minecraft "Launcher for Minecraft: Java Edition."
about app-plex "Watches videos, music and photos from a Plex server."
about app-snapmaker "Prepares 3D models for printing on Snapmaker printers."
about app-synology "Keeps folders on this computer in sync with a Synology NAS."
about app-vscode "Microsoft's code and text editor."

about update "Downloads and installs the latest updates for the system and Flatpak apps."
about hostname "Renames this computer, which is how it appears to others on the network."
about ntp "Sets your time zone and which servers keep the clock accurate."
about power-settings "Opens your desktop's own window for screen timeout, sleep and lid settings."
about shares "Add, mount or remove folders from a NAS or another computer, so they behave like local folders."
