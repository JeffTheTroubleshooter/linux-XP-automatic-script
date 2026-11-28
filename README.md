# xfce-xp-luna-automated-setup

Idempotent installer for **Fedora** and **Ubuntu/Debian** that gives an XFCE session the B00merang **Windows XP Luna** look, an XP-style bottom taskbar with a Whisker Start button, an always-visible Plank dock, and classic XP yellow folder icons in Thunar (and on the Thunar/Files launcher).

An optional extra step can replace GDM with a Windows XP Welcome login screen (WelcomeXP + nody-greeter + LightDM). That step is **not** part of plain `--install`.

The desktop install does **not** change GNOME settings. `sudo` is used for package install, optional package purge, and the optional login-screen install or revert. Display-manager changes are written for the next boot; the running login manager is never restarted by this script.

## What it does

- Checks required tools first. For each missing tool it prints the tool name, the exact package for the detected distro, and why it is needed, then one copy-paste install command (`sudo dnf install -y ...` on Fedora, `sudo apt update && sudo apt install -y ...` on Ubuntu) and a y/N prompt to run it.
- Installs the required packages (unless you pass `--skip-packages`). See [Required packages](#required-packages).
- Records a manifest of packages that were **not** already installed. `--remove` asks whether to also remove those packages (default No); `--purge-packages` skips the prompt and removes only the manifest entries, never pre-existing packages.
- Downloads B00merang Windows XP theme and icon packs (release 3.1) into `~/.themes` and `~/.icons` (owned by the target user) and, when run with sudo, also into `/usr/share/themes` and `/usr/share/icons` so the system can load them.
- Adds a small `Windows-XP-Jeff` icon theme (inherits `Windows-XP-3.1`) that maps `folder`, `inode-directory`, `folder-open`, `user-home`, `user-desktop`, and related places icons to the XP yellow folder at every common size (the upstream 48px folder icons are missing, which is why Thunar otherwise falls back to the default icon).
- Points `~/.local/share/applications/thunar.desktop` (and the Plank Files/Thunar pin) at that XP folder icon.
- Sets the XFCE GTK and xfwm theme to `Windows XP Luna` and the icon theme to `Windows-XP-Jeff`. If xfconfd is running, `xfconf-query` is run as the target user with that user's session bus. If not (typical when you install from a TTY with sudo), the script writes `~/.config/xfce4/xfconf/xfce-perchannel-xml/{xsettings,xfwm4,xfce4-desktop,xfce4-panel}.xml`, a copy under `/etc/xdg` (and `/etc/xdg/xdg-xubuntu` when that exists) as a default fallback, and a one-shot autostart (`~/.config/autostart/xfce-xp-luna-apply.desktop`) that applies the theme on the first XFCE login. An original XP-style landscape wallpaper (`assets/wallpapers/xp-ubuntu-hills.jpg`: rolling green hills, a blue sky with soft clouds, and a subtle Ubuntu-orange sun accent) is copied to `/usr/share/backgrounds/xfce-xp-luna/` (or `~/.local/share/backgrounds` without sudo) and selected for every `xfce4-desktop` backdrop key, including VM output names such as `monitorVirtual-1` and `monitorqxl-0`, with image-style zoom (5). This is not Microsoft's Bliss photograph. If the bundled file is missing, a generated landscape is used instead and a specific message is printed. Running only `setup-xp-login.sh` does **not** install this desktop theme — use `sudo ./install.sh --yes` and then log out and back in.
- Builds one XP-style **bottom** taskbar: Whisker Menu (Start), a window list, system tray, volume, power, notifications, and a clock, and removes the default top panel. Plugin names are the `.desktop` basenames in `/usr/share/xfce4/panel/plugins/` — not the `X-XFCE-Module` field. The layout is written as xfconf XML before the next login, so it does not depend on a live `xfconfd` at install time.
- Pins Plank from `gsettings get org.gnome.shell favorite-apps` on first install (generic; no hardcoded app list). Nautilus/Files is mapped to Thunar when Thunar is present. Later runs keep an existing dock unless you pass `--reset-dock`. Autostart is `OnlyShowIn=XFCE;` and uses a wrapper that will not start a second Plank if one is already running. Extra Plank autostart entries (for example a system file with a different desktop-id) are disabled, and duplicate launcher files are removed on rerun. The dock stays at the bottom but is lifted above the XP taskbar with a custom `XPLuna` Plank theme (`BottomPadding` equals the panel height plus a small gap). The panel reserves screen-edge space (`disable-struts=false`).
- Copies display layout from `~/.config/monitors.xml` when possible (best effort; connector names can differ between GNOME and X11).
- Installs a login-time helper (`~/.local/bin/xfce-apply-display-layout` plus an XFCE autostart entry) that re-applies the saved layout by EDID and keeps the panel on the primary monitor. The layout is derived at install time from the user's XFCE displays profile (matched to live EDID) or from `~/.config/monitors.xml` — it is not hard-coded to a particular machine.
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
4. Install XP Welcome login screen
5. Revert XP login to GDM
6. Apply the 5-second login stop-timeout fix
7. Quit

Install, remove, and the login-screen options ask **y/N** before each step, print a short summary, then ask `Proceed? [y/N]`. Theme, dock, panel, and package steps default to Yes if you press Enter. Destructive confirms (remove, the package-removal prompt on `--remove`, login-screen install or revert) default to No. `--yes` answers yes to those, including Proceed, except the package-removal prompt on `--remove`: packages are kept unless you also pass `--purge-packages`.

```bash
./install.sh --install
./install.sh --install --yes          # no prompts; answer yes to every step
./install.sh --dry-run                # same prompts, no changes
./install.sh --skip-packages          # install without dnf/apt
./install.sh --verify                 # no prompts
./install.sh --remove
./install.sh --remove --dry-run
./install.sh --remove --purge-packages
./install.sh --xp-login
./install.sh --xp-login --dry-run
./install.sh --xp-login-revert
./install.sh --xp-login-fast-stop
./install.sh --session xfce           # or gnome
```

If stdin is not a terminal and you do not pass `--yes`, the script exits instead of hanging, unless you pipe answers in (`printf 'n\n...' | ./install.sh --dry-run`).

`--install` asks for your sudo password only for the package manager (after you confirm the plan): `dnf` on Fedora, `apt`/`apt-get` on Ubuntu. `--xp-login` and `--xp-login-revert` also need sudo. Neither one restarts the running display manager; reboot when you are ready.

The distro is read from `/etc/os-release`. For tests only, you can set `XP_FORCE_DISTRO=ubuntu` or `XP_FORCE_DISTRO=fedora`; a real install is refused when that override does not match the host, so the wrong package manager is never used.

## Flags

| Flag | Purpose |
| --- | --- |
| `--install` | Desktop install. Prompts before each step unless `--yes`. |
| `--skip-packages` | Do not run `dnf` or `apt`. Use this when the required packages are already installed. Still writes an empty package manifest if none exists. |
| `--verify` | Run the install verification table only (no prompts). Runs as the target user even if you started the script with sudo. Auto-fixes known wrong panel plugin-name aliases when a live XFCE session exists. Respawns the panel with `setsid -f xfce4-panel` only as that user, never as root. Session-only checks are skipped if you are not inside XFCE. |
| `--remove` | Revert everything this script added (see [Remove](#remove)). Confirms first; default is No. Also asks whether to remove packages this script installed (default No). `--yes` does not purge those packages unless you also pass `--purge-packages`. |
| `--uninstall` | Same as `--remove`. |
| `--dry-run` | Show the prompts and the plan for install (the default), `--remove`, `--xp-login`, or `--xp-login-revert`, and change nothing. |
| `-y`, `--yes` | Answer yes to prompts, including Proceed and destructive confirms, except the package-removal prompt on `--remove` (packages are kept unless you also pass `--purge-packages`). Does **not** install the optional XP Welcome login screen unless you also pass `--xp-login`. Use this for non-interactive runs. |
| `--purge-packages` | With `--remove` only: `sudo dnf remove` or `sudo apt-get remove` packages listed in the install-time manifest (packages that were **not** already installed). Never removes pre-existing packages. Skips the package-removal prompt (already yes). |
| `--reset-dock` | On install, rebuild Plank pins from the current GNOME `favorite-apps` list instead of keeping an existing dock. |
| `--xp-login` | Optional. Install the WelcomeXP LightDM login screen (see [XP Welcome login screen](#xp-welcome-login-screen)). Warns that this replaces GDM for GNOME too. |
| `--xp-login-revert` | Switch the login screen back to GDM. Does not restart the running display manager. Confirms first; default is No. Also removes this project's 5-second login-session stop-timeout drop-in if it is present. |
| `--xp-login-fast-stop` | Apply only the 5-second login-session stop-timeout fix (see [Black screen after typing your password](#black-screen-after-typing-your-password)). Needs sudo. Does not switch the display manager and does not need a reboot. |
| `--session NAME` | Set the default session to `xfce` or `gnome` (AccountsService). Needs sudo. |
| `--help` | Show usage. |

Verification also runs automatically at the end of every desktop install. A post-remove verification table runs after a real `--remove`.

## Required packages

### Fedora (`dnf`)

Packages the installer installs (when you do not pass `--skip-packages`):

| Package | Why |
| --- | --- |
| `@xfce-desktop-environment` | XFCE desktop (panel, window manager, Thunar, xfconf, and the rest of the session) |
| `plank` | Bottom dock |
| `xfce4-whiskermenu-plugin` | Start/Activities-style menu on the bottom XP taskbar |
| `xfce4-pulseaudio-plugin` | Volume plugin (`pulseaudio` is the panel `.desktop` basename) |
| `xfce4-power-manager` | Power plugin and daemon |
| `xfce4-notifyd` | Notification plugin and daemon |
| `unzip`, `curl` | Download and extract the B00merang theme and icon zips |
| `xrandr` | Apply display layout from `~/.config/monitors.xml` |
| `gtk-update-icon-cache` | Build the icon theme cache |
| `xfconf` | `xfconf-query` for theme, panel, and display settings |
| `python3` | Icon scaling, monitors.xml matching, xfconf XML restore |
| `systemd` | Provides `coredumpctl` for verification (already installed on Fedora Workstation; never added to the purge manifest) |

`wmctrl` and `xdotool` are **not** required and are not installed. A preflight check at the start of install lists each missing tool, the exact package for this distro, why it is needed, and one ready-to-copy install command, then offers to run it (`[y/N]`).

### Ubuntu / Debian (`apt`)

| Package | Why |
| --- | --- |
| `xfce4`, `xfce4-goodies` | XFCE desktop (panel, window manager, Thunar, and the rest of the session) |
| `plank` | Bottom dock |
| `xfce4-whiskermenu-plugin` | Start/Activities-style menu on the bottom XP taskbar |
| `xfce4-pulseaudio-plugin` | Volume plugin (`pulseaudio` is the panel `.desktop` basename) |
| `xfce4-power-manager` | Power plugin and daemon |
| `xfce4-notifyd` | Notification plugin and daemon |
| `unzip`, `curl` | Download and extract the B00merang theme and icon zips |
| `x11-xserver-utils` | Provides `xrandr` (and `xsetroot`) for the display layout |
| `libgtk-3-bin` | Provides `gtk-update-icon-cache` |
| `xfconf` | `xfconf-query` for theme, panel, and display settings |
| `python3` | Icon scaling, monitors.xml matching, xfconf XML restore |

Optional tools, if missing, are listed in preflight with their packages but are not in the preflight install command: `pulseaudio-utils` (`pactl`), `systemd-coredump` (`coredumpctl`), `x11-utils` (`xprop`), `efibootmgr`. `libglib2.0-bin` (`gsettings`) and `util-linux` (`setsid`) are usually already present.

Ubuntu's display manager unit is `gdm3` (not `gdm`). Switching to LightDM also writes `/etc/X11/default-display-manager`. GNOME session files may be `gnome.desktop` or `ubuntu.desktop`.

### WelcomeXP / nody-greeter packages

These are installed only by `--xp-login` (or menu item 4), not by plain `--install`.

Fedora: `lightdm`, `lightdm-gobject`, `lightdm-gobject-devel`, `gobject-introspection-devel`, `python3`, `python3-setuptools`, `cairo-devel`, `gcc`, `gcc-c++`, `make`, `git`, `curl`, `ca-certificates`, `tar`, `xz`, `patch`, `pkgconf-pkg-config`, `libxcb-devel`, `libX11-devel`, `gtk3-devel`, `xsetroot`, `xfconf`, `xfce4-session`, plus a session D-Bus package (`dbus-x11` or `dbus`) and Electron runtime libraries (`nss`, `mesa-libgbm`, `alsa-lib`, `libXScrnSaver`, and related GTK/X11 libs).

Ubuntu / Debian: `lightdm`, `liblightdm-gobject-1-dev`, `gobject-introspection`, `libgirepository1.0-dev`, `python3`, `python3-setuptools`, `libcairo2-dev`, `build-essential`, `libxcb1-dev`, `libx11-dev`, `libgtk-3-dev`, `x11-xserver-utils`, `git`, `curl`, `ca-certificates`, `tar`, `xz-utils`, `patch`, `pkg-config`, `xfconf`, `xfce4-session`, `dbus-x11`, `dbus-user-session`, plus Electron runtime libraries (`libnss3`, `libgbm1`, `libasound2` or `libasound2t64`, `libxss1`, and related GTK/X11 libs). t64 package names are used when those are the ones apt provides.

`setup-xp-login.sh` (and `--xp-login`) now runs a command preflight before any clone or build: it checks `command -v` for every tool the chosen steps need (`git`, `curl`, `tar`, `xz`, `python3`, `make`, `gcc`, `g++`, `pkg-config`) and installs the matching packages first. The full package list is also installed before `git clone`. unzip and rsync are not used by this login script, so they are not in that list.

Node 18.20.8 is required to build nody-greeter 1.6.2. If that Node version (and nvm) is missing, the script asks before installing **nvm v0.41.0** into `~/.nvm` (or `/root/.nvm` when the install runs as root) from the official [nvm-sh](https://github.com/nvm-sh/nvm) install script, then runs `nvm install 18.20.8` and leaves the nvm default alias unchanged. The prompt defaults to Yes and `--yes` answers yes. The Node 18.20.8 linux-x64 tarball is about 23 MB; the nvm install script is about 20 KB. If you decline, the script prints a clear error and stops. A marker file is written under `~/.cache/xfce-xp-luna-setup/` only when this script installed nvm, so revert can optionally remove that nvm copy and will not touch a pre-existing one.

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
- Asks whether to also remove packages this script installed (`Also remove these packages with sudo apt-get remove?` or `sudo dnf remove?`, default No). The script first lists the packages recorded in the install-time manifest (packages that were **not** already installed; pre-existing packages are never removed). `--purge-packages` skips that prompt and removes those packages. `--yes` alone keeps packages. If you answer yes, it runs `sudo dnf remove` or `sudo apt-get remove` only on the manifest entries.
- Deletes `~/.local/bin/xfce-apply-display-layout`, its XFCE autostart entry, and the saved EDID layout profile.
- If the WelcomeXP login screen was installed by this project (marker file, or `/etc/lightdm/lightdm.conf.d/99-welcomexp.conf` is present), runs the login-script revert so the next boot uses GDM again. The running display manager is not restarted. Revert also deletes `/etc/systemd/system/session-.scope.d/10-fast-stop.conf` when that file was written by this project, then runs `systemctl daemon-reload`. If this script installed nvm, you are asked whether to remove that nvm directory (default No). `sudo ./setup-xp-login.sh --revert --purge-nvm` removes it non-interactively; a plain `--yes --revert` leaves nvm in place.

`--remove --dry-run` shows the same prompts (including the package-removal question) and the plan, then exits without changing anything. After a real remove, a PASS/FAIL table confirms each item is gone (or correctly restored from the pre-install backup).

## Verification table

`./install.sh --verify` (and the end of install) always runs as the target user (`SUDO_USER` when the script was started with sudo), with that user's `HOME`, `DISPLAY`, `XAUTHORITY`, `DBUS_SESSION_BUS_ADDRESS`, and `XDG_RUNTIME_DIR` (from their live session, for example `/run/user/UID/bus`). Theme and icon files are also installed into that user's home, never `/root`. The verifier never respawns `xfce4-panel` as root. If that user has no live XFCE session (`xfce4-session`, or `xfce4-panel` plus `xfconfd`), session-only checks are printed as `SKIP (run ./install.sh --verify as your user inside XFCE)` instead of FAIL. A missing xrandr primary output in a VM is a WARN, not a FAIL.

The table prints a PASS/FAIL (or SKIP/WARN) line for each of these and exits non-zero if anything failed:

- Panel plugin names match a file in `/usr/share/xfce4/panel/plugins/*.desktop` (known aliases such as `pulseaudio-plugin` → `pulseaudio` and `xfce4powermanager` → `power-manager-plugin` are auto-fixed)
- Required plugins are present (whiskermenu, clock, systray, pulseaudio, power-manager-plugin, notification-plugin)
- `xfce4-panel` is running (respawned with `setsid` only when this is already running as that user inside a live XFCE session)
- External plugin wrappers are loaded (`wrapper-2.0` is resolved on Fedora under `/usr/lib64/xfce4/panel` and on Ubuntu/Debian under `/usr/lib/<triplet>/xfce4/panel`, for example `/usr/lib/x86_64-linux-gnu/xfce4/panel/wrapper-2.0`). `notification-plugin` comes from `xfce4-notifyd`
- No “could not be loaded” panel errors in the journal since install start
- PulseAudio server is reachable
- Plank is running, uses the XPLuna theme so it sits above the taskbar, and only one autostart is enabled
- The XP-style Ubuntu hills wallpaper (or the generated fallback) is installed and written for the desktop backdrops
- Luna theme, XP icon theme, and the folder-icon override are installed and selected
- Icon cache is present/valid
- Thunar launcher uses the XP folder icon
- No `coredumpctl` entries for `xfce4-panel`, `xfwm4`, `plank`, or `xfdesktop` since install start
- The panel is set to `output-name=Primary` and a primary xrandr output exists (WARN in a VM if no output is marked primary)
- The bottom taskbar is on the primary monitor (WARN in a VM if there is no primary output)
- **Warning only (never a fail, never changes firmware):** if `efibootmgr` is present, the first `BootOrder` entry should be a UEFI Fedora (or Ubuntu/Debian) entry, not a legacy BBS device. If it is not, the script prints a suggested `sudo efibootmgr -o ...` command and does not run it.
- If the WelcomeXP login screen is installed, `/etc/systemd/system/session-.scope.d/10-fast-stop.conf` exists, is marked as managed by this project, and sets `TimeoutStopSec=5s`

## XP Welcome login screen

`./install.sh --xp-login` (or menu item 4) runs the bundled `setup-xp-login.sh`. It:

- Installs the LightDM / nody-greeter build packages listed above
- Clones [WelcomeXP v0.4.2](https://github.com/mshernandez5/WelcomeXP) and [nody-greeter 1.6.2](https://github.com/JezerM/nody-greeter) into `~/welcomexp-login` if that tree already exists, otherwise into `~/.cache/xfce-xp-luna-setup/welcomexp-login`. Clones and the nody-greeter `npm` build run as the target user (not root). Before those steps the script runs `chown -R` on that work tree, `~/.nvm`, and `~/.npm`, including leftover root-owned files from an earlier `sudo` run, so `npm install` does not fail with EACCES on `node_modules`.
- Copies optional Tahoma fonts from a local Proton or Wine fonts folder when found (Franklin Gothic `FRADMIT.TTF` is also copied if present). Microsoft font binaries are **not** included in this repository and are never downloaded
- If Node 18.20.8 or nvm is missing, offers to install nvm v0.41.0 and Node 18.20.8 as described above, then builds nody-greeter, installs the theme into `/usr/share/web-greeter/themes/WelcomeXP` (world-readable, not under `/home`), writes `/etc/lightdm/lightdm.conf.d/99-welcomexp.conf` (`greeter-session=nody-greeter`, `user-session=xfce`, autologin off, and a distro-correct `session-wrapper`: `/etc/lightdm/Xsession` or `/etc/X11/Xsession` on Ubuntu, `/etc/X11/xinit/Xsession` on Fedora — never the greeter wrapper), writes `/etc/lightdm/Xgreeter` so the Electron greeter (only) starts with software GL, `--no-sandbox`, and `--disable-gpu`, writes an Xsession hook so `XDG_CONFIG_DIRS` includes `/etc/xdg` and greeter-only env does not leak into XFCE, chowns the target user's `~/.config`, `~/.cache`, and `~/.local`, sets AccountsService Session to `xfce` with SessionType `x11`, runs `restorecon` when SELinux is present, writes `/etc/X11/default-display-manager` on Ubuntu/Debian, and enables LightDM for the next boot (`gdm` on Fedora, `gdm3` on Ubuntu). In a VM it also sets `screensaver_timeout: 0` in `/etc/lightdm/web-greeter.yml`. An existing nody-greeter checkout (including one left in `/root/.cache/xfce-xp-luna-setup/welcomexp-login` from an earlier root run) is reused instead of cloned again
- Writes `/etc/systemd/system/session-.scope.d/10-fast-stop.conf` (`TimeoutStopSec=5s`) and runs `systemctl daemon-reload`, so a stuck WelcomeXP greeter is force-killed after 5 seconds instead of the default 45 (see below). You are asked about this step; the default is Yes. The same fix can be applied on its own with `sudo ./setup-xp-login.sh --fast-stop` or `./install.sh --xp-login-fast-stop`

GNOME stays installed. Switch the default session with `./install.sh --session gnome` or `--session xfce`.

### If the login screen breaks

1. Press `Ctrl+Alt+F3`
2. Log in as yourself
3. Check what is running, then revert and reboot:

```bash
systemctl status display-manager gdm3 gdm lightdm --no-pager
journalctl -b -u gdm -u gdm3 -u lightdm -u display-manager --no-pager
sudo tail -n 50 /var/log/lightdm/lightdm.log /var/log/lightdm/seat0-greeter.log
cat /etc/X11/default-display-manager
readlink -f /etc/systemd/system/display-manager.service
grep -E '^(Session|XSession|SessionType)=' /var/lib/AccountsService/users/$USER

sudo /path/to/xfce-xp-luna-automated-setup/setup-xp-login.sh --revert
sudo reboot
```

Or, from this repo: `sudo ./install.sh --xp-login-revert` and then reboot. Revert is safe to re-run. It enables GDM first (resolving the `gdm` / `gdm3` unit name), then disables LightDM, writes `/etc/X11/default-display-manager` back to GDM, restores or strips `X-LightDM-Allow-Greeter` on `ubuntu.desktop` / `gnome.desktop` / `xfce.desktop`, and restores the saved AccountsService session (including Ubuntu's default session name `ubuntu`, not only `xfce` or `gnome`).

Raw fallback if the script is missing. Enable GDM first so a display manager stays selected, then disable LightDM:

```bash
# Ubuntu
sudo systemctl unmask gdm3 gdm
sudo systemctl enable --force gdm3
sudo systemctl disable lightdm
sudo systemctl set-default graphical.target
printf '%s\n' /usr/sbin/gdm3 | sudo tee /etc/X11/default-display-manager
sudo reboot

# Fedora
sudo systemctl unmask gdm
sudo systemctl enable --force gdm
sudo systemctl disable lightdm
sudo systemctl set-default graphical.target
sudo reboot
```

If `systemctl status gdm3` (or `gdm`) shows the display manager is running but the screen is still black, force GDM to Xorg: in `/etc/gdm3/custom.conf` (Ubuntu) or `/etc/gdm/custom.conf` (Fedora), under `[daemon]`, set `WaylandEnable=false` (uncomment it if it is already there), then reboot. This is common in a QXL VM. On a detected VM, `--xp-login-revert` now sets `WaylandEnable=false` itself.

If the greeter appears but a login goes black, the saved session may still be `xfce` from the WelcomeXP install. Reset it to Ubuntu GNOME (`ubuntu`) or Fedora GNOME (`gnome`):

```bash
U=$(busctl --system call org.freedesktop.Accounts /org/freedesktop/Accounts org.freedesktop.Accounts FindUserByName s "$USER" | awk '{print $2}' | tr -d '"')
sudo busctl --system call org.freedesktop.Accounts "$U" org.freedesktop.Accounts.User SetSession s ubuntu
sudo busctl --system call org.freedesktop.Accounts "$U" org.freedesktop.Accounts.User SetXSession s ubuntu
sudo busctl --system call org.freedesktop.Accounts "$U" org.freedesktop.Accounts.User SetSessionType s wayland
sudo reboot
```

### Black screen after typing your password

If WelcomeXP is already installed and the screen stays black for about 45 seconds after you type your password, the greeter (`nody-greeter`) is hanging when LightDM stops its session. systemd then waits the default 45-second stop timeout before it force-kills `session-cN.scope`.

A full `--xp-login` install (this version and later) writes a systemd prefix drop-in at `/etc/systemd/system/session-.scope.d/10-fast-stop.conf` with `TimeoutStopSec=5s` and reloads systemd. To apply only that fix on a machine that already has the login screen:

```bash
sudo ./setup-xp-login.sh --fast-stop
```

Or, from this repo: `./install.sh --xp-login-fast-stop`. No reboot is required; the next login uses the shorter timeout. This drop-in applies to every `session-*.scope`, so a program that will not close on logout is also force-closed after 5 seconds.

`./setup-xp-login.sh --verify` checks that the file exists and contains `TimeoutStopSec=5s`. If it is missing, the check is reported as a failure.

## Known issues

- **GNOME 50 shell theme is not supported.** Do not enable the GNOME Shell user-theme extension with Windows XP Luna. The shell theme looks broken on GNOME 50. This installer never touches GNOME settings.
- **Black screen after typing your password (~45s).** After a WelcomeXP login, nody-greeter can hang on SIGTERM and systemd waits 45 seconds before killing the greeter session. The 5-second stop-timeout drop-in above fixes this. See [Black screen after typing your password](#black-screen-after-typing-your-password).
- **Black screen after revert (or after a failed login install).** Older versions could leave no display manager, or abort revert when AccountsService still had Ubuntu's session name `ubuntu` (the script only accepted `xfce` or `gnome`). Current revert enables GDM first, then disables LightDM, always writes GDM into `/etc/X11/default-display-manager`, restores `ubuntu`/`gnome`/`xfce` session files, and restores Session, XSession, and SessionType. Re-run `sudo ./install.sh --xp-login-revert` even if a previous revert already removed the LightDM drop-in. See [If the login screen breaks](#if-the-login-screen-breaks).
- **Black WelcomeXP greeter on a QXL/SPICE VM.** nody-greeter is Electron/Chromium. Hardware GL on QXL often draws a black login screen, and Ubuntu does not get upstream's `--no-sandbox` Xgreeter patch (that patch is Fedora-only). This script writes `/etc/lightdm/Xgreeter` with software rendering, `--no-sandbox`, and `--disable-gpu`, installs Electron runtime libraries such as `libnss3`/`libgbm1`/`libasound2`, and keeps the theme world-readable under `/usr/share/web-greeter/themes/WelcomeXP`. Re-run the login install, or write that wrapper and `sudo systemctl restart lightdm`, then switch back to the graphical VT (`Ctrl+Alt+F1` or `F7`). Collect greeter logs from a TTY with `sudo tail -n 50 /var/log/lightdm/lightdm.log /var/log/lightdm/seat0-greeter.log`.
- **XFCE failsafe session dialog after a WelcomeXP login.** xfce4-session could not read `FailsafeSessionName` because xfconfd had no session bus, `XDG_CONFIG_DIRS` omitted `/etc/xdg`, `~/.config` was left root-owned by a `sudo` install, or LightDM did not run the distro Xsession. The login script now installs `xfconf`, `xfce4-session`, and `dbus-x11`/`dbus-user-session`, sets a distro `session-wrapper` (never `/etc/lightdm/Xgreeter`), writes an Xsession hook that keeps `/etc/xdg` in `XDG_CONFIG_DIRS` and unsets greeter-only env, and chowns `~/.config`, `~/.cache`, and `~/.local`. Re-run `sudo ./setup-xp-login.sh --yes`, then `sudo systemctl restart lightdm`.
- **Logout black screen.** If logging out of XFCE (or switching sessions) leaves a black screen, from another TTY (`Ctrl+Alt+F3`) or after a remote login run: `sudo systemctl restart gdm` on Fedora, `sudo systemctl restart gdm3` on Ubuntu, or `sudo systemctl restart lightdm` if LightDM is the active display manager.
- **BIOS Fast Boot / "no boot drive".** A firmware "no boot drive" message after a reboot is a firmware-side issue, not something this script changes. In the motherboard firmware, disable Fast Boot / Ultra Fast Boot if the machine skips the Fedora (or Ubuntu) UEFI entry. The verifier only *warns* if `efibootmgr` shows a legacy BBS device first in `BootOrder`; it never writes the boot order.
- **Wrong panel plugin names crash the panel.** Always use the `.desktop` basename (`pulseaudio`, `power-manager-plugin`). The module names `pulseaudio-plugin` and `xfce4powermanager` are wrong. The “Plugin X could not be loaded, remove it?” dialog’s **Quit** button kills the entire panel, not just the plugin. This script names plugins correctly and the verifier auto-fixes those aliases.
- **Panel did not come back after a restart.** Start it with `setsid -f xfce4-panel`, not only `xfce4-panel -r` (`-r` does nothing if the process is already gone).
- **Upstream 48px folder icons are missing** in B00merang Windows-XP icons 3.1, so Thunar (which often asks for 48px) would otherwise show a generic icon. The `Windows-XP-Jeff` override fills those sizes from the 128px XP yellow folder.

## Running from the Ubuntu VM CD

The refreshed ISO is labeled `XPSETUP` and uses Rock Ridge / Joliet names (so you get `install.sh`, not `INSTALL.SH`). In the Ubuntu VM, after the CD is updated:

```bash
# If the desktop already mounted it:
cd /media/$USER/XPSETUP

# Or mount it yourself:
sudo mkdir -p /mnt/cdrom
sudo mount /dev/sr0 /mnt/cdrom
cd /mnt/cdrom

chmod +x install.sh setup-xp-login.sh
./install.sh
```

On a fresh Ubuntu GNOME box, preflight will list missing tools such as `curl` and `xfconf-query` with their Ubuntu packages (`curl`, `xfconf`) and print one command, for example:

```bash
sudo apt update && sudo apt install -y curl xfconf
```

Answer `y` to let the script run that command, or paste it yourself and re-run `./install.sh`. A tarball is also on the CD as `xfce-xp-luna-automated-setup.tar.gz` if you would rather copy it off and extract it.

## Credits and license

- Window and GTK theme: [B00merang-Project/Windows-XP](https://github.com/B00merang-Project/Windows-XP) (release 3.1)
- Icon theme: [B00merang-Artwork/Windows-XP](https://github.com/B00merang-Artwork/Windows-XP) (release 3.1)
- Welcome login theme: [mshernandez5/WelcomeXP](https://github.com/mshernandez5/WelcomeXP) (v0.4.2)
- Greeter: [JezerM/nody-greeter](https://github.com/JezerM/nody-greeter) (1.6.2)

Both B00merang projects are licensed under the **GNU General Public License v2.0**. This installer only downloads and installs those files into your home directory; it does not relicense them. See `LICENSE.md` in each upstream repository for the full GPL-2.0 text. WelcomeXP and nody-greeter are fetched at install time; see their repositories for their licenses.
