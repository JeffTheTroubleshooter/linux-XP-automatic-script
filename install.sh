#!/usr/bin/env bash
# linux-XP-automatic-script — idempotent Fedora or Ubuntu/Debian installer
# Repository: https://github.com/JeffTheTroubleshooter/linux-XP-automatic-script
# for an XFCE session that uses the B00merang Windows XP Luna theme, a
# XP-style bottom taskbar with a Whisker Start button, and Plank. Does not change GNOME settings.
# Detects the distro from /etc/os-release (override with XP_FORCE_DISTRO=ubuntu|fedora).
set -euo pipefail

VERSION="1.17.0"
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
SCRIPT_NAME="$(basename "$0")"

# Always operate on the invoking user's home, even when this script is run
# with sudo. Otherwise themes, icons, and verification look under /root.
if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != root ]]; then
  TARGET_USER="${SUDO_USER}"
elif [[ "$(id -u)" -eq 0 ]]; then
  TARGET_USER="root"
else
  TARGET_USER="${USER:-$(id -un)}"
fi
TARGET_HOME="$(getent passwd "${TARGET_USER}" | cut -d: -f6)"
if [[ -z "${TARGET_HOME}" || ! -d "${TARGET_HOME}" ]]; then
  printf 'ERROR: Cannot resolve home directory for %s\n' "${TARGET_USER}" >&2
  exit 1
fi
export HOME="${TARGET_HOME}"
export USER="${TARGET_USER}"
export LOGNAME="${TARGET_USER}"
export XDG_CACHE_HOME="${TARGET_HOME}/.cache"
export XDG_CONFIG_HOME="${TARGET_HOME}/.config"
export XDG_DATA_HOME="${TARGET_HOME}/.local/share"
export XDG_STATE_HOME="${TARGET_HOME}/.local/state"
# xfce4-session requires /etc/xdg (the dialog says "/etc") in XDG_CONFIG_DIRS
# when that variable is set. Never export a value that omits it.
if [[ -n "${XDG_CONFIG_DIRS:-}" ]]; then
  case ":${XDG_CONFIG_DIRS}:" in
    *:/etc/xdg:*|*:/etc/xdg/:*) ;;
    *) export XDG_CONFIG_DIRS="${XDG_CONFIG_DIRS}:/etc/xdg" ;;
  esac
fi

THEME_GTK="Windows XP Luna"
ICON_BASE="Windows-XP-3.1"
ICON_OVERRIDE="Windows-XP-Jeff"
THEME_TAG="3.1"
THEME_ZIP_URL="https://github.com/B00merang-Project/Windows-XP/archive/refs/tags/${THEME_TAG}.zip"
ICON_ZIP_URL="https://github.com/B00merang-Artwork/Windows-XP/archive/refs/tags/${THEME_TAG}.zip"

CACHE_DIR="${HOME}/.cache/xfce-xp-luna-setup"
BACKUP_ROOT="${HOME}/.config/xfce4/xp-luna-setup-backup"
STATE_FILE="${BACKUP_ROOT}/last-install-start"
LATEST_LINK="${BACKUP_ROOT}/latest"
OVERRIDE_THEME="${HOME}/.local/share/icons/${ICON_OVERRIDE}"
THUNAR_DESKTOP_USER="${HOME}/.local/share/applications/thunar.desktop"
PLANK_AUTOSTART="${HOME}/.config/autostart/plank.desktop"
SYS_THEME_ROOT="/usr/share/themes"
SYS_ICON_ROOT="/usr/share/icons"
SYS_WALL_ROOT="/usr/share/backgrounds/xfce-xp-luna"
SYS_XFCONF_ROOT="/etc/xdg/xfce4/xfconf/xfce-perchannel-xml"
XUBUNTU_XFCONF_ROOT="/etc/xdg/xdg-xubuntu/xfce4/xfconf/xfce-perchannel-xml"
APPLY_BIN="${HOME}/.local/bin/xfce-xp-luna-apply"
APPLY_DESKTOP="${HOME}/.config/autostart/xfce-xp-luna-apply.desktop"
APPLY_STAMP="${BACKUP_ROOT}/theme-applied"
# p=8 is the usual XFCE value for a bottom (south) horizontal panel; p=6 is the top panel.
PANEL_POSITION="p=8;x=0;y=0"
PANEL_SIZE=32
PLANK_ICON_SIZE=48
PLANK_ABOVE_GAP=8
PLANK_THEME_NAME="XPLuna"
# Original XP-style landscape shipped in the repo / ISO (not Microsoft's Bliss).
BUNDLED_WALLPAPER_REL="assets/wallpapers/xp-ubuntu-hills.jpg"
XP_DESKTOP_COLOR="#3A6EA5"
ORIGINAL_BACKUP="${BACKUP_ROOT}/original"
PKG_MANIFEST="${BACKUP_ROOT}/packages-installed-by-script.txt"
LIGHTDM_MANIFEST_NAME="lightdm-installed-by-script.txt"
LIGHTDM_PREEXISTING_NAME="lightdm-already-present"
LIGHTDM_MANIFEST="${BACKUP_ROOT}/${LIGHTDM_MANIFEST_NAME}"
LIGHTDM_PREEXISTING="${BACKUP_ROOT}/${LIGHTDM_PREEXISTING_NAME}"
RPM_SNAPSHOT="${BACKUP_ROOT}/rpm-before-install.txt"
LAYOUT_BIN="${HOME}/.local/bin/xfce-apply-display-layout"
LAYOUT_DESKTOP="${HOME}/.config/autostart/xfce-apply-display-layout.desktop"
LAYOUT_PROFILE="${HOME}/.config/xfce4/xp-luna-setup-display-layout.json"
LAYOUT_SRC="${SCRIPT_DIR}/files/xfce-apply-display-layout"
XP_LOGIN_SCRIPT="${SCRIPT_DIR}/setup-xp-login.sh"
XP_LOGIN_MARKER="${BACKUP_ROOT}/xp-login-installed"
XP_LOGIN_DROPIN="/etc/lightdm/lightdm.conf.d/99-welcomexp.conf"
SESSION_SCOPE_DROPIN="/etc/systemd/system/session-.scope.d/10-fast-stop.conf"
SESSION_SCOPE_MARK="Managed by xfce-xp-luna-automated-setup (setup-xp-login.sh)"
CLOCK_FMT='%a %b %-d %-I:%M:%S %p'
CLOCK_FONT='Noto Sans 10'
CLOCK_TOOLTIP='%A, %B %-d, %Y'

# Valid xfce4-panel plugin names are the basename of
# /usr/share/xfce4/panel/plugins/*.desktop (NOT the X-XFCE-Module field).
# Wrong names produce "Plugin X could not be loaded, remove it?" and clicking
# Quit kills the whole panel.
declare -A PLUGIN_ALIASES=(
  [pulseaudio-plugin]=pulseaudio
  [xfce4powermanager]=power-manager-plugin
  [power-manager]=power-manager-plugin
  [xfce4-pulseaudio-plugin]=pulseaudio
  [xfce4-whiskermenu-plugin]=whiskermenu
  [notifications]=notification-plugin
  [notification]=notification-plugin
  [statusnotifier]=systray
  [indicator]=systray
)

SKIP_PACKAGES=0
DO_VERIFY=0
DO_UNINSTALL=0
DO_INSTALL=0
DO_XP_LOGIN=0
DO_XP_LOGIN_REVERT=0
DO_XP_LOGIN_FAST_STOP=0
DO_SESSION=0
SESSION_NAME=""
RESET_DOCK=0
VERIFY_ONLY=0
DRY_RUN=0
PURGE_PACKAGES=0
PURGE_XP_LOGIN=0
ASSUME_YES=0
INSTALL_START=""
FAILS=0
# Selected by the install / remove prompts (1 = yes).
DO_STEP_PACKAGES=0
DO_STEP_THEME=0
DO_STEP_THUNAR=0
DO_STEP_PLANK=0
DO_STEP_PANEL=0
DO_STEP_DISPLAY=0
DO_STEP_XP_LOGIN=0
DO_STEP_PURGE=0
DO_STEP_LOGIN_REVERT=0
DO_STEP_PURGE_NVM=0
DO_STEP_PURGE_XP_LOGIN=0
DO_STEP_PURGE_LIGHTDM=0
SKIP_XP_LOGIN_PROMPTS=0

# Package lists, PKG_MGR, GDM_UNIT, and GNOME_DESKTOP are set by init_distro.
# wmctrl/xdotool are not used and are not installed.
REQUIRED_PKGS=()
XP_LOGIN_PKGS=()
INSTALL_TOOLS=()
DISTRO=""
HOST_DISTRO=""
DISTRO_ID=""
DISTRO_LIKE=""
DISTRO_FORCED=0
PKG_MGR=""
PKG_LABEL=""
GDM_SERVICE=""
GDM_UNIT=""
LIGHTDM_BIN=""
GDM_BIN=""
GNOME_DESKTOP=""

usage() {
  cat <<EOF
${SCRIPT_NAME} ${VERSION} — install, verify, or remove the XFCE XP Luna setup

Usage:
  ${SCRIPT_NAME}                Interactive menu
  ${SCRIPT_NAME} --install      Desktop install (prompts unless --yes)
  ${SCRIPT_NAME} --skip-packages
                                Install without the package manager (packages
                                already present)
  ${SCRIPT_NAME} --verify       Run install checks only (as the target user,
                                even under sudo; skips session checks if you
                                are not inside XFCE)
  ${SCRIPT_NAME} --remove       Revert everything this script added.
                                Asks whether to also remove packages this
                                script installed (default No). If the XP
                                login was installed, after reverting to
                                GDM it also asks whether to remove the XP
                                login software (default No). --yes does
                                not purge packages or XP login software
                                unless you also pass --purge-packages or
                                --purge-xp-login
  ${SCRIPT_NAME} --uninstall    Same as --remove
  ${SCRIPT_NAME} --remove --dry-run
                                Print what --remove would do, change nothing
  ${SCRIPT_NAME} --remove --purge-packages
                                Also sudo remove packages this script
                                installed (never pre-existing packages).
                                Skips the package-removal prompt (already yes)
  ${SCRIPT_NAME} --remove --purge-xp-login
                                After reverting the XP login to GDM, also
                                remove nody-greeter, the WelcomeXP theme,
                                and LightDM if this script installed it
                                (never a pre-existing LightDM; never GDM).
                                Skips the XP-login-software prompt (already yes)
  ${SCRIPT_NAME} --reset-dock   On install, rebuild Plank pins from GNOME
                                favorite-apps (default: keep an existing dock)
  ${SCRIPT_NAME} --xp-login     Optional: install the WelcomeXP LightDM login
                                screen (sudo; does not restart the running DM)
  ${SCRIPT_NAME} --xp-login --dry-run
                                Print the WelcomeXP install plan, change nothing
  ${SCRIPT_NAME} --xp-login-revert
                                Switch the login screen back to GDM (sudo;
                                does not restart the running DM)
  ${SCRIPT_NAME} --xp-login-fast-stop
                                Apply only the 5s login-session stop-timeout
                                fix (sudo; no display-manager change, no reboot)
  ${SCRIPT_NAME} --session NAME Set the default session to xfce, gnome, or ubuntu (sudo)
  ${SCRIPT_NAME} --dry-run      Show the install (or other action's) plan only
  ${SCRIPT_NAME} -y, --yes      Answer yes to prompts (non-interactive).
                                Does not install the optional XP Welcome
                                login screen unless you also pass --xp-login
  --help                        Show this help

Install and remove ask y/N before each step, print a short summary, then
ask Proceed? [y/N]. Destructive actions (remove, package purge, and XP
login revert) default to No if you just press Enter. --yes answers yes to
those, including Proceed, except the optional package-removal and
XP-login-software prompts on --remove: packages and the XP login software
are kept unless you also pass --purge-packages or --purge-xp-login. The
optional XP Welcome login screen is installed only when you pass --xp-login
(and confirm, or also pass --yes).

If stdin is not a terminal and you did not pass --yes, the script aborts
unless answers are piped in. --dry-run still shows the prompts and the
plan, and changes nothing.

Does not touch GNOME settings. Verification also runs at the end of install
and after a successful remove. --xp-login is optional; --install will ask
about it. --verify does not prompt. Theme and icon files go into the
invoking user's home even if the script is run with sudo. Post-install
verify is re-run as that user with their session environment and never
respawns the panel as root.

Supports Fedora (dnf) and Ubuntu/Debian (apt). The distro is read from
/etc/os-release. Override with XP_FORCE_DISTRO=ubuntu or
XP_FORCE_DISTRO=fedora (test only; a real install is refused). Preflight
prints each missing tool, the exact package for this distro, why it is
needed, and one copy-paste install command, then offers to run it.
EOF
}

log()  { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }

stdin_is_pipe() {
  [[ -p /dev/fd/0 || -p /proc/self/fd/0 ]]
}

# Prompts are required for install/remove/login changes unless --yes.
# A real TTY is fine. Piped answers are also fine (for tests and scripts).
# Anything else (cron, </dev/null) must pass --yes.
require_prompts_ok() {
  if [[ "${ASSUME_YES}" -eq 1 || -t 0 ]]; then
    return 0
  fi
  if stdin_is_pipe; then
    return 0
  fi
  die "stdin is not a terminal. Re-run in a terminal, pipe y/n answers, or pass --yes."
}

# confirm "Question" y|n
# y = default Yes [Y/n], n = default No [y/N].
# --yes always answers yes (including destructive confirms and Proceed).
# Returns 0 for yes, 1 for no.
confirm() {
  local prompt="$1" default="${2:-n}" reply hint
  if [[ "${default}" == y ]]; then
    hint="[Y/n]"
  else
    hint="[y/N]"
  fi
  if [[ "${ASSUME_YES}" -eq 1 ]]; then
    printf '%s %s y  (--yes)\n' "${prompt}" "${hint}"
    return 0
  fi
  while true; do
    printf '%s %s ' "${prompt}" "${hint}"
    if ! IFS= read -r reply; then
      reply=""
    fi
    reply="${reply#"${reply%%[![:space:]]*}"}"
    reply="${reply%"${reply##*[![:space:]]}"}"
    if [[ -z "${reply}" ]]; then
      if [[ "${default}" == y ]]; then
        return 0
      fi
      return 1
    fi
    case "${reply}" in
      y|Y|yes|YES) return 0 ;;
      n|N|no|NO) return 1 ;;
      *) printf 'Please answer y or n.\n' ;;
    esac
  done
}

confirm_proceed() {
  printf '\n'
  if confirm "Proceed?" n; then
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      log "Dry run — no changes will be made"
    fi
    return 0
  fi
  log "Cancelled. Nothing was changed."
  return 1
}

print_plan_lines() {
  local line
  if ! ((${#})); then
    printf '  (none)\n'
    return 0
  fi
  for line in "$@"; do
    printf '  - %s\n' "${line}"
  done
}

xp_login_warning() {
  cat <<EOF

WARNING: The XP Welcome login screen replaces GDM (${GDM_UNIT}) with LightDM
for the next boot. That is the login screen for every session, including
GNOME. GNOME itself stays installed, but you will not get the GDM login
screen until you revert.

This does not restart the running display manager. Reboot when you are ready.

If the login screen fails after reboot:
  1. Press Ctrl+Alt+F3 and log in
  2. sudo ./install.sh --xp-login-revert
     or: sudo ./setup-xp-login.sh --revert
  3. sudo reboot

Raw fallback (enable GDM first so a display manager stays selected):
  sudo systemctl unmask ${GDM_UNIT} && sudo systemctl enable --force ${GDM_UNIT} && sudo systemctl disable lightdm && sudo systemctl set-default graphical.target && sudo reboot

EOF
}

timestamp_now() { date --iso-8601=seconds; }

record_install_start() {
  mkdir -p "${BACKUP_ROOT}"
  INSTALL_START="$(timestamp_now)"
  printf '%s\n' "${INSTALL_START}" > "${STATE_FILE}"
}

load_install_start() {
  if [[ -z "${INSTALL_START}" && -f "${STATE_FILE}" ]]; then
    INSTALL_START="$(tr -d '[:space:]' < "${STATE_FILE}")"
  fi
  if [[ -z "${INSTALL_START}" ]]; then
    INSTALL_START="2 hours ago"
  fi
}

valid_plugin_name() {
  local name="$1" dest
  [[ -n "${name}" ]] || return 1
  if [[ -f "/usr/share/xfce4/panel/plugins/${name}.desktop" ]]; then
    printf '%s\n' "${name}"
    return 0
  fi
  dest="${PLUGIN_ALIASES[$name]:-}"
  if [[ -n "${dest}" && -f "/usr/share/xfce4/panel/plugins/${dest}.desktop" ]]; then
    printf '%s\n' "${dest}"
    return 0
  fi
  return 1
}

xfce_session_live() {
  pgrep -u "${TARGET_USER}" -x xfce4-session >/dev/null 2>&1 \
    || { [[ "${XDG_CURRENT_DESKTOP:-}" == *XFCE* ]] && [[ "$(id -un)" == "${TARGET_USER}" ]]; }
}

target_has_xfce_session() {
  # A stray xfce4-panel process is not enough; xfconfd or xfce4-session
  # must also be running so session checks can talk to the live desktop.
  pgrep -u "${TARGET_USER}" -x xfce4-session >/dev/null 2>&1 && return 0
  pgrep -u "${TARGET_USER}" -x xfce4-panel >/dev/null 2>&1 \
    && pgrep -u "${TARGET_USER}" -x xfconfd >/dev/null 2>&1
}

xfconf_ok() {
  have xfconf-query && pgrep -u "${TARGET_USER}" -x xfconfd >/dev/null 2>&1
}

import_target_session_env() {
  local uid runtime pid proc key val
  uid="$(id -u "${TARGET_USER}" 2>/dev/null || true)"
  [[ -n "${uid}" ]] || return 0
  runtime="/run/user/${uid}"
  if [[ "$(id -u)" -eq 0 && "${TARGET_USER}" != root ]]; then
    if [[ -d "${runtime}" ]]; then
      export XDG_RUNTIME_DIR="${runtime}"
    fi
    if [[ -S "${runtime}/bus" ]]; then
      export DBUS_SESSION_BUS_ADDRESS="unix:path=${runtime}/bus"
    fi
  elif [[ -z "${XDG_RUNTIME_DIR:-}" && -d "${runtime}" ]]; then
    export XDG_RUNTIME_DIR="${runtime}"
  fi
  if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" && -S "${runtime}/bus" ]]; then
    export DBUS_SESSION_BUS_ADDRESS="unix:path=${runtime}/bus"
  fi

  pid=""
  for proc in xfce4-session xfwm4 xfce4-panel xfce4-notifyd dbus-daemon; do
    pid="$(pgrep -u "${TARGET_USER}" -x "${proc}" 2>/dev/null | head -n 1 || true)"
    if [[ -n "${pid}" ]]; then
      break
    fi
  done
  if [[ -n "${pid}" && -r "/proc/${pid}/environ" ]]; then
    while IFS= read -r -d '' entry; do
      key="${entry%%=*}"
      val="${entry#*=}"
      case "${key}" in
        DISPLAY|XAUTHORITY|DBUS_SESSION_BUS_ADDRESS|XDG_RUNTIME_DIR|WAYLAND_DISPLAY)
          if [[ -n "${val}" ]]; then
            # Always prefer the target user's live session when running as root.
            if [[ "$(id -u)" -eq 0 && "${TARGET_USER}" != root ]]; then
              export "${key}=${val}"
            elif [[ -z "${!key:-}" ]]; then
              export "${key}=${val}"
            fi
          fi
          ;;
      esac
    done < "/proc/${pid}/environ"
  fi
  if [[ -z "${DISPLAY:-}" && -S /tmp/.X11-unix/X0 ]]; then
    export DISPLAY=":0"
  fi
  if [[ -z "${XAUTHORITY:-}" ]]; then
    if [[ -f "${TARGET_HOME}/.Xauthority" ]]; then
      export XAUTHORITY="${TARGET_HOME}/.Xauthority"
    elif [[ -f "${runtime}/gdm/Xauthority" ]]; then
      export XAUTHORITY="${runtime}/gdm/Xauthority"
    fi
  fi
}

run_as_target() {
  local uid runtime
  if [[ "$(id -u)" -ne 0 || "${TARGET_USER}" == root ]]; then
    "$@"
    return
  fi
  uid="$(id -u "${TARGET_USER}")"
  runtime="${XDG_RUNTIME_DIR:-/run/user/${uid}}"
  if have runuser; then
    runuser -u "${TARGET_USER}" -- env \
      HOME="${TARGET_HOME}" USER="${TARGET_USER}" LOGNAME="${TARGET_USER}" \
      DISPLAY="${DISPLAY:-}" XAUTHORITY="${XAUTHORITY:-}" \
      DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-}" \
      XDG_RUNTIME_DIR="${runtime}" \
      WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-}" \
      XDG_CACHE_HOME="${TARGET_HOME}/.cache" \
      XDG_CONFIG_HOME="${TARGET_HOME}/.config" \
      XDG_DATA_HOME="${TARGET_HOME}/.local/share" \
      XDG_STATE_HOME="${TARGET_HOME}/.local/state" \
      "$@"
  elif have sudo; then
    sudo -u "${TARGET_USER}" -H env \
      DISPLAY="${DISPLAY:-}" XAUTHORITY="${XAUTHORITY:-}" \
      DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-}" \
      XDG_RUNTIME_DIR="${runtime}" \
      WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-}" \
      "$@"
  else
    die "Cannot run commands as ${TARGET_USER} (need runuser or sudo)"
  fi
}

fix_target_home_ownership() {
  [[ "$(id -u)" -eq 0 && "${TARGET_USER}" != root ]] || return 0
  local p
  for p in \
    "${HOME}/.themes/${THEME_GTK}" \
    "${HOME}/.local/share/themes/${THEME_GTK}" \
    "${HOME}/.icons/${ICON_BASE}" \
    "${HOME}/.local/share/icons/${ICON_BASE}" \
    "${OVERRIDE_THEME}" \
    "${THUNAR_DESKTOP_USER}" \
    "${PLANK_AUTOSTART}" \
    "${CACHE_DIR}" \
    "${BACKUP_ROOT}" \
    "${LAYOUT_BIN}" \
    "${LAYOUT_DESKTOP}" \
    "${LAYOUT_PROFILE}" \
    "${HOME}/.config/plank" \
    "${HOME}/.config/autostart" \
    "${HOME}/.local/bin" \
    "${HOME}/.local/share/applications" \
    "${HOME}/.config" \
    "${HOME}/.cache" \
    "${HOME}/.local"
  do
    [[ -e "${p}" ]] || continue
    find "${p}" -user root -exec chown -h "${TARGET_USER}:" {} + 2>/dev/null || chown -hR "${TARGET_USER}:" "${p}" 2>/dev/null || true
  done
}

is_virtual_machine() {
  if have systemd-detect-virt && systemd-detect-virt -q >/dev/null 2>&1; then
    return 0
  fi
  if [[ -r /sys/class/dmi/id/product_name ]]; then
    case "$(tr '[:upper:]' '[:lower:]' < /sys/class/dmi/id/product_name)" in
      *kvm*|*qemu*|*virtualbox*|*vmware*|*virtual*|*bochs*|*xen*) return 0 ;;
    esac
  fi
  grep -qiE 'hypervisor|^flags\\b.*\\bhypervisor\\b' /proc/cpuinfo 2>/dev/null
}

find_panel_wrapper() {
  local f
  for f in \
    /usr/lib64/xfce4/panel/wrapper-2.0 \
    /usr/lib/xfce4/panel/wrapper-2.0 \
    /usr/lib/x86_64-linux-gnu/xfce4/panel/wrapper-2.0 \
    /usr/lib/aarch64-linux-gnu/xfce4/panel/wrapper-2.0 \
    /usr/lib/i386-linux-gnu/xfce4/panel/wrapper-2.0 \
    /usr/lib/arm-linux-gnueabihf/xfce4/panel/wrapper-2.0 \
    /usr/lib/*/xfce4/panel/wrapper-2.0
  do
    if [[ -x "${f}" ]]; then
      printf '%s\n' "${f}"
      return 0
    fi
  done
  return 1
}

find_plugin_module() {
  local name="$1" lib f
  lib="lib${name}.so"
  for f in \
    "/usr/lib64/xfce4/panel/plugins/${lib}" \
    "/usr/lib/xfce4/panel/plugins/${lib}" \
    "/usr/lib/x86_64-linux-gnu/xfce4/panel/plugins/${lib}" \
    "/usr/lib/aarch64-linux-gnu/xfce4/panel/plugins/${lib}" \
    "/usr/lib/i386-linux-gnu/xfce4/panel/plugins/${lib}" \
    "/usr/lib/arm-linux-gnueabihf/xfce4/panel/plugins/${lib}" \
    /usr/lib/*/xfce4/panel/plugins/"${lib}"
  do
    if [[ -f "${f}" ]]; then
      printf '%s\n' "${f}"
      return 0
    fi
  done
  return 1
}

ensure_panel_running() {
  if pgrep -u "${TARGET_USER}" -x xfce4-panel >/dev/null 2>&1; then
    return 0
  fi
  if [[ "$(id -u)" -eq 0 && "${TARGET_USER}" != root ]]; then
    warn "xfce4-panel is not running for ${TARGET_USER}; not respawning it as root"
    return 1
  fi
  if ! target_has_xfce_session; then
    warn "xfce4-panel is not running and there is no live XFCE session for ${TARGET_USER}; not respawning it"
    return 1
  fi
  warn "xfce4-panel is not running; respawning with setsid"
  # xfce4-panel -r does nothing if the panel is already gone.
  setsid -f xfce4-panel >/dev/null 2>&1 || true
  local i
  for i in 1 2 3 4 5 6 7 8; do
    sleep 0.5
    if pgrep -u "${TARGET_USER}" -x xfce4-panel >/dev/null 2>&1; then
      return 0
    fi
  done
  return 1
}

restart_panel_safely() {
  if [[ "$(id -u)" -eq 0 && "${TARGET_USER}" != root ]]; then
    import_target_session_env
    if pgrep -u "${TARGET_USER}" -x xfce4-panel >/dev/null 2>&1; then
      run_as_target xfce4-panel -r >/dev/null 2>&1 || true
      sleep 2
    fi
    if pgrep -u "${TARGET_USER}" -x xfce4-panel >/dev/null 2>&1; then
      return 0
    fi
    warn "xfce4-panel is not running for ${TARGET_USER}; not respawning it as root"
    return 1
  fi
  if pgrep -u "${TARGET_USER}" -x xfce4-panel >/dev/null 2>&1; then
    xfce4-panel -r >/dev/null 2>&1 || true
    sleep 2
  fi
  ensure_panel_running
}

restart_plank() {
  if [[ "$(id -u)" -eq 0 && "${TARGET_USER}" != root ]]; then
    import_target_session_env
    if pgrep -u "${TARGET_USER}" -x plank >/dev/null 2>&1; then
      pkill -u "${TARGET_USER}" -x plank || true
      sleep 1
    fi
    run_as_target setsid -f plank >/dev/null 2>&1 || true
    local i
    for i in 1 2 3 4 5 6; do
      sleep 0.4
      pgrep -u "${TARGET_USER}" -x plank >/dev/null 2>&1 && return 0
    done
    return 1
  fi
  if pgrep -u "${TARGET_USER}" -x plank >/dev/null 2>&1; then
    pkill -u "${TARGET_USER}" -x plank || true
    sleep 1
  fi
  setsid -f plank >/dev/null 2>&1 || true
  local i
  for i in 1 2 3 4 5 6; do
    sleep 0.4
    pgrep -u "${TARGET_USER}" -x plank >/dev/null 2>&1 && return 0
  done
  return 1
}

# --------------- backup / restore ---------------

# Copy one snapshot of the user's current XFCE/Plank files into $1
capture_xfce_snapshot() {
  local dest="$1"
  mkdir -p "${dest}/xfconf" "${dest}/panel" "${dest}/autostart" "${dest}/applications"
  if [[ -d "${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml" ]]; then
    cp -a "${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml/." "${dest}/xfconf/" || true
  fi
  if [[ -d "${HOME}/.config/xfce4/panel" ]]; then
    cp -a "${HOME}/.config/xfce4/panel/." "${dest}/panel/" || true
  fi
  if [[ -d "${HOME}/.config/plank" ]]; then
    mkdir -p "${dest}/plank"
    cp -a "${HOME}/.config/plank/." "${dest}/plank/" || true
  fi
  [[ -f "${PLANK_AUTOSTART}" ]] && cp -a "${PLANK_AUTOSTART}" "${dest}/autostart/" || true
  [[ -f "${THUNAR_DESKTOP_USER}" ]] && cp -a "${THUNAR_DESKTOP_USER}" "${dest}/applications/" || true
  if have gsettings; then
    gsettings list-recursively net.launchpad.plank.dock.settings:/net/launchpad/plank/docks/dock1/ \
      > "${dest}/plank-gsettings.txt" 2>/dev/null || true
  fi
  if have xrandr; then
    xrandr --current > "${dest}/xrandr-before.txt" 2>/dev/null || true
  fi
}

backup_xfce_config() {
  local dest stamp
  stamp="$(date +%Y%m%d-%H%M%S)"
  dest="${BACKUP_ROOT}/${stamp}"
  capture_xfce_snapshot "${dest}"
  ln -sfn "${dest}" "${LATEST_LINK}"
  # Freeze the pre-script state once so --remove can revert to "how it was",
  # not to the previous re-install.
  if [[ ! -e "${ORIGINAL_BACKUP}" ]]; then
    ln -sfn "${dest}" "${ORIGINAL_BACKUP}"
    log "Saved original (pre-install) backup at ${dest}"
  fi
  log "Backed up XFCE config to ${dest}"
}

remove_backup_source() {
  # Prefer the first pre-install snapshot; fall back to the most recent backup.
  if [[ -L "${ORIGINAL_BACKUP}" || -d "${ORIGINAL_BACKUP}" ]]; then
    printf '%s\n' "$(readlink -f "${ORIGINAL_BACKUP}" 2>/dev/null || echo "${ORIGINAL_BACKUP}")"
    return 0
  fi
  if [[ -L "${LATEST_LINK}" || -d "${LATEST_LINK}" ]]; then
    printf '%s\n' "$(readlink -f "${LATEST_LINK}" 2>/dev/null || echo "${LATEST_LINK}")"
    return 0
  fi
  return 1
}

# --------------- packages ---------------

# XP_FORCE_DISTRO=fedora|ubuntu|debian overrides /etc/os-release (tests only).
# A real install is refused when the override does not match the host.

read_os_release_field() {
  local key="$1" file="${2:-/etc/os-release}"
  [[ -r "${file}" ]] || return 0
  awk -F= -v k="${key}" '
    $1 == k {
      val = $0
      sub(/^[^=]+=/, "", val)
      gsub(/^"/, "", val)
      gsub(/"$/, "", val)
      print val
      exit
    }
  ' "${file}"
}

find_gnome_session() {
  local f
  for f in \
    /usr/share/wayland-sessions/gnome.desktop \
    /usr/share/wayland-sessions/ubuntu.desktop \
    /usr/share/wayland-sessions/ubuntu-wayland.desktop \
    /usr/share/wayland-sessions/gnome-wayland.desktop \
    /usr/share/xsessions/gnome.desktop \
    /usr/share/xsessions/ubuntu.desktop \
    /usr/share/xsessions/ubuntu-xorg.desktop
  do
    if [[ -f "${f}" ]]; then
      printf '%s\n' "${f}"
      return 0
    fi
  done
  return 1
}

classify_distro_family() {
  local id="${1,,}" like="${2,,}"
  case " ${id} ${like} " in
    *" fedora "*|*" rhel "*|*" centos "*|*" rocky "*|*" almalinux "*|*" nobara "*)
      printf '%s\n' fedora
      return 0
      ;;
    *" ubuntu "*|*" debian "*|*" linuxmint "*|*" pop "*|*" elementary "*)
      printf '%s\n' debian
      return 0
      ;;
  esac
  return 1
}

sniff_distro_family() {
  if have dnf && ! have apt-get && ! have apt; then
    printf '%s\n' fedora
  elif have apt-get || have apt; then
    printf '%s\n' debian
  else
    printf '%s\n' fedora
  fi
}

apply_distro_package_lists() {
  case "${DISTRO}" in
    debian)
      PKG_MGR=apt-get
      PKG_LABEL="Ubuntu/Debian"
      GDM_SERVICE=gdm3.service
      GDM_UNIT=gdm3
      LIGHTDM_BIN=/usr/sbin/lightdm
      GDM_BIN=/usr/sbin/gdm3
      REQUIRED_PKGS=(
        xfce4
        xfce4-goodies
        xfce4-whiskermenu-plugin
        xfce4-pulseaudio-plugin
        xfce4-power-manager
        xfce4-notifyd
        plank
        unzip
        curl
        x11-xserver-utils
        libgtk-3-bin
        xfconf
        xfce4-session
        dbus-x11
        dbus-user-session
        python3
      )
      XP_LOGIN_PKGS=(
        lightdm
        liblightdm-gobject-1-dev
        gobject-introspection
        libgirepository1.0-dev
        python3
        python3-setuptools
        libcairo2-dev
        build-essential
        libxcb1-dev
        libx11-dev
        libgtk-3-dev
        x11-xserver-utils
        git
        curl
        ca-certificates
        tar
        xz-utils
        patch
        pkg-config
        xfconf
        xfce4-session
        dbus-x11
        dbus-user-session
      )
      INSTALL_TOOLS=(apt-get sudo)
      ;;
    *)
      PKG_MGR=dnf
      PKG_LABEL=Fedora
      GDM_SERVICE=gdm.service
      GDM_UNIT=gdm
      LIGHTDM_BIN=/usr/sbin/lightdm
      GDM_BIN=/usr/sbin/gdm
      REQUIRED_PKGS=(
        @xfce-desktop-environment
        plank
        xfce4-whiskermenu-plugin
        xfce4-pulseaudio-plugin
        xfce4-power-manager
        xfce4-notifyd
        unzip
        curl
        xrandr
        gtk-update-icon-cache
        xfconf
        xfce4-session
        python3
        systemd
      )
      XP_LOGIN_PKGS=(
        lightdm
        lightdm-gobject
        lightdm-gobject-devel
        gobject-introspection-devel
        python3
        python3-setuptools
        cairo-devel
        gcc
        gcc-c++
        make
        git
        curl
        ca-certificates
        tar
        xz
        patch
        pkgconf-pkg-config
        libxcb-devel
        libX11-devel
        gtk3-devel
        xsetroot
        xfconf
        xfce4-session
      )
      INSTALL_TOOLS=(dnf sudo)
      ;;
  esac
}

init_distro() {
  local id="" like="" forced="" family=""
  DISTRO_FORCED=0
  if [[ -r /etc/os-release ]]; then
    id="$(read_os_release_field ID)"
    like="$(read_os_release_field ID_LIKE)"
  fi
  id="${id,,}"
  like="${like,,}"
  DISTRO_ID="${id:-unknown}"
  DISTRO_LIKE="${like}"
  if family="$(classify_distro_family "${id}" "${like}")"; then
    HOST_DISTRO="${family}"
  else
    HOST_DISTRO="$(sniff_distro_family)"
    if [[ -z "${XP_FORCE_DISTRO:-}" ]]; then
      warn "Unrecognized distro '${DISTRO_ID}'; treating the host as ${HOST_DISTRO}."
    fi
  fi

  forced="${XP_FORCE_DISTRO:-}"
  forced="${forced,,}"
  if [[ -n "${forced}" ]]; then
    if family="$(classify_distro_family "${forced}" "${forced}")"; then
      DISTRO="${family}"
    else
      die "XP_FORCE_DISTRO must be fedora, ubuntu, or debian (got '${XP_FORCE_DISTRO}')."
    fi
    if [[ "${DISTRO}" != "${HOST_DISTRO}" ]]; then
      DISTRO_FORCED=1
    fi
  else
    DISTRO="${HOST_DISTRO}"
  fi

  apply_distro_package_lists
  GNOME_DESKTOP="$(find_gnome_session || true)"
  [[ -n "${GNOME_DESKTOP}" ]] || GNOME_DESKTOP=/usr/share/wayland-sessions/gnome.desktop

  if [[ "${DISTRO_FORCED}" -eq 1 ]]; then
    warn "XP_FORCE_DISTRO=${XP_FORCE_DISTRO}: using ${PKG_LABEL} package names and commands (host is ${HOST_DISTRO})."
  fi
}

host_uefi_label() {
  case "${HOST_DISTRO}" in
    debian) printf '%s\n' Ubuntu ;;
    *) printf '%s\n' Fedora ;;
  esac
}

is_expected_uefi_entry() {
  local line="$1"
  case "${HOST_DISTRO}" in
    debian)
      [[ "${line}" == *[Uu][Bb][Uu][Nn][Tt][Uu]* ]] \
        || [[ "${line}" == *[Dd][Ee][Bb][Ii][Aa][Nn]* ]] \
        || [[ "${line}" == *EFI\\UBUNTU* ]] || [[ "${line}" == *EFI/UBUNTU* ]] \
        || [[ "${line}" == *EFI\\DEBIAN* ]] || [[ "${line}" == *EFI/DEBIAN* ]]
      ;;
    *)
      [[ "${line}" == *[Ff][Ee][Dd][Oo][Rr][Aa]* ]] \
        || [[ "${line}" == *EFI\\FEDORA* ]] || [[ "${line}" == *EFI/FEDORA* ]]
      ;;
  esac
}

pkg_installed() {
  case "${DISTRO}" in
    debian)
      dpkg-query -W -f='${Status}\n' "$1" 2>/dev/null | grep -qx 'install ok installed'
      ;;
    *)
      rpm -q --quiet "$1" 2>/dev/null
      ;;
  esac
}

# Keep the old name so existing Fedora call sites keep working.
rpm_installed() { pkg_installed "$1"; }

pkg_mgr_present() {
  case "${DISTRO}" in
    debian) have apt-get || have apt ;;
    *) have dnf ;;
  esac
}

# One ready-to-copy install command for the detected distro.
# Never prints dnf on Ubuntu/Debian or apt on Fedora.
pkg_install_command() {
  if [[ "$#" -eq 0 ]]; then
    return 0
  fi
  case "${DISTRO}" in
    debian)
      printf 'sudo apt update && sudo apt install -y'
      ;;
    *)
      printf 'sudo dnf install -y'
      ;;
  esac
  printf ' %s' "$@"
  printf '\n'
}

pkg_remove_command() {
  if [[ "$#" -eq 0 ]]; then
    return 0
  fi
  case "${DISTRO}" in
    debian) printf 'sudo apt remove -y' ;;
    *) printf 'sudo dnf remove -y' ;;
  esac
  printf ' %s' "$@"
  printf '\n'
}

tool_package() {
  case "${DISTRO}" in
    debian)
      case "$1" in
        curl) echo curl ;;
        unzip) echo unzip ;;
        python3) echo python3 ;;
        xrandr) echo x11-xserver-utils ;;
        xfconf-query) echo xfconf ;;
        gtk-update-icon-cache) echo libgtk-3-bin ;;
        gsettings) echo libglib2.0-bin ;;
        setsid) echo util-linux ;;
        apt-get|apt) echo apt ;;
        sudo) echo sudo ;;
        plank) echo plank ;;
        xfce4-panel) echo xfce4-panel ;;
        pactl) echo pulseaudio-utils ;;
        coredumpctl) echo systemd-coredump ;;
        xprop) echo x11-utils ;;
        efibootmgr) echo efibootmgr ;;
        *) echo "$1" ;;
      esac
      ;;
    *)
      case "$1" in
        curl) echo curl ;;
        unzip) echo unzip ;;
        python3) echo python3 ;;
        xrandr) echo xrandr ;;
        xfconf-query) echo xfconf ;;
        gtk-update-icon-cache) echo gtk-update-icon-cache ;;
        gsettings) echo glib2 ;;
        setsid) echo util-linux ;;
        dnf) echo dnf ;;
        sudo) echo sudo ;;
        plank) echo plank ;;
        xfce4-panel) echo xfce4-panel ;;
        pactl) echo pulseaudio-utils ;;
        coredumpctl) echo systemd ;;
        xprop) echo xprop ;;
        efibootmgr) echo efibootmgr ;;
        *) echo "$1" ;;
      esac
      ;;
  esac
}

tool_why() {
  case "$1" in
    curl) echo "download the B00merang theme and icon zips" ;;
    unzip) echo "extract the theme and icon zips" ;;
    python3) echo "scale icons, match displays, and restore xfconf XML" ;;
    xrandr) echo "apply the saved display layout" ;;
    xfconf-query) echo "read and write XFCE theme, panel, and display settings" ;;
    gtk-update-icon-cache) echo "build the icon theme cache" ;;
    gsettings) echo "read GNOME favorite-apps so Plank can pin the same apps" ;;
    setsid) echo "restart xfce4-panel and Plank in a new session" ;;
    dnf) echo "install required Fedora packages" ;;
    apt-get|apt) echo "install required Ubuntu/Debian packages" ;;
    sudo) echo "run the package manager" ;;
    plank) echo "the bottom Windows XP-style dock" ;;
    xfce4-panel) echo "the XP bottom taskbar" ;;
    pactl) echo "confirm PulseAudio is reachable for the volume plugin" ;;
    coredumpctl) echo "check for panel or Plank crash dumps" ;;
    xprop) echo "confirm the panel is on the primary monitor" ;;
    efibootmgr) echo "read-only check of the UEFI boot order (never writes firmware)" ;;
    *) echo "required by the installer" ;;
  esac
}

print_missing_tool() {
  local tool="$1" optional="${2:-0}" status
  if [[ "${optional}" -eq 1 ]]; then
    status="missing (optional until packages are installed)"
  else
    status="MISSING"
  fi
  printf '  %-24s %s\n' "${tool}" "${status}"
  printf '    package: %s\n' "$(tool_package "${tool}")"
  printf '    why: %s\n' "$(tool_why "${tool}")"
}

tool_is_present() {
  local tool="$1"
  case "${tool}" in
    apt-get|apt) have apt-get || have apt ;;
    *) have "${tool}" ;;
  esac
}

# Unique package names for a list of missing tools, skipping the package manager itself.
packages_for_tools() {
  local tool pkg
  local -A seen=()
  for tool in "$@"; do
    case "${tool}" in
      dnf|apt-get|apt) continue ;;
    esac
    pkg="$(tool_package "${tool}")"
    [[ -n "${pkg}" ]] || continue
    if [[ -z "${seen[${pkg}]:-}" ]]; then
      seen["${pkg}"]=1
      printf '%s\n' "${pkg}"
    fi
  done
}

run_pkg_install() {
  if [[ "$#" -eq 0 ]]; then
    return 0
  fi
  case "${DISTRO}" in
    debian)
      sudo apt-get update
      sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
      ;;
    *)
      sudo dnf install -y "$@"
      ;;
  esac
}

refuse_forced_real_install() {
  if [[ "${DISTRO_FORCED}" -eq 1 && "${DRY_RUN}" -eq 0 ]]; then
    die "XP_FORCE_DISTRO is set; refusing a real install so the host is not given the wrong package list."
  fi
}

REQUIRED_TOOLS=(
  curl
  unzip
  python3
  xrandr
  xfconf-query
  gtk-update-icon-cache
  gsettings
  setsid
)
OPTIONAL_TOOLS=(
  plank
  xfce4-panel
  pactl
  coredumpctl
  xprop
  efibootmgr
)

preflight_deps() {
  local missing=() optional_missing=() still=() tool pkgs=() pkg
  log "Preflight: checking required tools (${DISTRO_ID}, ${PKG_LABEL})"
  for tool in "${REQUIRED_TOOLS[@]}"; do
    if tool_is_present "${tool}"; then
      printf '  %-24s OK\n' "${tool}"
    else
      print_missing_tool "${tool}" 0
      missing+=("${tool}")
    fi
  done
  for tool in "${INSTALL_TOOLS[@]}"; do
    # When XP_FORCE_DISTRO targets a different distro, do not require that
    # distro's package manager on the host (dry-run / tests only).
    if [[ "${DISTRO_FORCED}" -eq 1 ]] && [[ "${tool}" == dnf || "${tool}" == apt-get || "${tool}" == apt ]]; then
      printf '  %-24s skipped (XP_FORCE_DISTRO; host uses a different package manager)\n' "${tool}"
      continue
    fi
    if tool_is_present "${tool}"; then
      printf '  %-24s OK\n' "${tool}"
    else
      print_missing_tool "${tool}" 0
      missing+=("${tool}")
    fi
  done
  for tool in "${OPTIONAL_TOOLS[@]}"; do
    if tool_is_present "${tool}"; then
      printf '  %-24s OK (optional)\n' "${tool}"
    else
      print_missing_tool "${tool}" 1
      optional_missing+=("${tool}")
    fi
  done

  if [[ ${#missing[@]} -eq 0 ]]; then
    return 0
  fi

  mapfile -t pkgs < <(packages_for_tools "${missing[@]}")

  echo
  echo "Missing required tools. Install them with this ${PKG_LABEL} command:"
  echo
  if [[ ${#pkgs[@]} -gt 0 ]]; then
    printf '  '
    pkg_install_command "${pkgs[@]}"
  else
    echo "  (the ${PKG_LABEL} package manager itself is missing; install it from the distro media, then re-run)"
  fi
  echo
  if [[ ${#optional_missing[@]} -gt 0 ]]; then
    echo "Optional missing tools are listed above with their packages. They are not in that command; the later desktop package step installs them."
    echo
  fi

  if [[ "${SKIP_PACKAGES}" -eq 1 ]]; then
    die "Required tools are missing and --skip-packages is set. Run the command above, then re-run this script."
  fi

  if [[ "${DRY_RUN}" -eq 1 ]]; then
    log "Dry-run: would offer to run the command above ([y/N]), then re-check tools. Not installing packages."
    return 1
  fi

  refuse_forced_real_install

  if [[ ${#pkgs[@]} -eq 0 ]]; then
    die "Required tools are missing and cannot be installed automatically."
  fi
  if ! have sudo; then
    die "sudo is missing. Run the command above as root, then re-run this script."
  fi
  if ! pkg_mgr_present; then
    die "The ${PKG_LABEL} package manager is missing. Run the command above, then re-run this script."
  fi

  if confirm "Install these packages now?" n; then
    run_pkg_install "${pkgs[@]}"
    still=()
    for tool in "${missing[@]}"; do
      tool_is_present "${tool}" || still+=("${tool}")
    done
    if [[ ${#still[@]} -gt 0 ]]; then
      die "Still missing after install: ${still[*]}. Install the packages by hand and re-run."
    fi
    log "Required tools are now present."
  else
    die "Required tools are missing. Run the command above, then re-run this script."
  fi
}

collect_missing_required_pkgs() {
  local pkg members member
  MISSING_REQUIRED_PKGS=()
  for pkg in "${REQUIRED_PKGS[@]}"; do
    if [[ "${pkg}" == @* ]]; then
      if [[ "${DISTRO}" != fedora ]]; then
        continue
      fi
      if have dnf; then
        members="$(dnf -q group info "${pkg#@}" 2>/dev/null \
          | awk '/^   [^ ]/{print $1}' || true)"
        if [[ -n "${members}" ]]; then
          while read -r member; do
            [[ -z "${member}" ]] && continue
            pkg_installed "${member}" || MISSING_REQUIRED_PKGS+=("${member}")
          done <<<"${members}"
          continue
        fi
      fi
      warn "Could not expand group ${pkg}; will let the package manager handle it"
      MISSING_REQUIRED_PKGS+=("${pkg}")
      continue
    fi
    if ! pkg_installed "${pkg}"; then
      # systemd is already present on Fedora Workstation; never mark it for purge.
      if [[ "${pkg}" == systemd ]]; then
        continue
      fi
      MISSING_REQUIRED_PKGS+=("${pkg}")
    fi
  done
}

write_package_manifest() {
  mkdir -p "${BACKUP_ROOT}"
  collect_missing_required_pkgs
  if [[ -f "${PKG_MANIFEST}" ]]; then
    log "Keeping existing package manifest at ${PKG_MANIFEST}"
    return 0
  fi
  {
    printf '# Packages that were not already installed when this script first ran.\n'
    printf '# Used by --remove (package-removal prompt or --purge-packages). Do not add pre-existing packages.\n'
    if ((${#MISSING_REQUIRED_PKGS[@]})); then
      printf '%s\n' "${MISSING_REQUIRED_PKGS[@]}"
    fi
  } > "${PKG_MANIFEST}"
  log "Wrote package manifest (${#MISSING_REQUIRED_PKGS[@]} new packages) to ${PKG_MANIFEST}"
}

install_packages() {
  write_package_manifest
  log "Installing packages with ${PKG_MGR} (sudo)"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '  [dry-run] '
    pkg_install_command "${REQUIRED_PKGS[@]}"
    return 0
  fi
  refuse_forced_real_install
  run_pkg_install "${REQUIRED_PKGS[@]}"
}

init_distro
import_target_session_env

# --------------- themes / icons ---------------

download_zips() {
  mkdir -p "${CACHE_DIR}"
  local theme_zip="${CACHE_DIR}/Windows-XP-theme-${THEME_TAG}.zip"
  local icon_zip="${CACHE_DIR}/Windows-XP-icons-${THEME_TAG}.zip"
  if [[ ! -s "${theme_zip}" ]]; then
    log "Downloading B00merang Windows XP theme ${THEME_TAG}"
    curl -L --fail -o "${theme_zip}" "${THEME_ZIP_URL}"
  fi
  if [[ ! -s "${icon_zip}" ]]; then
    log "Downloading B00merang Windows XP icons ${THEME_TAG}"
    curl -L --fail -o "${icon_zip}" "${ICON_ZIP_URL}"
  fi
  mkdir -p "${CACHE_DIR}/extract-theme" "${CACHE_DIR}/extract-icons"
  if [[ ! -d "${CACHE_DIR}/extract-theme/Windows-XP-${THEME_TAG}/${THEME_GTK}" ]]; then
    rm -rf "${CACHE_DIR}/extract-theme"
    mkdir -p "${CACHE_DIR}/extract-theme"
    unzip -q -o "${theme_zip}" -d "${CACHE_DIR}/extract-theme"
  fi
  if [[ ! -f "${CACHE_DIR}/extract-icons/Windows-XP-${THEME_TAG}/index.theme" ]]; then
    rm -rf "${CACHE_DIR}/extract-icons"
    mkdir -p "${CACHE_DIR}/extract-icons"
    unzip -q -o "${icon_zip}" -d "${CACHE_DIR}/extract-icons"
  fi
}

install_themes() {
  local src_theme src_icons
  src_theme="${CACHE_DIR}/extract-theme/Windows-XP-${THEME_TAG}/${THEME_GTK}"
  src_icons="${CACHE_DIR}/extract-icons/Windows-XP-${THEME_TAG}"
  [[ -d "${src_theme}" ]] || die "Theme folder missing: ${src_theme}"
  [[ -d "${src_icons}" ]] || die "Icon theme missing: ${src_icons}"
  mkdir -p "${HOME}/.themes" "${HOME}/.local/share/themes" "${HOME}/.icons" "${HOME}/.local/share/icons"
  rm -rf "${HOME}/.themes/${THEME_GTK}" "${HOME}/.local/share/themes/${THEME_GTK}"
  cp -a "${src_theme}" "${HOME}/.themes/${THEME_GTK}"
  cp -a "${src_theme}" "${HOME}/.local/share/themes/${THEME_GTK}"
  rm -rf "${HOME}/.icons/${ICON_BASE}" "${HOME}/.local/share/icons/${ICON_BASE}"
  cp -a "${src_icons}" "${HOME}/.icons/${ICON_BASE}"
  cp -a "${src_icons}" "${HOME}/.local/share/icons/${ICON_BASE}"
  if can_write_system; then
    log "Installing ${THEME_GTK} and ${ICON_BASE} into ${SYS_THEME_ROOT} and ${SYS_ICON_ROOT} so the system can load them"
    install_tree "${src_theme}" "${SYS_THEME_ROOT}/${THEME_GTK}"
    install_tree "${src_icons}" "${SYS_ICON_ROOT}/${ICON_BASE}"
  else
    warn "Not root; theme and icons were installed only under ${HOME}. Re-run with sudo to also install them in /usr/share."
  fi
}

# Scale PNG with GdkPixbuf (always present with XFCE/GTK), then PIL, then ImageMagick.
scale_png() {
  local src="$1" dest="$2" size="$3"
  python3 - "$src" "$dest" "$size" <<'PY'
import sys
src, dest, size_s = sys.argv[1], sys.argv[2], sys.argv[3]
size = int(size_s)
try:
    import gi
    gi.require_version("GdkPixbuf", "2.0")
    from gi.repository import GdkPixbuf
    pb = GdkPixbuf.Pixbuf.new_from_file(src)
    pb2 = pb.scale_simple(size, size, GdkPixbuf.InterpType.BILINEAR)
    pb2.savev(dest, "png", [], [])
    sys.exit(0)
except Exception:
    pass
try:
    from PIL import Image
    Image.open(src).convert("RGBA").resize((size, size), Image.Resampling.LANCZOS).save(dest, "PNG")
    sys.exit(0)
except Exception:
    pass
import shutil, subprocess
for magick in ("magick", "convert"):
    if shutil.which(magick):
        r = subprocess.run([magick, src, "-resize", f"{size}x{size}", dest])
        sys.exit(r.returncode)
sys.exit(2)
PY
}

install_folder_override() {
  local base closed open
  base="${HOME}/.icons/${ICON_BASE}"
  [[ -d "${base}" ]] || base="${HOME}/.local/share/icons/${ICON_BASE}"
  closed="$(readlink -f "${base}/128x128/places/gtk-directory.png")"
  open="$(readlink -f "${base}/128x128/places/folder-open.png")"
  if [[ ! -f "${open}" ]]; then
    open="$(readlink -f "${base}/128x128/places/folder-visiting.png" 2>/dev/null || true)"
  fi
  [[ -f "${closed}" ]] || die "XP folder icon not found in ${base}"
  [[ -f "${open}" ]] || open="${closed}"

  rm -rf "${OVERRIDE_THEME}"
  mkdir -p "${OVERRIDE_THEME}"
  cat > "${OVERRIDE_THEME}/index.theme" <<EOF
[Icon Theme]
Name=Windows XP (Jeff)
Comment=Windows XP icons with complete folder mappings for Thunar
Inherits=${ICON_BASE}
Directories=16x16/places,22x22/places,24x24/places,32x32/places,48x48/places,64x64/places,96x96/places,128x128/places
Example=folder

[16x16/places]
Context=Places
Size=16
Type=Fixed

[22x22/places]
Context=Places
Size=22
Type=Fixed

[24x24/places]
Context=Places
Size=24
Type=Fixed

[32x32/places]
Context=Places
Size=32
Type=Fixed

[48x48/places]
Context=Places
Size=48
Type=Fixed

[64x64/places]
Context=Places
Size=64
Type=Fixed

[96x96/places]
Context=Places
Size=96
Type=Fixed

[128x128/places]
Context=Places
Size=128
MinSize=16
MaxSize=512
Type=Scalable
EOF

  local size dir
  for size in 16 22 24 32 48 64 96 128; do
    dir="${OVERRIDE_THEME}/${size}x${size}/places"
    mkdir -p "${dir}"
    scale_png "${closed}" "${dir}/folder.png" "${size}" \
      || die "Could not scale folder icon to ${size}px (need GdkPixbuf, Pillow, or similar)"
    scale_png "${open}" "${dir}/folder-open.png" "${size}" \
      || die "Could not scale open-folder icon to ${size}px"
    ln -sfn folder.png "${dir}/inode-directory.png"
    ln -sfn folder.png "${dir}/gtk-directory.png"
    ln -sfn folder.png "${dir}/stock_folder.png"
    ln -sfn folder.png "${dir}/gnome-fs-directory.png"
    ln -sfn folder.png "${dir}/user-home.png"
    ln -sfn folder.png "${dir}/user-desktop.png"
    ln -sfn folder-open.png "${dir}/folder-visiting.png"
    ln -sfn folder-open.png "${dir}/gnome-fs-directory-visiting.png"
  done

  mkdir -p "${CACHE_DIR}"
  # Ignore "invalid cache" warnings; existence of a fresh cache is checked in verify.
  gtk-update-icon-cache -f -t "${OVERRIDE_THEME}" >"${CACHE_DIR}/iconcache.log" 2>&1 || true
  rm -rf "${HOME}/.icons/${ICON_OVERRIDE}"
  cp -a "${OVERRIDE_THEME}" "${HOME}/.icons/${ICON_OVERRIDE}"
  if can_write_system; then
    install_tree "${OVERRIDE_THEME}" "${SYS_ICON_ROOT}/${ICON_OVERRIDE}"
    gtk-update-icon-cache -f -t "${SYS_ICON_ROOT}/${ICON_OVERRIDE}" >/dev/null 2>&1 || true
    gtk-update-icon-cache -f -t "${SYS_ICON_ROOT}/${ICON_BASE}" >/dev/null 2>&1 || true
  fi
}

install_thunar_launcher() {
  local icon_path src
  icon_path="${OVERRIDE_THEME}/128x128/places/folder.png"
  [[ -f "${icon_path}" ]] || die "XP folder icon missing at ${icon_path}"
  src="/usr/share/applications/thunar.desktop"
  mkdir -p "${HOME}/.local/share/applications"
  if [[ -f "${src}" ]]; then
    python3 - "${src}" "${THUNAR_DESKTOP_USER}" "${icon_path}" <<'PY'
import sys
from pathlib import Path
src, dest, icon = sys.argv[1], sys.argv[2], sys.argv[3]
text = Path(src).read_text()
out, done = [], False
for line in text.splitlines(keepends=True):
    if not done and line.startswith("Icon="):
        out.append(f"Icon={icon}\n")
        done = True
    else:
        out.append(line)
Path(dest).write_text("".join(out))
if not done:
    raise SystemExit("no Icon= key in thunar.desktop")
PY
  else
    cat > "${THUNAR_DESKTOP_USER}" <<EOF
[Desktop Entry]
Name=Thunar File Manager
Exec=thunar %U
Icon=${icon_path}
Terminal=false
StartupNotify=true
Type=Application
Categories=System;Core;GTK;FileTools;FileManager;
MimeType=inode/directory;
EOF
  fi
  if have update-desktop-database; then
    update-desktop-database "${HOME}/.local/share/applications" >/dev/null 2>&1 || true
  fi
}

# --------------- xfconf theme / panel / displays ---------------

xfconf_as_target() {
  if [[ "$(id -u)" -eq 0 && "${TARGET_USER}" != root ]]; then
    run_as_target xfconf-query "$@"
  else
    xfconf-query "$@"
  fi
}

gsettings_as_target() {
  if [[ "$(id -u)" -eq 0 && "${TARGET_USER}" != root ]]; then
    run_as_target gsettings "$@"
  else
    gsettings "$@"
  fi
}

can_write_system() {
  [[ "$(id -u)" -eq 0 ]]
}

install_tree() {
  local src="$1" dest="$2"
  rm -rf "${dest}"
  mkdir -p "$(dirname "${dest}")"
  cp -a "${src}" "${dest}"
}

# Write a simple sky-and-hill landscape used only if the bundled wallpaper is missing.
generate_xp_wallpaper() {
  local dest="$1"
  mkdir -p "$(dirname "${dest}")"
  python3 - "${dest}" <<'PY'
import struct, zlib, sys
from pathlib import Path
dest = Path(sys.argv[1])
dest.parent.mkdir(parents=True, exist_ok=True)
w, h = 1280, 800

def px(x, y):
    # sky gradient (classic XP blues) and a simple green hill
    t = y / (h - 1)
    if t < 0.55:
        u = t / 0.55
        r = int(90 + (180 - 90) * u)
        g = int(150 + (210 - 150) * u)
        b = int(230 + (255 - 230) * u)
        # sun
        cx, cy, rad = int(w * 0.72), int(h * 0.22), 70
        d2 = (x - cx) ** 2 + (y - cy) ** 2
        if d2 <= rad * rad:
            k = 1 - (d2 ** 0.5) / rad
            r = min(255, int(r + (255 - r) * k))
            g = min(255, int(g + (236 - g) * k))
            b = min(255, int(b + (80 - b) * 0.4 * k))
        return r, g, b
    # hill
    hill = int(h * 0.55 + 70 * (1 - ((x / w) - 0.45) ** 2) + 18 * (1 - ((x / w) - 0.8) ** 2))
    if y >= hill:
        u = (y - hill) / max(1, h - hill)
        r = int(58 + 40 * u)
        g = int(130 - 20 * u)
        b = int(45 + 10 * u)
        return r, g, b
    t2 = 0.55
    u = 1
    return 180, 210, 255

def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

raw = bytearray()
for y in range(h):
    raw.append(0)
    for x in range(w):
        raw.extend(px(x, y))
png = b"\x89PNG\r\n\x1a\n"
png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
png += chunk(b"IEND", b"")
dest.write_bytes(png)
PY
}

# Print "WIDTHxHEIGHT jpeg N bytes" and return 0 if path is a usable wallpaper JPEG.
wallpaper_is_usable_jpeg() {
  local path="$1"
  python3 - "${path}" <<'PY'
import struct, sys
from pathlib import Path
p = Path(sys.argv[1])
if not p.is_file():
    sys.exit(1)
data = p.read_bytes()
if len(data) < 20000 or len(data) > 20_000_000:
    sys.exit(1)
if data[:3] != b"\xff\xd8\xff":
    sys.exit(1)
i = 2
w = h = 0
while i + 9 < len(data):
    if data[i] != 0xFF:
        i += 1
        continue
    marker = data[i + 1]
    if marker in (0xD8, 0xD9) or marker == 0x01 or 0xD0 <= marker <= 0xD7:
        i += 2
        continue
    seglen = struct.unpack(">H", data[i + 2:i + 4])[0]
    if marker in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF):
        h, w = struct.unpack(">HH", data[i + 5:i + 9])
        break
    if seglen < 2:
        break
    i += 2 + seglen
if w < 800 or h < 600:
    sys.exit(1)
print(f"{w}x{h} jpeg {len(data)} bytes")
sys.exit(0)
PY
}

# Resolve the bundled wallpaper next to this script (repo tree or ISO layout).
bundled_wallpaper_path() {
  local c
  for c in \
    "${SCRIPT_DIR}/${BUNDLED_WALLPAPER_REL}" \
    "${SCRIPT_DIR}/xfce-xp-luna-automated-setup/${BUNDLED_WALLPAPER_REL}"
  do
    if wallpaper_is_usable_jpeg "${c}" >/dev/null; then
      printf '%s\n' "${c}"
      return 0
    fi
  done
  return 1
}

wallpaper_known_prefixes() {
  printf '%s\n' \
    /backdrop/screen0/monitor0 \
    /backdrop/screen0/monitor0/workspace0 \
    /backdrop/screen0/monitor0/workspace1 \
    /backdrop/screen0/monitor1 \
    /backdrop/screen0/monitor1/workspace0 \
    /backdrop/screen0/monitorVirtual-1 \
    /backdrop/screen0/monitorVirtual-1/workspace0 \
    /backdrop/screen0/monitorVirtual-1/workspace1 \
    /backdrop/screen0/monitorqxl-0 \
    /backdrop/screen0/monitorqxl-0/workspace0 \
    /backdrop/screen0/monitorQXL-0 \
    /backdrop/screen0/monitorQXL-0/workspace0 \
    /backdrop/screen0/monitorQxl-0 \
    /backdrop/screen0/monitorQxl-0/workspace0
}

# Merge last-image / image-style=5 / color-style=0 for every existing backdrop
# key and for well-known VM monitor names (monitorVirtual-1, monitorqxl-0, ...).
write_desktop_wallpaper_xml() {
  local xml="$1" wp="$2"
  if ! python3 - "${xml}" "${wp}" "${XP_DESKTOP_COLOR}" <<'PY'
import os, sys, xml.etree.ElementTree as ET
from pathlib import Path

dest = Path(sys.argv[1])
wallpaper, color = sys.argv[2], sys.argv[3]
known = [
    "monitor0", "monitor1",
    "monitorVirtual-1", "monitorVirtual1",
    "monitorqxl-0", "monitorQXL-0", "monitorQxl-0",
]

def load():
    if dest.exists():
        try:
            return ET.parse(dest)
        except Exception:
            pass
    return ET.ElementTree(ET.Element("channel", name="xfce4-desktop", version="1.0"))

def ensure(parent, name, typ="empty"):
    for child in list(parent):
        if child.tag == "property" and child.attrib.get("name") == name:
            return child
    return ET.SubElement(parent, "property", name=name, type=typ)

def set_leaf(parent, name, typ, value):
    node = ensure(parent, name, typ)
    node.attrib["type"] = typ
    node.attrib["value"] = value
    return node

def color_uints(hexcolor):
    h = hexcolor.lstrip("#")
    if len(h) != 6:
        h = "3A6EA5"
    rgb = tuple(int(h[i:i+2], 16) for i in (0, 2, 4))
    return tuple(int(round(c * 65535 / 255)) for c in rgb) + (65535,)

def set_color1(slot):
    node = ensure(slot, "color1", "array")
    node.attrib["type"] = "array"
    node.attrib.pop("value", None)
    for child in list(node):
        node.remove(child)
    for n in color_uints(color):
        ET.SubElement(node, "value", type="uint", value=str(n))

def apply_slot(slot):
    set_leaf(slot, "image-style", "int", "5")
    set_leaf(slot, "color-style", "int", "0")
    set_color1(slot)
    if wallpaper:
        set_leaf(slot, "last-image", "string", wallpaper)

tree = load()
root = tree.getroot()
root.attrib["name"] = "xfce4-desktop"
root.attrib.setdefault("version", "1.0")

# Update every backdrop slot already present
for prop in root.iter("property"):
    name = prop.attrib.get("name", "")
    if name == "last-image" and wallpaper:
        prop.attrib["type"] = "string"
        prop.attrib["value"] = wallpaper
    elif name == "image-style":
        prop.attrib["type"] = "int"
        prop.attrib["value"] = "5"
    elif name == "color-style":
        prop.attrib["type"] = "int"
        prop.attrib["value"] = "0"

backdrop = ensure(root, "backdrop", "empty")
backdrop.attrib["type"] = "empty"
screen = ensure(backdrop, "screen0", "empty")
screen.attrib["type"] = "empty"
for mon in known:
    mnode = ensure(screen, mon, "empty")
    mnode.attrib["type"] = "empty"
    apply_slot(mnode)
    for ws in ("workspace0", "workspace1"):
        wnode = ensure(mnode, ws, "empty")
        wnode.attrib["type"] = "empty"
        apply_slot(wnode)

dest.parent.mkdir(parents=True, exist_ok=True)
tree.write(os.fspath(dest), encoding="UTF-8", xml_declaration=True)
text = dest.read_text()
if "xfce-xp-luna-automated-setup" not in text:
    if text.startswith("<?xml"):
        end = text.find("?>")
        text = text[:end + 2] + "\n<!-- Managed by xfce-xp-luna-automated-setup -->" + text[end + 2:]
    else:
        text = "<!-- Managed by xfce-xp-luna-automated-setup -->\n" + text
    dest.write_text(text)
PY
  then
    warn "Could not write the xfce4-desktop wallpaper XML at ${xml}; the one-shot autostart and xfconf apply will still try on login"
    return 0
  fi
}

apply_wallpaper_xfconf() {
  local wp="${WALLPAPER_PATH:-}" prefix p
  [[ -n "${wp}" && -f "${wp}" ]] || return 0
  while IFS= read -r p; do
    [[ -n "${p}" ]] || continue
    case "${p}" in
      *last-image)
        xfconf_as_target -c xfce4-desktop -p "${p}" -n -t string -s "${wp}" || true
        ;;
      *image-style)
        xfconf_as_target -c xfce4-desktop -p "${p}" -n -t int -s 5 || true
        ;;
      *color-style)
        xfconf_as_target -c xfce4-desktop -p "${p}" -n -t int -s 0 || true
        ;;
    esac
  done < <(xfconf_as_target -c xfce4-desktop -l 2>/dev/null | grep -E '/backdrop/' || true)
  while IFS= read -r prefix; do
    [[ -n "${prefix}" ]] || continue
    xfconf_as_target -c xfce4-desktop -p "${prefix}/last-image" -n -t string -s "${wp}" || true
    xfconf_as_target -c xfce4-desktop -p "${prefix}/image-style" -n -t int -s 5 || true
    xfconf_as_target -c xfce4-desktop -p "${prefix}/color-style" -n -t int -s 0 || true
  done < <(wallpaper_known_prefixes)
  if xfce_session_live && have xfdesktop; then
    run_as_target xfdesktop --reload >/dev/null 2>&1 || run_as_target xfdesktop -R >/dev/null 2>&1 || true
  fi
}

install_wallpaper() {
  local dest_sys="${SYS_WALL_ROOT}/xp-ubuntu-hills.jpg"
  local dest_user="${HOME}/.local/share/backgrounds/xfce-xp-luna/xp-ubuntu-hills.jpg"
  local fallback_sys="${SYS_WALL_ROOT}/xp-landscape.png"
  local fallback_user="${HOME}/.local/share/backgrounds/xfce-xp-luna/xp-landscape.png"
  local dest_wall fallback bundled detail=""
  if can_write_system; then
    dest_wall="${dest_sys}"
    fallback="${fallback_sys}"
  else
    dest_wall="${dest_user}"
    fallback="${fallback_user}"
  fi
  mkdir -p "$(dirname "${dest_wall}")" "$(dirname "${fallback}")"

  if detail="$(wallpaper_is_usable_jpeg "${dest_wall}")"; then
    log "Using the already installed XP-style Ubuntu hills wallpaper at ${dest_wall} (${detail})"
    WALLPAPER_PATH="${dest_wall}"
  elif bundled="$(bundled_wallpaper_path)"; then
    mkdir -p "$(dirname "${dest_wall}")"
    cp -a "${bundled}" "${dest_wall}"
    detail="$(wallpaper_is_usable_jpeg "${dest_wall}" || true)"
    log "Installed the XP-style Ubuntu hills wallpaper at ${dest_wall} (copied from ${bundled}; ${detail})"
    WALLPAPER_PATH="${dest_wall}"
  else
    if [[ ! -s "${fallback}" ]]; then
      log "Creating a generated landscape wallpaper at ${fallback}"
      generate_xp_wallpaper "${fallback}" || warn "Could not generate the fallback landscape at ${fallback}"
    fi
    WALLPAPER_PATH="${fallback}"
    warn "The bundled XP-style Ubuntu hills wallpaper is missing or unreadable (looked for ${SCRIPT_DIR}/${BUNDLED_WALLPAPER_REL}); using a generated landscape at ${fallback} instead."
  fi

  if can_write_system && [[ -s "${WALLPAPER_PATH}" ]]; then
    mkdir -p "$(dirname "${dest_user}")"
    cp -a "${WALLPAPER_PATH}" "${HOME}/.local/share/backgrounds/xfce-xp-luna/$(basename "${WALLPAPER_PATH}")"
  fi
  export WALLPAPER_PATH
}

cursor_theme_name() {
  local d
  for d in \
    "${SYS_ICON_ROOT}/${ICON_BASE}" \
    "${HOME}/.icons/${ICON_BASE}" \
    "${HOME}/.local/share/icons/${ICON_BASE}" \
    "${SYS_THEME_ROOT}/${THEME_GTK}" \
    "${HOME}/.themes/${THEME_GTK}"
  do
    if [[ -d "${d}/cursors" ]]; then
      if [[ "${d}" == *"${THEME_GTK}" ]]; then
        printf '%s\n' "${THEME_GTK}"
      else
        printf '%s\n' "${ICON_BASE}"
      fi
      return 0
    fi
  done
  return 1
}

write_xfconf_xml() {
  local dest="$1" channel="$2"
  shift 2
  mkdir -p "$(dirname "${dest}")"
  if ! python3 - "${dest}" "${channel}" "$@" <<'PY'
import os, sys, xml.etree.ElementTree as ET
from pathlib import Path

dest = Path(sys.argv[1])
channel = sys.argv[2]
# remaining args: path|type|value  (type "array" uses comma-separated typ:val)
updates = sys.argv[3:]
dest.parent.mkdir(parents=True, exist_ok=True)

def load():
    if dest.exists():
        try:
            return ET.parse(dest)
        except Exception:
            pass
    root = ET.Element("channel", name=channel, version="1.0")
    return ET.ElementTree(root)

def ensure(parent, name, typ="empty"):
    for child in list(parent):
        if child.tag == "property" and child.attrib.get("name") == name:
            return child
    node = ET.SubElement(parent, "property", name=name, type=typ)
    return node

def set_prop(root, path, typ, value):
    parts = [p for p in path.strip("/").split("/") if p]
    node = root
    for i, part in enumerate(parts):
        last = i == len(parts) - 1
        node = ensure(node, part, typ if last else node.attrib.get("type", "empty") if False else "empty")
        if last:
            node.attrib["type"] = typ
            if typ == "array":
                for v in list(node):
                    if v.tag == "value":
                        node.remove(v)
                # value is typ:val,typ:val
                for item in value.split(",") if value else []:
                    if ":" not in item:
                        continue
                    t, val = item.split(":", 1)
                    ET.SubElement(node, "value", type=t, value=val)
            else:
                node.attrib["value"] = value

tree = load()
root = tree.getroot()
# drop every other root attr mess; keep name/version
root.attrib["name"] = channel
root.attrib.setdefault("version", "1.0")
for item in updates:
    path, typ, value = item.split("|", 2)
    set_prop(root, path, typ, value)
# comment marker
# ElementTree comment support
if not dest.exists() or "xfce-xp-luna-automated-setup" not in dest.read_text(errors="ignore"):
    pass
tree.write(os.fspath(dest), encoding="UTF-8", xml_declaration=True)
# prepend a comment by rewriting text
text = dest.read_text()
if "xfce-xp-luna-automated-setup" not in text:
    if text.startswith("<?xml"):
        end = text.find("?>")
        text = text[:end+2] + "\n<!-- Managed by xfce-xp-luna-automated-setup -->" + text[end+2:]
    else:
        text = "<!-- Managed by xfce-xp-luna-automated-setup -->\n" + text
    dest.write_text(text)
PY
  then
    warn "Could not write xfconf XML at ${dest} (channel ${channel})"
    return 0
  fi
}

write_appearance_xml() {
  local cursor="" xml
  cursor="$(cursor_theme_name || true)"
  local -a props=(
    "/Net/ThemeName|string|${THEME_GTK}"
    "/Net/IconThemeName|string|${ICON_OVERRIDE}"
  )
  if [[ -n "${cursor}" ]]; then
    props+=("/Gtk/CursorThemeName|string|${cursor}")
  fi
  xml="${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml"
  write_xfconf_xml "${xml}" xsettings "${props[@]}"
  xml="${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml"
  write_xfconf_xml "${xml}" xfwm4 "/general/theme|string|${THEME_GTK}"
  xml="${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-desktop.xml"
  write_desktop_wallpaper_xml "${xml}" "${WALLPAPER_PATH:-}"
}

write_panel_xml() {
  local xml="${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml"
  local tasklist=""
  tasklist="$(valid_plugin_name tasklist || true)"
  if ! python3 - "${xml}" "${PANEL_POSITION}" "${CLOCK_FMT}" "${CLOCK_FONT}" "${CLOCK_TOOLTIP}" "${tasklist}" <<'PY'
import sys
from pathlib import Path
dest, position, clock_fmt, clock_font, clock_tip, tasklist = sys.argv[1:7]
# plugin ids: 1 whiskermenu, 2 sep, [3 tasklist], then tray block, clock last
ids = [1, 2]
plugins = {1: "whiskermenu", 2: "separator"}
if tasklist:
    ids.append(3)
    plugins[3] = tasklist
# remaining
next_id = 4 if tasklist else 3
order = ["separator", "systray", "pulseaudio", "power-manager-plugin", "notification-plugin", "clock"]
for name in order:
    plugins[next_id] = name
    ids.append(next_id)
    next_id += 1

def arr(tag_vals):
    return "\n".join(f'        <value type="{t}" value="{v}"/>' for t, v in tag_vals)

plugin_xml = []
for i in ids:
    name = plugins[i]
    extra = ""
    if name == "separator":
        # the separator just after Start (id 2) is thin; the one after the tasklist expands
        expand = "true" if (tasklist and i == 4) or (not tasklist and i == 3) else "false"
        extra = f'''
      <property name="expand" type="bool" value="{expand}"/>
      <property name="style" type="uint" value="0"/>'''
    elif name == "clock":
        extra = f'''
      <property name="mode" type="uint" value="2"/>
      <property name="digital-layout" type="uint" value="1"/>
      <property name="digital-time-format" type="string" value="{clock_fmt}"/>
      <property name="digital-time-font" type="string" value="{clock_font}"/>
      <property name="tooltip-format" type="string" value="{clock_tip}"/>'''
    elif name == "systray":
        extra = '''
      <property name="square-icons" type="bool" value="true"/>'''
    elif name == tasklist and tasklist:
        extra = '''
      <property name="expand" type="bool" value="true"/>
      <property name="show-handle" type="bool" value="false"/>
      <property name="show-labels" type="bool" value="true"/>
      <property name="include-all-workspaces" type="bool" value="false"/>'''
    plugin_xml.append(
        f'    <property name="plugin-{i}" type="string" value="{name}">{extra}\n    </property>'
    )

ids_xml = "\n".join(f'          <value type="int" value="{i}"/>' for i in ids)
xml = f'''<?xml version="1.0" encoding="UTF-8"?>
<!-- Managed by xfce-xp-luna-automated-setup -->
<channel name="xfce4-panel" version="1.0">
  <property name="configver" type="int" value="2"/>
  <property name="panels" type="array">
    <value type="int" value="1"/>
    <property name="panel-1" type="empty">
      <property name="position" type="string" value="{position}"/>
      <property name="length" type="uint" value="100"/>
      <property name="size" type="uint" value="32"/>
      <property name="icon-size" type="uint" value="16"/>
      <property name="position-locked" type="bool" value="true"/>
      <property name="disable-struts" type="bool" value="false"/>
      <property name="output-name" type="string" value="Primary"/>
      <property name="plugin-ids" type="array">
{ids_xml}
      </property>
    </property>
  </property>
  <property name="plugins" type="empty">
{chr(10).join(plugin_xml)}
  </property>
</channel>
'''
Path(dest).parent.mkdir(parents=True, exist_ok=True)
Path(dest).write_text(xml)
print("panel plugins:", ",".join(str(i)+":"+plugins[i] for i in ids))
PY
  then
    warn "Could not write the xfce4-panel layout XML at ${xml}"
    return 0
  fi
}

write_system_xfconf_fallback() {
  can_write_system || return 0
  local src dir dest
  src="${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml"
  [[ -d "${src}" ]] || return 0
  for dir in "${SYS_XFCONF_ROOT}" "${XUBUNTU_XFCONF_ROOT}"; do
    [[ -d "$(dirname "${dir}")" ]] || continue
    mkdir -p "${dir}"
    for dest in xsettings.xml xfwm4.xml xfce4-desktop.xml xfce4-panel.xml; do
      [[ -f "${src}/${dest}" ]] || continue
      cp -a "${src}/${dest}" "${dir}/${dest}"
    done
    log "Wrote XFCE default fallback under ${dir}"
  done
}

install_theme_apply_autostart() {
  mkdir -p "$(dirname "${APPLY_BIN}")" "${HOME}/.config/autostart"
  cat > "${APPLY_BIN}" <<EOF
#!/usr/bin/env bash
# One-shot / on-demand applier for the XP Luna theme, panel, wallpaper, and Plank.
set -euo pipefail
THEME_GTK=${THEME_GTK@Q}
ICON_OVERRIDE=${ICON_OVERRIDE@Q}
PANEL_POSITION=${PANEL_POSITION@Q}
CLOCK_FMT=${CLOCK_FMT@Q}
CLOCK_FONT=${CLOCK_FONT@Q}
CLOCK_TOOLTIP=${CLOCK_TOOLTIP@Q}
WALLPAPER_PATH=${WALLPAPER_PATH@Q}
APPLY_DESKTOP=${APPLY_DESKTOP@Q}
APPLY_STAMP=${APPLY_STAMP@Q}
PLANK_AUTOSTART=${PLANK_AUTOSTART@Q}
ONCE=0
[[ "\${1:-}" == "--once" ]] && ONCE=1

have() { command -v "\$1" >/dev/null 2>&1; }

if have xfconf-query; then
  xfconf-query -c xsettings -p /Net/ThemeName -n -t string -s "\${THEME_GTK}" >/dev/null 2>&1 || true
  xfconf-query -c xsettings -p /Net/IconThemeName -n -t string -s "\${ICON_OVERRIDE}" >/dev/null 2>&1 || true
  xfconf-query -c xfwm4 -p /general/theme -n -t string -s "\${THEME_GTK}" >/dev/null 2>&1 || true
  if [[ -n "\${WALLPAPER_PATH}" && -f "\${WALLPAPER_PATH}" ]]; then
    while IFS= read -r p; do
      [[ -n "\$p" ]] || continue
      case "\$p" in
        *last-image) xfconf-query -c xfce4-desktop -p "\$p" -n -t string -s "\${WALLPAPER_PATH}" >/dev/null 2>&1 || true ;;
        *image-style) xfconf-query -c xfce4-desktop -p "\$p" -n -t int -s 5 >/dev/null 2>&1 || true ;;
        *color-style) xfconf-query -c xfce4-desktop -p "\$p" -n -t int -s 0 >/dev/null 2>&1 || true ;;
      esac
    done < <(xfconf-query -c xfce4-desktop -l 2>/dev/null | grep -E '/backdrop/' || true)
    for prefix in \
      /backdrop/screen0/monitor0 \
      /backdrop/screen0/monitor0/workspace0 \
      /backdrop/screen0/monitorVirtual-1 \
      /backdrop/screen0/monitorVirtual-1/workspace0 \
      /backdrop/screen0/monitorqxl-0 \
      /backdrop/screen0/monitorqxl-0/workspace0 \
      /backdrop/screen0/monitorQXL-0 \
      /backdrop/screen0/monitorQXL-0/workspace0
    do
      xfconf-query -c xfce4-desktop -p "\${prefix}/last-image" -n -t string -s "\${WALLPAPER_PATH}" >/dev/null 2>&1 || true
      xfconf-query -c xfce4-desktop -p "\${prefix}/image-style" -n -t int -s 5 >/dev/null 2>&1 || true
      xfconf-query -c xfce4-desktop -p "\${prefix}/color-style" -n -t int -s 0 >/dev/null 2>&1 || true
    done
    xfdesktop --reload >/dev/null 2>&1 || xfdesktop -R >/dev/null 2>&1 || true
  fi
fi

# Bottom XP taskbar: one panel, Whisker Start, no leftover default top panel.
if have xfconf-query; then
  xfconf-query -c xfce4-panel -p /panels --force-array -t int -s 1 >/dev/null 2>&1 || true
  xfconf-query -c xfce4-panel -p /panels/panel-1/position -n -t string -s "\${PANEL_POSITION}" >/dev/null 2>&1 || true
  xfconf-query -c xfce4-panel -p /panels/panel-1/length -n -t uint -s 100 >/dev/null 2>&1 || true
  xfconf-query -c xfce4-panel -p /panels/panel-1/size -n -t uint -s 32 >/dev/null 2>&1 || true
  xfconf-query -c xfce4-panel -p /panels/panel-1/icon-size -n -t uint -s 16 >/dev/null 2>&1 || true
  xfconf-query -c xfce4-panel -p /panels/panel-1/position-locked -n -t bool -s true >/dev/null 2>&1 || true
  xfconf-query -c xfce4-panel -p /panels/panel-1/disable-struts -n -t bool -s false >/dev/null 2>&1 || true
  xfconf-query -c xfce4-panel -p /panels/panel-1/output-name -n -t string -s Primary >/dev/null 2>&1 || true
  ids_args=()
  if command -v python3 >/dev/null 2>&1 && [[ -f "\${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml" ]]; then
    while IFS= read -r n; do
      [[ "\$n" =~ ^[0-9]+$ ]] || continue
      ids_args+=(-t int -s "\$n")
    done < <(python3 - "\${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml" <<'PY'
import sys, xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
ids = []
for panel in root.findall(".//property[@name='panel-1']"):
    for arr in panel.findall("./property[@name='plugin-ids']"):
        for v in arr.findall("value"):
            if v.get("value"):
                ids.append(v.get("value"))
        break
    break
print("\n".join(ids))
PY
    )
  fi
  if (( \${#ids_args[@]} )); then
    xfconf-query -c xfce4-panel -p /panels/panel-1/plugin-ids --force-array "\${ids_args[@]}" >/dev/null 2>&1 || true
  else
    xfconf-query -c xfce4-panel -p /panels/panel-1/plugin-ids --force-array -t int -s 1 -t int -s 2 -t int -s 3 -t int -s 4 -t int -s 5 -t int -s 6 -t int -s 7 -t int -s 8 -t int -s 9 >/dev/null 2>&1 || true
    xfconf-query -c xfce4-panel -p /plugins/plugin-1 -n -t string -s whiskermenu >/dev/null 2>&1 || true
    xfconf-query -c xfce4-panel -p /plugins/plugin-3 -n -t string -s tasklist >/dev/null 2>&1 || true
  fi
  xfconf-query -c xfce4-panel -p /panels/panel-2 -r -R >/dev/null 2>&1 || true
  if [[ "\${ONCE}" -eq 1 ]]; then
    xfce4-panel -r >/dev/null 2>&1 || true
  fi
fi

# Keep a single Plank instance; apply dock settings if gsettings can talk to the session.
if have gsettings; then
  schema="net.launchpad.plank.dock.settings:/net/launchpad/plank/docks/dock1/"
  gsettings set "\${schema}" position bottom >/dev/null 2>&1 || true
  gsettings set "\${schema}" hide-mode none >/dev/null 2>&1 || true
  gsettings set "\${schema}" theme ${PLANK_THEME_NAME@Q} >/dev/null 2>&1 || true
  gsettings set "\${schema}" position bottom >/dev/null 2>&1 || true
  gsettings set "\${schema}" alignment center >/dev/null 2>&1 || true
  gsettings set "\${schema}" offset 0 >/dev/null 2>&1 || true
  gsettings set "\${schema}" icon-size ${PLANK_ICON_SIZE} >/dev/null 2>&1 || true
  gsettings set "\${schema}" auto-pinning false >/dev/null 2>&1 || true
  gsettings set "\${schema}" zoom-enabled false >/dev/null 2>&1 || true
  items_file="\${HOME}/.config/xfce-xp-luna/plank-dock-items"
  if [[ -s "\${items_file}" ]]; then
    # File is a single GSettings array literal, e.g. ['org.xfce.terminal.desktop']
    items="$(cat "\${items_file}")"
    gsettings set "\${schema}" dock-items "\${items}" >/dev/null 2>&1 || true
  fi
fi

if [[ "\${ONCE}" -eq 1 ]]; then
  mkdir -p "\$(dirname "\${APPLY_STAMP}")"
  date -Iseconds > "\${APPLY_STAMP}" 2>/dev/null || true
  if [[ -f "\${APPLY_DESKTOP}" ]]; then
    if grep -q '^Hidden=' "\${APPLY_DESKTOP}"; then
      sed -i 's/^Hidden=.*/Hidden=true/' "\${APPLY_DESKTOP}"
    else
      printf '\\nHidden=true\\n' >> "\${APPLY_DESKTOP}"
    fi
  fi
fi
exit 0
EOF
  chmod 755 "${APPLY_BIN}"
  cat > "${APPLY_DESKTOP}" <<EOF
[Desktop Entry]
Type=Application
Name=Apply XP Luna theme
Comment=Applies the Windows XP Luna theme, panel, and wallpaper once on the first XFCE login
Exec=${APPLY_BIN} --once
Terminal=false
OnlyShowIn=XFCE;
X-GNOME-Autostart-enabled=true
X-GNOME-Autostart-Phase=Application
X-GNOME-Autostart-Delay=1
Hidden=false
EOF
  log "Installed one-shot autostart ${APPLY_DESKTOP}"
}


apply_appearance() {
  install_wallpaper
  write_appearance_xml
  write_system_xfconf_fallback
  install_theme_apply_autostart
  if xfconf_ok; then
    log "Applying GTK, icon, cursor, window theme, and wallpaper as ${TARGET_USER}"
    xfconf_as_target -c xsettings -p /Net/ThemeName -n -t string -s "${THEME_GTK}" || true
    xfconf_as_target -c xsettings -p /Net/IconThemeName -n -t string -s "${ICON_OVERRIDE}" || true
    local cursor
    cursor="$(cursor_theme_name || true)"
    if [[ -n "${cursor}" ]]; then
      xfconf_as_target -c xsettings -p /Gtk/CursorThemeName -n -t string -s "${cursor}" || true
    fi
    if [[ -d "${HOME}/.themes/${THEME_GTK}/xfwm4" || -d "${SYS_THEME_ROOT}/${THEME_GTK}/xfwm4" ]]; then
      xfconf_as_target -c xfwm4 -p /general/theme -n -t string -s "${THEME_GTK}" || true
    fi
    apply_wallpaper_xfconf
  else
    log "xfconfd is not running for ${TARGET_USER}; wrote ~/.config/xfce4/xfconf XML, a system default fallback, and a one-shot autostart so the theme applies on the next XFCE login"
  fi
}

xfconf_set_uint() { xfconf_as_target -c "$1" -p "$2" -n -t uint -s "$3"; }
xfconf_set_bool() { xfconf_as_target -c "$1" -p "$2" -n -t bool -s "$3"; }
xfconf_set_str()  { xfconf_as_target -c "$1" -p "$2" -n -t string -s "$3"; }

apply_panel() {
  local plugins=(
    "1:whiskermenu"
    "2:separator"
  )
  if valid_plugin_name tasklist >/dev/null; then
    plugins+=("3:tasklist" "4:separator" "5:systray" "6:pulseaudio" "7:power-manager-plugin" "8:notification-plugin" "9:clock")
  else
    warn "tasklist plugin is not installed; the bottom taskbar will not show window buttons"
    plugins+=("3:separator" "4:systray" "5:pulseaudio" "6:power-manager-plugin" "7:notification-plugin" "8:clock")
  fi
  local spec id want got fixed
  for spec in "${plugins[@]}"; do
    id="${spec%%:*}"
    want="${spec##*:}"
    want="$(valid_plugin_name "${want}")" || die "Required panel plugin '${spec##*:}' is not installed"
    if xfconf_ok && xfconf_as_target -c xfce4-panel -p "/plugins/plugin-${id}" >/dev/null 2>&1; then
      got="$(xfconf_as_target -c xfce4-panel -p "/plugins/plugin-${id}" 2>/dev/null || true)"
      if [[ "${got}" != "${want}" ]]; then
        fixed="$(valid_plugin_name "${got}" || true)"
        if [[ "${fixed}" == "${want}" ]]; then
          log "Fixing panel plugin-${id} alias '${got}' -> '${want}'"
        else
          log "Setting panel plugin-${id} to '${want}' (was '${got}')"
          xfconf_as_target -c xfce4-panel -p "/plugins/plugin-${id}" -r -R || true
        fi
        xfconf_as_target -c xfce4-panel -p "/plugins/plugin-${id}" -n -t string -s "${want}" || true
      fi
    elif xfconf_ok; then
      xfconf_as_target -c xfce4-panel -p "/plugins/plugin-${id}" -n -t string -s "${want}" || true
    fi
  done

  # Always persist the layout as XML so the next XFCE login (or a TTY/sudo
  # install with no xfconfd) still gets the XP bottom taskbar.
  write_panel_xml
  write_system_xfconf_fallback
  install_theme_apply_autostart

  if ! xfconf_ok; then
    log "xfconfd is not running for ${TARGET_USER}; wrote xfce4-panel.xml and a one-shot autostart so the bottom taskbar applies on the next XFCE login"
    return 0
  fi

  local id want clock_id="" tasklist_id="" tray_id="" expand_sep=""
  for spec in "${plugins[@]}"; do
    id="${spec%%:*}"
    want="${spec##*:}"
    case "${want}" in
      clock) clock_id="${id}" ;;
      tasklist) tasklist_id="${id}" ;;
      systray) tray_id="${id}" ;;
      separator)
        # The separator after the tasklist (or after Start, if no tasklist) expands.
        if [[ -n "${tasklist_id}" && -z "${expand_sep}" && "${id}" -gt "${tasklist_id}" ]]; then
          expand_sep="${id}"
        fi
        ;;
    esac
  done
  [[ -n "${expand_sep}" ]] || expand_sep=3

  for spec in "${plugins[@]}"; do
    id="${spec%%:*}"
    want="${spec##*:}"
    if [[ "${want}" == "separator" ]]; then
      if [[ "${id}" == "${expand_sep}" ]]; then
        xfconf_set_bool xfce4-panel "/plugins/plugin-${id}/expand" true
      else
        xfconf_set_bool xfce4-panel "/plugins/plugin-${id}/expand" false
      fi
      xfconf_set_uint xfce4-panel "/plugins/plugin-${id}/style" 0
    fi
  done
  if [[ -n "${clock_id}" ]]; then
    xfconf_set_uint xfce4-panel "/plugins/plugin-${clock_id}/mode" 2
    xfconf_set_uint xfce4-panel "/plugins/plugin-${clock_id}/digital-layout" 1
    xfconf_set_str  xfce4-panel "/plugins/plugin-${clock_id}/digital-time-format" "${CLOCK_FMT}"
    xfconf_set_str  xfce4-panel "/plugins/plugin-${clock_id}/digital-time-font" "${CLOCK_FONT}"
    xfconf_set_str  xfce4-panel "/plugins/plugin-${clock_id}/tooltip-format" "${CLOCK_TOOLTIP}"
  fi
  if [[ -n "${tray_id}" ]]; then
    xfconf_set_bool xfce4-panel "/plugins/plugin-${tray_id}/square-icons" true
  fi
  if [[ -n "${tasklist_id}" ]]; then
    xfconf_set_bool xfce4-panel "/plugins/plugin-${tasklist_id}/expand" true
    xfconf_set_bool xfce4-panel "/plugins/plugin-${tasklist_id}/show-handle" false
  fi

  # Single bottom XP taskbar. Remove a leftover default top/bottom extra panel.
  local ids_args=()
  for spec in "${plugins[@]}"; do
    ids_args+=(-t int -s "${spec%%:*}")
  done
  xfconf_as_target -c xfce4-panel -p /panels --force-array -t int -s 1 || true
  xfconf_set_str  xfce4-panel /panels/panel-1/position "${PANEL_POSITION}"
  xfconf_set_uint xfce4-panel /panels/panel-1/length 100
  xfconf_set_uint xfce4-panel /panels/panel-1/size 32
  xfconf_set_uint xfce4-panel /panels/panel-1/icon-size 16
  xfconf_set_bool xfce4-panel /panels/panel-1/position-locked true
  xfconf_set_bool xfce4-panel /panels/panel-1/disable-struts false
  xfconf_set_str  xfce4-panel /panels/panel-1/output-name Primary
  xfconf_as_target -c xfce4-panel -p /panels/panel-1/plugin-ids --force-array "${ids_args[@]}" || true

  if xfconf_as_target -c xfce4-panel -p /panels/panel-2 >/dev/null 2>&1; then
    xfconf_as_target -c xfce4-panel -p /panels/panel-2 -r -R || true
  fi

  if xfce_session_live; then
    restart_panel_safely || warn "Panel did not come back after restart; tried setsid"
  fi
}

# Auto-fix known wrong plugin names (used by --verify too).
fix_plugin_aliases() {
  xfconf_ok || return 0
  local ids id raw fixed changed=0
  ids="$(xfconf-query -c xfce4-panel -p /panels/panel-1/plugin-ids 2>/dev/null | awk '/^[0-9]+$/{print}')"
  [[ -n "${ids}" ]] || return 0
  for id in ${ids}; do
    raw="$(xfconf-query -c xfce4-panel -p "/plugins/plugin-${id}" 2>/dev/null || true)"
    [[ -n "${raw}" ]] || continue
    if [[ -f "/usr/share/xfce4/panel/plugins/${raw}.desktop" ]]; then
      continue
    fi
    fixed="$(valid_plugin_name "${raw}" || true)"
    if [[ -n "${fixed}" && "${fixed}" != "${raw}" ]]; then
      log "Auto-fixing plugin-${id}: '${raw}' -> '${fixed}'"
      xfconf-query -c xfce4-panel -p "/plugins/plugin-${id}" -n -t string -s "${fixed}"
      changed=1
    fi
  done
  if [[ "${changed}" -eq 1 ]] && xfce_session_live; then
    restart_panel_safely || true
  fi
}

apply_displays_from_monitors_xml() {
  local xml="${HOME}/.config/monitors.xml"
  [[ -f "${xml}" ]] || { log "No ~/.config/monitors.xml; skipping display layout"; return 0; }
  have xrandr || { warn "xrandr not found; skipping display layout"; return 0; }
  log "Applying display layout from ~/.config/monitors.xml (best effort)"
  python3 - "${xml}" <<'PY' || warn "Could not apply monitors.xml layout"
import subprocess, sys, xml.etree.ElementTree as ET, re, os

xml_path = sys.argv[1]
tree = ET.parse(xml_path)
# Use the first configuration (GNOME monitors.xml)
cfg = tree.find("configuration")
if cfg is None:
    sys.exit(0)

monitors = []
for lm in cfg.findall("logicalmonitor"):
    x = int((lm.findtext("x") or "0"))
    y = int((lm.findtext("y") or "0"))
    primary = lm.find("primary") is not None and (lm.findtext("primary") or "yes") != "no"
    spec = lm.find("monitor/monitorspec")
    mode = lm.find("monitor/mode")
    if spec is None or mode is None:
        continue
    monitors.append({
        "connector": (spec.findtext("connector") or "").strip(),
        "vendor": (spec.findtext("vendor") or "").strip(),
        "product": (spec.findtext("product") or "").strip(),
        "serial": (spec.findtext("serial") or "").strip(),
        "width": int(mode.findtext("width") or "0"),
        "height": int(mode.findtext("height") or "0"),
        "rate": float(mode.findtext("rate") or "60"),
        "x": x, "y": y, "primary": primary,
    })

# Parse xrandr
xr = subprocess.check_output(["xrandr", "--current"], text=True, errors="replace")
outputs = []
for line in xr.splitlines():
    m = re.match(r"^(\S+)\s+(connected|disconnected)\s*(primary)?\s*(\d+x\d+\+\d+\+\d+)?", line)
    if not m:
        continue
    name, state, prim, geom = m.group(1), m.group(2), bool(m.group(3)), m.group(4)
    if state != "connected":
        continue
    modes = []
    outputs.append({"name": name, "primary": prim, "geom": geom, "modes": modes, "used": False})

# Collect available modes per output
cur = None
for line in xr.splitlines():
    m = re.match(r"^(\S+)\s+connected", line)
    if m:
        cur = next(o for o in outputs if o["name"] == m.group(1))
        continue
    if cur and re.match(r"^\s+\d+x\d+", line):
        parts = line.split()
        res = parts[0]
        rates = []
        for p in parts[1:]:
            p = p.replace("*", "").replace("+", "")
            try:
                rates.append(float(p))
            except ValueError:
                pass
        cur["modes"].append((res, rates))

# Decode EDID monitor name (0xFC) and serial (0xFF) from xrandr --props.
props = subprocess.check_output(["xrandr", "--props"], text=True, errors="replace")
models = {}
serials = {}
current = None
edid_lines = []
in_edid = False

def flush_edid(name, lines):
    if not name or not lines:
        return
    hexdata = "".join(lines)
    try:
        blob = bytes.fromhex(hexdata)
    except ValueError:
        return
    for off in (54, 72, 90, 108):
        if off + 18 > len(blob):
            break
        if blob[off] == 0x00 and blob[off + 3] in (0xFC, 0xFF):
            raw = blob[off + 5:off + 18]
            text = raw.split(b"\n")[0].split(b"\x00")[0].decode("latin1", "ignore").strip()
            if not text:
                continue
            if blob[off + 3] == 0xFC:
                models[name] = text
            else:
                serials[name] = text

for line in props.splitlines():
    m = re.match(r"^(\S+)\s+connected", line)
    if m:
        if in_edid:
            flush_edid(current, edid_lines)
        current, edid_lines, in_edid = m.group(1), [], False
        continue
    if current is None:
        continue
    if re.match(r"^\s*EDID:\s*$", line):
        in_edid = True
        edid_lines = []
        continue
    if in_edid:
        s = line.strip()
        if re.fullmatch(r"[0-9a-fA-F]+", s):
            edid_lines.append(s)
        else:
            flush_edid(current, edid_lines)
            edid_lines, in_edid = [], False
if in_edid:
    flush_edid(current, edid_lines)

def best_output(mon):
    prod = (mon.get("product") or "").strip()
    serial = (mon.get("serial") or "").strip()
    # 1. EDID serial (most reliable across GNOME vs NVIDIA connector names)
    if serial:
        for o in outputs:
            if not o["used"] and serials.get(o["name"], "") == serial:
                return o
    # 2. EDID model / product name
    if prod:
        for o in outputs:
            if o["used"]:
                continue
            model = models.get(o["name"], "")
            if model and (prod.lower() in model.lower() or model.lower() in prod.lower()):
                return o
    # 3. unique unmatched output with this resolution
    res = f'{mon["width"]}x{mon["height"]}'
    hits = [o for o in outputs if not o["used"] and any(t[0] == res for t in o["modes"])]
    if len(hits) == 1:
        return hits[0]
    # 4. exact connector name ONLY if that output is still unmatched
    #    (names often differ between GNOME and X11; do not prefer this)
    for o in outputs:
        if not o["used"] and o["name"] == mon["connector"]:
            # refuse if another unmatched output shares the same resolution
            res = f'{mon["width"]}x{mon["height"]}'
            rivals = [x for x in outputs if not x["used"] and x is not o and any(t[0] == res for t in x["modes"])]
            if not rivals:
                return o
    return None

cmd = ["xrandr"]
matched = []
for mon in monitors:
    o = best_output(mon)
    if not o:
        print(f"warning: could not match {mon['connector']} ({mon['product']} {mon['width']}x{mon['height']})", file=sys.stderr)
        continue
    o["used"] = True
    res = f'{mon["width"]}x{mon["height"]}'
    # pick a rate close to requested if the mode exists
    rate = None
    for rname, rates in o["modes"]:
        if rname == res and rates:
            rate = min(rates, key=lambda v: abs(v - mon["rate"]))
            break
    cmd += ["--output", o["name"], "--mode", res, "--pos", f'{mon["x"]}x{mon["y"]}', "--rotate", "normal"]
    if rate:
        cmd += ["--rate", f"{rate:.2f}".rstrip("0").rstrip(".")]
    if mon["primary"]:
        cmd += ["--primary"]
        primary_name = o["name"]
    matched.append((o["name"], mon, rate, res))

if len(matched) < 1:
    sys.exit(0)
print("xrandr:", " ".join(cmd))
subprocess.check_call(cmd)

# Persist to xfconf if possible
def xf(args):
    try:
        subprocess.check_call(["xfconf-query", "-c", "displays"] + args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass

xf(["-p", "/ActiveProfile", "-n", "-t", "string", "-s", "Default"])
for name, mon, rate, res in matched:
    prefix = f"/Default/{name}"
    def setp(p, typ, val):
        xf(["-p", f"{prefix}{p}", "-n", "-t", typ, "-s", str(val)])
    setp("/Active", "bool", "true")
    setp("/Resolution", "string", res)
    if rate:
        setp("/RefreshRate", "double", rate)
    setp("/Rotation", "int", 0)
    setp("/Primary", "bool", "true" if mon["primary"] else "false")
    setp("/Position/X", "int", mon["x"])
    setp("/Position/Y", "int", mon["y"])
PY
}

# --------------- display layout autostart / XP login / boot check ---------------

install_display_layout_autostart() {
  local src="${LAYOUT_SRC}"
  [[ -f "${src}" ]] || die "Missing ${src}"
  mkdir -p "$(dirname "${LAYOUT_BIN}")" "$(dirname "${LAYOUT_DESKTOP}")" "$(dirname "${LAYOUT_PROFILE}")"
  install -m 0755 "${src}" "${LAYOUT_BIN}"
  log "Installing login-time display layout helper at ${LAYOUT_BIN}"
  if ! python3 "${LAYOUT_BIN}" --write-profile "${LAYOUT_PROFILE}"; then
    warn "Could not write ${LAYOUT_PROFILE}; the helper will derive the layout at login from monitors.xml or the XFCE profile"
  else
    log "Wrote EDID layout profile ${LAYOUT_PROFILE}"
  fi
  cat > "${LAYOUT_DESKTOP}" <<EOF
[Desktop Entry]
Type=Application
Name=Apply XFCE display layout
Comment=Re-apply the saved display layout by EDID and keep the panel on the primary monitor
Exec=${LAYOUT_BIN}
Icon=video-display
Terminal=false
Categories=Utility;
OnlyShowIn=XFCE;
X-GNOME-Autostart-enabled=true
X-GNOME-Autostart-Delay=1
EOF
  log "Installed XFCE autostart ${LAYOUT_DESKTOP}"
}

xp_login_is_installed() {
  [[ -f "${XP_LOGIN_MARKER}" || -f "${XP_LOGIN_DROPIN}" ]]
}

run_xp_login_script() {
  local invoker="${SUDO_USER:-${USER:-}}"
  [[ -x "${XP_LOGIN_SCRIPT}" || -f "${XP_LOGIN_SCRIPT}" ]] || die "Missing ${XP_LOGIN_SCRIPT}"
  chmod +x "${XP_LOGIN_SCRIPT}" 2>/dev/null || true
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    bash "${XP_LOGIN_SCRIPT}" --dry-run "$@"
    return $?
  fi
  # Avoid nested sudo: `sudo ./install.sh` then `sudo bash setup-xp-login.sh`
  # would set SUDO_USER=root and look for nvm under /root/.nvm.
  if [[ "$(id -u)" -eq 0 ]]; then
    if [[ -n "${invoker}" && "${invoker}" != root ]]; then
      env SUDO_USER="${invoker}" bash "${XP_LOGIN_SCRIPT}" "$@"
    else
      bash "${XP_LOGIN_SCRIPT}" "$@"
    fi
  else
    sudo bash "${XP_LOGIN_SCRIPT}" "$@"
  fi
}

xp_login_nvm_marker_present() {
  local home_dir
  [[ -f "${HOME}/.cache/xfce-xp-luna-setup/nvm-installed-by-script" ]] && return 0
  if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != root ]]; then
    home_dir="$(getent passwd "${SUDO_USER}" | cut -d: -f6)"
    [[ -n "${home_dir}" && -f "${home_dir}/.cache/xfce-xp-luna-setup/nvm-installed-by-script" ]] && return 0
  fi
  if [[ "$(id -u)" -eq 0 && -f /root/.cache/xfce-xp-luna-setup/nvm-installed-by-script ]]; then
    return 0
  fi
  # May require sudo to see a root-owned marker from a prior run.
  if have sudo && sudo -n test -f /root/.cache/xfce-xp-luna-setup/nvm-installed-by-script 2>/dev/null; then
    return 0
  fi
  return 1
}

cmd_xp_login() {
  local -a plan=()
  if [[ "${SKIP_XP_LOGIN_PROMPTS}" -eq 0 ]]; then
    require_prompts_ok
    log "Optional WelcomeXP login screen (LightDM + nody-greeter)."
    xp_login_warning
    if ! confirm "Install the XP Welcome login screen? This replaces GDM for XFCE and GNOME until you revert." n; then
      log "Cancelled. Nothing was changed."
      return 0
    fi
    plan+=("Install LightDM + nody-greeter + WelcomeXP, enable LightDM for the next boot, and write the 5s login-session stop-timeout drop-in")
    printf '%s\n' '' 'Summary of chosen steps:'
    print_plan_lines "${plan[@]}"
    confirm_proceed || return 0
  else
    log "Optional WelcomeXP login screen (LightDM + nody-greeter). The running display manager is not restarted."
  fi
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    record_lightdm_origin
    run_xp_login_script --yes --install
    return $?
  fi
  record_lightdm_origin
  run_xp_login_script --yes --install
  record_lightdm_origin
  mkdir -p "${BACKUP_ROOT}"
  printf '%s\n' "$(timestamp_now)" > "${XP_LOGIN_MARKER}"
  log "WelcomeXP install finished. Reboot when you are ready to use it."
  log "If the login screen fails: Ctrl+Alt+F3, then: sudo ${XP_LOGIN_SCRIPT} --revert && sudo reboot"
}

cmd_xp_login_revert() {
  local -a plan=()
  if ! xp_login_is_installed && [[ "${DRY_RUN}" -eq 0 ]]; then
    log "WelcomeXP login does not appear to be installed (no marker or LightDM drop-in). The revert will still make sure GDM is the display manager, restore any saved session, and strip leftover LightDM session keys."
  fi
  require_prompts_ok
  log "Reverting the WelcomeXP login screen to GDM. The running display manager is not restarted."
  if ! confirm "Revert the XP Welcome login screen to GDM?" n; then
    log "Cancelled. Nothing was changed."
    return 0
  fi
  plan+=("Enable GDM first, then disable LightDM, restore backed-up login configs and the AccountsService session (including ubuntu), and remove this script's 5s session stop-timeout drop-in if present")
  local -a revert_args=(--yes --revert)
  if xp_login_nvm_marker_present; then
    if confirm "Also remove the nvm copy this script installed (only if the login script wrote its marker)?" n; then
      revert_args+=(--purge-nvm)
      plan+=("Remove nvm if this script installed it")
    fi
  fi
  printf '%s\n' '' 'Summary of chosen steps:'
  print_plan_lines "${plan[@]}"
  confirm_proceed || return 0
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '  [dry-run] sudo %s %s\n' "${XP_LOGIN_SCRIPT}" "${revert_args[*]}"
    if [[ -x "${XP_LOGIN_SCRIPT}" || -f "${XP_LOGIN_SCRIPT}" ]]; then
      bash "${XP_LOGIN_SCRIPT}" --dry-run "${revert_args[@]}" || true
    fi
    return 0
  fi
  run_xp_login_script "${revert_args[@]}"
  rm -f "${XP_LOGIN_MARKER}"
}

cmd_xp_login_fast_stop() {
  local -a plan=()
  require_prompts_ok
  log "The WelcomeXP greeter can hang for about 45 seconds after you type your password (a black screen) because systemd waits that long before force-killing a stuck login session."
  log "This writes ${SESSION_SCOPE_DROPIN} with TimeoutStopSec=5s and reloads systemd. It does not switch the display manager and does not need a reboot."
  log "It applies to every login session, so programs that will not close on logout are also force-closed after 5 seconds."
  if ! confirm "Write the 5-second login-session stop-timeout drop-in and reload systemd?" y; then
    log "Cancelled. Nothing was changed."
    return 0
  fi
  plan+=("Write ${SESSION_SCOPE_DROPIN} (TimeoutStopSec=5s) and systemctl daemon-reload")
  printf '%s\n' '' 'Summary of chosen steps:'
  print_plan_lines "${plan[@]}"
  confirm_proceed || return 0
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '  [dry-run] sudo %s --fast-stop\n' "${XP_LOGIN_SCRIPT}"
    if [[ -x "${XP_LOGIN_SCRIPT}" || -f "${XP_LOGIN_SCRIPT}" ]]; then
      bash "${XP_LOGIN_SCRIPT}" --yes --fast-stop --dry-run || true
    fi
    return 0
  fi
  run_xp_login_script --yes --fast-stop
}

cmd_session() {
  [[ -n "${SESSION_NAME}" ]] || die "--session needs xfce, gnome, or ubuntu"
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '  [dry-run] sudo %s --session %s\n' "${XP_LOGIN_SCRIPT}" "${SESSION_NAME}"
    return 0
  fi
  run_xp_login_script --session "${SESSION_NAME}"
}

remove_display_layout_autostart() {
  remove_path "${LAYOUT_BIN}"
  remove_path "${LAYOUT_DESKTOP}"
  remove_path "${LAYOUT_PROFILE}"
}

remove_xp_login_if_installed() {
  if ! xp_login_is_installed; then
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      printf '  [dry-run] skip XP login revert (not installed by this script / no %s)\n' "${XP_LOGIN_DROPIN}"
    fi
    return 0
  fi
  local -a args=(--yes --revert)
  if [[ "${DO_STEP_PURGE_XP_LOGIN:-0}" -eq 1 ]]; then
    args+=(--purge)
    if [[ "${DO_STEP_PURGE_LIGHTDM:-0}" -eq 1 ]]; then
      args+=(--purge-lightdm)
    fi
  fi
  if [[ "${DO_STEP_PURGE_NVM:-0}" -eq 1 ]]; then
    args+=(--purge-nvm)
  fi
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '  [dry-run] sudo %s %s   (restore GDM; does not restart the running DM)\n' "${XP_LOGIN_SCRIPT}" "${args[*]}"
    printf '  [dry-run] delete %s\n' "${XP_LOGIN_MARKER}"
    if [[ -x "${XP_LOGIN_SCRIPT}" || -f "${XP_LOGIN_SCRIPT}" ]]; then
      bash "${XP_LOGIN_SCRIPT}" --dry-run "${args[@]}" || true
    fi
    return 0
  fi
  log "WelcomeXP login was installed; reverting to GDM"
  run_xp_login_script "${args[@]}" || warn "Could not revert WelcomeXP login; you can run: sudo ${XP_LOGIN_SCRIPT} --revert"
  rm -f "${XP_LOGIN_MARKER}"
}

pass_warn() {
  local name="$1" detail="$2"
  printf '  %-40s WARN  %s\n' "${name}" "${detail}"
}

verify_primary_and_panel() {
  local primary_line primary_name primary_geom out_name detail
  if ! have xrandr; then
    pass_fail "panel output Primary / xrandr primary" 0 "xrandr not available"
    pass_fail "panel on primary monitor" 0 "xrandr not available"
    return
  fi
  primary_line="$(xrandr --current 2>/dev/null | awk '/ connected/ && / primary / {print; exit}')"
  if [[ -z "${primary_line}" ]]; then
    if is_virtual_machine; then
      pass_warn "panel output Primary / xrandr primary" "no xrandr output is primary (typical in a VM)"
      pass_warn "panel on primary monitor" "no primary xrandr output (typical in a VM)"
    else
      pass_fail "panel output Primary / xrandr primary" 0 "no xrandr output is primary"
      pass_fail "panel on primary monitor" 0 "no primary xrandr output"
    fi
    return
  fi
  primary_name="$(awk '{print $1}' <<<"${primary_line}")"
  primary_geom="$(grep -oE '[0-9]+x[0-9]+[+][0-9]+[+][0-9]+' <<<"${primary_line}" | head -1)"
  out_name=""
  if xfconf_ok; then
    out_name="$(xfconf-query -c xfce4-panel -p /panels/panel-1/output-name 2>/dev/null || true)"
  fi
  if [[ "${out_name}" == "Primary" ]]; then
    pass_fail "panel output Primary / xrandr primary" 1 "panel output-name=Primary, xrandr primary=${primary_name} ${primary_geom}"
  elif [[ -n "${out_name}" && "${out_name}" == "${primary_name}" ]]; then
    pass_fail "panel output Primary / xrandr primary" 1 "panel output-name=${out_name} matches xrandr primary"
  elif [[ -z "${out_name}" ]]; then
    pass_fail "panel output Primary / xrandr primary" 0 "xrandr primary=${primary_name}, but panel output-name could not be read"
  else
    pass_fail "panel output Primary / xrandr primary" 0 "panel output-name=${out_name}, xrandr primary=${primary_name}"
  fi

  detail="$(PRIMARY_GEOM="${primary_geom}" python3 - <<'PY'
import os, re, subprocess, sys
geom = os.environ.get("PRIMARY_GEOM") or ""
m = re.match(r"(\d+)x(\d+)\+(\d+)\+(\d+)$", geom)
if not m:
    print("fail: could not parse primary geometry")
    sys.exit(0)
pw, ph, px, py = map(int, m.groups())
try:
    raw = subprocess.check_output(["xprop", "-root", "_NET_CLIENT_LIST"], text=True, errors="replace")
except (subprocess.CalledProcessError, FileNotFoundError):
    print("skip: xprop not available")
    sys.exit(0)
ids = re.findall(r"0x[0-9a-fA-F]+", raw)
for hid in ids:
    try:
        info = subprocess.check_output(["xprop", "-id", hid], text=True, errors="replace")
    except subprocess.CalledProcessError:
        continue
    if 'WM_CLASS(STRING) = "xfce4-panel"' not in info and "Xfce4-panel" not in info:
        continue
    sm = re.search(r"_NET_WM_STRUT_PARTIAL\(CARDINAL\) = ([0-9, ]+)", info)
    if not sm:
        print("skip: panel strut not readable")
        sys.exit(0)
    vals = [int(x.strip()) for x in sm.group(1).split(",")]
    if len(vals) < 10:
        print("skip: panel strut too short")
        sys.exit(0)
    start, end = vals[8], vals[9]
    if start < px or end < px + pw - 1 or start > px:
        print(f"fail: panel strut {start}-{end} is not on primary {px}-{px+pw-1}")
    else:
        print(f"ok: panel strut {start}-{end} on primary {px}-{px+pw-1}")
    sys.exit(0)
print("skip: xfce4-panel window not found")
PY
)"
  if [[ "${detail}" == ok:* ]]; then
    pass_fail "panel on primary monitor" 1 "${detail#ok: }"
  elif [[ "${detail}" == fail:* ]]; then
    pass_fail "panel on primary monitor" 0 "${detail#fail: }"
  elif pgrep -u "${USER}" -x xfce4-panel >/dev/null 2>&1; then
    pass_fail "panel on primary monitor" 1 "xfce4-panel running; ${detail:-strut not readable}"
  else
    pass_fail "panel on primary monitor" 0 "${detail:-panel not running}"
  fi
}

verify_boot_order() {
  local out first rest suggested first_kind line id desc
  local -a order=() fedora_ids=() other_ids=()
  local -A kind=()
  if ! have efibootmgr; then
    pass_fail "UEFI boot order" 1 "efibootmgr not installed (skipped)"
    return
  fi
  out="$(efibootmgr 2>/dev/null || true)"
  if [[ -z "${out}" ]] || ! grep -q '^BootOrder:' <<<"${out}"; then
    pass_fail "UEFI boot order" 1 "efibootmgr returned no BootOrder (not EFI or no permission; skipped)"
    return
  fi
  rest="$(awk -F': ' '/^BootOrder:/{print $2; exit}' <<<"${out}")"
  first="${rest%%,*}"
  first="${first// /}"
  if [[ -z "${first}" ]]; then
    pass_warn "UEFI boot order" "BootOrder is empty"
    return
  fi
  while IFS= read -r line; do
    [[ "${line}" =~ ^Boot([0-9A-Fa-f]{4}) ]] || continue
    id="${BASH_REMATCH[1]}"
    if [[ "${line}" == *BBS\(* ]]; then
      kind["${id}"]="bbs"
    elif is_expected_uefi_entry "${line}"; then
      kind["${id}"]="os-uefi"
    else
      kind["${id}"]="other"
    fi
  done <<<"${out}"

  IFS=',' read -r -a order <<<"${rest}"
  for id in "${order[@]}"; do
    id="${id// /}"
    if [[ "${kind[$id]:-}" == "os-uefi" ]]; then
      fedora_ids+=("${id}")
    else
      other_ids+=("${id}")
    fi
  done
  for id in "${!kind[@]}"; do
    if [[ "${kind[$id]}" == "os-uefi" ]]; then
      local already=0 f
      for f in "${fedora_ids[@]+"${fedora_ids[@]}"}"; do
        [[ "${f}" == "${id}" ]] && already=1
      done
      if [[ "${already}" -eq 0 ]]; then
        fedora_ids+=("${id}")
      fi
    fi
  done

  first_kind="${kind[$first]:-unknown}"
  if [[ "${first_kind}" == "os-uefi" ]]; then
    pass_fail "UEFI boot order" 1 "BootOrder starts with $(host_uefi_label) UEFI Boot${first}"
    return
  fi

  if ((${#fedora_ids[@]})); then
    local ids_join=( "${fedora_ids[@]}" "${other_ids[@]}" )
    suggested="$(IFS=,; echo "${ids_join[*]}")"
  else
    suggested="${rest}"
  fi
  if [[ "${first_kind}" == "bbs" ]]; then
    pass_warn "UEFI boot order" "first entry Boot${first} is a legacy BBS device. The 'no boot drive' issue is firmware-side (try disabling BIOS Fast Boot). Boot order is never changed automatically. Suggested: sudo efibootmgr -o ${suggested}"
  else
    line="$(grep -E "^Boot${first}" <<<"${out}" | head -1 | tr '\t' ' ' | cut -c1-90)"
    pass_warn "UEFI boot order" "first entry Boot${first} is not a UEFI $(host_uefi_label) entry (${line}). Never changed automatically. Suggested: sudo efibootmgr -o ${suggested}"
  fi
}

# --------------- Plank ---------------

find_desktop_file() {
  local desk="$1" d
  for d in \
    "${HOME}/.local/share/applications" \
    "${HOME}/.local/share/flatpak/exports/share/applications" \
    /var/lib/flatpak/exports/share/applications \
    /usr/local/share/applications \
    /usr/share/applications
  do
    if [[ -f "${d}/${desk}" ]]; then
      printf '%s\n' "${d}/${desk}"
      return 0
    fi
  done
  return 1
}

# Map GNOME Files (Nautilus) to Thunar when we are setting up XFCE.
map_favorite_desktop() {
  local desk="$1"
  case "${desk}" in
    org.gnome.Nautilus.desktop|nautilus.desktop|org.gnome.NautilusPreviewer.desktop)
      if [[ -f "${THUNAR_DESKTOP_USER}" ]]; then
        printf '%s\n' "thunar.desktop"
        return 0
      fi
      if find_desktop_file thunar.desktop >/dev/null; then
        printf '%s\n' "thunar.desktop"
        return 0
      fi
      ;;
  esac
  printf '%s\n' "${desk}"
}

plank_write_dockitem() {
  local desk="$1" path
  if [[ "${desk}" == "thunar.desktop" && -f "${THUNAR_DESKTOP_USER}" ]]; then
    path="${THUNAR_DESKTOP_USER}"
  else
    path="$(find_desktop_file "${desk}" || true)"
  fi
  [[ -n "${path}" ]] || return 1
  mkdir -p "${HOME}/.config/plank/dock1/launchers"
  local base="${desk%.desktop}"
  printf '%s\n' "[PlankDockItemPreferences]" "Launcher=file://${path}" \
    > "${HOME}/.config/plank/dock1/launchers/${base}.dockitem"
  printf '%s\n' "${base}.dockitem"
}

plank_existing_items() {
  have gsettings || return 1
  gsettings_as_target get net.launchpad.plank.dock.settings:/net/launchpad/plank/docks/dock1/ dock-items 2>/dev/null \
    | grep -qv '@as \[\]'
}

dedupe_plank_launchers() {
  local dir="${HOME}/.config/plank/dock1/launchers"
  [[ -d "${dir}" ]] || return 0
  python3 - "${dir}" <<'PY'
import sys
from pathlib import Path
d = Path(sys.argv[1])
seen = {}
for path in sorted(d.glob("*.dockitem")):
    launcher = ""
    for line in path.read_text(errors="ignore").splitlines():
        if line.startswith("Launcher="):
            launcher = line.split("=", 1)[1].strip()
            break
    key = launcher or path.name
    if key in seen:
        path.unlink()
        continue
    seen[key] = path.name
print(chr(10).join(seen.values()))
PY
}

hide_extra_plank_autostarts() {
  local f base dest
  mkdir -p "${HOME}/.config/autostart"
  # User file with the same desktop-id overrides /etc/xdg/autostart.
  # Hide any *other* autostart that would also launch Plank.
  for f in /etc/xdg/autostart/*.desktop /usr/share/gnome/autostart/*.desktop "${HOME}/.config/autostart/"*.desktop; do
    [[ -f "${f}" ]] || continue
    base="$(basename "${f}")"
    [[ "${base}" == "plank.desktop" ]] && continue
    grep -qiE '^(Exec=.*plank|Name=Plank)' "${f}" 2>/dev/null || continue
    dest="${HOME}/.config/autostart/${base}"
    if [[ "${f}" == "${dest}" ]]; then
      if ! grep -q '^Hidden=true' "${dest}"; then
        if grep -q '^Hidden=' "${dest}"; then
          sed -i 's/^Hidden=.*/Hidden=true/' "${dest}"
        else
          printf '
Hidden=true
' >> "${dest}"
        fi
        log "Disabled extra Plank autostart ${dest}"
      fi
      continue
    fi
    if [[ ! -f "${dest}" ]] || ! grep -q '^Hidden=true' "${dest}"; then
      printf '%s\n' '[Desktop Entry]' 'Hidden=true' > "${dest}"
      log "Disabled extra Plank autostart ${f} via ${dest}"
    fi
  done
}

# BottomPadding is in tenths of a percent of IconSize (pixels = value/10 * icon-size).
plank_bottom_padding() {
  python3 -c "print(round((${PANEL_SIZE} + ${PLANK_ABOVE_GAP}) / float(${PLANK_ICON_SIZE}) * 10, 2))"
}

# Custom theme that lifts the dock icons above the XP bottom taskbar. Stock
# Plank has no vertical offset key; offset is only along the screen edge.
install_plank_theme() {
  local dest_user="${HOME}/.local/share/plank/themes/${PLANK_THEME_NAME}/dock.theme"
  local dest_sys="/usr/share/plank/themes/${PLANK_THEME_NAME}/dock.theme"
  local pad
  pad="$(plank_bottom_padding)"
  mkdir -p "$(dirname "${dest_user}")"
  cat > "${dest_user}" <<EOF
# Managed by xfce-xp-luna-automated-setup. BottomPadding lifts the dock
# above the ${PANEL_SIZE}px XP taskbar (plus a ${PLANK_ABOVE_GAP}px gap).
[PlankTheme]
TopRoundness=4
BottomRoundness=0
LineWidth=0
OuterStrokeColor=0;;0;;0;;0
FillStartColor=0;;0;;0;;0
FillEndColor=0;;0;;0;;0
InnerStrokeColor=0;;0;;0;;0

[PlankDockTheme]
HorizPadding=0
TopPadding=-7
BottomPadding=${pad}
ItemPadding=3
IndicatorSize=5
IconShadowSize=1
UrgentBounceHeight=1.6666666666666667
LaunchBounceHeight=0.625
FadeOpacity=1
ClickTime=50
UrgentBlinkTime=700
LaunchBouncePeriod=600
UrgentBouncePeriod=600
IndicatorPeriod=2000
GlowSize=30
GlowTime=10000
GlowPulseTime=2000
ClickEffectTime=0
SlideTime=300
FadeTime=250
HideTime=150
ItemMoveTime=450
CascadeHide=true
EOF
  if can_write_system; then
    mkdir -p "$(dirname "${dest_sys}")"
    cp -a "${dest_user}" "${dest_sys}"
  fi
  log "Installed Plank theme ${PLANK_THEME_NAME} (BottomPadding=${pad}) so the dock sits above the ${PANEL_SIZE}px taskbar"
}

apply_plank() {
  local schema="net.launchpad.plank.dock.settings:/net/launchpad/plank/docks/dock1/"
  mkdir -p "${HOME}/.config/plank/dock1/launchers"

  hide_extra_plank_autostarts
  install_plank_theme
  if have gsettings; then
    gsettings_as_target set "${schema}" position 'bottom' || true
    gsettings_as_target set "${schema}" hide-mode 'none' || true
    gsettings_as_target set "${schema}" theme "${PLANK_THEME_NAME}" || true
    gsettings_as_target set "${schema}" icon-size "${PLANK_ICON_SIZE}" || true
    gsettings_as_target set "${schema}" alignment 'center' || true
    gsettings_as_target set "${schema}" items-alignment 'center' || true
    gsettings_as_target set "${schema}" offset 0 || true
    gsettings_as_target set "${schema}" auto-pinning false || true
    gsettings_as_target set "${schema}" pinned-only false || true
    gsettings_as_target set "${schema}" zoom-enabled false || true
    gsettings_as_target set "${schema}" show-dock-item false || true
    gsettings_as_target set net.launchpad.plank.enabled-docks "['dock1']" || true
  else
    warn "gsettings not found; will write launchers and apply dock settings on the next XFCE login"
  fi

  # Always keep the Thunar/Files pin on the XP folder override.
  if [[ -f "${HOME}/.config/plank/dock1/launchers/thunar.dockitem" || -f "${THUNAR_DESKTOP_USER}" ]]; then
    plank_write_dockitem thunar.desktop >/dev/null || true
  fi

  local rebuild=0
  if [[ "${RESET_DOCK}" -eq 1 ]]; then
    rebuild=1
  elif ! plank_existing_items; then
    rebuild=1
  else
    log "Keeping existing Plank pins (pass --reset-dock to rebuild from GNOME favorites)"
  fi

  if [[ "${rebuild}" -eq 1 ]]; then
    local favs desk mapped item items=()
    favs="$(gsettings get org.gnome.shell favorite-apps 2>/dev/null || echo '[]')"
    # Parse the GLib/Python-like list without hardcoding any app names.
    while IFS= read -r desk; do
      [[ -n "${desk}" ]] || continue
      mapped="$(map_favorite_desktop "${desk}")"
      if item="$(plank_write_dockitem "${mapped}")"; then
        items+=("${item}")
      else
        warn "No .desktop file found for ${mapped} (from ${desk})"
      fi
    done < <(python3 - "${favs}" <<'PY'
import ast, sys
raw = sys.argv[1]
try:
    apps = ast.literal_eval(raw)
except Exception:
    apps = []
for a in apps:
    print(a)
PY
)
    if ((${#items[@]})); then
      local fmt unique=() seen=""
      # Dedupe by dockitem name so reruns and GNOME-favorite mapping cannot pin twice.
      for item in "${items[@]}"; do
        [[ " ${seen} " == *" ${item} "* ]] && continue
        unique+=("${item}")
        seen="${seen} ${item}"
      done
      fmt="$(printf "'%s', " "${unique[@]}")"
      fmt="[${fmt%, }]"
      gsettings_as_target set "${schema}" dock-items "${fmt}" || true
      mkdir -p "${HOME}/.config/xfce-xp-luna"
      printf '%s\n' "${fmt}" > "${HOME}/.config/xfce-xp-luna/plank-dock-items"
    fi
  fi

  # Drop leftover duplicate launcher files (same target, two .dockitem names).
  dedupe_plank_launchers >/dev/null || true

  mkdir -p "${HOME}/.config/autostart" "${HOME}/.local/bin"
  # Idempotent wrapper: never start a second Plank if one is already running
  # (system autostart + this file, or a restored XFCE session, can both try).
  cat > "${HOME}/.local/bin/xfce-xp-luna-plank" <<'EOF'
#!/bin/sh
exec 9>/tmp/xfce-xp-luna-plank-${USER}.lock
if ! flock -n 9; then
  exit 0
fi
if pgrep -u "${USER}" -x plank >/dev/null 2>&1; then
  exit 0
fi
exec plank "$@"
EOF
  chmod 755 "${HOME}/.local/bin/xfce-xp-luna-plank"
  cat > "${PLANK_AUTOSTART}" <<EOF
[Desktop Entry]
Type=Application
Name=Plank
Comment=Dock
Exec=${HOME}/.local/bin/xfce-xp-luna-plank
Icon=plank
Terminal=false
Categories=Utility;
OnlyShowIn=XFCE;
X-GNOME-Autostart-enabled=true
Hidden=false
EOF
  hide_extra_plank_autostarts

  if xfce_session_live; then
    restart_plank || warn "Plank did not start"
  fi
}

# --------------- uninstall ---------------

# Print or run a remove step. In dry-run mode nothing is changed.
remove_step() {
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '  [dry-run] %s\n' "$*"
    return 0
  fi
  log "$*"
}

remove_path() {
  local path="$1"
  if [[ -e "${path}" || -L "${path}" ]]; then
    remove_step "Delete ${path}"
    if [[ "${DRY_RUN}" -eq 0 ]]; then
      rm -rf "${path}"
    fi
  else
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      printf '  [dry-run] skip (already absent): %s\n' "${path}"
    fi
  fi
}

# Delete every "Windows XP *" theme folder in a themes directory.
remove_xp_themes_in() {
  local root="$1" f
  [[ -d "${root}" ]] || return 0
  for f in "${root}/Windows XP"*; do
    [[ -e "${f}" || -L "${f}" ]] || continue
    remove_path "${f}"
  done
}

# Apply a backed-up xfconf XML into a live xfconfd, so restore takes effect
# without relying only on files that xfconfd would otherwise overwrite.
apply_xfconf_xml() {
  local xml="$1"
  [[ -f "${xml}" ]] || return 0
  have xfconf-query || return 0
  python3 - "${xml}" <<'PY'
import subprocess, sys, xml.etree.ElementTree as ET

xml_path = sys.argv[1]
root = ET.parse(xml_path).getroot()
channel = root.attrib.get("name")
if not channel:
    sys.exit(0)

def xf(args):
    subprocess.run(["xfconf-query"] + args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def walk(node, path):
    typ = node.attrib.get("type", "empty")
    name = node.attrib.get("name")
    if name is None:
        return
    here = f"{path}/{name}" if path else "/" + name
    children = list(node)
    values = [c for c in children if c.tag == "value"]
    props = [c for c in children if c.tag == "property"]
    if typ == "array" or values:
        types_vals = []
        for v in values:
            types_vals += ["-t", v.attrib.get("type", "string"), "-s", v.attrib.get("value", "")]
        if types_vals:
            xf(["-c", channel, "-p", here, "-n", "--force-array"] + types_vals)
    elif typ not in ("empty", "", None) and "value" in node.attrib:
        xf(["-c", channel, "-p", here, "-n", "-t", typ, "-s", node.attrib.get("value", "")])
    for child in props:
        walk(child, here)

for child in list(root):
    if child.tag == "property":
        walk(child, "")
PY
}

reset_xfconf_channel() {
  local channel="$1" p
  have xfconf-query || return 0
  while IFS= read -r p; do
    [[ -n "${p}" ]] || continue
    xfconf-query -c "${channel}" -p "${p}" -r -R >/dev/null 2>&1 || true
  done < <(xfconf-query -c "${channel}" -l 2>/dev/null || true)
}

restore_or_reset_xfconf() {
  local src="${1:-}" channel xml dest_xml
  local channels=(xsettings xfwm4 xfce4-panel displays)
  if [[ "${DRY_RUN}" -eq 0 ]]; then
    mkdir -p "${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml"
  fi
  for channel in "${channels[@]}"; do
    xml=""
    if [[ -n "${src}" && -f "${src}/xfconf/${channel}.xml" ]]; then
      xml="${src}/xfconf/${channel}.xml"
    fi
    dest_xml="${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml/${channel}.xml"
    if [[ -n "${xml}" ]]; then
      remove_step "Restore ${channel}.xml from ${xml}"
      if [[ "${DRY_RUN}" -eq 0 ]]; then
        cp -a "${xml}" "${dest_xml}"
        if xfconf_ok; then
          apply_xfconf_xml "${xml}" || warn "Could not apply ${channel} via xfconf-query; log out of XFCE to finish the restore"
        fi
      fi
    else
      remove_step "No ${channel}.xml backup; reset xfconf channel ${channel}"
      if [[ "${DRY_RUN}" -eq 0 ]]; then
        if xfconf_ok; then
          reset_xfconf_channel "${channel}"
        fi
        rm -f "${dest_xml}"
      fi
    fi
  done
  if [[ -n "${src}" && -d "${src}/panel" ]]; then
    remove_step "Restore ~/.config/xfce4/panel from backup"
    if [[ "${DRY_RUN}" -eq 0 ]]; then
      mkdir -p "${HOME}/.config/xfce4/panel"
      rm -rf "${HOME}/.config/xfce4/panel/"*
      cp -a "${src}/panel/." "${HOME}/.config/xfce4/panel/" || true
    fi
  fi
}

reload_xfce_after_restore() {
  xfce_session_live || return 0
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '  [dry-run] kill plank if running, then restart xfce4-panel with setsid\n'
    return 0
  fi
  if pgrep -u "${USER}" -x plank >/dev/null 2>&1; then
    log "Stopping Plank"
    pkill -u "${USER}" -x plank || true
    sleep 1
  fi
  if pgrep -u "${USER}" -x xfce4-panel >/dev/null 2>&1; then
    xfce4-panel -q >/dev/null 2>&1 || true
    sleep 1
  fi
  if pgrep -u "${USER}" -x xfconfd >/dev/null 2>&1; then
    kill "$(pgrep -u "${USER}" -x xfconfd | head -1)" >/dev/null 2>&1 || true
    sleep 0.5
  fi
  log "Restarting xfce4-panel with setsid"
  ensure_panel_running || warn "xfce4-panel did not come back; run: setsid -f xfce4-panel"
}

# Fill the named array with package names from the install-time manifest
# (comments and blank lines skipped). Returns 0 if any names were found.
read_manifest_packages() {
  local -n _pkgs_out="$1"
  _pkgs_out=()
  [[ -s "${PKG_MANIFEST}" ]] || return 1
  mapfile -t _pkgs_out < <(awk 'NF && $1 !~ /^#/' "${PKG_MANIFEST}")
  ((${#_pkgs_out[@]}))
}

# Print the list of script-installed packages that would be removed.
# Returns 0 if there is at least one name, 1 if the manifest is missing or empty.
print_manifest_package_list() {
  local -a pkgs=()
  if ! read_manifest_packages pkgs; then
    printf '%s\n' "No package manifest (or it is empty) at ${PKG_MANIFEST}."
    printf '%s\n' "There are no script-installed packages to remove (pre-existing packages are never removed)."
    return 1
  fi
  printf '%s\n' "These packages were recorded as installed by this script (never pre-existing packages) and would be removed:"
  printf '  %s\n' "${pkgs[@]}"
  return 0
}

# Decide whether --remove should also purge script-installed packages.
# --purge-packages: already yes, no prompt.
# --yes without --purge-packages: keep packages (do not purge silently).
# Otherwise ask y/N, default No. --dry-run still shows the prompt and changes nothing.
offer_remove_script_packages() {
  printf '%s\n' ''
  if ! print_manifest_package_list; then
    return 1
  fi
  if [[ "${PURGE_PACKAGES}" -eq 1 ]]; then
    printf '%s\n' "Will remove the packages listed above because you passed --purge-packages."
    return 0
  fi
  # --yes answers yes to other remove prompts, but must not purge packages
  # silently. Pass --purge-packages as well if a non-interactive purge is wanted.
  if [[ "${ASSUME_YES}" -eq 1 ]]; then
    printf '%s\n' "Also remove these packages with sudo ${PKG_MGR} remove? [y/N] n  (--yes keeps packages unless you also pass --purge-packages)"
    return 1
  fi
  confirm "Also remove these packages with sudo ${PKG_MGR} remove?" n
}

# Search the same places setup-xp-login.sh writes the LightDM origin record.
lightdm_record_search_dirs() {
  local home_dir
  printf '%s\n' "${BACKUP_ROOT}" "${CACHE_DIR}" \
    "${HOME}/.cache/xfce-xp-luna-setup" \
    "${HOME}/.config/xfce4/xp-luna-setup-backup" \
    "${HOME}/.cache/xfce-xp-luna-setup/welcomexp-login/backup" \
    "${HOME}/welcomexp-login/backup"
  if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != root ]]; then
    home_dir="$(getent passwd "${SUDO_USER}" | cut -d: -f6)"
    if [[ -n "${home_dir}" ]]; then
      printf '%s\n' \
        "${home_dir}/.cache/xfce-xp-luna-setup" \
        "${home_dir}/.config/xfce4/xp-luna-setup-backup" \
        "${home_dir}/.cache/xfce-xp-luna-setup/welcomexp-login/backup" \
        "${home_dir}/welcomexp-login/backup"
    fi
  fi
  printf '%s\n' \
    /root/.cache/xfce-xp-luna-setup \
    /root/.config/xfce4/xp-luna-setup-backup \
    /root/.cache/xfce-xp-luna-setup/welcomexp-login/backup \
    /root/welcomexp-login/backup
}

# script | preexisting | unknown
lightdm_record_status() {
  local dir
  while IFS= read -r dir; do
    [[ -n "${dir}" ]] || continue
    if [[ -e "${dir}/${LIGHTDM_MANIFEST_NAME}" ]]; then
      printf '%s\n' script
      return 0
    fi
  done < <(lightdm_record_search_dirs | awk 'NF && !seen[$0]++')
  while IFS= read -r dir; do
    [[ -n "${dir}" ]] || continue
    if [[ -e "${dir}/${LIGHTDM_PREEXISTING_NAME}" ]]; then
      printf '%s\n' preexisting
      return 0
    fi
  done < <(lightdm_record_search_dirs | awk 'NF && !seen[$0]++')
  printf '%s\n' unknown
}

write_lightdm_record() {
  local kind="$1" dir dest
  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '%s\n' "Would record LightDM as ${kind} at install time."
    return 0
  fi
  for dir in "${CACHE_DIR}" "${BACKUP_ROOT}"; do
    mkdir -p "${dir}"
    if [[ "${kind}" == script ]]; then
      dest="${dir}/${LIGHTDM_MANIFEST_NAME}"
      cat > "${dest}" <<EOF
# LightDM was not already installed when the XP login script first ran.
# Used by --remove (XP login software prompt or --purge-xp-login).
# Never add a pre-existing LightDM. Never remove GDM.
lightdm
EOF
    else
      dest="${dir}/${LIGHTDM_PREEXISTING_NAME}"
      printf '%s\n' "# LightDM was already installed when the XP login script first ran. Do not remove it." > "${dest}"
    fi
  done
  log "Recorded LightDM as ${kind} at install time"
}

# Call before running the XP login installer so a pre-existing LightDM is
# recorded first. After install, call again to record a newly installed LightDM.
record_lightdm_origin() {
  local status
  if [[ -z "${LIGHTDM_WAS_INSTALLED:-}" ]]; then
    if pkg_installed lightdm; then
      LIGHTDM_WAS_INSTALLED=1
    else
      LIGHTDM_WAS_INSTALLED=0
    fi
  fi
  status="$(lightdm_record_status)"
  if [[ "${status}" != unknown ]]; then
    return 0
  fi
  if [[ "${LIGHTDM_WAS_INSTALLED}" -eq 1 ]]; then
    write_lightdm_record preexisting
  elif pkg_installed lightdm; then
    write_lightdm_record script
  fi
}

# After a GDM revert is chosen, list the XP login software and ask y/N (default No)
# whether to also remove it. --purge-xp-login skips the prompt (already yes).
# --yes without --purge-xp-login keeps the software (do not purge silently).
offer_remove_xp_login_software() {
  local status
  status="$(lightdm_record_status)"
  printf '%s\n' ''
  printf '%s\n' "These XP login components would be removed (GDM is never removed):"
  printf '%s\n' "  nody-greeter (including /opt/nody-greeter and /usr/bin/nody-greeter)"
  printf '%s\n' "  WelcomeXP theme (/usr/share/web-greeter/themes/WelcomeXP)"
  DO_STEP_PURGE_LIGHTDM=0
  case "${status}" in
    script)
      printf '%s\n' "  LightDM (package lightdm; recorded as installed by the XP login script)"
      DO_STEP_PURGE_LIGHTDM=1
      ;;
    preexisting)
      printf '%s\n' "LightDM will be left installed (it was already present when the XP login was installed)."
      ;;
    *)
      printf '%s\n' "  LightDM (package lightdm). There is no install-time record for this system; LightDM was added for the XP Welcome login, but it may have already been present. It will be removed only if you confirm here. GDM is never removed."
      DO_STEP_PURGE_LIGHTDM=1
      ;;
  esac
  if [[ "${PURGE_XP_LOGIN}" -eq 1 ]]; then
    printf '%s\n' "Will remove the XP login software listed above because you passed --purge-xp-login."
    return 0
  fi
  if [[ "${ASSUME_YES}" -eq 1 ]]; then
    printf '%s\n' "Also remove this XP login software? [y/N] n  (--yes keeps the XP login software unless you also pass --purge-xp-login)"
    DO_STEP_PURGE_LIGHTDM=0
    return 1
  fi
  if confirm "Also remove this XP login software?" n; then
    return 0
  fi
  DO_STEP_PURGE_LIGHTDM=0
  return 1
}

purge_script_packages() {
  local -a pkgs=() safe=() p
  if [[ ! -s "${PKG_MANIFEST}" ]]; then
    warn "No package manifest (or it is empty). Will not remove any packages."
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      printf '  [dry-run] package remove skipped (empty or missing %s)\n' "${PKG_MANIFEST}"
    fi
    return 0
  fi
  mapfile -t pkgs < <(awk 'NF && $1 !~ /^#/' "${PKG_MANIFEST}")
  if ! ((${#pkgs[@]})); then
    warn "Package manifest is empty; nothing to purge"
    return 0
  fi
  for p in "${pkgs[@]}"; do
    if [[ "${p}" == @* ]]; then
      warn "Skipping group token in manifest (will not remove ${p})"
      continue
    fi
    if ! rpm_installed "${p}"; then
      printf '  already absent: %s\n' "${p}"
      continue
    fi
    safe+=("${p}")
  done
  if ! ((${#safe[@]})); then
    log "No manifest packages are still installed"
    return 0
  fi
  local rm_cmd
  rm_cmd="$(pkg_remove_command "${safe[@]}")"
  remove_step "${rm_cmd}"
  if [[ "${DRY_RUN}" -eq 0 ]]; then
    case "${DISTRO}" in
      debian) sudo DEBIAN_FRONTEND=noninteractive apt-get remove -y "${safe[@]}" ;;
      *) sudo dnf remove -y "${safe[@]}" ;;
    esac
  fi
}

cmd_verify_removed() {
  FAILS=0
  printf '%s\n' '' 'Post-remove verification' '------------------------'
  local ok detail src

  ok=1; detail="no Windows XP theme dirs"
  if compgen -G "${HOME}/.themes/Windows XP*" >/dev/null \
    || compgen -G "${HOME}/.local/share/themes/Windows XP*" >/dev/null; then
    ok=0
    detail="still present under ~/.themes or ~/.local/share/themes"
  fi
  pass_fail "Luna/XP themes removed" "${ok}" "${detail}"

  ok=1; detail="Windows-XP-3.1 and Windows-XP-Jeff gone"
  if [[ -e "${HOME}/.icons/${ICON_BASE}" || -e "${HOME}/.local/share/icons/${ICON_BASE}" \
     || -e "${HOME}/.icons/${ICON_OVERRIDE}" || -e "${HOME}/.local/share/icons/${ICON_OVERRIDE}" ]]; then
    ok=0
    detail="one or more icon theme dirs still exist"
  fi
  pass_fail "XP icon themes removed" "${ok}" "${detail}"

  if [[ -e "${THUNAR_DESKTOP_USER}" ]]; then
    pass_fail "thunar.desktop override removed" 0 "still at ${THUNAR_DESKTOP_USER}"
  else
    pass_fail "thunar.desktop override removed" 1 "absent"
  fi

  src="$(remove_backup_source 2>/dev/null || true)"
  if [[ -e "${HOME}/.config/plank" ]]; then
    if [[ -n "${src}" && -d "${src}/plank" ]]; then
      pass_fail "plank config" 1 "restored from pre-install backup"
    else
      pass_fail "plank config removed" 0 "~/.config/plank still exists"
    fi
  else
    pass_fail "plank config removed" 1 "absent"
  fi

  if [[ -e "${PLANK_AUTOSTART}" ]]; then
    if [[ -n "${src}" && -f "${src}/autostart/plank.desktop" ]]; then
      pass_fail "plank autostart" 1 "restored from pre-install backup"
    else
      pass_fail "plank autostart removed" 0 "still at ${PLANK_AUTOSTART}"
    fi
  else
    pass_fail "plank autostart removed" 1 "absent"
  fi

  if [[ -e "${CACHE_DIR}" ]]; then
    pass_fail "download cache removed" 0 "${CACHE_DIR} still exists"
  else
    pass_fail "download cache removed" 1 "absent"
  fi

  if pgrep -u "${USER}" -x plank >/dev/null 2>&1; then
    pass_fail "plank not running" 0 "pid $(pgrep -u "${USER}" -x plank | tr '\n' ' ')"
  else
    pass_fail "plank not running" 1 "stopped"
  fi

  ok=1; detail="not set to Luna / Windows-XP-Jeff"
  if xfconf_ok; then
    local gtk icons xfwm
    gtk="$(xfconf-query -c xsettings -p /Net/ThemeName 2>/dev/null || true)"
    icons="$(xfconf-query -c xsettings -p /Net/IconThemeName 2>/dev/null || true)"
    xfwm="$(xfconf-query -c xfwm4 -p /general/theme 2>/dev/null || true)"
    if [[ "${gtk}" == "${THEME_GTK}" || "${icons}" == "${ICON_OVERRIDE}" || "${icons}" == "${ICON_BASE}" || "${xfwm}" == "${THEME_GTK}" ]]; then
      ok=0
      detail="GTK='${gtk}' icons='${icons}' xfwm='${xfwm}'"
    else
      detail="GTK='${gtk}' icons='${icons}' xfwm='${xfwm}'"
    fi
  else
    detail="xfconfd not running (files restored; log out if needed)"
  fi
  pass_fail "xfconf theme not Luna" "${ok}" "${detail}"

  if xfce_session_live; then
    if pgrep -u "${USER}" -x xfce4-panel >/dev/null 2>&1; then
      pass_fail "xfce4-panel running after remove" 1 "pid $(pgrep -u "${USER}" -x xfce4-panel | tr '\n' ' ')"
    else
      pass_fail "xfce4-panel running after remove" 0 "not running"
    fi
  else
    pass_fail "xfce4-panel (session not XFCE)" 1 "skipped"
  fi

  if [[ -e "${LAYOUT_BIN}" || -e "${LAYOUT_DESKTOP}" || -e "${LAYOUT_PROFILE}" ]]; then
    pass_fail "display layout autostart removed" 0 "still present"
  else
    pass_fail "display layout autostart removed" 1 "absent"
  fi

  if [[ -e "${XP_LOGIN_MARKER}" ]]; then
    pass_fail "XP login marker removed" 0 "${XP_LOGIN_MARKER} still exists"
  else
    pass_fail "XP login marker removed" 1 "absent"
  fi
  if [[ -e "${XP_LOGIN_DROPIN}" ]]; then
    pass_fail "XP login drop-in removed" 0 "${XP_LOGIN_DROPIN} still present (GDM revert may not have run)"
  else
    pass_fail "XP login drop-in removed" 1 "absent"
  fi
  if [[ -e "${SESSION_SCOPE_DROPIN}" ]] && grep -qF "${SESSION_SCOPE_MARK}" "${SESSION_SCOPE_DROPIN}"; then
    pass_fail "login stop-timeout drop-in removed" 0 "${SESSION_SCOPE_DROPIN} still present"
  else
    pass_fail "login stop-timeout drop-in removed" 1 "absent or not this script's file"
  fi

  printf '%s\n' '------------------------'
  if [[ "${FAILS}" -eq 0 ]]; then
    printf 'RESULT: ALL REMOVE CHECKS PASSED\n'
    return 0
  fi
  printf 'RESULT: %s REMOVE CHECK(S) FAILED\n' "${FAILS}"
  return 1
}

cmd_remove() {
  local src=""
  local -a plan=()
  require_prompts_ok

  printf '%s\n' '' 'Remove reverts themes, icons, the Thunar folder icon, Plank, the panel, and the display-layout autostart.'
  printf '%s\n' 'GNOME settings are not touched.'
  if ! confirm "Revert the XP Luna desktop changes?" n; then
    log "Cancelled. Nothing was changed."
    return 0
  fi
  plan+=("Revert XP Luna desktop changes (themes, icons, Thunar, Plank, panel, layout helper)")

  if offer_remove_script_packages; then
    DO_STEP_PURGE=1
    PURGE_PACKAGES=1
    plan+=("sudo ${PKG_MGR} remove packages listed in the install-time manifest")
  else
    PURGE_PACKAGES=0
  fi
  if xp_login_is_installed; then
    xp_login_warning
    if confirm "Also revert the XP Welcome login screen to GDM? (does not restart the running display manager)" n; then
      DO_STEP_LOGIN_REVERT=1
      plan+=("Enable GDM and disable LightDM first (so the next boot still has a login), then revert the XP Welcome login screen to GDM and remove this script's 5s session stop-timeout drop-in if present")
      if offer_remove_xp_login_software; then
        DO_STEP_PURGE_XP_LOGIN=1
        PURGE_XP_LOGIN=1
        plan+=("Remove nody-greeter and the WelcomeXP theme after GDM is enabled")
        if [[ "${DO_STEP_PURGE_LIGHTDM}" -eq 1 ]]; then
          plan+=("Remove the lightdm package after GDM is enabled and LightDM is disabled (GDM is never removed)")
        fi
      else
        DO_STEP_PURGE_XP_LOGIN=0
        DO_STEP_PURGE_LIGHTDM=0
      fi
      if xp_login_nvm_marker_present; then
        if confirm "Also remove the nvm copy this script installed?" n; then
          DO_STEP_PURGE_NVM=1
          plan+=("Remove nvm if this script installed it")
        fi
      fi
    else
      if [[ "${PURGE_XP_LOGIN}" -eq 1 ]]; then
        printf '%s
' "--purge-xp-login was passed, but you declined reverting to GDM, so the XP login software will be left installed."
      fi
    fi
  fi

  printf '%s\n' '' 'Summary of chosen steps:'
  print_plan_lines "${plan[@]}"
  confirm_proceed || return 0

  if src="$(remove_backup_source)"; then
    log "Remove will restore XFCE config from ${src}"
  else
    warn "No pre-install backup found; xfconf channels will be reset instead"
    src=""
  fi

  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '%s\n' '' 'Remove dry-run (no changes will be made)' '----------------------------------------'
  else
    log "Reverting everything this script added (GNOME settings are not touched)"
  fi

  restore_or_reset_xfconf "${src}"

  remove_xp_themes_in "${HOME}/.themes"
  remove_xp_themes_in "${HOME}/.local/share/themes"
  remove_path "${HOME}/.icons/${ICON_BASE}"
  remove_path "${HOME}/.icons/${ICON_OVERRIDE}"
  remove_path "${HOME}/.local/share/icons/${ICON_BASE}"
  remove_path "${HOME}/.local/share/icons/${ICON_OVERRIDE}"
  if can_write_system; then
    remove_xp_themes_in "${SYS_THEME_ROOT}"
    remove_path "${SYS_ICON_ROOT}/${ICON_BASE}"
    remove_path "${SYS_ICON_ROOT}/${ICON_OVERRIDE}"
    remove_path "${SYS_WALL_ROOT}"
    local xf
    for xf in "${SYS_XFCONF_ROOT}" "${XUBUNTU_XFCONF_ROOT}"; do
      [[ -d "${xf}" ]] || continue
      local f
      for f in xsettings.xml xfwm4.xml xfce4-desktop.xml xfce4-panel.xml; do
        if [[ -f "${xf}/${f}" ]] && grep -q 'xfce-xp-luna-automated-setup' "${xf}/${f}"; then
          remove_path "${xf}/${f}"
        fi
      done
    done
  fi
  remove_path "${APPLY_BIN}"
  remove_path "${APPLY_DESKTOP}"
  remove_path "${APPLY_STAMP}"
  remove_path "${HOME}/.local/bin/xfce-xp-luna-plank"
  remove_path "${HOME}/.local/share/backgrounds/xfce-xp-luna"
  remove_path "${HOME}/.config/xfce-xp-luna"
  remove_path "${HOME}/.local/share/plank/themes/${PLANK_THEME_NAME}"
  if can_write_system; then
    remove_path "/usr/share/plank/themes/${PLANK_THEME_NAME}"
  fi

  # A backup taken after an earlier install may already contain *our*
  # Thunar override (Icon= points at Windows-XP-Jeff). Treat that as ours
  # and delete it, so Remove does not "restore" the themed launcher.
  if [[ -n "${src}" && -f "${src}/applications/thunar.desktop" ]]      && ! grep -q "Windows-XP-Jeff/128x128/places/folder.png" "${src}/applications/thunar.desktop"; then
    remove_step "Restore pre-existing ${THUNAR_DESKTOP_USER}"
    if [[ "${DRY_RUN}" -eq 0 ]]; then
      mkdir -p "${HOME}/.local/share/applications"
      cp -a "${src}/applications/thunar.desktop" "${THUNAR_DESKTOP_USER}"
    fi
  else
    remove_path "${THUNAR_DESKTOP_USER}"
  fi

  if [[ -n "${src}" && -d "${src}/plank" ]]; then
    remove_step "Restore pre-existing ~/.config/plank from backup"
    if [[ "${DRY_RUN}" -eq 0 ]]; then
      mkdir -p "${HOME}/.config/plank"
      rm -rf "${HOME}/.config/plank/"*
      cp -a "${src}/plank/." "${HOME}/.config/plank/" || true
    fi
  else
    remove_path "${HOME}/.config/plank"
    remove_step "dconf reset -f /net/launchpad/plank/  (Plank only; GNOME is not touched)"
    if [[ "${DRY_RUN}" -eq 0 ]] && have dconf; then
      dconf reset -f /net/launchpad/plank/ || true
    fi
  fi

  # Same for Plank autostart: if the backup copy is the one this script
  # writes (OnlyShowIn=XFCE + Exec=plank), delete it instead of restoring it.
  if [[ -n "${src}" && -f "${src}/autostart/plank.desktop" ]]      && ! grep -q '^OnlyShowIn=XFCE;' "${src}/autostart/plank.desktop"; then
    remove_step "Restore pre-existing ${PLANK_AUTOSTART}"
    if [[ "${DRY_RUN}" -eq 0 ]]; then
      mkdir -p "${HOME}/.config/autostart"
      cp -a "${src}/autostart/plank.desktop" "${PLANK_AUTOSTART}"
    fi
  else
    remove_path "${PLANK_AUTOSTART}"
  fi

  remove_display_layout_autostart
  if [[ "${DO_STEP_LOGIN_REVERT}" -eq 1 ]]; then
    remove_xp_login_if_installed
  elif [[ "${DRY_RUN}" -eq 1 ]] && xp_login_is_installed; then
    printf '  [dry-run] leave the XP Welcome login screen as it is (you said no to the GDM revert)\n'
  fi

  remove_path "${CACHE_DIR}"

  if [[ "${PURGE_PACKAGES}" -eq 1 ]]; then
    purge_script_packages
  else
    if [[ "${DRY_RUN}" -eq 1 ]]; then
      printf '  [dry-run] packages will be left installed (answer yes to the package-removal prompt, or pass --purge-packages, to remove only manifest entries)\n'
      if [[ -s "${PKG_MANIFEST}" ]]; then
        printf '  [dry-run] manifest packages:\n'
        sed 's/^/    /' "${PKG_MANIFEST}"
      else
        printf '  [dry-run] no package manifest (or empty); --purge-packages would remove nothing\n'
      fi
    fi
  fi

  reload_xfce_after_restore

  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '%s\n' '----------------------------------------' 'Dry-run complete. Nothing was changed.'
    return 0
  fi

  log "Remove finished; running post-remove verification"
  cmd_verify_removed
}

# Backwards-compatible name.
cmd_uninstall() { cmd_remove "$@"; }

# --------------- verify ---------------

pass_fail() {
  local name="$1" ok="$2" detail="$3"
  if [[ "${ok}" -eq 1 ]]; then
    printf '  %-40s PASS  %s\n' "${name}" "${detail}"
  else
    printf '  %-40s FAIL  %s\n' "${name}" "${detail}"
    FAILS=$((FAILS + 1))
  fi
}

pass_skip() {
  local name="$1" detail="$2"
  printf '  %-40s SKIP  %s\n' "${name}" "${detail}"
}

plugin_wrapper_loaded() {
  local name="$1"
  pgrep -u "${TARGET_USER}" -af 'wrapper-2.0' 2>/dev/null | grep -q -F "${name}"
}

plugin_wrapper_detail() {
  local name="$1" wrapper module pkg
  wrapper="$(find_panel_wrapper || true)"
  module="$(find_plugin_module "${name}" || true)"
  if [[ "${name}" == notification-plugin ]]; then
    pkg="xfce4-notifyd"
  else
    pkg="the package that provides ${name}"
  fi
  if plugin_wrapper_loaded "${name}"; then
    printf 'loaded %s' "${name}"
    [[ -n "${wrapper}" ]] && printf ' (%s)' "${wrapper}"
    printf '\n'
    return 0
  fi
  if [[ -z "${wrapper}" ]]; then
    printf 'wrapper-2.0 missing (looked in /usr/lib64/xfce4/panel and /usr/lib/*/xfce4/panel); install %s\n' "${pkg}"
    return 1
  fi
  if [[ -z "${module}" ]]; then
    printf 'wrapper %s present, but %s module missing; install %s\n' "${wrapper}" "${name}" "${pkg}"
    return 1
  fi
  printf 'wrapper not running for %s (binary %s, module %s)\n' "${name}" "${wrapper}" "${module}"
  return 1
}

cmd_verify() {
  import_target_session_env
  if [[ "$(id -u)" -eq 0 && "${TARGET_USER}" != root ]]; then
    log "Running verification as ${TARGET_USER} with that user's DISPLAY, XAUTHORITY, DBUS_SESSION_BUS_ADDRESS, and XDG_RUNTIME_DIR"
    run_as_target bash "${SCRIPT_DIR}/${SCRIPT_NAME}" --verify
    return $?
  fi

  FAILS=0
  load_install_start
  printf '%s\n' '' 'Verification' '------------'
  log "Checking as ${TARGET_USER} (HOME=${HOME})"

  local ok detail raw want ids id missing wrappers_ok journal_hits
  local skip_msg="run ./install.sh --verify as your user inside XFCE"
  local skip_session=0
  if ! target_has_xfce_session; then
    skip_session=1
    log "No live XFCE session for ${TARGET_USER}; session-only checks will be skipped"
  else
    # Auto-fix known aliases first so a typo from an older run does not stay broken.
    fix_plugin_aliases
  fi

  ok=1; detail="xfconf xfce4-session plus a session D-Bus package"
  missing=""
  for want in xfconf xfce4-session; do
    if ! pkg_installed "${want}"; then
      ok=0
      missing="${missing} ${want}"
    fi
  done
  if [[ "${DISTRO}" == debian ]]; then
    for want in dbus-x11 dbus-user-session; do
      if ! pkg_installed "${want}"; then
        ok=0
        missing="${missing} ${want}"
      fi
    done
  fi
  [[ -z "${missing}" ]] || detail="missing:${missing}"
  pass_fail "xfce4-session/xfconf/dbus packages" "${ok}" "${detail}"

  ok=1; detail="${TARGET_USER} owns ~/.config ~/.cache ~/.local"
  local p owner
  for p in "${HOME}/.config" "${HOME}/.cache" "${HOME}/.local"; do
    [[ -e "${p}" ]] || continue
    owner="$(stat -c %U "${p}" 2>/dev/null || true)"
    if [[ -n "${owner}" && "${owner}" != "${TARGET_USER}" ]]; then
      ok=0
      detail="${p} is owned by ${owner}"
    fi
  done
  pass_fail "home config/cache/local ownership" "${ok}" "${detail}"

  if [[ -n "${XDG_CONFIG_DIRS:-}" ]]; then
    case ":${XDG_CONFIG_DIRS}:" in
      *:/etc/xdg:*|*:/etc/xdg/:*)
        pass_fail "XDG_CONFIG_DIRS includes /etc/xdg" 1 "${XDG_CONFIG_DIRS}"
        ;;
      *)
        pass_fail "XDG_CONFIG_DIRS includes /etc/xdg" 0 "${XDG_CONFIG_DIRS}"
        ;;
    esac
  fi

  # Plugin names vs .desktop basenames
  if [[ "${skip_session}" -eq 1 ]]; then
    pass_skip "panel plugin names" "${skip_msg}"
  else
    ok=1; detail="all configured plugins have a matching .desktop"; missing=""
    if xfconf_ok; then
      ids="$(xfconf-query -c xfce4-panel -p /panels/panel-1/plugin-ids 2>/dev/null | awk '/^[0-9]+$/{print}')"
      for id in ${ids}; do
        raw="$(xfconf-query -c xfce4-panel -p "/plugins/plugin-${id}" 2>/dev/null || true)"
        if [[ ! -f "/usr/share/xfce4/panel/plugins/${raw}.desktop" ]]; then
          ok=0
          missing="${missing} plugin-${id}=${raw}"
        fi
      done
      [[ -z "${missing}" ]] || detail="invalid:${missing}"
    else
      ok=0; detail="xfconfd not available"
    fi
    pass_fail "panel plugin names" "${ok}" "${detail}"
  fi

  # Required layout plugins present
  if [[ "${skip_session}" -eq 1 ]]; then
    pass_skip "required panel plugins" "${skip_msg}"
  else
    ok=1; detail="whiskermenu clock systray pulseaudio power-manager-plugin notification-plugin"
    if xfconf_ok; then
      local have_names=""
      ids="$(xfconf-query -c xfce4-panel -p /panels/panel-1/plugin-ids 2>/dev/null | awk '/^[0-9]+$/{print}')"
      for id in ${ids}; do
        have_names="${have_names} $(xfconf-query -c xfce4-panel -p "/plugins/plugin-${id}" 2>/dev/null || true)"
      done
      for want in whiskermenu clock systray pulseaudio power-manager-plugin notification-plugin; do
        if ! grep -qw "${want}" <<<"${have_names}"; then
          ok=0
          detail="missing ${want}"
        fi
      done
    else
      ok=0; detail="xfconfd not available"
    fi
    pass_fail "required panel plugins" "${ok}" "${detail}"
  fi

  # Panel process. Never respawn it as root (handled in ensure_panel_running
  # and by re-running this function as the target user above).
  if [[ "${skip_session}" -eq 1 ]]; then
    pass_skip "xfce4-panel running" "${skip_msg}"
  elif pgrep -u "${TARGET_USER}" -x xfce4-panel >/dev/null 2>&1; then
    pass_fail "xfce4-panel running" 1 "pid $(pgrep -u "${TARGET_USER}" -x xfce4-panel | tr '\n' ' ')"
  else
    if ensure_panel_running; then
      pass_fail "xfce4-panel running" 1 "respawned, pid $(pgrep -u "${TARGET_USER}" -x xfce4-panel | tr '\n' ' ')"
    else
      pass_fail "xfce4-panel running" 0 "not running"
    fi
  fi

  # External plugin wrappers (distro-correct wrapper-2.0 paths)
  if [[ "${skip_session}" -eq 1 ]]; then
    pass_skip "external plugin wrappers" "${skip_msg}"
  else
    ok=1; detail="wrappers loaded"; wrappers_ok=""
    for want in whiskermenu pulseaudio power-manager-plugin notification-plugin; do
      if wdetail="$(plugin_wrapper_detail "${want}")"; then
        wrappers_ok="${wrappers_ok} ${want}"
      else
        ok=0
        detail="${wdetail}"
      fi
    done
    if [[ "${ok}" -eq 1 ]]; then
      detail="loaded:${wrappers_ok}"
      wrapper="$(find_panel_wrapper || true)"
      [[ -n "${wrapper}" ]] && detail="${detail} [${wrapper}]"
    fi
    pass_fail "external plugin wrappers" "${ok}" "${detail}"
  fi

  # Journal errors since install start
  journal_hits="$(journalctl --user --since "${INSTALL_START}" --no-pager 2>/dev/null \
    | grep -iF 'could not be loaded' || true)"
  if [[ -z "${journal_hits}" ]]; then
    # also the session journal (gdm-x-session)
    journal_hits="$(journalctl --since "${INSTALL_START}" --no-pager 2>/dev/null \
      | grep -iE 'xfce4-panel' | grep -iF 'could not be loaded' || true)"
  fi
  if [[ -z "${journal_hits}" ]]; then
    pass_fail "no plugin-load errors in journal" 1 "since ${INSTALL_START}"
  else
    pass_fail "no plugin-load errors in journal" 0 "$(echo "${journal_hits}" | head -2 | tr '\n' ' ')"
  fi

  # PulseAudio
  if [[ "${skip_session}" -eq 1 ]]; then
    pass_skip "pulseaudio reachable" "${skip_msg}"
  elif have pactl && pactl info >/dev/null 2>&1; then
    pass_fail "pulseaudio reachable" 1 "$(pactl info 2>/dev/null | awk -F': ' '/^Server String/{print $2}')"
  elif have pulseaudio && pulseaudio --check >/dev/null 2>&1; then
    pass_fail "pulseaudio reachable" 1 "pulseaudio --check ok"
  else
    pass_fail "pulseaudio reachable" 0 "pactl info failed"
  fi

  # Plank
  if [[ "${skip_session}" -eq 1 ]]; then
    pass_skip "plank running" "${skip_msg}"
  elif pgrep -u "${TARGET_USER}" -x plank >/dev/null 2>&1; then
    local plank_n
    plank_n="$(pgrep -u "${TARGET_USER}" -x plank | wc -l)"
    if [[ "${plank_n}" -gt 1 ]]; then
      pass_fail "plank running" 0 "multiple plank processes (${plank_n}): $(pgrep -u "${TARGET_USER}" -x plank | tr '\n' ' ')"
    else
      pass_fail "plank running" 1 "pid $(pgrep -u "${TARGET_USER}" -x plank | tr '\n' ' ')"
    fi
    if have gsettings; then
      raw="$(gsettings_as_target get net.launchpad.plank.dock.settings:/net/launchpad/plank/docks/dock1/ theme 2>/dev/null || true)"
      raw="${raw#\'}"; raw="${raw%\'}"
      if [[ "${raw}" == "${PLANK_THEME_NAME}" ]]; then
        pass_fail "Plank theme selected" 1 "${raw}"
      else
        pass_fail "Plank theme selected" 0 "theme='${raw}' (want ${PLANK_THEME_NAME})"
      fi
    fi
  else
    pass_fail "plank running" 0 "not running"
  fi

  # Theme dirs and xfconf values
  if [[ -d "${HOME}/.themes/${THEME_GTK}" || -d "${HOME}/.local/share/themes/${THEME_GTK}" || -d "${SYS_THEME_ROOT}/${THEME_GTK}" ]]; then
    pass_fail "Luna theme installed" 1 "${THEME_GTK}"
  else
    pass_fail "Luna theme installed" 0 "missing ~/.themes/${THEME_GTK} and ${SYS_THEME_ROOT}/${THEME_GTK}"
  fi
  if [[ -d "${HOME}/.icons/${ICON_BASE}" || -d "${HOME}/.local/share/icons/${ICON_BASE}" || -d "${SYS_ICON_ROOT}/${ICON_BASE}" ]]; then
    pass_fail "XP icon theme installed" 1 "${ICON_BASE}"
  else
    pass_fail "XP icon theme installed" 0 "missing ${ICON_BASE}"
  fi
  if [[ -d "${OVERRIDE_THEME}" && -f "${OVERRIDE_THEME}/48x48/places/folder.png" ]]; then
    pass_fail "folder icon override" 1 "${OVERRIDE_THEME}"
  else
    pass_fail "folder icon override" 0 "missing ${OVERRIDE_THEME}"
  fi

  # Settings persisted even when xfconfd was not running at install time
  local xs_xml="${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml"
  local panel_xml="${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml"
  if [[ -f "${xs_xml}" ]] && grep -qF "${THEME_GTK}" "${xs_xml}" && grep -qF "${ICON_OVERRIDE}" "${xs_xml}"; then
    pass_fail "theme settings written for ${TARGET_USER}" 1 "${xs_xml}"
  else
    pass_fail "theme settings written for ${TARGET_USER}" 0 "missing ThemeName in ${xs_xml}"
  fi
  if [[ -f "${panel_xml}" ]] && grep -q 'whiskermenu' "${panel_xml}" && grep -qE 'p=8;|p=10;|p=11;' "${panel_xml}"; then
    pass_fail "XP bottom taskbar layout written" 1 "${PANEL_POSITION}"
  elif [[ -f "${panel_xml}" ]]; then
    pass_fail "XP bottom taskbar layout written" 0 "xfce4-panel.xml is present but is not a bottom Whisker taskbar"
  else
    pass_fail "XP bottom taskbar layout written" 0 "missing ${panel_xml}"
  fi

  local plank_autos=0 f
  for f in "${HOME}/.config/autostart/"*.desktop; do
    [[ -f "${f}" ]] || continue
    grep -q '^Hidden=true' "${f}" && continue
    grep -qiE '^(Exec=.*(plank|xfce-xp-luna-plank)|Name=Plank)' "${f}" || continue
    plank_autos=$((plank_autos + 1))
  done
  if [[ -f "${PLANK_AUTOSTART}" ]] && ! grep -q '^Hidden=true' "${PLANK_AUTOSTART}" && [[ "${plank_autos}" -eq 1 ]]; then
    pass_fail "single Plank autostart" 1 "${PLANK_AUTOSTART}"
  else
    pass_fail "single Plank autostart" 0 "enabled plank autostart entries: ${plank_autos}"
  fi

  local desk_xml="${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-desktop.xml"
  local wall=""
  for wall in "${SYS_WALL_ROOT}/xp-ubuntu-hills.jpg" "${HOME}/.local/share/backgrounds/xfce-xp-luna/xp-ubuntu-hills.jpg" \
              "${SYS_WALL_ROOT}/xp-landscape.png" "${HOME}/.local/share/backgrounds/xfce-xp-luna/xp-landscape.png"; do
    [[ -s "${wall}" ]] && break
    wall=""
  done
  if [[ -n "${wall}" ]]; then
    pass_fail "wallpaper file installed" 1 "${wall}"
  else
    pass_fail "wallpaper file installed" 0 "missing xp-ubuntu-hills.jpg or fallback landscape under ${SYS_WALL_ROOT}"
  fi
  if [[ -f "${desk_xml}" ]] && grep -q 'last-image' "${desk_xml}" && grep -qE 'image-style" type="int" value="5"' "${desk_xml}"; then
    if grep -qE 'monitorVirtual-1|monitorqxl-0|monitorQXL-0' "${desk_xml}"; then
      pass_fail "wallpaper written for all monitor backdrops" 1 "includes VM monitor names"
    else
      pass_fail "wallpaper written for all monitor backdrops" 1 "${desk_xml}"
    fi
  else
    pass_fail "wallpaper written for all monitor backdrops" 0 "missing last-image or image-style=5 in ${desk_xml}"
  fi

  local plank_theme="${HOME}/.local/share/plank/themes/${PLANK_THEME_NAME}/dock.theme"
  [[ -f "${plank_theme}" ]] || plank_theme="/usr/share/plank/themes/${PLANK_THEME_NAME}/dock.theme"
  local want_pad
  want_pad="$(plank_bottom_padding 2>/dev/null || echo 8.33)"
  if [[ -f "${plank_theme}" ]] && grep -q "^BottomPadding=${want_pad}" "${plank_theme}"; then
    pass_fail "Plank theme sits above the taskbar" 1 "${PLANK_THEME_NAME} BottomPadding=${want_pad}"
  elif [[ -f "${plank_theme}" ]]; then
    pass_fail "Plank theme sits above the taskbar" 0 "theme present but BottomPadding is not ${want_pad}"
  else
    pass_fail "Plank theme sits above the taskbar" 0 "missing ${PLANK_THEME_NAME} dock.theme"
  fi
  if [[ -f "${panel_xml}" ]] && grep -q 'disable-struts" type="bool" value="false"' "${panel_xml}"; then
    pass_fail "panel reserves space for the dock" 1 "disable-struts=false"
  else
    pass_fail "panel reserves space for the dock" 0 "xfce4-panel.xml missing disable-struts=false"
  fi

  if [[ "${skip_session}" -eq 1 ]]; then
    pass_skip "xfconf theme/icon values" "${skip_msg}"
  else
    ok=1; detail=""
    if xfconf_ok; then
      raw="$(xfconf-query -c xsettings -p /Net/ThemeName 2>/dev/null || true)"
      [[ "${raw}" == "${THEME_GTK}" ]] || { ok=0; detail="GTK='${raw}'"; }
      raw="$(xfconf-query -c xsettings -p /Net/IconThemeName 2>/dev/null || true)"
      [[ "${raw}" == "${ICON_OVERRIDE}" ]] || { ok=0; detail="${detail} icons='${raw}'"; }
      raw="$(xfconf-query -c xfwm4 -p /general/theme 2>/dev/null || true)"
      [[ "${raw}" == "${THEME_GTK}" ]] || { ok=0; detail="${detail} xfwm='${raw}'"; }
      [[ -n "${detail}" ]] || detail="GTK/icons/xfwm set"
    else
      ok=0; detail="xfconfd not available"
    fi
    pass_fail "xfconf theme/icon values" "${ok}" "${detail}"
  fi

  # Icon cache
  if [[ -f "${OVERRIDE_THEME}/icon-theme.cache" ]]; then
    # Re-run update with -t; a stale/invalid cache is a fail, a warning-only run is ok if the file exists.
    if gtk-update-icon-cache -t "${OVERRIDE_THEME}" >/dev/null 2>&1 \
       || [[ -s "${OVERRIDE_THEME}/icon-theme.cache" ]]; then
      pass_fail "icon cache valid" 1 "${OVERRIDE_THEME}/icon-theme.cache"
    else
      pass_fail "icon cache valid" 0 "gtk-update-icon-cache -t failed"
    fi
  else
    pass_fail "icon cache valid" 0 "no icon-theme.cache"
  fi

  # Thunar launcher icon
  if [[ -f "${THUNAR_DESKTOP_USER}" ]] && grep -q "Icon=${OVERRIDE_THEME}/128x128/places/folder.png" "${THUNAR_DESKTOP_USER}"; then
    pass_fail "thunar launcher icon" 1 "user override uses XP folder"
  else
    pass_fail "thunar launcher icon" 0 "missing or Icon= not the XP folder path"
  fi

  # coredumpctl for our processes since install start
  ok=1; detail="none since ${INSTALL_START}"
  if have coredumpctl; then
    local dumps
    dumps="$(coredumpctl --no-pager list --since "${INSTALL_START}" 2>/dev/null \
      | awk 'NR>1 && /xfce4-panel|xfwm4|plank|xfdesktop/ {print}' || true)"
    if [[ -n "${dumps}" ]]; then
      ok=0
      detail="$(echo "${dumps}" | head -3 | tr '\n' '; ')"
    fi
  else
    detail="coredumpctl not installed (skipped)"
  fi
  pass_fail "no xfce/plank coredumps" "${ok}" "${detail}"

  if [[ "${skip_session}" -eq 1 ]]; then
    pass_skip "panel output Primary / xrandr primary" "${skip_msg}"
    pass_skip "panel on primary monitor" "${skip_msg}"
  else
    verify_primary_and_panel
  fi
  verify_boot_order

  if xp_login_is_installed; then
    if [[ -f "${SESSION_SCOPE_DROPIN}" ]] && grep -qF "${SESSION_SCOPE_MARK}" "${SESSION_SCOPE_DROPIN}" \
      && grep -Eq '^TimeoutStopSec=5s[[:space:]]*$' "${SESSION_SCOPE_DROPIN}"; then
      pass_fail "login stop-timeout drop-in" 1 "${SESSION_SCOPE_DROPIN} sets TimeoutStopSec=5s"
    elif [[ ! -f "${SESSION_SCOPE_DROPIN}" ]]; then
      pass_fail "login stop-timeout drop-in" 0 "missing — run: sudo ${XP_LOGIN_SCRIPT} --fast-stop"
    elif grep -Eq '^TimeoutStopSec=5s[[:space:]]*$' "${SESSION_SCOPE_DROPIN}"; then
      pass_fail "login stop-timeout drop-in" 0 "has TimeoutStopSec=5s but was not written by this script — run: sudo ${XP_LOGIN_SCRIPT} --fast-stop"
    else
      pass_fail "login stop-timeout drop-in" 0 "${SESSION_SCOPE_DROPIN} exists but is missing TimeoutStopSec=5s or has unexpected content"
    fi
  fi

  printf '%s\n' '------------'
  if [[ "${FAILS}" -eq 0 ]]; then
    printf 'RESULT: ALL CHECKS PASSED\n'
    return 0
  fi
  printf 'RESULT: %s CHECK(S) FAILED\n' "${FAILS}"
  return 1
}

# --------------- install ---------------

cmd_install() {
  local -a plan=()
  require_prompts_ok

  printf '%s\n' '' "Install steps — press Enter for the default."
  if [[ "${SKIP_PACKAGES}" -eq 0 ]]; then
    if confirm "Install required ${PKG_LABEL} packages with ${PKG_MGR} (sudo)?" y; then
      DO_STEP_PACKAGES=1
    fi
  else
    log "Package install already skipped (--skip-packages)"
  fi
  if confirm "Install the XP Luna theme and icons?" y; then
    DO_STEP_THEME=1
  fi
  if confirm "Set the Thunar folder icon to the XP yellow folder?" y; then
    DO_STEP_THUNAR=1
  fi
  if confirm "Set up the Plank dock and pinned apps?" y; then
    DO_STEP_PLANK=1
  fi
  if confirm "Apply the XP bottom taskbar (Whisker Start button) and remove the default top panel?" y; then
    DO_STEP_PANEL=1
  fi
  if confirm "Install the login-time display-layout autostart (keeps the panel on the primary monitor)?" y; then
    DO_STEP_DISPLAY=1
  fi
  if [[ "${DO_XP_LOGIN}" -eq 1 ]]; then
    xp_login_warning
    if confirm "Install the XP Welcome login screen? This replaces GDM for XFCE and GNOME until you revert." n; then
      DO_STEP_XP_LOGIN=1
    else
      DO_XP_LOGIN=0
    fi
  elif [[ "${ASSUME_YES}" -eq 1 ]]; then
    log "Leaving the login screen unchanged. --yes does not install WelcomeXP unless you also pass --xp-login."
  else
    xp_login_warning
    if confirm "Optional: also install the XP Welcome login screen? This replaces GDM for XFCE and GNOME until you revert." n; then
      DO_STEP_XP_LOGIN=1
      DO_XP_LOGIN=1
    fi
  fi

  [[ "${DO_STEP_PACKAGES}" -eq 1 ]] && plan+=("Install required ${PKG_LABEL} packages with ${PKG_MGR} (sudo)")
  [[ "${SKIP_PACKAGES}" -eq 1 ]] && plan+=("Skip ${PKG_MGR} (--skip-packages)")
  [[ "${DO_STEP_THEME}" -eq 1 ]] && plan+=("Install the XP Luna theme and icons")
  [[ "${DO_STEP_THUNAR}" -eq 1 ]] && plan+=("Set the Thunar folder icon to the XP yellow folder")
  [[ "${DO_STEP_PLANK}" -eq 1 ]] && plan+=("Set up the Plank dock and pinned apps")
  [[ "${DO_STEP_PANEL}" -eq 1 ]] && plan+=("Apply the XP bottom taskbar (Whisker Start) and remove the default top panel")
  [[ "${DO_STEP_DISPLAY}" -eq 1 ]] && plan+=("Install the login-time display-layout autostart")
  [[ "${DO_STEP_XP_LOGIN}" -eq 1 ]] && plan+=("Install the XP Welcome login screen (replaces GDM on next boot)")

  printf '%s\n' '' 'Summary of chosen steps:'
  print_plan_lines "${plan[@]}"
  if [[ "${#plan[@]}" -eq 0 ]]; then
    log "No steps selected. Nothing to do."
    return 0
  fi
  confirm_proceed || return 0

  if [[ "${DRY_RUN}" -eq 1 ]]; then
    printf '%s\n' '' 'Install dry-run (no changes will be made)' '----------------------------------------'
    if ! preflight_deps; then
      warn "Dry-run: required tools are missing. The command above is what install would offer to run."
    fi
    local line
    for line in "${plan[@]}"; do
      printf '  [dry-run] %s\n' "${line}"
    done
    if [[ "${DO_STEP_XP_LOGIN}" -eq 1 ]]; then
      SKIP_XP_LOGIN_PROMPTS=1
      cmd_xp_login
    fi
    printf '%s\n' '----------------------------------------' 'Dry-run complete. Nothing was changed.'
    return 0
  fi

  if ! preflight_deps; then
    die "Preflight failed. Install the missing packages (or fix PATH) and re-run."
  fi
  import_target_session_env
  record_install_start
  backup_xfce_config
  if [[ "${DO_STEP_PACKAGES}" -eq 1 ]]; then
    install_packages
  elif [[ "${SKIP_PACKAGES}" -eq 1 ]]; then
    if [[ ! -f "${PKG_MANIFEST}" ]]; then
      mkdir -p "${BACKUP_ROOT}"
      : > "${PKG_MANIFEST}"
    fi
  fi
  if [[ "${DO_STEP_THEME}" -eq 1 ]]; then
    download_zips
    install_themes
    apply_appearance
    fix_target_home_ownership
  fi
  if [[ "${DO_STEP_THUNAR}" -eq 1 ]]; then
    if [[ "${DO_STEP_THEME}" -eq 0 ]]; then
      download_zips
      install_themes
    fi
    install_folder_override
    install_thunar_launcher
    fix_target_home_ownership
  fi
  if [[ "${DO_STEP_PANEL}" -eq 1 ]]; then
    apply_panel
    fix_target_home_ownership
  fi
  if [[ "${DO_STEP_PLANK}" -eq 1 ]]; then
    apply_plank
    fix_target_home_ownership
  fi
  if [[ "${DO_STEP_DISPLAY}" -eq 1 ]]; then
    apply_displays_from_monitors_xml
    install_display_layout_autostart
    fix_target_home_ownership
  fi
  if xfce_session_live; then
    if [[ "${DO_STEP_THUNAR}" -eq 1 ]]; then
      if [[ "$(id -u)" -eq 0 && "${TARGET_USER}" != root ]]; then
        run_as_target thunar -q >/dev/null 2>&1 || true
      else
        thunar -q >/dev/null 2>&1 || true
      fi
    fi
    if [[ "${DO_STEP_PANEL}" -eq 1 || "${DO_STEP_DISPLAY}" -eq 1 ]]; then
      ensure_panel_running || warn "panel is not running"
    fi
  fi
  if [[ "${DO_STEP_XP_LOGIN}" -eq 1 ]]; then
    SKIP_XP_LOGIN_PROMPTS=1
    cmd_xp_login
  fi
  log "Install finished; running verification"
  cmd_verify
}

# --------------- menu + args ---------------

show_menu() {
  local choice
  printf '%s\n' \
    '' \
    "linux-XP-automatic-script ${VERSION}" \
    'Does not change GNOME settings.' \
    '' \
    '  1) Install' \
    '  2) Verify' \
    '  3) Remove' \
    '  4) Install XP Welcome login screen' \
    '  5) Revert XP login to GDM' \
    '  6) Apply the 5-second login stop-timeout fix' \
    '  7) Quit' \
    ''
  printf 'Select [1-7]: '
  IFS= read -r choice || choice=7
  case "${choice}" in
    1) DO_INSTALL=1 ;;
    2) VERIFY_ONLY=1 ;;
    3) DO_UNINSTALL=1 ;;
    4) DO_XP_LOGIN=1 ;;
    5) DO_XP_LOGIN_REVERT=1 ;;
    6) DO_XP_LOGIN_FAST_STOP=1 ;;
    7|q|Q|"") log "Quit"; exit 0 ;;
    *) die "Invalid choice: ${choice}" ;;
  esac
}

# No arguments: interactive menu when a TTY is available.
if [[ $# -eq 0 ]]; then
  if [[ -t 0 ]]; then
    show_menu
  else
    usage
    die "No arguments. Use --install, --verify, or --remove, or run in a terminal for the menu."
  fi
else
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --install)        DO_INSTALL=1; shift ;;
      --skip-packages)  SKIP_PACKAGES=1; DO_INSTALL=1; shift ;;
      --verify)         VERIFY_ONLY=1; shift ;;
      --remove|--uninstall) DO_UNINSTALL=1; shift ;;
      --dry-run)        DRY_RUN=1; shift ;;
      -y|--yes)         ASSUME_YES=1; shift ;;
      --purge-packages) PURGE_PACKAGES=1; shift ;;
      --purge-xp-login) PURGE_XP_LOGIN=1; shift ;;
      --reset-dock)     RESET_DOCK=1; shift ;;
      --xp-login)       DO_XP_LOGIN=1; shift ;;
      --xp-login-revert) DO_XP_LOGIN_REVERT=1; shift ;;
      --xp-login-fast-stop) DO_XP_LOGIN_FAST_STOP=1; shift ;;
      --session)
        DO_SESSION=1
        shift
        [[ $# -gt 0 ]] || die "--session needs xfce, gnome, or ubuntu"
        SESSION_NAME="$1"
        shift
        ;;
      -h|--help)        usage; exit 0 ;;
      *)                usage; die "Unknown option: $1" ;;
    esac
  done
fi

# --dry-run with no other action is an install plan (prompts + no changes).
if [[ "${DRY_RUN}" -eq 1 && "${DO_INSTALL}" -eq 0 && "${DO_UNINSTALL}" -eq 0 && "${DO_XP_LOGIN}" -eq 0 && "${DO_XP_LOGIN_REVERT}" -eq 0 && "${DO_XP_LOGIN_FAST_STOP}" -eq 0 && "${DO_SESSION}" -eq 0 && "${VERIFY_ONLY}" -eq 0 ]]; then
  DO_INSTALL=1
fi
if [[ "${PURGE_PACKAGES}" -eq 1 && "${DO_UNINSTALL}" -eq 0 ]]; then
  die "--purge-packages can only be used with --remove"
fi
if [[ "${PURGE_XP_LOGIN}" -eq 1 && "${DO_UNINSTALL}" -eq 0 ]]; then
  die "--purge-xp-login can only be used with --remove"
fi

actions=0
[[ "${DO_INSTALL}" -eq 1 ]] && actions=$((actions + 1))
[[ "${VERIFY_ONLY}" -eq 1 ]] && actions=$((actions + 1))
[[ "${DO_UNINSTALL}" -eq 1 ]] && actions=$((actions + 1))
# --xp-login may be combined with --install; --session may be combined with --xp-login.
if [[ "${DO_XP_LOGIN_REVERT}" -eq 1 && ( "${DO_INSTALL}" -eq 1 || "${DO_XP_LOGIN}" -eq 1 || "${DO_UNINSTALL}" -eq 1 || "${DO_XP_LOGIN_FAST_STOP}" -eq 1 ) ]]; then
  die "--xp-login-revert cannot be combined with --install, --xp-login, --xp-login-fast-stop, or --remove"
fi
if [[ "${DO_XP_LOGIN_FAST_STOP}" -eq 1 && ( "${DO_INSTALL}" -eq 1 || "${DO_XP_LOGIN}" -eq 1 || "${DO_UNINSTALL}" -eq 1 ) ]]; then
  die "--xp-login-fast-stop cannot be combined with --install, --xp-login, or --remove"
fi
if [[ "${actions}" -gt 1 ]]; then
  die "Use only one of --install, --verify, or --remove"
fi

if [[ "${DO_UNINSTALL}" -eq 1 ]]; then
  cmd_remove
  exit $?
fi
if [[ "${DO_XP_LOGIN_REVERT}" -eq 1 ]]; then
  cmd_xp_login_revert
  exit $?
fi
if [[ "${DO_XP_LOGIN_FAST_STOP}" -eq 1 ]]; then
  cmd_xp_login_fast_stop
  exit $?
fi
if [[ "${VERIFY_ONLY}" -eq 1 ]]; then
  cmd_verify
  exit $?
fi
if [[ "${DO_INSTALL}" -eq 1 ]]; then
  cmd_install
  exit $?
fi
if [[ "${DO_XP_LOGIN}" -eq 1 ]]; then
  cmd_xp_login
  rc=$?
  if [[ "${DO_SESSION}" -eq 1 && "${rc}" -eq 0 ]]; then
    cmd_session || rc=$?
  fi
  exit "${rc}"
fi
if [[ "${DO_SESSION}" -eq 1 ]]; then
  cmd_session
  exit $?
fi
# menu option 1 (DO_INSTALL already handled) — should not reach here
die "No action selected. Use --install, --verify, --remove, --xp-login, --xp-login-fast-stop, or --help."
