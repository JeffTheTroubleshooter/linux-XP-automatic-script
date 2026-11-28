#!/usr/bin/env bash
# setup-xp-login.sh — install or revert the WelcomeXP LightDM login screen on
# Fedora or Ubuntu/Debian. Does not restart the running display manager.
# Reboot after install or revert.
# Detects the distro from /etc/os-release (override with XP_FORCE_DISTRO=ubuntu|fedora).
set -euo pipefail

VERSION="1.13.0"
SCRIPT_PATH="$(readlink -f "$0")"
SCRIPT_NAME="$(basename "$SCRIPT_PATH")"
TARGET_USER="${SUDO_USER:-${USER:-}}"
if [ -z "$TARGET_USER" ] || [ "$TARGET_USER" = root ]; then
  if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
    TARGET_USER="$SUDO_USER"
  else
    TARGET_USER="$(id -un)"
  fi
fi

user_home() {
  getent passwd "$TARGET_USER" | cut -d: -f6
}

# Sources are fetched at install time. Reuse ~/welcomexp-login when it already
# has a checkout; otherwise use the luna-setup cache. Never use the repo tree
# (that would invite committing fonts or nody-greeter build output).
_pick_base_dir() {
  local home
  home="$(user_home)"
  if [ -n "${WELCOMEXP_WORKDIR:-}" ]; then
    printf '%s\n' "${WELCOMEXP_WORKDIR}"
    return
  fi
  if [ -f "${home}/welcomexp-login/WelcomeXP/index.html" ] \
    || [ -d "${home}/welcomexp-login/nody-greeter/.git" ]; then
    printf '%s\n' "${home}/welcomexp-login"
    return
  fi
  printf '%s\n' "${home}/.cache/xfce-xp-luna-setup/welcomexp-login"
}
BASE_DIR="$(_pick_base_dir)"
WELCOMEXP_SRC="${BASE_DIR}/WelcomeXP"
NODY_SRC="${BASE_DIR}/nody-greeter"
BACKUP_DIR="${BASE_DIR}/backup"
STATE_FILE="${BACKUP_DIR}/state.env"
LOGIN_CACHE_DIR="$(user_home)/.cache/xfce-xp-luna-setup"
LUNA_BACKUP_ROOT="$(user_home)/.config/xfce4/xp-luna-setup-backup"
LIGHTDM_MANIFEST_NAME="lightdm-installed-by-script.txt"
LIGHTDM_PREEXISTING_NAME="lightdm-already-present"
WELCOMEXP_REPO="https://github.com/mshernandez5/WelcomeXP.git"
WELCOMEXP_TAG="v0.4.2"
NODY_REPO="https://github.com/JezerM/nody-greeter.git"
NODY_TAG="1.6.2"
DROPIN="/etc/lightdm/lightdm.conf.d/99-welcomexp.conf"
SESSION_SCOPE_DROPIN_DIR="/etc/systemd/system/session-.scope.d"
SESSION_SCOPE_DROPIN="${SESSION_SCOPE_DROPIN_DIR}/10-fast-stop.conf"
SESSION_SCOPE_MARK="Managed by xfce-xp-luna-automated-setup (setup-xp-login.sh)"
THEME_DEST="/usr/share/web-greeter/themes/WelcomeXP"
WEB_GREETER_YML="/etc/lightdm/web-greeter.yml"
NODY_BIN="/opt/nody-greeter/nody-greeter"
NODY_LINK="/usr/bin/nody-greeter"
XGREETER="/etc/lightdm/Xgreeter"
XGREETER_MARK="Managed by xfce-xp-luna-automated-setup (setup-xp-login.sh Xgreeter)"
XSESSION_HOOK_DEBIAN="/etc/X11/Xsession.d/40xfce-xp-luna-xdg"
XSESSION_HOOK_FEDORA="/etc/X11/xinit/xinitrc.d/40xfce-xp-luna-xdg.sh"
XSESSION_HOOK_MARK="Managed by xfce-xp-luna-automated-setup (setup-xp-login.sh XDG hook)"
SYS_XFCE_SESSION_XML="/etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-session.xml"
XFCE_DESKTOP="/usr/share/xsessions/xfce.desktop"
GNOME_DESKTOP="/usr/share/wayland-sessions/gnome.desktop"
NODE_VERSION="18.20.8"
NVM_VERSION="0.41.0"
NVM_INSTALL_URL="https://raw.githubusercontent.com/nvm-sh/nvm/v${NVM_VERSION}/install.sh"
NVM_INSTALL_SCRIPT_SIZE="20 KB"
NODE_TARBALL_SIZE="23 MB"
DEFAULT_SESSION="xfce"
# Package lists, PKG_MGR, and GDM_UNIT are set by init_distro.
REQUIRED_PKGS=()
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

DO_INSTALL=0
DO_REVERT=0
DO_VERIFY=0
DO_BUILD=0
DO_SESSION=0
DO_FAST_STOP=0
DRY_RUN=0
PURGE=0
PURGE_LIGHTDM=0
ASSUME_YES=0
SESSION_NAME=""
FAILS=0
DO_STEP_PACKAGES=1
DO_STEP_FETCH=1
DO_STEP_FONTS=1
DO_STEP_BUILD=1
DO_STEP_ENABLE=1
DO_STEP_FAST_STOP=1
DO_STEP_NVM=1
NVM_PROMPT_DONE=0
PURGE_NVM=0

usage() {
  cat <<EOF
${SCRIPT_NAME} ${VERSION} — WelcomeXP login screen (nody-greeter + LightDM)

Usage:
  ${SCRIPT_NAME}                 Interactive menu
  ${SCRIPT_NAME} install         Install (requires sudo)
  ${SCRIPT_NAME} --install       Same as install
  ${SCRIPT_NAME} --build         Build nody-greeter only (no sudo)
  ${SCRIPT_NAME} --verify        Check files and config (does not switch DM)
  ${SCRIPT_NAME} --dry-run       Print what install would do
  ${SCRIPT_NAME} --revert        Restore GDM and backed-up configs (requires sudo)
  ${SCRIPT_NAME} --session NAME  Set the user's default session (xfce, gnome, or ubuntu)
  ${SCRIPT_NAME} --purge         With --revert, also remove nody-greeter and the
                                WelcomeXP theme, and LightDM if this script
                                installed it (never a pre-existing LightDM;
                                never GDM)
  ${SCRIPT_NAME} --purge-lightdm With --revert --purge, also remove LightDM
                                when there is no install-time record (it was
                                added for the XP login; still never GDM, and
                                never a recorded pre-existing LightDM)
  ${SCRIPT_NAME} --purge-nvm     With --revert, also remove nvm if this script
                                installed it
  ${SCRIPT_NAME} --fast-stop     Apply only the 5s login-session stop-timeout fix (sudo)
  ${SCRIPT_NAME} -y, --yes       Answer yes to every prompt (non-interactive)

Clones WelcomeXP ${WELCOMEXP_TAG} and nody-greeter ${NODY_TAG} at install
time if they are not already in the work directory (${BASE_DIR} by default).
Optional Tahoma fonts are copied from a local Proton/Wine fonts folder when
found; they are never bundled with this script. Microsoft font binaries are
not downloaded.

Install and revert ask y/N before each step, print a short summary, then
ask Proceed? [y/N]. Enabling LightDM and reverting to GDM default to No
if you just press Enter. --yes answers yes to all prompts, including Proceed.

If stdin is not a terminal and you did not pass --yes, the script aborts
unless answers are piped in. --dry-run still shows the prompts and the
plan, and changes nothing. --verify does not prompt.

This script never restarts the running display manager.
After install or revert, reboot when you are ready.
--fast-stop does not switch the display manager and does not need a reboot;
the next login uses the shorter stop timeout.

If the login screen fails after reboot: Ctrl+Alt+F3, log in, then:
  sudo ${SCRIPT_PATH} --revert
  sudo reboot
EOF
  print_tty_recovery
}

info() { printf '%s\n' "-> $*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

print_tty_recovery() {
  local gdm_unit="${GDM_UNIT:-}"
  local gdm_bin="${GDM_BIN:-}"
  local sess=ubuntu
  if [ -z "$gdm_unit" ]; then
    if [ "${DISTRO:-}" = debian ] || [ -x /usr/sbin/gdm3 ]; then
      gdm_unit=gdm3
    else
      gdm_unit=gdm
    fi
  fi
  if [ -z "$gdm_bin" ]; then
    if [ -x /usr/sbin/gdm3 ]; then
      gdm_bin=/usr/sbin/gdm3
    else
      gdm_bin=/usr/sbin/gdm
    fi
  fi
  if [ "${DISTRO:-}" != debian ]; then
    sess=gnome
  fi
  local gdm_conf=/etc/gdm/custom.conf
  [ -f /etc/gdm3/custom.conf ] && gdm_conf=/etc/gdm3/custom.conf
  cat <<EOF

If the machine boots to a black screen, press Ctrl+Alt+F3, log in as yourself, and check:

  systemctl status display-manager ${gdm_unit} lightdm --no-pager
  journalctl -b -u gdm -u gdm3 -u lightdm -u display-manager --no-pager
  sudo tail -n 50 /var/log/lightdm/lightdm.log /var/log/lightdm/seat0-greeter.log
  cat /etc/X11/default-display-manager
  readlink -f /etc/systemd/system/display-manager.service
  grep -E '^(Session|XSession|SessionType)=' /var/lib/AccountsService/users/\$USER

To restore a GDM login right now (enable GDM first, then disable LightDM):

  sudo systemctl unmask ${gdm_unit} ${gdm_unit}.service gdm.service gdm3.service
  sudo systemctl enable --force ${gdm_unit}
  sudo systemctl disable lightdm
  sudo systemctl set-default graphical.target
  printf '%s\n' ${gdm_bin} | sudo tee /etc/X11/default-display-manager
  sudo reboot

If GDM is running but the screen is still black (common in a QXL VM with Wayland), force GDM to Xorg: in ${gdm_conf}, under [daemon], set WaylandEnable=false (uncomment it if it is already there), then:

  sudo reboot

If the greeter appears but a login goes black, reset the saved session to ${sess}:

  U=\$(busctl --system call org.freedesktop.Accounts /org/freedesktop/Accounts org.freedesktop.Accounts FindUserByName s "\$USER" | awk '{print \$2}' | tr -d '"')
  sudo busctl --system call org.freedesktop.Accounts "\$U" org.freedesktop.Accounts.User SetSession s ${sess}
  sudo busctl --system call org.freedesktop.Accounts "\$U" org.freedesktop.Accounts.User SetXSession s ${sess}
  sudo busctl --system call org.freedesktop.Accounts "\$U" org.freedesktop.Accounts.User SetSessionType s wayland
  sudo reboot

Or run this script's revert (safe to re-run):
  sudo ${SCRIPT_PATH} --revert && sudo reboot
EOF

}

have() { command -v "$1" >/dev/null 2>&1; }

read_os_release_field() {
  local key="$1" file="${2:-/etc/os-release}"
  [ -r "${file}" ] || return 0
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

# Ubuntu's default GNOME session is ubuntu.desktop, not vanilla gnome.desktop.
# Prefer that so install/revert target the session GDM actually starts.
find_gnome_session() {
  local f
  for f in \
    /usr/share/wayland-sessions/ubuntu.desktop \
    /usr/share/wayland-sessions/ubuntu-wayland.desktop \
    /usr/share/wayland-sessions/gnome.desktop \
    /usr/share/wayland-sessions/gnome-wayland.desktop \
    /usr/share/xsessions/ubuntu.desktop \
    /usr/share/xsessions/ubuntu-xorg.desktop \
    /usr/share/xsessions/gnome.desktop
  do
    if [ -f "${f}" ]; then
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

apply_login_package_lists() {
  case "${DISTRO}" in
    debian)
      PKG_MGR=apt-get
      PKG_LABEL="Ubuntu/Debian"
      GDM_SERVICE=gdm3.service
      GDM_UNIT=gdm3
      LIGHTDM_BIN=/usr/sbin/lightdm
      GDM_BIN=/usr/sbin/gdm3
      REQUIRED_PKGS=(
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
      ;;
    *)
      PKG_MGR=dnf
      PKG_LABEL=Fedora
      GDM_SERVICE=gdm.service
      GDM_UNIT=gdm
      LIGHTDM_BIN=/usr/sbin/lightdm
      GDM_BIN=/usr/sbin/gdm
      REQUIRED_PKGS=(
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
      ;;
  esac
  append_nody_runtime_pkgs
  append_session_bus_pkgs
}

init_distro() {
  local id="" like="" forced="" family="" found=""
  DISTRO_FORCED=0
  if [ -r /etc/os-release ]; then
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
    if [ -z "${XP_FORCE_DISTRO:-}" ]; then
      warn "Unrecognized distro '${DISTRO_ID}'; treating the host as ${HOST_DISTRO}."
    fi
  fi

  forced="${XP_FORCE_DISTRO:-}"
  forced="${forced,,}"
  if [ -n "${forced}" ]; then
    if family="$(classify_distro_family "${forced}" "${forced}")"; then
      DISTRO="${family}"
    else
      die "XP_FORCE_DISTRO must be fedora, ubuntu, or debian (got '${XP_FORCE_DISTRO}')."
    fi
    if [ "${DISTRO}" != "${HOST_DISTRO}" ]; then
      DISTRO_FORCED=1
    fi
  else
    DISTRO="${HOST_DISTRO}"
  fi

  apply_login_package_lists
  resolve_gdm_paths || true
  found="$(find_gnome_session || true)"
  if [ -n "${found}" ]; then
    GNOME_DESKTOP="${found}"
  fi

  if [ "${DISTRO_FORCED}" -eq 1 ]; then
    warn "XP_FORCE_DISTRO=${XP_FORCE_DISTRO}: using ${PKG_LABEL} package names and commands (host is ${HOST_DISTRO})."
  fi
}

pkg_installed() {
  case "${DISTRO}" in
    debian)
      dpkg-query -W -f='${Status}\n' "$1" 2>/dev/null | grep -qx 'install ok installed'
      ;;
    *)
      rpm -q "$1" >/dev/null 2>&1
      ;;
  esac
}

# LightDM origin record. Written at XP-login install time so Remove can
# uninstall LightDM only when this script installed it. GDM is never removed.
lightdm_record_search_dirs() {
  local home cand
  home="$(user_home)"
  for cand in \
    "$BACKUP_DIR" \
    "$LOGIN_CACHE_DIR" \
    "$LUNA_BACKUP_ROOT" \
    "${home}/.cache/xfce-xp-luna-setup" \
    "${home}/.config/xfce4/xp-luna-setup-backup" \
    "${home}/.cache/xfce-xp-luna-setup/welcomexp-login/backup" \
    "${home}/welcomexp-login/backup" \
    /root/.cache/xfce-xp-luna-setup \
    /root/.config/xfce4/xp-luna-setup-backup \
    /root/.cache/xfce-xp-luna-setup/welcomexp-login/backup \
    /root/welcomexp-login/backup
  do
    [ -n "$cand" ] && printf '%s\n' "$cand"
  done | awk 'NF && !seen[$0]++'
}

# script | preexisting | unknown
lightdm_record_status() {
  local dir
  while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    if [ -e "${dir}/${LIGHTDM_MANIFEST_NAME}" ]; then
      printf '%s\n' script
      return 0
    fi
  done < <(lightdm_record_search_dirs)
  while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    if [ -e "${dir}/${LIGHTDM_PREEXISTING_NAME}" ]; then
      printf '%s\n' preexisting
      return 0
    fi
  done < <(lightdm_record_search_dirs)
  printf '%s\n' unknown
}

write_lightdm_record() {
  local kind="$1" dir dest
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: record LightDM as %s in the install-time manifest\n' "$kind"
    return 0
  fi
  for dir in "$LOGIN_CACHE_DIR" "$LUNA_BACKUP_ROOT" "$BACKUP_DIR"; do
    [ -n "$dir" ] || continue
    mkdir -p "$dir"
    if [ "$kind" = script ]; then
      dest="${dir}/${LIGHTDM_MANIFEST_NAME}"
      cat > "$dest" <<EOF
# LightDM was not already installed when the XP login script first ran.
# Used by --remove (XP login software prompt or --purge-xp-login).
# Never add a pre-existing LightDM. Never remove GDM.
lightdm
EOF
    else
      dest="${dir}/${LIGHTDM_PREEXISTING_NAME}"
      printf '%s\n' "# LightDM was already installed when the XP login script first ran. Do not remove it." > "$dest"
    fi
    if [ "$(id -u)" -eq 0 ] && [ -n "${TARGET_USER:-}" ] && [ "$TARGET_USER" != root ]; then
      chown "${TARGET_USER}:$(target_group)" "$dest" 2>/dev/null || true
    fi
  done
  info "Recorded LightDM as ${kind} at install time"
}

# Snapshot LightDM's presence on first call, then write the origin record
# once it is known. Only writes if none exists yet (idempotent). Does not
# record "script-installed" until LightDM is actually present and was not
# at the first snapshot (so a declined package step cannot mark it).
record_lightdm_origin() {
  local status
  if [ -z "${LIGHTDM_WAS_INSTALLED:-}" ]; then
    if pkg_installed lightdm; then
      LIGHTDM_WAS_INSTALLED=1
    else
      LIGHTDM_WAS_INSTALLED=0
    fi
  fi
  status="$(lightdm_record_status)"
  if [ "$status" != unknown ]; then
    return 0
  fi
  if [ "$LIGHTDM_WAS_INSTALLED" -eq 1 ]; then
    write_lightdm_record preexisting
  elif pkg_installed lightdm; then
    write_lightdm_record script
  fi
}

gdm_is_enabled_now() {
  local cand en link
  for cand in ${GDM_SERVICE:-} gdm.service gdm3.service; do
    [ -n "$cand" ] || continue
    en="$(systemctl is-enabled "$cand" 2>/dev/null || true)"
    case "$en" in
      enabled|enabled-runtime|alias) return 0 ;;
    esac
  done
  link="$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null || true)"
  case "$link" in
    *gdm*) return 0 ;;
  esac
  return 1
}

# GDM must be the selected display manager before the lightdm package is removed,
# so the next boot still has a login screen. Never remove GDM packages.
ensure_gdm_before_removing_lightdm() {
  info "Making sure GDM is enabled and LightDM is disabled before removing the lightdm package, so the next boot still has a login manager. GDM is never removed."
  if ! enable_gdm_unit; then
    die "Refusing to remove LightDM because GDM could not be enabled. LightDM was left installed. GDM was not removed."
  fi
  disable_lightdm_unit
  ensure_default_display_manager_is_gdm || true
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: confirm GDM is enabled and lightdm is disabled, then remove the lightdm package (never remove GDM)\n'
    return 0
  fi
  if ! gdm_is_enabled_now; then
    die "Refusing to remove LightDM because GDM is not enabled. LightDM was left installed. GDM was not removed."
  fi
}

remove_lightdm_package() {
  if ! pkg_installed lightdm; then
    info "LightDM package is not installed; nothing to remove"
    return 0
  fi
  info "Removing the lightdm package only (GDM is never removed)"
  if [ "$DRY_RUN" -eq 1 ]; then
    case "${DISTRO}" in
      debian) printf 'WOULD: DEBIAN_FRONTEND=noninteractive apt-get remove -y lightdm\n' ;;
      *) printf 'WOULD: dnf remove -y lightdm\n' ;;
    esac
    return 0
  fi
  case "${DISTRO}" in
    debian) DEBIAN_FRONTEND=noninteractive apt-get remove -y lightdm ;;
    *) dnf remove -y lightdm ;;
  esac
}

maybe_remove_script_lightdm() {
  local status
  status="$(lightdm_record_status)"
  if [ "$status" = preexisting ]; then
    info "Leaving LightDM installed (it was already present when the XP login was installed). GDM is never removed."
    return 0
  fi
  if [ "$status" = unknown ] && [ "${PURGE_LIGHTDM:-0}" -ne 1 ]; then
    info "Leaving LightDM installed (no install-time record). It was added for the XP Welcome login, but it may have already been present. Pass --purge-lightdm to remove it after GDM is enabled. GDM is never removed."
    return 0
  fi
  if [ "$status" = unknown ]; then
    info "No install-time LightDM record; removing LightDM because --purge-lightdm was passed (it was added for the XP Welcome login). GDM is never removed."
  else
    info "Removing LightDM because it was recorded as installed by the XP login script. GDM is never removed."
  fi
  ensure_gdm_before_removing_lightdm
  if [ "$DRY_RUN" -eq 1 ]; then
    # ensure_gdm_before_removing_lightdm already printed the would-remove line
    return 0
  fi
  remove_lightdm_package
}


# Pick the first package name that is installed or available, else the first candidate.
pick_available_pkg() {
  local cand
  if [ "$#" -eq 0 ]; then
    return 1
  fi
  for cand in "$@"; do
    if pkg_installed "$cand"; then
      printf '%s\n' "$cand"
      return 0
    fi
    case "${DISTRO}" in
      debian)
        if command -v apt-cache >/dev/null 2>&1 && apt-cache show "$cand" >/dev/null 2>&1; then
          printf '%s\n' "$cand"
          return 0
        fi
        ;;
      *)
        if command -v dnf >/dev/null 2>&1 && dnf list --available "$cand" >/dev/null 2>&1; then
          printf '%s\n' "$cand"
          return 0
        fi
        ;;
    esac
  done
  printf '%s\n' "$1"
}

# Electron/nody-greeter runtime libraries. Build -dev packages do not always
# pull libnss3, libgbm, or libasound, and a missing one leaves a black greeter.
append_nody_runtime_pkgs() {
  local line p already already_p list
  if [ "${DISTRO}" = debian ]; then
    list='libnss3
libgbm1
libdrm2
libxkbcommon0
libxcomposite1
libxdamage1
libxfixes3
libxrandr2
libx11-xcb1
libxss1
libpango-1.0-0
libcairo2
libasound2t64 libasound2
libgtk-3-0t64 libgtk-3-0
libatk-bridge2.0-0t64 libatk-bridge2.0-0
libatspi2.0-0t64 libatspi2.0-0
libcups2t64 libcups2'
  else
    list='nss
mesa-libgbm
alsa-lib
at-spi2-atk
gtk3
libXScrnSaver
libdrm
libxkbcommon
libXcomposite
libXdamage
libXrandr
cups-libs
pango
cairo
libX11'
  fi
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    # shellcheck disable=SC2086
    p="$(pick_available_pkg $line)"
    already=0
    for already_p in "${REQUIRED_PKGS[@]}"; do
      if [ "$already_p" = "$p" ]; then
        already=1
        break
      fi
    done
    [ "$already" -eq 0 ] && REQUIRED_PKGS+=("$p")
  done <<EOF
${list}
EOF
}

# dbus-x11 provides dbus-launch for LightDM X sessions (GDM may already
# have provided a session bus via systemd --user). Fedora names vary.
append_session_bus_pkgs() {
  local p already already_p line
  if [ "${DISTRO}" = debian ]; then
    return 0
  fi
  for line in "dbus-x11 dbus" dbus; do
    # shellcheck disable=SC2086
    p="$(pick_available_pkg $line)"
    already=0
    for already_p in "${REQUIRED_PKGS[@]}"; do
      if [ "$already_p" = "$p" ]; then
        already=1
        break
      fi
    done
    [ "$already" -eq 0 ] && REQUIRED_PKGS+=("$p")
  done
}


pkg_install_command() {
  if [ "$#" -eq 0 ]; then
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

run_pkg_install() {
  if [ "$#" -eq 0 ]; then
    return 0
  fi
  case "${DISTRO}" in
    debian)
      preseed_current_display_manager
      sudo apt-get update
      sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
      ;;
    *)
      sudo dnf install -y "$@"
      ;;
  esac
  # apt/dnf may enable LightDM as a side effect. Keep GDM as the next-boot
  # display manager until switch_dm_to_lightdm runs at the end of a successful
  # enable step, so a later failure (build, nvm, ...) does not leave a broken login.
  reassert_gdm_after_packages
}

refuse_forced_real_install() {
  if [ "${DISTRO_FORCED}" -eq 1 ] && [ "${DRY_RUN}" -eq 0 ]; then
    die "XP_FORCE_DISTRO is set; refusing a real install so the host is not given the wrong package list."
  fi
}


stdin_is_pipe() {
  [ -p /dev/fd/0 ] || [ -p /proc/self/fd/0 ]
}

require_prompts_ok() {
  if [ "$ASSUME_YES" -eq 1 ] || [ -t 0 ]; then
    return 0
  fi
  if stdin_is_pipe; then
    return 0
  fi
  die "stdin is not a terminal. Re-run in a terminal, pipe y/n answers, or pass --yes."
}

# confirm "Question" y|n
confirm() {
  local prompt="$1" default="${2:-n}" reply hint
  if [ "$default" = y ]; then
    hint="[Y/n]"
  else
    hint="[y/N]"
  fi
  if [ "$ASSUME_YES" -eq 1 ]; then
    printf '%s %s y  (--yes)\n' "$prompt" "$hint"
    return 0
  fi
  while true; do
    printf '%s %s ' "$prompt" "$hint"
    if ! IFS= read -r reply; then
      reply=""
    fi
    reply="${reply#"${reply%%[![:space:]]*}"}"
    reply="${reply%"${reply##*[![:space:]]}"}"
    if [ -z "$reply" ]; then
      [ "$default" = y ] && return 0
      return 1
    fi
    case "$reply" in
      y|Y|yes|YES) return 0 ;;
      n|N|no|NO) return 1 ;;
      *) printf 'Please answer y or n.\n' ;;
    esac
  done
}

confirm_proceed() {
  printf '\n'
  if confirm "Proceed?" n; then
    if [ "$DRY_RUN" -eq 1 ]; then
      info "Dry run — no changes will be made"
    fi
    return 0
  fi
  info "Cancelled. Nothing was changed."
  return 1
}

print_plan_lines() {
  if [ "$#" -eq 0 ]; then
    printf '  (none)\n'
    return 0
  fi
  local line
  for line in "$@"; do
    printf '  - %s\n' "$line"
  done
}

xp_login_warning() {
  cat <<EOF

WARNING: The XP Welcome login screen replaces GDM with LightDM for the next
boot. That is the login screen for every session, including GNOME. GNOME
itself stays installed, but you will not get the GDM login screen until you
revert.

This does not restart the running display manager. Reboot when you are ready.

If the login screen fails after reboot:
  1. Press Ctrl+Alt+F3 and log in
  2. sudo ${SCRIPT_PATH} --revert
  3. sudo reboot

EOF
  print_tty_recovery
}

pass() { printf '  PASS  %s\n' "$*"; }
fail() { printf '  FAIL  %s\n' "$*"; FAILS=$((FAILS + 1)); }

is_root() { [ "$(id -u)" -eq 0 ]; }

require_root() {
  if [ "$DRY_RUN" -eq 1 ]; then
    info "Dry run: skipping the root check ($*)"
    return 0
  fi
  if ! is_root; then
    die "Run this action with sudo: sudo ${SCRIPT_NAME} $*"
  fi
}

run() {
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: %s\n' "$*"
    return 0
  fi
  printf '+ %s\n' "$*"
  "$@"
}

node_prefix() {
  printf '%s/.nvm/versions/node/v%s' "$(user_home)" "$NODE_VERSION"
}

with_node18() {
  local home prefix
  home="$(user_home)"
  prefix="$(node_prefix)"
  if [ ! -x "${prefix}/bin/node" ]; then
    die "Node ${NODE_VERSION} is not installed for ${TARGET_USER}. Expected ${prefix}/bin/node"
  fi
  env HOME="$home" PATH="${prefix}/bin:${PATH}" "$@"
}

target_group() {
  id -gn "$TARGET_USER" 2>/dev/null || printf '%s\n' "$TARGET_USER"
}

path_is_under_target_home() {
  local path home
  home="$(user_home)"
  path="$(readlink -f "$1" 2>/dev/null || printf '%s' "$1")"
  case "$path" in
    "$home"|"$home"/*) return 0 ;;
    *) return 1 ;;
  esac
}

chown_target_tree() {
  local path="$1"
  [ -e "$path" ] || return 0
  path_is_under_target_home "$path" || return 0
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: chown -R %s:%s %s\n' "$TARGET_USER" "$(target_group)" "$path"
    return 0
  fi
  chown -R "$TARGET_USER:$(target_group)" "$path"
}

# Reown (or create and own) every user-home tree this script later writes as
# TARGET_USER. Earlier sudo runs often left ~/.cache/xfce-xp-luna-setup root-owned,
# so `sudo -u $TARGET_USER npm install` failed with EACCES on node_modules.
ensure_target_work_dirs() {
  local home cache
  home="$(user_home)"
  cache="${home}/.cache/xfce-xp-luna-setup"
  if ! is_root || [ "$TARGET_USER" = root ]; then
    if [ "$DRY_RUN" -eq 0 ]; then
      mkdir -p "$cache" "$BASE_DIR"
    fi
    return 0
  fi
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: mkdir -p and chown -R %s:%s %s %s %s %s\n' \
      "$TARGET_USER" "$(target_group)" "$cache" "$BASE_DIR" "$(nvm_dir)" "${home}/.npm"
    return 0
  fi
  mkdir -p "$cache" "$BASE_DIR" "$(nvm_dir)" "${home}/.npm"
  info "Ensuring ${TARGET_USER} owns the WelcomeXP work, nvm, and npm directories (reown leftover root-owned files)"
  chown_target_tree "$cache"
  chown_target_tree "$BASE_DIR"
  chown_target_tree "$(nvm_dir)"
  chown_target_tree "${home}/.npm"
}

run_as_target() {
  local home
  home="$(user_home)"
  # Always reown work dirs first so a root-owned leftover clone/cache cannot
  # make npm or nvm fail with EACCES.
  ensure_target_work_dirs
  if is_root && [ "$TARGET_USER" != root ]; then
    run sudo -u "$TARGET_USER" env HOME="$home" PATH="$(node_prefix)/bin:${PATH}" "$@"
  else
    run env HOME="$home" PATH="$(node_prefix)/bin:${PATH}" "$@"
  fi
}

list_session_desktop_files() {
  local f
  for f in \
    /usr/share/xsessions/xfce.desktop \
    /usr/share/wayland-sessions/ubuntu.desktop \
    /usr/share/wayland-sessions/ubuntu-wayland.desktop \
    /usr/share/wayland-sessions/gnome.desktop \
    /usr/share/wayland-sessions/gnome-wayland.desktop \
    /usr/share/xsessions/ubuntu.desktop \
    /usr/share/xsessions/ubuntu-xorg.desktop \
    /usr/share/xsessions/gnome.desktop
  do
    [ -f "$f" ] && printf '%s\n' "$f"
  done
}

session_name_has_desktop() {
  local name="$1"
  [ -n "$name" ] || return 1
  [ -f "/usr/share/wayland-sessions/${name}.desktop" ] \
    || [ -f "/usr/share/xsessions/${name}.desktop" ]
}

default_restore_session() {
  if session_name_has_desktop ubuntu; then
    printf 'ubuntu\n'
  elif session_name_has_desktop gnome; then
    printf 'gnome\n'
  elif session_name_has_desktop xfce; then
    printf 'xfce\n'
  fi
}

default_restore_session_type() {
  local name="$1"
  case "$name" in
    xfce) printf 'x11\n' ;;
    *)
      if [ -f "/usr/share/wayland-sessions/${name}.desktop" ]; then
        printf 'wayland\n'
      else
        printf 'x11\n'
      fi
      ;;
  esac
}

resolve_gdm_paths() {
  local cand id path
  if [ -z "${GDM_BIN:-}" ] || [ ! -x "${GDM_BIN}" ]; then
    if [ -x /usr/sbin/gdm3 ]; then
      GDM_BIN=/usr/sbin/gdm3
    elif [ -x /usr/sbin/gdm ]; then
      GDM_BIN=/usr/sbin/gdm
    fi
  fi
  for cand in ${GDM_SERVICE:-} gdm3.service gdm.service; do
    [ -n "$cand" ] || continue
    if systemctl cat "$cand" >/dev/null 2>&1; then
      id="$(systemctl show -p Id --value "$cand" 2>/dev/null || true)"
      if [ -n "$id" ]; then
        GDM_SERVICE="$id"
      else
        GDM_SERVICE="$cand"
      fi
      GDM_UNIT="${GDM_SERVICE%.service}"
      return 0
    fi
  done
  for cand in gdm3.service gdm.service; do
    for path in /lib/systemd/system/"$cand" /usr/lib/systemd/system/"$cand"; do
      if [ -e "$path" ]; then
        if [ -L "$path" ]; then
          id="$(basename "$(readlink -f "$path")")"
          GDM_SERVICE="$id"
        else
          GDM_SERVICE="$cand"
        fi
        GDM_UNIT="${GDM_SERVICE%.service}"
        return 0
      fi
    done
  done
}

accounts_path() {
  busctl --system call org.freedesktop.Accounts /org/freedesktop/Accounts org.freedesktop.Accounts FindUserByName s "$TARGET_USER" \
    | awk '{print $2}' | tr -d '"'
}

get_as_property() {
  local prop=$1
  local path
  path="$(accounts_path 2>/dev/null || true)"
  [ -n "$path" ] || return 0
  busctl --system get-property org.freedesktop.Accounts "$path" org.freedesktop.Accounts.User "$prop" 2>/dev/null \
    | awk '{print $2}' | tr -d '"'
}

set_user_session() {
  local name=$1
  local typ="${2:-}"
  local path
  case "$name" in
    xfce|gnome|ubuntu|ubuntu-xorg|ubuntu-wayland|gnome-wayland|gnome-xorg) ;;
    *)
      if ! session_name_has_desktop "$name"; then
        die "Session must be an installed session (xfce, gnome, ubuntu, ...) (got: $name)"
      fi
      ;;
  esac
  path="$(accounts_path)"
  [ -n "$path" ] || die "Could not find AccountsService user ${TARGET_USER}"
  [ -n "$typ" ] || typ="$(default_restore_session_type "$name")"
  info "Setting ${TARGET_USER} AccountsService session to ${name} (${typ})"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: busctl SetSession/SetXSession %s SetSessionType %s on %s\n' "$name" "$typ" "$path"
    return 0
  fi
  busctl --system call org.freedesktop.Accounts "$path" org.freedesktop.Accounts.User SetSession s "$name" >/dev/null
  busctl --system call org.freedesktop.Accounts "$path" org.freedesktop.Accounts.User SetXSession s "$name" >/dev/null
  busctl --system call org.freedesktop.Accounts "$path" org.freedesktop.Accounts.User SetSessionType s "$typ" >/dev/null
}

# Used by --revert. Never exits: a bad saved session must not leave the machine
# with no display manager (switch_dm_to_gdm already ran) and an aborted restore.
restore_accounts_session() {
  local session="${1:-}" xsession="${2:-}" typ="${3:-}" path="" fallback=""
  fallback="$(default_restore_session || true)"
  if [ -n "$session" ] && ! session_name_has_desktop "$session"; then
    warn "Saved session '${session}' has no .desktop file; using ${fallback:-xfce}"
    session="${fallback:-xfce}"
    xsession=""
    typ=""
  fi
  if [ -z "$session" ]; then
    session="${fallback:-}"
    if [ -z "$session" ]; then
      warn "No AccountsService session to restore and no default session file was found"
      return 0
    fi
    info "No saved AccountsService session; setting ${TARGET_USER} to ${session}"
  fi
  [ -n "$xsession" ] || xsession="$session"
  [ -n "$typ" ] || typ="$(default_restore_session_type "$session")"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: restore AccountsService Session=%s XSession=%s SessionType=%s for %s\n' "$session" "$xsession" "$typ" "$TARGET_USER"
    return 0
  fi
  path="$(accounts_path 2>/dev/null || true)"
  if [ -z "$path" ]; then
    warn "Could not find AccountsService user ${TARGET_USER}; leaving session unchanged"
    return 0
  fi
  info "Restoring AccountsService session for ${TARGET_USER} to ${session} (${typ})"
  busctl --system call org.freedesktop.Accounts "$path" org.freedesktop.Accounts.User SetSession s "$session" >/dev/null     || warn "Could not restore AccountsService Session"
  busctl --system call org.freedesktop.Accounts "$path" org.freedesktop.Accounts.User SetXSession s "$xsession" >/dev/null     || warn "Could not restore AccountsService XSession"
  busctl --system call org.freedesktop.Accounts "$path" org.freedesktop.Accounts.User SetSessionType s "$typ" >/dev/null     || warn "Could not restore AccountsService SessionType"
}

fetch_sources() {
  adopt_existing_root_cache
  if ! have git; then
    die "git is required to clone WelcomeXP and nody-greeter. Install it with:
  $(pkg_install_command git)then re-run this script."
  fi
  if [ "$DRY_RUN" -eq 0 ]; then
    mkdir -p "$BASE_DIR"
  fi
  # Reown leftovers from earlier sudo clones before (or instead of) a new clone.
  ensure_target_work_dirs
  if [ ! -f "${WELCOMEXP_SRC}/index.html" ]; then
    info "Cloning WelcomeXP ${WELCOMEXP_TAG}"
    if [ "$DRY_RUN" -eq 1 ]; then
      printf 'WOULD: git clone --depth 1 --branch %s %s %s (as %s)\n' "$WELCOMEXP_TAG" "$WELCOMEXP_REPO" "$WELCOMEXP_SRC" "$TARGET_USER"
    else
      rm -rf "$WELCOMEXP_SRC"
      run_as_target git clone --depth 1 --branch "$WELCOMEXP_TAG" "$WELCOMEXP_REPO" "$WELCOMEXP_SRC"
    fi
  else
    info "WelcomeXP sources already present at ${WELCOMEXP_SRC}"
  fi
  if [ ! -f "${NODY_SRC}/package.json" ]; then
    info "Cloning nody-greeter ${NODY_TAG}"
    if [ "$DRY_RUN" -eq 1 ]; then
      printf 'WOULD: git clone --depth 1 --recurse-submodules --branch %s %s %s (as %s)\n' "$NODY_TAG" "$NODY_REPO" "$NODY_SRC" "$TARGET_USER"
    else
      rm -rf "$NODY_SRC"
      run_as_target git clone --depth 1 --recurse-submodules --branch "$NODY_TAG" "$NODY_REPO" "$NODY_SRC"
    fi
  else
    info "nody-greeter sources already present at ${NODY_SRC}"
    if [ "$DRY_RUN" -eq 0 ] && [ -f "${NODY_SRC}/.gitmodules" ]; then
      run_as_target git -C "$NODY_SRC" submodule update --init --recursive || warn "Could not update nody-greeter submodules"
    fi
  fi
  ensure_target_work_dirs
}

find_tahoma_dir() {
  local home dir
  home="$(user_home)"
  # Prefer official Proton wine fonts over per-game compatdata prefixes.
  for dir in \
    "${home}/.local/share/Steam/steamapps/common"/Proton*/files/share/wine/fonts \
    "${home}/.steam/steam/steamapps/common"/Proton*/files/share/wine/fonts \
    "${home}/.steam/root/steamapps/common"/Proton*/files/share/wine/fonts \
    "${home}/.wine/drive_c/windows/Fonts" \
    "${home}/.wine/drive_c/windows/fonts"
  do
    if [ -f "${dir}/tahoma.ttf" ] && [ -f "${dir}/tahomabd.ttf" ]; then
      printf '%s\n' "$dir"
      return 0
    fi
  done
  return 1
}

find_fradmit() {
  local home f
  home="$(user_home)"
  for f in \
    "${home}/.local/share/Steam/steamapps/common"/Proton*/files/share/wine/fonts/FRADMIT.TTF \
    "${home}/.wine/drive_c/windows/Fonts/FRADMIT.TTF" \
    "${home}/.wine/drive_c/windows/Fonts/fradmit.ttf"
  do
    if [ -f "$f" ]; then
      printf '%s\n' "$f"
      return 0
    fi
  done
  return 1
}

copy_welcome_fonts() {
  local dest="${WELCOMEXP_SRC}/fonts"
  local srcdir fradmit
  if [ "$DRY_RUN" -eq 0 ]; then
    mkdir -p "$dest"
  fi
  if [ -f "${dest}/tahoma.ttf" ] && [ -f "${dest}/tahomabd.ttf" ]; then
    info "Tahoma fonts already in ${dest}"
  else
    if srcdir="$(find_tahoma_dir)"; then
      info "Copying Tahoma fonts from ${srcdir}"
      if [ "$DRY_RUN" -eq 1 ]; then
        printf 'WOULD: cp %s/tahoma.ttf %s/tahomabd.ttf -> %s\n' "$srcdir" "$srcdir" "$dest"
      else
        cp -a "${srcdir}/tahoma.ttf" "${srcdir}/tahomabd.ttf" "$dest/"
      fi
    else
      warn "Optional Tahoma fonts were not found in Proton or Wine font folders. WelcomeXP will still work, but the look will be less authentic. Place tahoma.ttf and tahomabd.ttf in ${dest} if you have a licensed copy."
    fi
  fi
  if [ -f "$dest/FRADMIT.TTF" ] || [ -f "$dest/fradmit.ttf" ]; then
    info "Optional Franklin Gothic (FRADMIT.TTF) already present"
  elif fradmit="$(find_fradmit)"; then
    info "Copying optional FRADMIT.TTF from ${fradmit}"
    if [ "$DRY_RUN" -eq 1 ]; then
      printf 'WOULD: cp %s -> %s\n' "$fradmit" "$dest/"
    else
      cp -a "$fradmit" "$dest/FRADMIT.TTF"
    fi
  else
    info "Optional Franklin Gothic FRADMIT.TTF was not found; skipping"
  fi
  ensure_target_work_dirs
}

nvm_dir() {
  printf '%s/.nvm' "$(user_home)"
}

nvm_marker_path() {
  printf '%s/.cache/xfce-xp-luna-setup/nvm-installed-by-script' "$(user_home)"
}

nvm_was_installed_by_script() {
  local marker
  marker="$(nvm_marker_path)"
  [ -f "$marker" ] || return 1
  grep -qF "NVM_DIR=$(nvm_dir)" "$marker" 2>/dev/null || grep -qF "$(nvm_dir)" "$marker"
}

write_nvm_marker() {
  local marker dir
  marker="$(nvm_marker_path)"
  dir="$(dirname "$marker")"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: write marker %s (nvm at %s, nvm v%s, Node %s)\n' "$marker" "$(nvm_dir)" "$NVM_VERSION" "$NODE_VERSION"
    return 0
  fi
  mkdir -p "$dir"
  cat > "$marker" <<EOF
# Managed by ${SCRIPT_PATH}. Remove with: sudo ${SCRIPT_PATH} --revert --purge-nvm
NVM_DIR=$(nvm_dir)
NVM_VERSION=${NVM_VERSION}
NODE_VERSION=${NODE_VERSION}
TARGET_USER=${TARGET_USER}
EOF
  if is_root && [ "$TARGET_USER" != root ]; then
    chown "$TARGET_USER:$(target_group)" "$marker" 2>/dev/null || true
    chown_target_tree "$(dirname "$marker")"
  fi
}

node_missing_error() {
  die "Node ${NODE_VERSION} is not installed for ${TARGET_USER}, and nvm was not found at $(nvm_dir)/nvm.sh.
Install nvm for ${TARGET_USER}, then:
  nvm install ${NODE_VERSION}
(leave your nvm default unchanged), and re-run this script."
}

explain_nvm_install() {
  cat <<EOF

Node ${NODE_VERSION} is required to build nody-greeter ${NODY_TAG}, and nvm was not found at $(nvm_dir)/nvm.sh.

This will:
  - Install nvm v${NVM_VERSION} into $(nvm_dir) for ${TARGET_USER}, using the official nvm-sh install script (${NVM_INSTALL_URL}, about ${NVM_INSTALL_SCRIPT_SIZE})
  - Then install Node ${NODE_VERSION} with nvm (official linux-x64 tarball, about ${NODE_TARBALL_SIZE}) and leave the nvm default alias unchanged

EOF
}

prompt_nvm_install() {
  explain_nvm_install
  if confirm "Install nvm v${NVM_VERSION} and Node ${NODE_VERSION} for ${TARGET_USER}?" y; then
    DO_STEP_NVM=1
    NVM_PROMPT_DONE=1
    return 0
  fi
  DO_STEP_NVM=0
  NVM_PROMPT_DONE=1
  return 1
}

ensure_nvm_prereq_packages() {
  local -a need=()
  have curl || need+=(curl)
  case "${DISTRO}" in
    debian)
      pkg_installed ca-certificates || need+=(ca-certificates)
      pkg_installed xz-utils || need+=(xz-utils)
      ;;
    *)
      pkg_installed ca-certificates || need+=(ca-certificates)
      pkg_installed xz || need+=(xz)
      ;;
  esac
  if [ "${#need[@]}" -eq 0 ]; then
    return 0
  fi
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: install prerequisite packages for nvm/Node: %s\n' "${need[*]}"
    printf '  '
    pkg_install_command "${need[@]}"
    return 0
  fi
  if is_root; then
    info "Installing prerequisite packages for nvm/Node: ${need[*]}"
    refuse_forced_real_install
    run_pkg_install "${need[@]}"
  else
    die "curl (and xz/ca-certificates) are needed to install nvm and Node ${NODE_VERSION}. Install them with:
  $(pkg_install_command "${need[@]}")then re-run this script."
  fi
}

install_nvm_official() {
  local home dir install_sh
  home="$(user_home)"
  dir="$(nvm_dir)"
  info "Installing nvm v${NVM_VERSION} for ${TARGET_USER} into ${dir} (official nvm-sh script, nvm default is not changed)"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: curl -fsSL %s -o <temp> and run it as %s with NVM_DIR=%s PROFILE=/dev/null\n' "$NVM_INSTALL_URL" "$TARGET_USER" "$dir"
    return 0
  fi
  ensure_nvm_prereq_packages
  have curl || die "curl is required to download nvm v${NVM_VERSION} from ${NVM_INSTALL_URL}"
  install_sh="$(mktemp)"
  if ! curl -fsSL "$NVM_INSTALL_URL" -o "$install_sh"; then
    rm -f "$install_sh"
    die "Failed to download nvm v${NVM_VERSION} from ${NVM_INSTALL_URL}"
  fi
  chmod 755 "$install_sh"
  mkdir -p "$dir"
  ensure_target_work_dirs
  # PROFILE=/dev/null skips editing bashrc; this script sources nvm.sh directly.
  if ! run_as_target env NVM_DIR="$dir" PROFILE=/dev/null NPM_CONFIG_PREFIX= npm_config_prefix= bash "$install_sh"; then
    rm -f "$install_sh"
    die "nvm v${NVM_VERSION} install script failed for ${TARGET_USER}"
  fi
  rm -f "$install_sh"
  [ -s "${dir}/nvm.sh" ] || die "nvm install finished but ${dir}/nvm.sh is missing"
  write_nvm_marker
}

install_node_with_nvm() {
  local home dir
  home="$(user_home)"
  dir="$(nvm_dir)"
  info "Installing Node ${NODE_VERSION} with nvm for ${TARGET_USER} (nvm default is left unchanged)"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: nvm install %s, then restore the previous nvm default alias\n' "$NODE_VERSION"
    return 0
  fi
  run_as_target bash -c '
    set -euo pipefail
    unset NPM_CONFIG_PREFIX npm_config_prefix 2>/dev/null || true
    export NVM_DIR="$1"
    # shellcheck disable=SC1091
    . "$1/nvm.sh"
    current="$(nvm alias default 2>/dev/null || true)"
    nvm install "$2"
    if [ -n "$current" ] && [ "$current" != "N/A" ]; then
      nvm alias default "$current" >/dev/null
    fi
  ' bash "$dir" "$NODE_VERSION"
  [ -x "$(node_prefix)/bin/node" ] || die "nvm install finished but $(node_prefix)/bin/node is missing"
}

remove_script_nvm() {
  local dir marker
  dir="$(nvm_dir)"
  marker="$(nvm_marker_path)"
  if ! nvm_was_installed_by_script; then
    info "No nvm marker at ${marker}; leaving ${dir} in place"
    return 0
  fi
  info "Removing nvm at ${dir} (installed by this script)"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: rm -rf %s %s\n' "$dir" "$marker"
    return 0
  fi
  rm -rf "$dir"
  rm -f "$marker"
}

# If an earlier root run already cloned sources under /root/.cache, reuse
# that tree so a re-run does not start a second checkout. When the target
# user is not root, move and chown the tree into that user's cache.
adopt_existing_root_cache() {
  local root_cache user_cache
  root_cache="/root/.cache/xfce-xp-luna-setup/welcomexp-login"
  [ -f "${root_cache}/nody-greeter/package.json" ] || [ -d "${root_cache}/nody-greeter/.git" ] || return 0
  user_cache="$(user_home)/.cache/xfce-xp-luna-setup/welcomexp-login"
  if [ "$root_cache" = "$user_cache" ]; then
    return 0
  fi
  if [ -f "${user_cache}/nody-greeter/package.json" ] || [ -d "${user_cache}/nody-greeter/.git" ]; then
    info "WelcomeXP sources already present at ${user_cache}; leaving ${root_cache} in place"
    return 0
  fi
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: move %s -> %s and chown to %s\n' "$root_cache" "$user_cache" "$TARGET_USER"
    BASE_DIR="$user_cache"
    WELCOMEXP_SRC="${BASE_DIR}/WelcomeXP"
    NODY_SRC="${BASE_DIR}/nody-greeter"
    BACKUP_DIR="${BASE_DIR}/backup"
    STATE_FILE="${BACKUP_DIR}/state.env"
    return 0
  fi
  if ! is_root; then
    warn "An earlier root checkout exists at ${root_cache}, but this run is not root and cannot move it. Re-run with sudo to reuse it, or leave it and clone a new copy for ${TARGET_USER}."
    return 0
  fi
  info "Moving existing WelcomeXP sources from ${root_cache} to ${user_cache}"
  mkdir -p "$(dirname "$user_cache")"
  mv "$root_cache" "$user_cache"
  chown -R "$TARGET_USER:" "$(dirname "$user_cache")"
  BASE_DIR="$user_cache"
  WELCOMEXP_SRC="${BASE_DIR}/WelcomeXP"
  NODY_SRC="${BASE_DIR}/nody-greeter"
  BACKUP_DIR="${BASE_DIR}/backup"
  STATE_FILE="${BACKUP_DIR}/state.env"
}

ensure_node18() {
  local nvmsh
  nvmsh="$(nvm_dir)/nvm.sh"
  if [ -x "$(node_prefix)/bin/node" ]; then
    info "Node ${NODE_VERSION} already available at $(node_prefix)"
    return 0
  fi
  if [ ! -s "$nvmsh" ]; then
    if [ "$DO_STEP_NVM" -eq 0 ]; then
      node_missing_error
    fi
    if [ "$NVM_PROMPT_DONE" -eq 0 ]; then
      if ! prompt_nvm_install; then
        node_missing_error
      fi
    fi
    if [ "$DO_STEP_NVM" -eq 0 ]; then
      node_missing_error
    fi
    install_nvm_official
  fi
  install_node_with_nvm
}

login_tool_package() {
  local cmd="$1"
  case "${DISTRO}" in
    debian)
      case "$cmd" in
        git) printf 'git\n' ;;
        curl) printf 'curl\n' ;;
        tar) printf 'tar\n' ;;
        xz) printf 'xz-utils\n' ;;
        python3) printf 'python3\n' ;;
        make|gcc|g++) printf 'build-essential\n' ;;
        pkg-config) printf 'pkg-config\n' ;;
        patch) printf 'patch\n' ;;
        *) return 1 ;;
      esac
      ;;
    *)
      case "$cmd" in
        git) printf 'git\n' ;;
        curl) printf 'curl\n' ;;
        tar) printf 'tar\n' ;;
        xz) printf 'xz\n' ;;
        python3) printf 'python3\n' ;;
        make) printf 'make\n' ;;
        gcc) printf 'gcc\n' ;;
        g++) printf 'gcc-c++\n' ;;
        pkg-config) printf 'pkgconf-pkg-config\n' ;;
        patch) printf 'patch\n' ;;
        *) return 1 ;;
      esac
      ;;
  esac
}

login_tool_why() {
  case "$1" in
    git) printf 'clone WelcomeXP and nody-greeter\n' ;;
    curl) printf 'download the official nvm install script\n' ;;
    tar) printf 'install the WelcomeXP theme and extract the Node tarball\n' ;;
    xz) printf 'decompress the Node tarball when nvm is used\n' ;;
    python3) printf 'edit greeter and GDM config files\n' ;;
    make|gcc|g++) printf 'compile nody-greeter native modules\n' ;;
    pkg-config) printf 'locate libraries while building nody-greeter\n' ;;
    patch) printf 'apply build patches if needed\n' ;;
    *) printf 'needed for the selected WelcomeXP steps\n' ;;
  esac
}

# Commands required by the steps already chosen (DO_STEP_* / DO_BUILD / DO_REVERT).
needed_login_commands() {
  if [ "${DO_STEP_FETCH:-0}" -eq 1 ] || [ "${DO_STEP_BUILD:-0}" -eq 1 ] || [ "${DO_STEP_ENABLE:-0}" -eq 1 ] || [ "${DO_BUILD:-0}" -eq 1 ]; then
    printf '%s\n' git
  fi
  if [ "${DO_STEP_BUILD:-0}" -eq 1 ] || [ "${DO_STEP_ENABLE:-0}" -eq 1 ] || [ "${DO_BUILD:-0}" -eq 1 ]; then
    printf '%s\n' curl tar xz python3 make gcc g++ pkg-config
  fi
  if [ "${DO_STEP_ENABLE:-0}" -eq 1 ] || [ "${DO_STEP_FONTS:-0}" -eq 1 ]; then
    printf '%s\n' python3 tar
  fi
  if [ "${DO_REVERT:-0}" -eq 1 ] || [ "${DO_FAST_STOP:-0}" -eq 1 ]; then
    printf '%s\n' python3
  fi
}

# Check command -v for every tool the chosen steps need, map missing
# commands to packages, and install them before clone/build/enable.
preflight_login_commands() {
  local -a cmds=() missing_cmds=() pkgs=() missing_pkgs=()
  local cmd pkg p
  info "Preflight: checking commands needed for the chosen steps"
  while IFS= read -r cmd; do
    [ -n "$cmd" ] || continue
    cmds+=("$cmd")
  done < <(needed_login_commands | awk 'NF && !seen[$0]++')
  if [ "${#cmds[@]}" -eq 0 ]; then
    info "No extra commands to preflight for the chosen steps"
    return 0
  fi
  for cmd in "${cmds[@]}"; do
    if have "$cmd"; then
      printf '  %-16s OK\n' "$cmd"
    else
      pkg="$(login_tool_package "$cmd" || true)"
      printf '  %-16s MISSING  why: %s' "$cmd" "$(login_tool_why "$cmd")"
      if [ -n "$pkg" ]; then
        printf '  package: %s\n' "$pkg"
      else
        printf '  (no package mapping)\n'
      fi
      missing_cmds+=("$cmd")
      [ -n "$pkg" ] && pkgs+=("$pkg")
    fi
  done
  if [ "${#missing_cmds[@]}" -eq 0 ]; then
    return 0
  fi
  while IFS= read -r p; do
    [ -n "$p" ] && missing_pkgs+=("$p")
  done < <(printf '%s\n' "${pkgs[@]}" | awk 'NF && !seen[$0]++')
  if [ "${#missing_pkgs[@]}" -eq 0 ]; then
    die "Missing commands: ${missing_cmds[*]}. Install them, then re-run."
  fi
  echo
  echo "Missing commands. Install them with this ${PKG_LABEL} command:"
  echo
  printf '  '
  pkg_install_command "${missing_pkgs[@]}"
  echo
  if [ "$DRY_RUN" -eq 1 ]; then
    info "Dry-run: would install packages for missing commands: ${missing_pkgs[*]}"
    return 0
  fi
  if ! is_root; then
    die "Missing commands: ${missing_cmds[*]}. Run the command above, then re-run this script."
  fi
  refuse_forced_real_install
  info "Installing packages for missing commands: ${missing_pkgs[*]}"
  run_pkg_install "${missing_pkgs[@]}"
  for cmd in "${missing_cmds[@]}"; do
    have "$cmd" || die "Installed packages but still missing command: ${cmd}"
  done
  info "Preflight commands are now present"
}

missing_pkgs() {
  local p
  for p in "${REQUIRED_PKGS[@]}"; do
    pkg_installed "$p" || printf '%s\n' "$p"
  done
}

preseed_current_display_manager() {
  [ "$DISTRO" = debian ] || return 0
  local current=""
  if [ -f /etc/X11/default-display-manager ]; then
    current="$(tr -d ' \t\n' < /etc/X11/default-display-manager)"
  fi
  [ -n "$current" ] || current="${GDM_BIN}"
  [ -n "$current" ] || return 0
  info "Preseeding shared/default-x-display-manager to ${current} so apt does not switch the login manager mid-install"
  echo "shared/default-x-display-manager select ${current}" | debconf-set-selections 2>/dev/null || true
}

reassert_gdm_after_packages() {
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: keep %s as the display manager after package install until LightDM is explicitly enabled\n' "${GDM_UNIT:-gdm}"
    return 0
  fi
  info "Keeping ${GDM_UNIT:-gdm} as the display manager after package install until LightDM is explicitly enabled"
  resolve_gdm_paths || true
  write_default_display_manager_if_debian "${GDM_BIN}"
  if [ -n "${GDM_SERVICE:-}" ]; then
    systemctl unmask "$GDM_SERVICE" >/dev/null 2>&1 || true
    systemctl enable --force "$GDM_SERVICE" >/dev/null 2>&1 \
      || systemctl enable --force gdm.service >/dev/null 2>&1 \
      || systemctl enable --force gdm3.service >/dev/null 2>&1 \
      || warn "Could not re-enable ${GDM_SERVICE} after package install"
  fi
  if systemctl list-unit-files lightdm.service >/dev/null 2>&1; then
    systemctl disable lightdm.service >/dev/null 2>&1 || true
  fi
}

install_packages() {
  local -a missing=()
  local p
  record_lightdm_origin
  while IFS= read -r p; do
    [ -n "$p" ] && missing+=("$p")
  done < <(missing_pkgs)
  if [ "${#missing[@]}" -eq 0 ]; then
    info "Required packages already installed"
    return 0
  fi
  echo
  echo "Missing ${PKG_LABEL} packages:"
  for p in "${missing[@]}"; do
    printf '  %s\n' "$p"
    printf '    why: needed to build and run WelcomeXP / nody-greeter / LightDM\n'
  done
  echo
  echo "Install them with this ${PKG_LABEL} command:"
  echo
  printf '  '
  pkg_install_command "${missing[@]}"
  echo
  if [ "$DRY_RUN" -eq 1 ]; then
    info "Dry-run: would run the command above"
    return 0
  fi
  refuse_forced_real_install
  info "Installing packages: ${missing[*]}"
  run_pkg_install "${missing[@]}"
  record_lightdm_origin
}

nody_is_built() {
  [ -x "${NODY_SRC}/build/unpacked/opt/nody-greeter/nody-greeter" ] \
    || [ -x "${NODY_SRC}/build/unpacked/opt/nody-greeter/electron" ]
}

build_nody() {
  preflight_login_commands
  fetch_sources
  ensure_node18
  [ -d "$NODY_SRC" ] || die "Missing ${NODY_SRC}. Clone nody-greeter first."
  if nody_is_built && [ "${FORCE_BUILD:-0}" != 1 ]; then
    info "nody-greeter is already built at ${NODY_SRC}/build/unpacked"
    return 0
  fi
  local missing
  missing="$(missing_pkgs)"
  if [ -n "$missing" ]; then
    if is_root; then
      install_packages
    else
      die "Build dependencies are not installed. Run:
  $(pkg_install_command "${REQUIRED_PKGS[@]}")then:
  ${SCRIPT_PATH} --build"
    fi
  fi
  info "Building nody-greeter 1.6.2 with Node ${NODE_VERSION} (this can take several minutes)"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: npm install && npm run rebuild && npm run build  (in %s, Node %s, as %s)\n' "$NODY_SRC" "$NODE_VERSION" "$TARGET_USER"
    return 0
  fi
  ensure_target_work_dirs
  run_as_target bash -c 'set -euo pipefail; cd "$1"; node -v; npm install; npm run rebuild; npm run build' bash "$NODY_SRC"
  nody_is_built || die "Build finished but ${NODY_SRC}/build/unpacked is missing the greeter binary"
  info "Build complete"
}

backup_file() {
  local src=$1
  local dest_dir="${BACKUP_DIR}/files"
  local dest="${dest_dir}${src}"
  [ -e "$src" ] || return 0
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: backup %s -> %s\n' "$src" "$dest"
    return 0
  fi
  mkdir -p "$(dirname "$dest")"
  if [ ! -e "$dest" ]; then
    cp -a "$src" "$dest"
  fi
}

write_state() {
  [ "$DRY_RUN" -eq 1 ] && return 0
  mkdir -p "$BACKUP_DIR"
  cat > "$STATE_FILE" <<EOF
BACKUP_TIME="$(date --iso-8601=seconds)"
GDM_ENABLED="$(systemctl is-enabled ${GDM_SERVICE} 2>/dev/null || true)"
LIGHTDM_ENABLED="$(systemctl is-enabled lightdm.service 2>/dev/null || true)"
AS_SESSION="$(get_as_property Session || true)"
AS_XSESSION="$(get_as_property XSession || true)"
AS_SESSION_TYPE="$(get_as_property SessionType || true)"
TARGET_USER="${TARGET_USER}"
EOF
}

restore_file() {
  local src=$1
  local bak="${BACKUP_DIR}/files${src}"
  if [ -e "$bak" ]; then
    run cp -a "$bak" "$src"
  fi
}

resolve_backup_dir() {
  local home cand
  home="$(user_home)"
  for cand in     "$BACKUP_DIR"     "${home}/.cache/xfce-xp-luna-setup/welcomexp-login/backup"     "${home}/welcomexp-login/backup"     /root/.cache/xfce-xp-luna-setup/welcomexp-login/backup     /root/welcomexp-login/backup
  do
    if [ -f "${cand}/state.env" ] || [ -d "${cand}/files" ]; then
      if [ "$cand" != "$BACKUP_DIR" ]; then
        info "Using backup directory ${cand} (work dir was ${BACKUP_DIR})"
      fi
      BACKUP_DIR="$cand"
      STATE_FILE="${BACKUP_DIR}/state.env"
      return 0
    fi
  done
  return 1
}

strip_allow_greeter() {
  local file="$1"
  [ -f "$file" ] || return 0
  grep -q '^X-LightDM-Allow-Greeter=' "$file" || return 0
  info "Removing X-LightDM-Allow-Greeter from ${file} (no usable backup of this file)"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: strip X-LightDM-Allow-Greeter from %s
' "$file"
    return 0
  fi
  python3 - "$file" <<'PYSTRIP'
import pathlib, re, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
text = re.sub(
    r"
?# Added by welcomexp-login/setup-xp-login.sh[^
]*
X-LightDM-Allow-Greeter=.*
?",
    "
",
    text,
)
text = re.sub(r"
?X-LightDM-Allow-Greeter=.*
?", "
", text)
path.write_text(text)
PYSTRIP
}

restore_managed_session_files() {
  local f
  # Restore every session file we may have backed up or annotated.
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    if [ -e "${BACKUP_DIR}/files${f}" ]; then
      restore_file "$f"
    else
      strip_allow_greeter "$f"
    fi
  done <<EOF
$(list_session_desktop_files)
$XFCE_DESKTOP
$GNOME_DESKTOP
EOF
}

ensure_allow_greeter() {
  local file=$1
  [ -f "$file" ] || { warn "Session file missing: $file"; return 0; }
  backup_file "$file"
  if grep -q '^X-LightDM-Allow-Greeter=' "$file"; then
    info "Already has X-LightDM-Allow-Greeter in $file"
    return 0
  fi
  info "Adding X-LightDM-Allow-Greeter=true to $file"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: append X-LightDM-Allow-Greeter=true to %s\n' "$file"
    return 0
  fi
  printf '\n# Added by welcomexp-login/setup-xp-login.sh so nody-greeter --debug can run from a session\nX-LightDM-Allow-Greeter=true\n' >> "$file"
}

set_web_greeter_theme() {
  local yml=$WEB_GREETER_YML
  [ -f "$yml" ] || die "Missing ${yml}. Did nody-greeter install correctly?"
  backup_file "$yml"
  info "Setting greeter theme to WelcomeXP in ${yml}"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: set theme: WelcomeXP in %s\n' "$yml"
    if is_virtual_machine; then
      printf 'WOULD: set screensaver_timeout: 0 in %s (VM)\n' "$yml"
    fi
    return 0
  fi
  if is_virtual_machine; then
    export XP_VM_SCREENSAVER=1
  else
    unset XP_VM_SCREENSAVER || true
  fi
  python3 - "$yml" <<'PYTHEME'
import pathlib, sys
path = pathlib.Path(sys.argv[1])
text = path.read_text()
lines = text.splitlines(True)
out, in_greeter, done = [], False, False
for line in lines:
    if line.startswith("greeter:"):
        in_greeter = True
        out.append(line)
        continue
    if in_greeter and line and not line.startswith((" ", "\t")) and not line.startswith("#"):
        in_greeter = False
    if in_greeter and line.lstrip().startswith("theme:") and not done:
        indent = line[:len(line) - len(line.lstrip())]
        out.append(f"{indent}theme: WelcomeXP\n")
        done = True
        continue
    if in_greeter and line.lstrip().startswith("screensaver_timeout:") and __import__("os").environ.get("XP_VM_SCREENSAVER") == "1":
        indent = line[:len(line) - len(line.lstrip())]
        out.append(f"{indent}screensaver_timeout: 0\n")
        continue
    out.append(line)
if not done:
    sys.exit("Could not find greeter.theme in " + str(path))
path.write_text("".join(out))
PYTHEME
}

resolve_session_wrapper() {
  local f
  if [ "${DISTRO}" = debian ]; then
    set -- /etc/lightdm/Xsession /etc/X11/Xsession
  else
    set -- /etc/X11/xinit/Xsession /etc/X11/Xsession /etc/lightdm/Xsession
  fi
  for f in "$@"; do
    if [ -f "$f" ] && [ "$f" != "$XGREETER" ]; then
      printf '%s\n' "$f"
      return 0
    fi
  done
  return 1
}

write_dropin() {
  local session_wrapper=""
  session_wrapper="$(resolve_session_wrapper || true)"
  info "Writing ${DROPIN} (overrides /usr/share/lightdm/lightdm.conf.d/60-lightdm-gtk-greeter.conf)"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: write %s with greeter-session=nody-greeter user-session=%s autologin off greeter-wrapper=%s' "$DROPIN" "$DEFAULT_SESSION" "$XGREETER"
    if [ -n "$session_wrapper" ]; then
      printf ' session-wrapper=%s' "$session_wrapper"
    fi
    printf '\n'
    return 0
  fi
  mkdir -p "$(dirname "$DROPIN")"
  cat > "$DROPIN" <<EOF
# Managed by ${SCRIPT_PATH}. Revert with: sudo ${SCRIPT_PATH} --revert
# This file must win over 60-lightdm-gtk-greeter.conf, which sets lightdm-gtk-greeter.
[Seat:*]
greeter-session=nody-greeter
user-session=${DEFAULT_SESSION}
allow-guest=false
autologin-guest=false
# Keep autologin off (empty user disables it).
autologin-user=
greeter-wrapper=${XGREETER}
EOF
  # Distro Xsession starts dbus and sets XDG dirs. Never point session-wrapper
  # at Xgreeter (that wrapper is greeter-only: software GL and --no-sandbox).
  if [ -n "$session_wrapper" ]; then
    printf 'session-wrapper=%s\n' "$session_wrapper" >> "$DROPIN"
    info "Set session-wrapper=${session_wrapper}"
  else
    warn "No distro session-wrapper found; leaving LightDM's default (do not use ${XGREETER} for the user session)"
  fi
  chmod 644 "$DROPIN"
}

xgreeter_body() {
  cat <<EOF
#!/bin/bash
# ${XGREETER_MARK}.
# Revert with: sudo ${SCRIPT_PATH} --revert
#
# nody-greeter is Electron/Chromium. On QXL/SPICE (and other 2D virtual
# GPUs) the hardware GL path often draws a black greeter. Upstream only
# adds --no-sandbox to this wrapper on Fedora, so Ubuntu also hits the
# unprivileged user-namespace sandbox restriction. This wrapper always
# uses software rendering and disables the Chromium sandbox.
# This wrapper is only for greeter-wrapper. Do not use it as
# session-wrapper: the software-GL env and --no-sandbox flags
# must not reach the user XFCE session.
if command -v xsetroot >/dev/null 2>&1; then
  xsetroot -cursor_name left_ptr || true
fi
if command -v xset >/dev/null 2>&1; then
  xset s off -dpms || true
fi
exec env \
  LIBGL_ALWAYS_SOFTWARE=1 \
  GALLIUM_DRIVER=llvmpipe \
  MESA_LOADER_DRIVER_OVERRIDE=llvmpipe \
  ELECTRON_OZONE_PLATFORM_HINT=x11 \
  GDK_BACKEND=x11 \
  "\$@" --no-sandbox --disable-gpu --disable-gpu-sandbox --disable-gpu-compositing
EOF
}

xgreeter_is_correct() {
  [ -f "$XGREETER" ] || return 1
  [ -x "$XGREETER" ] || return 1
  grep -qF "$XGREETER_MARK" "$XGREETER" || return 1
  grep -q -- '--disable-gpu' "$XGREETER" || return 1
  grep -q -- '--no-sandbox' "$XGREETER" || return 1
  grep -q 'LIBGL_ALWAYS_SOFTWARE=1' "$XGREETER" || return 1
}

write_xgreeter() {
  info "Writing ${XGREETER} (software GL, --no-sandbox, --disable-gpu)"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: write %s (LIBGL_ALWAYS_SOFTWARE=1, exec greeter --no-sandbox --disable-gpu --disable-gpu-sandbox --disable-gpu-compositing)\n' "$XGREETER"
    return 0
  fi
  mkdir -p "$(dirname "$XGREETER")"
  xgreeter_body > "$XGREETER"
  chmod 755 "$XGREETER"
}

session_xdg_hook_body() {
  cat <<EOF
# ${XSESSION_HOOK_MARK}.
# Revert with: sudo ${SCRIPT_PATH} --revert
#
# xfce4-session looks up FailsafeSessionName via xfconf. That needs a
# session D-Bus and XDG_CONFIG_DIRS that includes /etc/xdg. Also drop
# greeter-only Electron/QXL variables if they leaked from Xgreeter.
if [ -z "\${XDG_CONFIG_DIRS:-}" ]; then
  XDG_CONFIG_DIRS=/etc/xdg
else
  case ":\${XDG_CONFIG_DIRS}:" in
    *:/etc/xdg:*|*:/etc/xdg/:*) ;;
    *) XDG_CONFIG_DIRS="\${XDG_CONFIG_DIRS}:/etc/xdg" ;;
  esac
fi
export XDG_CONFIG_DIRS
unset LIBGL_ALWAYS_SOFTWARE GALLIUM_DRIVER MESA_LOADER_DRIVER_OVERRIDE ELECTRON_OZONE_PLATFORM_HINT || true
EOF
}

session_xdg_hook_path() {
  if [ "${DISTRO}" = debian ]; then
    printf '%s\n' "$XSESSION_HOOK_DEBIAN"
  else
    printf '%s\n' "$XSESSION_HOOK_FEDORA"
  fi
}

write_session_xdg_hook() {
  local dest dir
  dest="$(session_xdg_hook_path)"
  dir="$(dirname "$dest")"
  if [ ! -d "$dir" ]; then
    warn "No ${dir}; skipping XDG session hook (xfce4-session still needs XDG_CONFIG_DIRS to include /etc/xdg)"
    return 0
  fi
  info "Writing ${dest} (ensure XDG_CONFIG_DIRS includes /etc/xdg; drop greeter-only env)"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: write %s\n' "$dest"
    return 0
  fi
  session_xdg_hook_body > "$dest"
  if [ "${DISTRO}" != debian ]; then
    chmod 755 "$dest"
  else
    chmod 644 "$dest"
  fi
}

remove_session_xdg_hook() {
  local f
  for f in "$XSESSION_HOOK_DEBIAN" "$XSESSION_HOOK_FEDORA"; do
    [ -e "$f" ] || continue
    if grep -qF "$XSESSION_HOOK_MARK" "$f" 2>/dev/null; then
      info "Removing ${f}"
      if [ "$DRY_RUN" -eq 1 ]; then
        printf 'WOULD: rm -f %s\n' "$f"
      else
        rm -f "$f"
      fi
    else
      warn "${f} exists but was not written by this script; leaving it in place"
    fi
  done
}

# xfce4-session/xfconfd fail if ~/.config, ~/.cache, or ~/.local were left
# root-owned by an earlier sudo run.
fix_session_home_ownership() {
  local home
  home="$(user_home)"
  if ! is_root || [ "$TARGET_USER" = root ]; then
    return 0
  fi
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: chown -R %s:%s %s/.config %s/.cache %s/.local\n' "$TARGET_USER" "$(target_group)" "$home" "$home" "$home"
    return 0
  fi
  info "Ensuring ${TARGET_USER} owns ${home}/.config, .cache, and .local"
  mkdir -p "${home}/.config" "${home}/.cache" "${home}/.local"
  chown -hR "$TARGET_USER:$(target_group)" "${home}/.config" "${home}/.cache" "${home}/.local"
}

home_dirs_owned_by_target() {
  local home p owner
  home="$(user_home)"
  for p in "${home}/.config" "${home}/.cache" "${home}/.local"; do
    [ -e "$p" ] || continue
    owner="$(stat -c %U "$p" 2>/dev/null || true)"
    if [ -n "$owner" ] && [ "$owner" != "$TARGET_USER" ]; then
      return 1
    fi
  done
  return 0
}


session_scope_dropin_body() {
  cat <<EOF
# ${SESSION_SCOPE_MARK}.
# Revert with: sudo ${SCRIPT_PATH} --revert
#
# nody-greeter (WelcomeXP) can trap on SIGTERM when LightDM stops the
# greeter session, so systemd waits the default 45s TimeoutStopSec on
# session-cN.scope and the display stays black. This prefix drop-in
# applies to every session-*.scope and force-kills a stuck scope after 5s.
# Programs that do not exit on logout are also force-closed after 5s.
[Scope]
TimeoutStopSec=5s
EOF
}

session_scope_dropin_is_ours() {
  local f="${1:-$SESSION_SCOPE_DROPIN}"
  [ -f "$f" ] || return 1
  grep -qF "$SESSION_SCOPE_MARK" "$f"
}

session_scope_dropin_is_correct() {
  session_scope_dropin_is_ours || return 1
  grep -Eq '^TimeoutStopSec=5s[[:space:]]*$' "$SESSION_SCOPE_DROPIN"
}

# True when the file already has only [Scope] / TimeoutStopSec=5s (the unofficial
# fix) so install or --fast-stop can replace it with this script's managed copy.
session_scope_dropin_is_unofficial_equivalent() {
  [ -f "$SESSION_SCOPE_DROPIN" ] || return 1
  session_scope_dropin_is_ours && return 1
  awk '
    /^[[:space:]]*$/ { next }
    /^[[:space:]]*#/ { next }
    /^\[Scope\][[:space:]]*$/ { seen_scope=1; next }
    /^TimeoutStopSec=5s[[:space:]]*$/ { seen_timeout=1; next }
    { bad=1 }
    END { exit (seen_scope && seen_timeout && !bad) ? 0 : 1 }
  ' "$SESSION_SCOPE_DROPIN"
}

write_session_scope_dropin() {
  if [ -e "$SESSION_SCOPE_DROPIN" ] && ! session_scope_dropin_is_ours; then
    if session_scope_dropin_is_unofficial_equivalent; then
      info "Replacing the existing 5s drop-in at ${SESSION_SCOPE_DROPIN} with this script's managed copy"
    else
      warn "${SESSION_SCOPE_DROPIN} exists and was not written by this script; leaving it unchanged"
      return 0
    fi
  fi
  info "Writing ${SESSION_SCOPE_DROPIN} (TimeoutStopSec=5s for session-*.scope)"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: write %s and systemctl daemon-reload\n' "$SESSION_SCOPE_DROPIN"
    session_scope_dropin_body | sed 's/^/    /'
    return 0
  fi
  mkdir -p "$SESSION_SCOPE_DROPIN_DIR"
  session_scope_dropin_body > "$SESSION_SCOPE_DROPIN"
  chmod 644 "$SESSION_SCOPE_DROPIN"
  run systemctl daemon-reload
}

remove_session_scope_dropin() {
  if [ ! -e "$SESSION_SCOPE_DROPIN" ]; then
    info "${SESSION_SCOPE_DROPIN} is already absent"
    return 0
  fi
  if ! session_scope_dropin_is_ours; then
    warn "${SESSION_SCOPE_DROPIN} exists and was not written by this script; leaving it in place"
    return 0
  fi
  info "Removing ${SESSION_SCOPE_DROPIN}"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: rm -f %s; rmdir --ignore-fail-on-non-empty %s; systemctl daemon-reload\n' "$SESSION_SCOPE_DROPIN" "$SESSION_SCOPE_DROPIN_DIR"
    return 0
  fi
  rm -f "$SESSION_SCOPE_DROPIN"
  rmdir --ignore-fail-on-non-empty "$SESSION_SCOPE_DROPIN_DIR" 2>/dev/null || true
  run systemctl daemon-reload
}

install_theme() {
  [ -f "${WELCOMEXP_SRC}/index.html" ] || die "Missing WelcomeXP sources at ${WELCOMEXP_SRC}"
  info "Installing WelcomeXP theme to ${THEME_DEST}"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: copy %s -> %s and chmod 755\n' "$WELCOMEXP_SRC" "$THEME_DEST"
    return 0
  fi
  mkdir -p "$(dirname "$THEME_DEST")"
  rm -rf "$THEME_DEST"
  mkdir -p "$THEME_DEST"
  tar -C "$WELCOMEXP_SRC" --exclude='.git' -cf - . | tar -C "$THEME_DEST" -xf -
  chmod -R a+rX "$THEME_DEST"
}

install_nody() {
  nody_is_built || die "nody-greeter is not built. Run: ${SCRIPT_PATH} --build"
  info "Installing nody-greeter to /opt/nody-greeter and /usr"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: node make install  (in %s)\n' "$NODY_SRC"
    return 0
  fi
  (cd "$NODY_SRC" && with_node18 node make install)
  [ -x "$NODY_BIN" ] || [ -x "${NODY_BIN%/*}/electron" ] || die "Install finished but ${NODY_BIN} is missing"
  if [ ! -e "$NODY_LINK" ]; then
    ln -s "$NODY_BIN" "$NODY_LINK"
  fi
  chmod -R a+rX /opt/nody-greeter 2>/dev/null || true
}

selinux_relabel() {
  if ! command -v restorecon >/dev/null 2>&1; then
    return 0
  fi
  info "Relabeling installed files for SELinux"
  run restorecon -Rv /opt/nody-greeter /usr/bin/nody-greeter /usr/share/web-greeter /usr/share/xgreeters /etc/lightdm/web-greeter.yml /etc/lightdm/Xgreeter /etc/lightdm/lightdm.conf.d || true
}

write_default_display_manager_if_debian() {
  local bin="$1"
  [ "$DISTRO" = debian ] || return 0
  [ -n "$bin" ] || return 0
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: printf %%s\n %s > /etc/X11/default-display-manager\n' "$bin"
    return 0
  fi
  mkdir -p /etc/X11
  printf '%s\n' "$bin" > /etc/X11/default-display-manager
}

set_default_display_manager() {
  local bin="$1"
  [ "$DISTRO" = debian ] || return 0
  if [ -f /etc/X11/default-display-manager ]; then
    backup_file /etc/X11/default-display-manager
  fi
  write_default_display_manager_if_debian "$bin"
}

current_default_display_manager() {
  [ -f /etc/X11/default-display-manager ] || return 0
  tr -d ' \t\n' < /etc/X11/default-display-manager
}

# After restoring a backup, still force GDM if the file is missing or still
# points at LightDM (backup taken from a partial earlier run, or no backup).
ensure_default_display_manager_is_gdm() {
  [ "$DISTRO" = debian ] || return 0
  local cur=""
  cur="$(current_default_display_manager || true)"
  if [ -n "$cur" ] && [ "$cur" = "$GDM_BIN" ]; then
    return 0
  fi
  info "Writing ${GDM_BIN} to /etc/X11/default-display-manager (was ${cur:-empty})"
  write_default_display_manager_if_debian "$GDM_BIN"
}

restore_default_display_manager() {
  [ "$DISTRO" = debian ] || return 0
  if [ -e "${BACKUP_DIR}/files/etc/X11/default-display-manager" ]; then
    restore_file /etc/X11/default-display-manager
  fi
  ensure_default_display_manager_is_gdm
}

enable_gdm_unit() {
  local cand
  resolve_gdm_paths || true
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: systemctl unmask %s; systemctl enable --force %s; systemctl set-default graphical.target\n' "${GDM_SERVICE}" "${GDM_SERVICE}"
    return 0
  fi
  systemctl unmask gdm.service >/dev/null 2>&1 || true
  systemctl unmask gdm3.service >/dev/null 2>&1 || true
  [ -n "${GDM_SERVICE:-}" ] && systemctl unmask "$GDM_SERVICE" >/dev/null 2>&1 || true
  for cand in ${GDM_SERVICE:-} gdm.service gdm3.service; do
    [ -n "$cand" ] || continue
    if systemctl enable --force "$cand"; then
      GDM_SERVICE="$cand"
      GDM_UNIT="${GDM_SERVICE%.service}"
      run systemctl set-default graphical.target
      return 0
    fi
  done
  return 1
}

disable_lightdm_unit() {
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: systemctl disable lightdm.service (if the unit exists)\n'
    return 0
  fi
  if systemctl list-unit-files lightdm.service >/dev/null 2>&1 \
    || [ -e /lib/systemd/system/lightdm.service ] \
    || [ -e /usr/lib/systemd/system/lightdm.service ]; then
    run systemctl disable lightdm.service || warn "Could not disable lightdm.service"
  else
    info "lightdm.service is not installed; nothing to disable"
  fi
}

switch_dm_to_lightdm() {
  info "Enabling LightDM first, then disabling ${GDM_UNIT} for the next boot (current session stays on the running display manager)"
  set_default_display_manager "$LIGHTDM_BIN"
  run systemctl enable --force lightdm.service
  run systemctl disable "$GDM_SERVICE" || warn "Could not disable ${GDM_SERVICE}"
}

is_virtual_machine() {
  if have systemd-detect-virt && systemd-detect-virt -q >/dev/null 2>&1; then
    return 0
  fi
  if [ -r /sys/class/dmi/id/product_name ]; then
    case "$(tr '[:upper:]' '[:lower:]' < /sys/class/dmi/id/product_name)" in
      *kvm*|*qemu*|*virtualbox*|*vmware*|*virtual*|*bochs*|*xen*) return 0 ;;
    esac
  fi
  grep -qiE 'hypervisor' /proc/cpuinfo 2>/dev/null
}

gdm_custom_conf() {
  if [ -f /etc/gdm3/custom.conf ]; then
    printf '%s\n' /etc/gdm3/custom.conf
  elif [ -f /etc/gdm/custom.conf ]; then
    printf '%s\n' /etc/gdm/custom.conf
  elif [ "${DISTRO:-}" = debian ]; then
    printf '%s\n' /etc/gdm3/custom.conf
  else
    printf '%s\n' /etc/gdm/custom.conf
  fi
}

# QXL (and similar) VMs often get a black GDM greeter when Wayland is on.
# Force Xorg only on detected VMs; leave bare-metal Wayland alone.
disable_gdm_wayland_if_vm() {
  local conf
  is_virtual_machine || return 0
  conf="$(gdm_custom_conf)"
  info "VM detected; setting WaylandEnable=false in ${conf} so the GDM greeter uses Xorg"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'WOULD: backup %s and set WaylandEnable=false under [daemon]\n' "$conf"
    return 0
  fi
  if [ -f "$conf" ]; then
    backup_file "$conf"
  else
    mkdir -p "$(dirname "$conf")"
    printf '%s\n' '[daemon]' 'WaylandEnable=false' > "$conf"
    return 0
  fi
  python3 - "$conf" <<'PYCONF'
from pathlib import Path
import re, sys
path = Path(sys.argv[1])
text = path.read_text() if path.exists() else "[daemon]\n"
lines = text.splitlines()
out, done = [], False
for line in lines:
    if re.match(r"\[daemon\]\s*$", line, re.I):
        out.append(line)
        if not done:
            out.append("WaylandEnable=false")
            done = True
        continue
    if re.match(r"#?WaylandEnable\s*=", line, re.I):
        continue
    out.append(line)
if not done:
    if out and out[-1] != "":
        out.append("")
    out.extend(["[daemon]", "WaylandEnable=false"])
path.write_text("\n".join(out) + "\n")
PYCONF
}

switch_dm_to_gdm() {
  info "Enabling ${GDM_UNIT} first, then disabling LightDM, so a display manager stays selected for the next boot"
  resolve_gdm_paths || true
  if ! enable_gdm_unit; then
    die "Could not enable GDM (${GDM_SERVICE:-unknown}). LightDM was left as-is so a login manager remains available."
  fi
  disable_lightdm_unit
  restore_default_display_manager
  disable_gdm_wayland_if_vm
  if [ "$DRY_RUN" -eq 0 ]; then
    info "display-manager.service -> $(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null || printf missing)"
    if [ -f /etc/X11/default-display-manager ]; then
      info "/etc/X11/default-display-manager: $(current_default_display_manager)"
    fi
  fi
}

do_install() {
  require_root install
  record_lightdm_origin
  # Install git/curl/tar/build tools (and the full package list when chosen)
  # BEFORE cloning sources. An earlier order called git clone first and
  # failed on a fresh Ubuntu with "git: command not found".
  preflight_login_commands
  [ "$DO_STEP_PACKAGES" -eq 1 ] && install_packages
  [ "$DO_STEP_FETCH" -eq 1 ] && fetch_sources
  [ "$DO_STEP_FONTS" -eq 1 ] && copy_welcome_fonts
  if [ "$DO_STEP_ENABLE" -eq 0 ] && [ "$DO_STEP_BUILD" -eq 0 ] && [ "$DO_STEP_PACKAGES" -eq 0 ] && [ "$DO_STEP_FETCH" -eq 0 ] && [ "$DO_STEP_FONTS" -eq 0 ] && [ "$DO_STEP_FAST_STOP" -eq 0 ]; then
    info "No install steps selected"
    return 0
  fi
  if [ "$DO_STEP_ENABLE" -eq 1 ] || [ "$DO_STEP_BUILD" -eq 1 ] || [ "$DO_STEP_FONTS" -eq 1 ]; then
    [ -f "${WELCOMEXP_SRC}/index.html" ] || die "WelcomeXP is not at ${WELCOMEXP_SRC}"
    [ -d "$NODY_SRC" ] || die "nody-greeter is not at ${NODY_SRC}"
  fi
  if [ "$DO_STEP_ENABLE" -eq 1 ]; then
    [ -f "$XFCE_DESKTOP" ] || die "Missing ${XFCE_DESKTOP}"
    [ -f "$GNOME_DESKTOP" ] || die "Missing ${GNOME_DESKTOP}. GNOME must stay reachable."
    write_state
    backup_file /etc/lightdm/lightdm.conf
    backup_file "$WEB_GREETER_YML"
    backup_file "$XGREETER"
    backup_file /etc/X11/default-display-manager
    backup_file "$XFCE_DESKTOP"
    backup_file "$GNOME_DESKTOP"
    local sess
    while IFS= read -r sess; do
      [ -n "$sess" ] && backup_file "$sess"
    done <<EOF
$(list_session_desktop_files)
EOF
    backup_file "$DROPIN"
  fi
  if [ "$DO_STEP_BUILD" -eq 1 ] || [ "$DO_STEP_ENABLE" -eq 1 ]; then
    build_nody
  fi
  if [ "$DO_STEP_ENABLE" -eq 1 ]; then
    install_nody
    install_theme
    set_web_greeter_theme
    write_xgreeter
    write_dropin
    write_session_xdg_hook
    fix_session_home_ownership
    ensure_allow_greeter "$XFCE_DESKTOP"
    ensure_allow_greeter "$GNOME_DESKTOP"
    set_user_session "$DEFAULT_SESSION"
    selinux_relabel
    switch_dm_to_lightdm
  else
    info "Skipped enabling LightDM (you declined that step)."
  fi
  if [ "$DO_STEP_FAST_STOP" -eq 1 ]; then
    write_session_scope_dropin
  fi
  if [ "$DO_STEP_ENABLE" -eq 0 ]; then
    return 0
  fi
  cat <<EOF

Install finished. The running login manager was NOT restarted.

Next steps:
  1. Optional but recommended: log out and back in through GDM (it is still running).
     Then preview the theme without leaving GDM:
       nody-greeter --debug
     Close the window if the Windows XP login screen looks right.
  2. Reboot to start LightDM with WelcomeXP.
  3. If the login screen fails after reboot, use Ctrl+Alt+F3, log in, and run:
       sudo ${SCRIPT_PATH} --revert
       sudo reboot

EOF
  print_tty_recovery
  cat <<EOF
WelcomeXP cannot pick a desktop on the login screen.
Your default session is XFCE (user-session=xfce, AccountsService Session=xfce).
GNOME is still installed (${GNOME_DESKTOP}). To use it once:
  sudo ${SCRIPT_PATH} --session gnome
then reboot or log in. Switch back with:
  sudo ${SCRIPT_PATH} --session xfce
After you log into a session, LightDM/AccountsService remembers that last session.

This script only installs the WelcomeXP *login* screen. It does not install the
Luna GTK theme, XP icons, wallpaper, bottom taskbar, or Plank dock.
EOF
  local theme_dir=""
  theme_dir="$(user_home)/.themes/Windows XP Luna"
  if [ -d "${theme_dir}" ] || [ -d "/usr/share/themes/Windows XP Luna" ]; then
    info "The Luna desktop theme is already present. If XFCE still looks unthemed, log out and back in (or re-run: sudo $(dirname "$SCRIPT_PATH")/install.sh --yes)."
  else
    warn "The desktop is still the default XFCE look until you install the theme pack.
  From this folder run:
    sudo $(dirname "$SCRIPT_PATH")/install.sh --yes
  then log out of XFCE and log back in (or reboot) so the one-shot autostart can apply the theme."
  fi
}

do_revert() {
  require_root --revert
  preflight_login_commands
  resolve_gdm_paths || true
  if resolve_backup_dir; then
    info "Backup directory: ${BACKUP_DIR}"
  else
    warn "No backup directory at ${BACKUP_DIR}; will still switch back to GDM and strip leftover LightDM session keys"
  fi
  # Enable GDM before touching AccountsService or session files, and never abort
  # later because of a saved session name such as "ubuntu".
  switch_dm_to_gdm
  restore_file /etc/lightdm/lightdm.conf
  if [ -f "${BACKUP_DIR}/files${WEB_GREETER_YML}" ]; then
    restore_file "$WEB_GREETER_YML"
  fi
  if [ -f "${BACKUP_DIR}/files${XGREETER}" ]; then
    restore_file "$XGREETER"
  fi
  restore_managed_session_files
  if [ -e "$DROPIN" ]; then
    info "Removing ${DROPIN}"
    run rm -f "$DROPIN"
  fi
  remove_session_xdg_hook
  remove_session_scope_dropin
  if [ -f "$STATE_FILE" ]; then
    # shellcheck disable=SC1090
    . "$STATE_FILE"
    restore_accounts_session "${AS_SESSION:-}" "${AS_XSESSION:-}" "${AS_SESSION_TYPE:-}"
  else
    restore_accounts_session "" "" ""
  fi
  if [ "$PURGE_NVM" -eq 1 ]; then
    remove_script_nvm
  fi
  if [ "$PURGE" -eq 1 ]; then
    info "Purging nody-greeter and the WelcomeXP theme"
    if [ "$DRY_RUN" -eq 1 ]; then
      printf 'WOULD: node make uninstall; rm -rf %s /opt/nody-greeter %s\n' "$THEME_DEST" "$NODY_LINK"
    else
      if [ -f "${NODY_SRC}/make.js" ]; then
        (cd "$NODY_SRC" && with_node18 node make uninstall) || warn "nody-greeter uninstall reported an error"
      fi
      rm -rf "$THEME_DEST"
      rm -rf /opt/nody-greeter
      rm -f "$NODY_LINK"
    fi
    maybe_remove_script_lightdm
  else
    info "Leaving nody-greeter and ${THEME_DEST} in place (use --purge to remove them)"
  fi
  cat <<EOF

Revert queued. The running display manager was NOT restarted.
Reboot to return to GDM:
  sudo reboot
EOF
  print_tty_recovery
}

theme_is_welcomexp() {
  python3 - "$WEB_GREETER_YML" <<'PYCHECK'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text().splitlines()
in_g = False
for line in text:
    if line.startswith("greeter:"):
        in_g = True
        continue
    if in_g and line and not line.startswith((" ", "\t")) and not line.startswith("#"):
        in_g = False
    if in_g and line.lstrip().startswith("theme:"):
        sys.exit(0 if "WelcomeXP" in line else 1)
sys.exit(1)
PYCHECK
}

do_verify() {
  info "Verify only — this does not switch the display manager"
  [ -f "${WELCOMEXP_SRC}/index.html" ] && pass "WelcomeXP sources at ${WELCOMEXP_SRC}" || fail "WelcomeXP sources missing"
  if [ -f "${WELCOMEXP_SRC}/fonts/tahoma.ttf" ]; then
    pass "Tahoma fonts present in the theme"
  else
    warn "Optional Tahoma fonts are missing (look will be less authentic)"
  fi
  if [ -f "${NODY_SRC}/package.json" ] && grep -q '"version": "1.6.2"' "${NODY_SRC}/package.json"; then
    pass "nody-greeter 1.6.2 sources at ${NODY_SRC}"
  else
    fail "nody-greeter 1.6.2 sources missing"
  fi
  if [ -x "$(node_prefix)/bin/node" ]; then
    pass "Node ${NODE_VERSION} available at $(node_prefix)"
  else
    fail "Node ${NODE_VERSION} missing for ${TARGET_USER} (install or --build will offer to install nvm v${NVM_VERSION} and Node ${NODE_VERSION})"
  fi
  local missing sw hook
  missing="$(missing_pkgs | tr '\n' ' ')"
  if [ -z "${missing// /}" ]; then
    pass "Build/runtime packages installed"
  else
    fail "Missing packages: $missing"
  fi
  if nody_is_built; then
    pass "nody-greeter build exists (${NODY_SRC}/build/unpacked)"
  else
    fail "nody-greeter is not built yet (run this script with --build after installing packages)"
  fi
  if [ -x "$NODY_BIN" ] || [ -x "$NODY_LINK" ]; then
    pass "nody-greeter binary installed (${NODY_BIN})"
  else
    fail "nody-greeter is not installed in /opt yet (expected until you run sudo install)"
  fi
  if [ -f /usr/share/xgreeters/nody-greeter.desktop ]; then
    pass "Greeter desktop file in /usr/share/xgreeters"
  else
    fail "Missing /usr/share/xgreeters/nody-greeter.desktop (until install)"
  fi
  if [ -f "${THEME_DEST}/index.html" ]; then
    pass "WelcomeXP theme installed at ${THEME_DEST}"
  else
    fail "Theme not installed at ${THEME_DEST} (until install)"
  fi
  if [ -f "$DROPIN" ]; then
    grep -q 'greeter-session=nody-greeter' "$DROPIN" && pass "${DROPIN} sets greeter-session=nody-greeter" || fail "${DROPIN} exists but greeter-session is wrong"
    grep -q "user-session=${DEFAULT_SESSION}" "$DROPIN" && pass "${DROPIN} sets user-session=${DEFAULT_SESSION}" || fail "${DROPIN} is missing user-session=${DEFAULT_SESSION}"
    if grep -Eq '^autologin-user=$|^autologin-user=\s*$' "$DROPIN"; then
      pass "${DROPIN} keeps autologin off"
    else
      fail "${DROPIN} does not clearly disable autologin"
    fi
  else
    fail "${DROPIN} not present (until install)"
  fi
  if session_scope_dropin_is_correct; then
    pass "${SESSION_SCOPE_DROPIN} sets TimeoutStopSec=5s"
  elif [ ! -f "$SESSION_SCOPE_DROPIN" ]; then
    fail "${SESSION_SCOPE_DROPIN} missing (until install or --fast-stop)"
  elif session_scope_dropin_is_unofficial_equivalent || grep -Eq '^TimeoutStopSec=5s[[:space:]]*$' "$SESSION_SCOPE_DROPIN"; then
    fail "${SESSION_SCOPE_DROPIN} has TimeoutStopSec=5s but was not written by this script (run sudo ${SCRIPT_PATH} --fast-stop to adopt it)"
  else
    fail "${SESSION_SCOPE_DROPIN} exists but is missing TimeoutStopSec=5s or has unexpected content"
  fi
  if [ -f "$WEB_GREETER_YML" ]; then
    if theme_is_welcomexp; then
      pass "${WEB_GREETER_YML} theme is WelcomeXP"
    else
      fail "${WEB_GREETER_YML} theme is not WelcomeXP"
    fi
  else
    fail "${WEB_GREETER_YML} not present (until install)"
  fi
  if xgreeter_is_correct; then
    pass "${XGREETER} uses software GL, --no-sandbox, and --disable-gpu"
  elif [ ! -f "$XGREETER" ]; then
    fail "${XGREETER} not present (until install)"
  else
    fail "${XGREETER} is missing software-GL / --no-sandbox / --disable-gpu (re-run sudo ${SCRIPT_PATH} install)"
  fi
  if [ -f "$DROPIN" ]; then
    if grep -Eq '^session-wrapper=' "$DROPIN"; then
      sw="$(awk -F= '/^session-wrapper=/{print $2; exit}' "$DROPIN")"
      if [ "$sw" = "$XGREETER" ]; then
        fail "${DROPIN} session-wrapper points at the greeter wrapper ${XGREETER}"
      elif [ -n "$sw" ] && [ -f "$sw" ]; then
        pass "${DROPIN} session-wrapper is ${sw}"
      else
        fail "${DROPIN} session-wrapper is '${sw:-empty}' (expected the distro Xsession)"
      fi
    else
      warn "${DROPIN} does not set session-wrapper (LightDM default must be the distro Xsession, not ${XGREETER})"
    fi
    if grep -q "^greeter-wrapper=${XGREETER}" "$DROPIN"; then
      pass "${DROPIN} greeter-wrapper is ${XGREETER} only"
    else
      fail "${DROPIN} greeter-wrapper is not ${XGREETER}"
    fi
  fi
  hook="$(session_xdg_hook_path)"
  if [ -f "$hook" ] && grep -qF "$XSESSION_HOOK_MARK" "$hook" && grep -q '/etc/xdg' "$hook"; then
    pass "${hook} keeps XDG_CONFIG_DIRS including /etc/xdg"
  elif [ -f "$hook" ]; then
    fail "${hook} exists but does not ensure /etc/xdg in XDG_CONFIG_DIRS"
  else
    fail "${hook} not present (until install; needed so xfce4-session can read FailsafeSessionName)"
  fi
  if [ -f "$SYS_XFCE_SESSION_XML" ] && grep -q 'FailsafeSessionName' "$SYS_XFCE_SESSION_XML"; then
    pass "System xfce4-session.xml provides FailsafeSessionName"
  elif [ -f "$SYS_XFCE_SESSION_XML" ]; then
    fail "${SYS_XFCE_SESSION_XML} has no FailsafeSessionName"
  else
    fail "Missing ${SYS_XFCE_SESSION_XML} (install xfce4-session)"
  fi
  if home_dirs_owned_by_target; then
    pass "${TARGET_USER} owns ~/.config, ~/.cache, and ~/.local"
  else
    fail "A root-owned ~/.config, ~/.cache, or ~/.local will stop xfconfd / xfce4-session (re-run this script as root to chown them)"
  fi
  if [ -f "${THEME_DEST}/index.html" ]; then
    case "$THEME_DEST" in
      /home/*)
        fail "WelcomeXP theme is under /home (${THEME_DEST}); the lightdm user cannot read it"
        ;;
      *)
        if [ -n "$(find "$THEME_DEST" ! -perm -o=r -print -quit 2>/dev/null)" ]; then
          fail "${THEME_DEST} is not world-readable; the lightdm user may see a black greeter"
        else
          pass "WelcomeXP theme at ${THEME_DEST} is world-readable and not under /home"
        fi
        ;;
    esac
  fi
  [ -f "$XFCE_DESKTOP" ] && pass "XFCE session file: ${XFCE_DESKTOP}" || fail "Missing XFCE session file"
  [ -f "$GNOME_DESKTOP" ] && pass "GNOME session file: ${GNOME_DESKTOP}" || fail "Missing GNOME session file"
  if [ -f "$XFCE_DESKTOP" ] && grep -q '^X-LightDM-Allow-Greeter=true' "$XFCE_DESKTOP"; then
    pass "xfce.desktop allows nody-greeter --debug"
  else
    fail "xfce.desktop does not yet have X-LightDM-Allow-Greeter=true (until install; needs a new login to take effect)"
  fi
  local as_session
  as_session="$(get_as_property Session || true)"
  if [ "$as_session" = xfce ]; then
    pass "AccountsService Session is xfce"
  else
    fail "AccountsService Session is '${as_session:-unknown}' (install sets xfce)"
  fi
  local gdm_en ldm_en gdm_act
  gdm_en="$(systemctl is-enabled ${GDM_SERVICE} 2>/dev/null || true)"
  ldm_en="$(systemctl is-enabled lightdm.service 2>/dev/null || true)"
  gdm_act="$(systemctl is-active ${GDM_SERVICE} 2>/dev/null || true)"
  info "Display manager: ${GDM_UNIT} enabled=${gdm_en} active=${gdm_act}; lightdm enabled=${ldm_en}"
  if [ "$ldm_en" = enabled ] && [ "$gdm_en" != enabled ]; then
    pass "LightDM is enabled for the next boot; GDM is not"
  else
    fail "LightDM is not the enabled display manager yet (current: ${GDM_UNIT}=${gdm_en}, lightdm=${ldm_en})"
  fi
  if command -v lightdm >/dev/null 2>&1; then
    info "lightdm --show-config (effective settings):"
    lightdm --show-config 2>/dev/null | sed 's/^/    /' || true
  fi
  echo
  if [ "$FAILS" -eq 0 ]; then
    info "All checks passed"
    return 0
  fi
  info "${FAILS} check(s) failed. That is expected before you run sudo ${SCRIPT_NAME} install."
  return 1
}

prompt_install() {
  local plan=()
  require_prompts_ok
  printf '%s\n' '' "WelcomeXP login install — press Enter for the default."
  xp_login_warning
  DO_STEP_PACKAGES=0
  DO_STEP_FETCH=0
  DO_STEP_FONTS=0
  DO_STEP_BUILD=0
  DO_STEP_ENABLE=0
  DO_STEP_FAST_STOP=0
  DO_STEP_NVM=0
  if confirm "Install LightDM and nody-greeter build packages with ${PKG_MGR} (sudo)?" y; then
    DO_STEP_PACKAGES=1
    plan+=("Install LightDM and nody-greeter build packages with ${PKG_MGR} (sudo)")
  fi
  if confirm "Fetch WelcomeXP v0.4.2 and nody-greeter 1.6.2 sources if they are not already present?" y; then
    DO_STEP_FETCH=1
    plan+=("Fetch WelcomeXP v0.4.2 and nody-greeter 1.6.2 if needed")
  fi
  if confirm "Copy optional Tahoma fonts from a local Proton or Wine fonts folder if found?" y; then
    DO_STEP_FONTS=1
    plan+=("Copy optional Tahoma fonts from local Proton/Wine if found")
  fi
  if confirm "Build nody-greeter 1.6.2 with Node 18 if it is not already built?" y; then
    DO_STEP_BUILD=1
    plan+=("Build nody-greeter 1.6.2 with Node 18 if needed")
  fi
  if confirm "Install the greeter and WelcomeXP theme, and enable LightDM for the next boot? This replaces GDM for XFCE and GNOME until you revert." n; then
    DO_STEP_ENABLE=1
    plan+=("Install the greeter and WelcomeXP theme, and enable LightDM (replaces GDM on next boot)")
  fi
  if { [ "$DO_STEP_BUILD" -eq 1 ] || [ "$DO_STEP_ENABLE" -eq 1 ]; } && [ ! -x "$(node_prefix)/bin/node" ] && [ "$NVM_PROMPT_DONE" -eq 0 ]; then
    if prompt_nvm_install; then
      plan+=("Install nvm v${NVM_VERSION} into $(nvm_dir) and Node ${NODE_VERSION} for ${TARGET_USER} (~${NODE_TARBALL_SIZE})")
    fi
  fi
  printf '%s\n' "The WelcomeXP greeter can hang for about 45 seconds after you type your password (a black screen) because systemd waits that long before force-killing a stuck login session. A 5-second stop timeout fixes that. It applies to every login session, so programs that will not close on logout are also force-closed after 5 seconds."
  if confirm "Write a systemd drop-in so stuck login sessions are force-closed after 5 seconds instead of 45?" y; then
    DO_STEP_FAST_STOP=1
    plan+=("Write ${SESSION_SCOPE_DROPIN} (TimeoutStopSec=5s) and reload systemd")
  fi
  printf '%s\n' '' 'Summary of chosen steps:'
  if [ "${#plan[@]}" -eq 0 ]; then
    print_plan_lines
    info "No steps selected. Nothing to do."
    exit 0
  fi
  print_plan_lines "${plan[@]}"
  confirm_proceed || exit 0
}

prompt_revert() {
  local plan=()
  require_prompts_ok
  printf '%s\n' '' "This restores GDM for the next boot and does not restart the running display manager."
  if ! confirm "Revert the XP Welcome login screen to GDM?" n; then
    info "Cancelled. Nothing was changed."
    exit 0
  fi
  plan+=("Enable GDM first, then disable LightDM, restore backed-up login configs (including ubuntu/gnome/xfce session files and AccountsService), and remove this script's 5s session stop-timeout drop-in if present")
  if [ "$PURGE" -eq 1 ]; then
    if confirm "Also remove the installed nody-greeter binary and WelcomeXP theme?" n; then
      plan+=("Purge nody-greeter and the WelcomeXP theme")
      case "$(lightdm_record_status)" in
        script)
          plan+=("Remove LightDM (recorded as installed by this script) after GDM is enabled; GDM is never removed")
          ;;
        preexisting)
          printf '%s\n' "LightDM will be left installed (it was already present when the XP login was installed)."
          ;;
        *)
          if [ "$PURGE_LIGHTDM" -eq 1 ]; then
            plan+=("Remove LightDM (no install-time record; it was added for the XP login) after GDM is enabled; GDM is never removed")
          elif [ "$ASSUME_YES" -eq 1 ]; then
            printf '%s\n' "LightDM will be left installed (no install-time record; pass --purge-lightdm to remove it). GDM is never removed."
          elif confirm "Also remove LightDM? There is no install-time record; it was added for the XP Welcome login, but it may have already been present. GDM is never removed." n; then
            PURGE_LIGHTDM=1
            plan+=("Remove LightDM (no install-time record; it was added for the XP login) after GDM is enabled; GDM is never removed")
          fi
          ;;
      esac
    else
      PURGE=0
    fi
  fi
  if nvm_was_installed_by_script; then
    # --yes must not silently remove nvm unless --purge-nvm was passed
    # (including when --purge is also set for nody-greeter / WelcomeXP).
    if [ "$ASSUME_YES" -eq 1 ] && [ "$PURGE_NVM" -eq 0 ]; then
      info "Leaving nvm at $(nvm_dir) in place (pass --purge-nvm to remove the copy this script installed)"
    elif confirm "Also remove nvm at $(nvm_dir)? This script installed it for ${TARGET_USER}." n; then
      PURGE_NVM=1
      plan+=("Remove nvm at $(nvm_dir) (installed by this script)")
    else
      PURGE_NVM=0
    fi
  fi
  printf '%s\n' '' 'Summary of chosen steps:'
  print_plan_lines "${plan[@]}"
  confirm_proceed || exit 0
}

prompt_fast_stop() {
  local plan=()
  require_prompts_ok
  printf '%s\n' '' "The WelcomeXP greeter can hang for about 45 seconds after you type your password (a black screen) because systemd waits that long before force-killing a stuck login session."
  printf '%s\n' "This writes ${SESSION_SCOPE_DROPIN} with TimeoutStopSec=5s and reloads systemd. It does not switch the display manager and does not need a reboot."
  printf '%s\n' "It applies to every login session, so programs that will not close on logout are also force-closed after 5 seconds."
  if ! confirm "Write the 5-second login-session stop-timeout drop-in and reload systemd?" y; then
    info "Cancelled. Nothing was changed."
    exit 0
  fi
  plan+=("Write ${SESSION_SCOPE_DROPIN} (TimeoutStopSec=5s) and systemctl daemon-reload")
  printf '%s\n' '' 'Summary of chosen steps:'
  print_plan_lines "${plan[@]}"
  confirm_proceed || exit 0
}

do_fast_stop() {
  require_root --fast-stop
  write_session_scope_dropin
  if [ "$DRY_RUN" -eq 1 ]; then
    info "Dry run complete. The drop-in was not written."
    return 0
  fi
  cat <<EOF

5-second login-session stop timeout applied.
The running display manager was not restarted, and no reboot is required.
The next login will use the shorter timeout if the WelcomeXP greeter hangs.
Revert with: sudo ${SCRIPT_PATH} --revert
Or remove only this file (if it still has this script's header) and run:
  sudo rm -f ${SESSION_SCOPE_DROPIN} && sudo systemctl daemon-reload
EOF
}

menu() {
  if [ ! -t 0 ]; then
    usage
    exit 2
  fi
  cat <<EOF
WelcomeXP login setup ${VERSION}

  1) Install (needs sudo; does not reboot or restart GDM)
  2) Verify
  3) Revert to GDM (needs sudo)
  4) Build nody-greeter only
  5) Apply the 5-second login stop-timeout fix (needs sudo)
  6) Quit
EOF
  local choice
  read -r -p "Choose: " choice
  case "$choice" in
    1) DO_INSTALL=1 ;;
    2) DO_VERIFY=1 ;;
    3) DO_REVERT=1 ;;
    4) DO_BUILD=1 ;;
    5) DO_FAST_STOP=1 ;;
    6|q|Q) exit 0 ;;
    *) die "Invalid choice" ;;
  esac
}

parse_args() {
  if [ $# -eq 0 ]; then
    menu
    return
  fi
  while [ $# -gt 0 ]; do
    case "$1" in
      -h|--help) usage; exit 0 ;;
      install|--install) DO_INSTALL=1 ;;
      --revert|revert) DO_REVERT=1 ;;
      --verify|verify) DO_VERIFY=1 ;;
      --dry-run) DRY_RUN=1 ;;
      -y|--yes) ASSUME_YES=1 ;;
      --build|build) DO_BUILD=1 ;;
      --purge) PURGE=1 ;;
      --purge-lightdm) PURGE_LIGHTDM=1 ;;
      --purge-nvm) PURGE_NVM=1 ;;
      --fast-stop) DO_FAST_STOP=1 ;;
      --session)
        DO_SESSION=1
        shift
        [ $# -gt 0 ] || die "--session needs xfce, gnome, or ubuntu"
        SESSION_NAME=$1
        ;;
      *) die "Unknown argument: $1" ;;
    esac
    shift
  done
}

init_distro
parse_args "$@"

if [ "$DO_FAST_STOP" -eq 1 ] && [ "$DO_REVERT" -eq 1 ]; then
  die "--fast-stop cannot be combined with --revert"
fi
if [ "$PURGE" -eq 1 ] && [ "$DO_REVERT" -eq 0 ]; then
  die "--purge can only be used with --revert"
fi
if [ "$PURGE_LIGHTDM" -eq 1 ] && [ "$DO_REVERT" -eq 0 ]; then
  die "--purge-lightdm can only be used with --revert"
fi
if [ "$PURGE_LIGHTDM" -eq 1 ] && [ "$PURGE" -eq 0 ]; then
  # Removing LightDM only makes sense together with the XP login software purge,
  # after GDM has been enabled and LightDM has been disabled.
  PURGE=1
fi

if [ "$DRY_RUN" -eq 1 ] && [ "$DO_INSTALL" -eq 0 ] && [ "$DO_REVERT" -eq 0 ] && [ "$DO_VERIFY" -eq 0 ] && [ "$DO_BUILD" -eq 0 ] && [ "$DO_SESSION" -eq 0 ] && [ "$DO_FAST_STOP" -eq 0 ]; then
  DO_INSTALL=1
fi

if [ "$DRY_RUN" -eq 1 ]; then
  info "Dry run — no files, packages, or display managers will be changed"
fi

if [ "$DO_INSTALL" -eq 1 ]; then
  prompt_install
fi
if [ "$DO_REVERT" -eq 1 ]; then
  prompt_revert
fi
if [ "$DO_FAST_STOP" -eq 1 ] && [ "$DO_INSTALL" -eq 0 ]; then
  prompt_fast_stop
fi
if [ "$DO_BUILD" -eq 1 ] && [ "$DO_INSTALL" -eq 0 ]; then
  require_prompts_ok
  if ! confirm "Build nody-greeter only (does not change the display manager)?" y; then
    info "Cancelled. Nothing was changed."
    exit 0
  fi
  printf '%s
' '' 'Summary of chosen steps:'
  print_plan_lines "Build nody-greeter 1.6.2 with Node 18 if needed"
  confirm_proceed || exit 0
fi

if [ "$DRY_RUN" -eq 1 ] && [ "$DO_INSTALL" -eq 1 ] && ! is_root; then
  info "Non-root dry run of the install plan"
  info "Work directory: ${BASE_DIR}"
  preflight_login_commands
  missing="$(missing_pkgs | tr '\n' ' ')"
  if [ -n "${missing// /}" ]; then
    info "Would install packages: $missing"
  else
    info "Packages already present"
  fi
  [ "$DO_STEP_FETCH" -eq 1 ] && fetch_sources
  [ "$DO_STEP_FONTS" -eq 1 ] && copy_welcome_fonts
  if [ "$DO_STEP_BUILD" -eq 1 ] || [ "$DO_STEP_ENABLE" -eq 1 ]; then
    if [ ! -x "$(node_prefix)/bin/node" ] && [ "$DO_STEP_NVM" -eq 0 ]; then
      info "Would stop: Node ${NODE_VERSION} is missing and nvm install was declined"
    else
      if [ ! -x "$(node_prefix)/bin/node" ]; then
        if [ ! -s "$(nvm_dir)/nvm.sh" ]; then
          info "Would install nvm v${NVM_VERSION} into $(nvm_dir) for ${TARGET_USER} from ${NVM_INSTALL_URL} (about ${NVM_INSTALL_SCRIPT_SIZE})"
        fi
        info "Would nvm install ${NODE_VERSION} (about ${NODE_TARBALL_SIZE}) and leave the nvm default unchanged"
      fi
      if nody_is_built; then
        info "Would install already-built nody-greeter from ${NODY_SRC}/build/unpacked"
      else
        info "Would build nody-greeter with Node ${NODE_VERSION}, then install it"
      fi
    fi
  fi
  if [ "$DO_STEP_ENABLE" -eq 1 ]; then
    info "Would copy ${WELCOMEXP_SRC} -> ${THEME_DEST}"
    info "Would write ${DROPIN} with greeter-session=nody-greeter, user-session=xfce, autologin off, and a distro session-wrapper"
    info "Would write ${XGREETER} with greeter-only software GL / --no-sandbox / --disable-gpu (not used as session-wrapper)"
    info "Would write an Xsession hook so XDG_CONFIG_DIRS includes /etc/xdg and greeter-only env is unset"
    info "Would chown ${TARGET_USER}'s ~/.config ~/.cache ~/.local"
    info "Would set ${WEB_GREETER_YML} theme to WelcomeXP"
    info "Would add X-LightDM-Allow-Greeter=true to ${XFCE_DESKTOP} and ${GNOME_DESKTOP}"
    info "Would set AccountsService session for ${TARGET_USER} to xfce"
    if [ "$DISTRO" = debian ]; then
      info "Would write /usr/sbin/lightdm to /etc/X11/default-display-manager"
    fi
    info "Would: systemctl enable --force lightdm.service"
    info "Would: systemctl disable ${GDM_SERVICE}"
    info "Would NOT restart the running display manager. A reboot would start WelcomeXP."
  fi
  if [ "$DO_STEP_FAST_STOP" -eq 1 ]; then
    info "Would write ${SESSION_SCOPE_DROPIN} (TimeoutStopSec=5s) and run systemctl daemon-reload"
  fi
  [ -f "$XFCE_DESKTOP" ] && info "XFCE session exists: $XFCE_DESKTOP" || warn "Missing $XFCE_DESKTOP"
  [ -f "$GNOME_DESKTOP" ] && info "GNOME session exists: $GNOME_DESKTOP" || warn "Missing $GNOME_DESKTOP"
  exit 0
fi

[ "$DO_BUILD" -eq 1 ] && build_nody
[ "$DO_INSTALL" -eq 1 ] && do_install
[ "$DO_REVERT" -eq 1 ] && do_revert
[ "$DO_FAST_STOP" -eq 1 ] && [ "$DO_INSTALL" -eq 0 ] && do_fast_stop
[ "$DO_SESSION" -eq 1 ] && { require_root --session; set_user_session "$SESSION_NAME"; info "Session set to ${SESSION_NAME}. WelcomeXP will use this on the next login."; }
if [ "$DO_VERIFY" -eq 1 ]; then
  do_verify
fi
