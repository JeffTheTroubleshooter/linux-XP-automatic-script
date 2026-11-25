# xfce-xp-luna-setup

Idempotent installer that gives an XFCE session the B00merang **Windows XP Luna** look, a GNOME-like thin top panel, a always-visible Plank dock, and classic XP yellow folder icons in Thunar (and on the Thunar/Files launcher).

It does **not** change GNOME settings. Package install is the only step that uses `sudo`.

## What it does

- Installs XFCE (Fedora `@xfce-desktop-environment`), Plank, Whisker Menu, the PulseAudio and power-manager panel plugins, and notification support (unless you pass `--skip-packages`).
- Downloads B00merang Windows XP theme and icon packs (release 3.1) into `~/.themes` and `~/.icons`.
- Adds a small `Windows-XP-Jeff` icon theme (inherits `Windows-XP-3.1`) that maps `folder`, `inode-directory`, `folder-open`, `user-home`, `user-desktop`, and related places icons to the XP yellow folder at every common size (the upstream 48px folder icons are missing, which is why Thunar otherwise falls back to the default icon).
- Points `~/.local/share/applications/thunar.desktop` (and the Plank Files/Thunar pin) at that XP folder icon.
- Sets the XFCE GTK and xfwm theme to `Windows XP Luna` and the icon theme to `Windows-XP-Jeff`.
- Builds one thin top panel: Whisker Menu, expanding separators with a centered clock (`Wed Nov 25 4:14:05 AM` style), system tray, volume, power, and notifications. Plugin names are the `.desktop` basenames in `/usr/share/xfce4/panel/plugins/` — not the `X-XFCE-Module` field.
- Pins Plank from `gsettings get org.gnome.shell favorite-apps` on first install (generic; no hardcoded app list). Nautilus/Files is mapped to Thunar when Thunar is present. Later runs keep an existing dock unless you pass `--reset-dock`. Autostart is `OnlyShowIn=XFCE;`.
- Copies display layout from `~/.config/monitors.xml` when possible (best effort; connector names can differ between GNOME and X11).
- Backs up the current XFCE config before changing it. `--uninstall` restores that backup.

## One-command usage

```bash
chmod +x install.sh
./install.sh
```

On Fedora this will ask for your sudo password only for `dnf`. After packages are already installed:

```bash
./install.sh --skip-packages
```

## Flags

| Flag | Purpose |
| --- | --- |
| `--skip-packages` | Do not run `dnf`. Use this when XFCE, Plank, and the panel plugins are already installed. |
| `--verify` | Run the verification table only. Auto-fixes known wrong plugin-name aliases, and respawns the panel with `setsid -f xfce4-panel` if it is not running. |
| `--uninstall` | Restore the XFCE config backed up on the last install. Theme files in `~/.themes` and `~/.icons` are left in place. Log out of XFCE and back in to fully reload settings. |
| `--reset-dock` | Rebuild Plank pins from the current GNOME `favorite-apps` list instead of keeping an existing dock. |
| `--help` | Show usage. |

Verification also runs automatically at the end of every install.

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
