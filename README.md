# xfce-xp-luna-automated-setup

Idempotent installer that gives an XFCE session the B00merang **Windows XP Luna** look, a GNOME-like thin top panel, a always-visible Plank dock, and classic XP yellow folder icons in Thunar (and on the Thunar/Files launcher).

It does **not** change GNOME settings. Package install (and optional package purge) is the only step that uses `sudo`.

## What it does

- Checks required tools first and lists anything missing, with the Fedora package that provides it.
- Installs the required packages (unless you pass `--skip-packages`). See [Required packages](#required-packages).
- Records a manifest of packages that were **not** already installed, so `--remove --purge-packages` can undo only those.
- Downloads B00merang Windows XP theme and icon packs (release 3.1) into `~/.themes` and `~/.icons`.
- Adds a small `Windows-XP-Jeff` icon theme (inherits `Windows-XP-3.1`) that maps `folder`, `inode-directory`, `folder-open`, `user-home`, `user-desktop`, and related places icons to the XP yellow folder at every common size (the upstream 48px folder icons are missing, which is why Thunar otherwise falls back to the default icon).
- Points `~/.local/share/applications/thunar.desktop` (and the Plank Files/Thunar pin) at that XP folder icon.
- Sets the XFCE GTK and xfwm theme to `Windows XP Luna` and the icon theme to `Windows-XP-Jeff`.
- Builds one thin top panel: Whisker Menu, expanding separators with a centered clock (`Wed Nov 25 4:14:05 AM` style), system tray, volume, power, and notifications. Plugin names are the `.desktop` basenames in `/usr/share/xfce4/panel/plugins/` — not the `X-XFCE-Module` field.
- Pins Plank from `gsettings get org.gnome.shell favorite-apps` on first install (generic; no hardcoded app list). Nautilus/Files is mapped to Thunar when Thunar is present. Later runs keep an existing dock unless you pass `--reset-dock`. Autostart is `OnlyShowIn=XFCE;`.
- Copies display layout from `~/.config/monitors.xml` when possible (best effort; connector names can differ between GNOME and X11).
- Backs up the current XFCE config before changing it. The first backup is kept as `original` so **Remove** can restore how things were before the script ran.

## One-command usage

```bash
chmod +x install.sh
./install.sh
```

With no arguments this opens an interactive menu:

1. Install
2. Verify
3. Remove
4. Quit

Non-interactive:

```bash
./install.sh --install
./install.sh --skip-packages    # install without dnf
./install.sh --verify
./install.sh --remove
./install.sh --remove --dry-run
./install.sh --remove --purge-packages
```

On Fedora, `--install` asks for your sudo password only for `dnf`.

## Flags

| Flag | Purpose |
| --- | --- |
| `--install` | Non-interactive install. |
| `--skip-packages` | Do not run `dnf`. Use this when the required packages are already installed. Still writes an empty package manifest if none exists. |
| `--verify` | Run the install verification table only. Auto-fixes known wrong panel plugin-name aliases, and respawns the panel with `setsid -f xfce4-panel` if it is not running. |
| `--remove` | Revert everything this script added (see [Remove](#remove)). |
| `--uninstall` | Same as `--remove`. |
| `--dry-run` | With `--remove` only: print what would be restored or deleted, and change nothing. |
| `--purge-packages` | With `--remove` only: `sudo dnf remove` packages listed in the install-time manifest (packages that were **not** already installed). Never removes pre-existing packages. |
| `--reset-dock` | On install, rebuild Plank pins from the current GNOME `favorite-apps` list instead of keeping an existing dock. |
| `--help` | Show usage. |

Verification also runs automatically at the end of every install. A post-remove verification table runs after a real `--remove`.

## Required packages

Fedora `dnf` packages the installer installs (when you do not pass `--skip-packages`):

| Package | Why |
| --- | --- |
| `@xfce-desktop-environment` | XFCE desktop (panel, window manager, Thunar, xfconf, and the rest of the session) |
| `plank` | Bottom dock |
| `xfce4-whiskermenu-plugin` | Start/Activities-style menu on the top panel |
| `xfce4-pulseaudio-plugin` | Volume plugin (`pulseaudio` is the panel `.desktop` basename) |
| `xfce4-power-manager` | Power plugin and daemon |
| `xfce4-notifyd` | Notification plugin and daemon |
| `unzip`, `curl` | Download and extract the B00merang theme and icon zips |
| `xrandr` | Apply display layout from `~/.config/monitors.xml` |
| `gtk-update-icon-cache` | Build the icon theme cache |
| `xfconf` | `xfconf-query` for theme, panel, and display settings |
| `python3` | Icon scaling, monitors.xml matching, xfconf XML restore |
| `systemd` | Provides `coredumpctl` for verification (already installed on Fedora Workstation; never added to the purge manifest) |

`wmctrl` and `xdotool` are **not** required and are not installed. A preflight check at the start of install lists missing tools and the package that provides each one.

## Remove

`./install.sh --remove` (or menu item 3, or `--uninstall`) reverts the script’s changes and does **not** touch GNOME settings:

- Restores `xfce4-panel.xml`, `xsettings.xml`, `xfwm4.xml`, and `displays.xml` from the original pre-install backup (or the latest backup if that is all that exists). If there is no backup, those xfconf channels are reset.
- Deletes `~/.themes/Windows XP*` and the same names under `~/.local/share/themes`.
- Deletes `Windows-XP-3.1` and `Windows-XP-Jeff` under `~/.icons` and `~/.local/share/icons`.
- Deletes the `~/.local/share/applications/thunar.desktop` override (or restores a pre-existing one from the backup).
- Deletes `~/.config/plank` and runs `dconf reset -f /net/launchpad/plank/` (or restores a pre-existing Plank config from the backup). GNOME dconf paths are never reset.
- Deletes `~/.config/autostart/plank.desktop` unless the backup had a pre-existing copy, which is restored.
- Deletes the download cache in `~/.cache/xfce-xp-luna-setup`.
- Stops Plank and restarts `xfce4-panel` with `setsid` if you are in an XFCE session.
- With `--purge-packages`, runs `sudo dnf remove` only on packages recorded in the manifest.

`--remove --dry-run` prints the same plan and exits without changing anything. After a real remove, a PASS/FAIL table confirms each item is gone (or correctly restored from the pre-install backup).

## Verification table

`./install.sh --verify` (and the end of install) prints a PASS/FAIL line for each of these and exits non-zero if anything failed:

- Panel plugin names match a file in `/usr/share/xfce4/panel/plugins/*.desktop` (known aliases such as `pulseaudio-plugin` → `pulseaudio` and `xfce4powermanager` → `power-manager-plugin` are auto-fixed)
- Required plugins are present (whiskermenu, clock, systray, pulseaudio, power-manager-plugin, notification-plugin)
- `xfce4-panel` is running (respawned with `setsid` if it is not)
- External plugin wrappers are loaded
- No “could not be loaded” panel errors in the journal since install start
- PulseAudio server is reachable
- Plank is running
- Luna theme, XP icon theme, and the folder-icon override are installed and selected
- Icon cache is present/valid
- Thunar launcher uses the XP folder icon
- No `coredumpctl` entries for `xfce4-panel`, `xfwm4`, `plank`, or `xfdesktop` since install start

## Known issues

- **GNOME 50 shell theme is not supported.** Do not enable the GNOME Shell user-theme extension with Windows XP Luna. The shell theme looks broken on GNOME 50. This installer never touches GNOME settings.
- **Logout black screen.** If logging out of XFCE (or switching sessions) leaves a black screen, from another TTY or after a remote login run: `sudo systemctl restart gdm`.
- **Wrong panel plugin names crash the panel.** Always use the `.desktop` basename (`pulseaudio`, `power-manager-plugin`). The module names `pulseaudio-plugin` and `xfce4powermanager` are wrong. The “Plugin X could not be loaded, remove it?” dialog’s **Quit** button kills the entire panel, not just the plugin. This script names plugins correctly and the verifier auto-fixes those aliases.
- **Panel did not come back after a restart.** Start it with `setsid -f xfce4-panel`, not only `xfce4-panel -r` (`-r` does nothing if the process is already gone).
- **Upstream 48px folder icons are missing** in B00merang Windows-XP icons 3.1, so Thunar (which often asks for 48px) would otherwise show a generic icon. The `Windows-XP-Jeff` override fills those sizes from the 128px XP yellow folder.

## Credits and license

- Window and GTK theme: [B00merang-Project/Windows-XP](https://github.com/B00merang-Project/Windows-XP) (release 3.1)
- Icon theme: [B00merang-Artwork/Windows-XP](https://github.com/B00merang-Artwork/Windows-XP) (release 3.1)

Both B00merang projects are licensed under the **GNU General Public License v2.0**. This installer only downloads and installs those files into your home directory; it does not relicense them. See `LICENSE.md` in each upstream repository for the full GPL-2.0 text.
