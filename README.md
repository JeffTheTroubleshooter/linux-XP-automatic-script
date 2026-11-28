# linux-XP-automatic-script

This script installs the themes and desktop settings needed to make Linux (Fedora or Ubuntu/Debian, in an XFCE session) look like Windows XP.

It applies the B00merang Windows XP Luna theme, an XP-style bottom taskbar with a Start (Whisker) button, a Plank dock, and classic XP yellow folder icons in Thunar. It does not change GNOME settings.

An optional extra step can replace GDM with a Windows XP Welcome login screen. That is not part of a normal desktop install.

The repository is https://github.com/JeffTheTroubleshooter/linux-XP-automatic-script (private). On the setup CD, `install.sh` and `setup-xp-login.sh` are at the disc root, and the project folder is still named `xfce-xp-luna-automated-setup` (same as earlier ISOs).

## How to run

From a terminal, in the project folder (or from the CD):

```bash
sudo ./install.sh
```

With no arguments, `install.sh` opens a menu:

1. Install — install the XP Luna desktop look.
2. Verify — check that the desktop look is in place (no changes, except known panel-plugin name fixes when you are in XFCE).
3. Remove — undo what this script added. Asks whether to also remove packages this script installed (default No). If the XP login screen was installed, it first reverts to GDM, then asks whether to also remove the XP login software (nody-greeter, the WelcomeXP theme, and LightDM if this script installed it; default No). GDM is never removed.
4. Install XP Welcome login screen — optional login-screen install (uses `setup-xp-login.sh`).
5. Revert XP login to GDM — switch the login screen back to GDM.
6. Apply the 5-second login stop-timeout fix — only the short hang-timeout fix.
7. Quit

Install, remove, and login-screen steps ask y/N, then show a short summary, then ask `Proceed? [y/N]`. Theme and package-install steps default to Yes if you press Enter. Destructive steps (remove, the package-removal prompt, the XP-login-software prompt, login-screen install or revert) default to No.

## install.sh options

- `--install` — Run the desktop install (same as menu item 1). Prompts unless you also pass `--yes`.
- `--skip-packages` — Install without using `dnf` or `apt`. Use this when the required packages are already installed.
- `--verify` — Run the install checks only (same as menu item 2).
- `--remove` / `--uninstall` — Revert everything this script added (same as menu item 3). Confirms first (default No). Then lists packages recorded in the install-time manifest (packages this script installed, never ones that were already on the system) and asks: `Also remove these packages with sudo apt-get remove?` or `sudo dnf remove?` `[y/N]` (default No). If the XP login was installed, after you agree to revert to GDM it lists the XP login software and asks: `Also remove this XP login software?` `[y/N]` (default No). That software is nody-greeter, the WelcomeXP theme, and LightDM only if this script installed it (if there is no install-time record, the prompt says clearly that LightDM was added for the XP login but may have already been present). GDM is never removed. Before LightDM is removed, GDM is enabled and LightDM is disabled so the next boot still has a login.
- `--purge-packages` — Use with `--remove` only. Remove those manifest packages without asking (already yes). Pre-existing packages are never removed.
- `--purge-xp-login` — Use with `--remove` only. After reverting the XP login to GDM, also remove nody-greeter, the WelcomeXP theme, and LightDM if this script installed it, without asking (already yes). A pre-existing LightDM is never removed. GDM is never removed.
- `--dry-run` — Show the prompts and the plan, and change nothing. Works with install (the default if you pass only `--dry-run`), `--remove`, `--xp-login`, and `--xp-login-revert`.
- `-y` / `--yes` — Answer yes to prompts, including Proceed and most destructive confirms, so you can run non-interactively. Does not install the optional XP Welcome login screen unless you also pass `--xp-login`. On `--remove`, packages are kept unless you also pass `--purge-packages`, and the XP login software is kept unless you also pass `--purge-xp-login`.
- `--reset-dock` — On install, rebuild Plank pins from the current GNOME favorite-apps list instead of keeping an existing dock.
- `--xp-login` — Also install the optional WelcomeXP LightDM login screen (see below). Warns that this replaces GDM for GNOME too. Does not restart the running display manager.
- `--xp-login-revert` — Switch the login screen back to GDM. Does not restart the running display manager. Confirms first (default No). Also removes this project's 5-second login-session stop-timeout drop-in if it is present.
- `--xp-login-fast-stop` — Apply only the 5-second login-session stop-timeout fix. Does not switch the display manager and does not need a reboot.
- `--session NAME` — Set the default session to `xfce`, `gnome`, or `ubuntu` (needs sudo).
- `--help` — Show help.

`--purge-packages` and `--purge-xp-login` can only be used with `--remove`.

## setup-xp-login.sh

This optional script installs a Windows XP Welcome login screen (WelcomeXP + nody-greeter + LightDM). It never restarts the running display manager; reboot when you are ready. Running only this script does not install the XFCE desktop theme — use `sudo ./install.sh --yes` for that, then log out and back in.

With no arguments it opens a menu:

1. Install (needs sudo; does not reboot or restart GDM)
2. Verify
3. Revert to GDM (needs sudo)
4. Build nody-greeter only
5. Apply the 5-second login stop-timeout fix (needs sudo)
6. Quit

Options:

- `install` / `--install` — Install the WelcomeXP login screen (needs sudo).
- `--build` — Build nody-greeter only (no sudo). Does not change the display manager.
- `--verify` — Check files and config. Does not switch the display manager.
- `--dry-run` — Print what install (or the other action) would do, and change nothing.
- `--revert` — Restore GDM and backed-up login configs (needs sudo).
- `--purge` — With `--revert`, also remove nody-greeter and the WelcomeXP theme, and LightDM if this script installed it (never a pre-existing LightDM; never GDM). GDM is enabled and LightDM is disabled before the lightdm package is removed.
- `--purge-lightdm` — With `--revert --purge`, also remove LightDM when there is no install-time record (it was added for the XP login, but may have already been present). Still never removes GDM or a recorded pre-existing LightDM.
- `--purge-nvm` — With `--revert`, also remove nvm if this script installed it.
- `--fast-stop` — Apply only the 5-second login-session stop-timeout fix (needs sudo).
- `--session NAME` — Set the user's default session to `xfce`, `gnome`, or `ubuntu`.
- `-y` / `--yes` — Answer yes to every prompt (non-interactive).
- `--help` — Show help.

If the login screen fails after reboot: press Ctrl+Alt+F3, log in, then run `sudo ./setup-xp-login.sh --revert` and reboot.

## Credits / Sources

These are the upstream projects the scripts download. The URLs below are taken from the script source (not guessed).

- Windows XP Luna theme (B00merang, tag 3.1): https://github.com/B00merang-Project/Windows-XP — downloaded as https://github.com/B00merang-Project/Windows-XP/archive/refs/tags/3.1.zip
- Windows XP icons (B00merang, tag 3.1): https://github.com/B00merang-Artwork/Windows-XP — downloaded as https://github.com/B00merang-Artwork/Windows-XP/archive/refs/tags/3.1.zip
- WelcomeXP login theme (tag v0.4.2): https://github.com/mshernandez5/WelcomeXP.git
- nody-greeter (tag 1.6.2): https://github.com/JezerM/nody-greeter.git
- nvm (v0.41.0), used only if the login script needs to install Node 18: https://github.com/nvm-sh/nvm — installer https://raw.githubusercontent.com/nvm-sh/nvm/v0.41.0/install.sh

The desktop wallpaper shipped with this project (`assets/wallpapers/xp-ubuntu-hills.jpg`) is an original image, not Microsoft's Bliss photograph.
