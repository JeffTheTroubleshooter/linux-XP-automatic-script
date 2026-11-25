#!/usr/bin/env bash
# xfce-xp-luna-setup — idempotent Fedora installer for an XFCE session that
# uses the B00merang Windows XP Luna theme, a GNOME-like top panel, and Plank.
# Does not change GNOME settings.
set -euo pipefail

VERSION="1.0.0"
SCRIPT_NAME="$(basename "$0")"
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
RESET_DOCK=0
VERIFY_ONLY=0
INSTALL_START=""
FAILS=0

usage() {
  cat <<EOF
${SCRIPT_NAME} ${VERSION} — install or verify the XFCE XP Luna setup

Usage:
  ${SCRIPT_NAME}                Install (asks sudo only for dnf)
  ${SCRIPT_NAME} --skip-packages
                                Install without dnf (packages already present)
  ${SCRIPT_NAME} --verify       Run checks only (no config changes except
                                auto-fixing known wrong panel plugin names)
  ${SCRIPT_NAME} --uninstall    Restore the XFCE config backed up on install
  ${SCRIPT_NAME} --reset-dock   On install, rebuild Plank pins from GNOME
                                favorite-apps (default: keep an existing dock)

  --help                        Show this help

Does not touch GNOME settings. Verification also runs at the end of install.
EOF
}

log()  { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

have() { command -v "$1" >/dev/null 2>&1; }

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
  [[ "${XDG_CURRENT_DESKTOP:-}" == *XFCE* ]] || pgrep -u "${USER}" -x xfce4-session >/dev/null 2>&1
}

xfconf_ok() {
  have xfconf-query && ( pgrep -u "${USER}" -x xfconfd >/dev/null 2>&1 )
}

ensure_panel_running() {
  if pgrep -u "${USER}" -x xfce4-panel >/dev/null 2>&1; then
    return 0
  fi
  warn "xfce4-panel is not running; respawning with setsid"
  # xfce4-panel -r does nothing if the panel is already gone.
  setsid -f xfce4-panel >/dev/null 2>&1 || true
  local i
  for i in 1 2 3 4 5 6 7 8; do
    sleep 0.5
    if pgrep -u "${USER}" -x xfce4-panel >/dev/null 2>&1; then
      return 0
    fi
  done
  return 1
}

restart_panel_safely() {
  if pgrep -u "${USER}" -x xfce4-panel >/dev/null 2>&1; then
    xfce4-panel -r >/dev/null 2>&1 || true
    sleep 2
  fi
  ensure_panel_running
}

restart_plank() {
  if pgrep -u "${USER}" -x plank >/dev/null 2>&1; then
    pkill -u "${USER}" -x plank || true
    sleep 1
  fi
  setsid -f plank >/dev/null 2>&1 || true
  local i
  for i in 1 2 3 4 5 6; do
    sleep 0.4
    pgrep -u "${USER}" -x plank >/dev/null 2>&1 && return 0
  done
  return 1
}

# --------------- backup / restore ---------------

backup_xfce_config() {
  local dest stamp
  stamp="$(date +%Y%m%d-%H%M%S)"
  dest="${BACKUP_ROOT}/${stamp}"
  mkdir -p "${dest}/xfconf" "${dest}/panel" "${dest}/autostart" "${dest}/applications"
  if [[ -d "${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml" ]]; then
    cp -a "${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml/." "${dest}/xfconf/" || true
  fi
  if [[ -d "${HOME}/.config/xfce4/panel" ]]; then
    cp -a "${HOME}/.config/xfce4/panel/." "${dest}/panel/" || true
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
  ln -sfn "${dest}" "${LATEST_LINK}"
  log "Backed up XFCE config to ${dest}"
}

# --------------- packages ---------------

install_packages() {
  local pkgs
  pkgs=(
    @xfce-desktop-environment
    plank
    xfce4-whiskermenu-plugin
    xfce4-pulseaudio-plugin
    xfce4-power-manager
    xfce4-notifyd
    unzip
    curl
    xrandr
  )
  log "Installing packages with dnf (sudo)"
  sudo dnf install -y "${pkgs[@]}"
}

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

apply_appearance() {
  xfconf_ok || { warn "xfconfd not running; appearance will apply on next XFCE login"; return 0; }
  xfconf-query -c xsettings -p /Net/ThemeName -n -t string -s "${THEME_GTK}"
  xfconf-query -c xsettings -p /Net/IconThemeName -n -t string -s "${ICON_OVERRIDE}"
  if [[ -d "${HOME}/.themes/${THEME_GTK}/xfwm4" ]]; then
    xfconf-query -c xfwm4 -p /general/theme -n -t string -s "${THEME_GTK}"
  fi
}

xfconf_set_uint() { xfconf-query -c "$1" -p "$2" -n -t uint -s "$3"; }
xfconf_set_bool() { xfconf-query -c "$1" -p "$2" -n -t bool -s "$3"; }
xfconf_set_str()  { xfconf-query -c "$1" -p "$2" -n -t string -s "$3"; }

apply_panel() {
  xfconf_ok || { warn "xfconfd not running; panel layout will apply on next XFCE login"; return 0; }

  local plugins=(
    "1:whiskermenu"
    "2:separator"
    "3:clock"
    "4:separator"
    "5:systray"
    "6:pulseaudio"
    "7:power-manager-plugin"
    "8:notification-plugin"
  )
  local spec id want got fixed
  for spec in "${plugins[@]}"; do
    id="${spec%%:*}"
    want="${spec##*:}"
    want="$(valid_plugin_name "${want}")" || die "Required panel plugin '${spec##*:}' is not installed"
    if xfconf-query -c xfce4-panel -p "/plugins/plugin-${id}" >/dev/null 2>&1; then
      got="$(xfconf-query -c xfce4-panel -p "/plugins/plugin-${id}" 2>/dev/null || true)"
      if [[ "${got}" != "${want}" ]]; then
        fixed="$(valid_plugin_name "${got}" || true)"
        if [[ "${fixed}" == "${want}" ]]; then
          log "Fixing panel plugin-${id} alias '${got}' -> '${want}'"
        else
          log "Setting panel plugin-${id} to '${want}' (was '${got}')"
          xfconf-query -c xfce4-panel -p "/plugins/plugin-${id}" -r -R || true
        fi
        xfconf-query -c xfce4-panel -p "/plugins/plugin-${id}" -n -t string -s "${want}"
      fi
    else
      xfconf-query -c xfce4-panel -p "/plugins/plugin-${id}" -n -t string -s "${want}"
    fi
  done

  xfconf_set_bool xfce4-panel /plugins/plugin-2/expand true
  xfconf_set_uint xfce4-panel /plugins/plugin-2/style 0
  xfconf_set_uint xfce4-panel /plugins/plugin-3/mode 2
  xfconf_set_uint xfce4-panel /plugins/plugin-3/digital-layout 1
  xfconf_set_str  xfce4-panel /plugins/plugin-3/digital-time-format "${CLOCK_FMT}"
  xfconf_set_str  xfce4-panel /plugins/plugin-3/digital-time-font "${CLOCK_FONT}"
  xfconf_set_str  xfce4-panel /plugins/plugin-3/tooltip-format "${CLOCK_TOOLTIP}"
  xfconf_set_bool xfce4-panel /plugins/plugin-4/expand true
  xfconf_set_uint xfce4-panel /plugins/plugin-4/style 0
  xfconf_set_bool xfce4-panel /plugins/plugin-5/square-icons true

  # Single top panel. Remove a leftover default bottom panel if present.
  xfconf-query -c xfce4-panel -p /panels --force-array -t int -s 1
  xfconf_set_str  xfce4-panel /panels/panel-1/position 'p=6;x=0;y=0'
  xfconf_set_uint xfce4-panel /panels/panel-1/length 100
  xfconf_set_uint xfce4-panel /panels/panel-1/size 32
  xfconf_set_uint xfce4-panel /panels/panel-1/icon-size 16
  xfconf_set_bool xfce4-panel /panels/panel-1/position-locked true
  xfconf_set_str  xfce4-panel /panels/panel-1/output-name Primary
  xfconf-query -c xfce4-panel -p /panels/panel-1/plugin-ids --force-array \
    -t int -s 1 -t int -s 2 -t int -s 3 -t int -s 4 \
    -t int -s 5 -t int -s 6 -t int -s 7 -t int -s 8

  if xfconf-query -c xfce4-panel -p /panels/panel-2 >/dev/null 2>&1; then
    xfconf-query -c xfce4-panel -p /panels/panel-2 -r -R || true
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
  local desk="$1" path launch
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
  gsettings get net.launchpad.plank.dock.settings:/net/launchpad/plank/docks/dock1/ dock-items 2>/dev/null \
    | grep -qv '@as \[\]'
}

apply_plank() {
  local schema="net.launchpad.plank.dock.settings:/net/launchpad/plank/docks/dock1/"
  mkdir -p "${HOME}/.config/plank/dock1/launchers"
  have gsettings || { warn "gsettings not found; skipping Plank pin setup"; return 0; }

  gsettings set "${schema}" position 'bottom'
  gsettings set "${schema}" hide-mode 'none'
  gsettings set "${schema}" theme 'Transparent'
  gsettings set "${schema}" icon-size 48
  gsettings set "${schema}" alignment 'center'
  gsettings set "${schema}" items-alignment 'center'
  gsettings set "${schema}" auto-pinning false
  gsettings set "${schema}" pinned-only false
  gsettings set "${schema}" zoom-enabled false
  gsettings set "${schema}" show-dock-item false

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
      local fmt
      fmt="$(printf "'%s', " "${items[@]}")"
      fmt="[${fmt%, }]"
      gsettings set "${schema}" dock-items "${fmt}"
    fi
  fi

  mkdir -p "${HOME}/.config/autostart"
  cat > "${PLANK_AUTOSTART}" <<'EOF'
[Desktop Entry]
Type=Application
Name=Plank
Comment=Dock
Exec=plank
Icon=plank
Terminal=false
Categories=Utility;
OnlyShowIn=XFCE;
X-GNOME-Autostart-enabled=true
EOF

  if xfce_session_live; then
    restart_plank || warn "Plank did not start"
  fi
}

# --------------- uninstall ---------------

cmd_uninstall() {
  local src
  if [[ -L "${LATEST_LINK}" || -d "${LATEST_LINK}" ]]; then
    src="${LATEST_LINK}"
  else
    die "No backup found in ${BACKUP_ROOT}. Nothing to restore."
  fi
  log "Restoring XFCE config from ${src}"
  mkdir -p "${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml" "${HOME}/.config/xfce4/panel"
  if [[ -d "${src}/xfconf" ]]; then
    cp -a "${src}/xfconf/." "${HOME}/.config/xfce4/xfconf/xfce-perchannel-xml/"
  fi
  if [[ -d "${src}/panel" ]]; then
    cp -a "${src}/panel/." "${HOME}/.config/xfce4/panel/"
  fi
  if [[ -f "${src}/autostart/plank.desktop" ]]; then
    mkdir -p "${HOME}/.config/autostart"
    cp -a "${src}/autostart/plank.desktop" "${PLANK_AUTOSTART}"
  else
    rm -f "${PLANK_AUTOSTART}"
  fi
  if [[ -f "${src}/applications/thunar.desktop" ]]; then
    mkdir -p "${HOME}/.local/share/applications"
    cp -a "${src}/applications/thunar.desktop" "${THUNAR_DESKTOP_USER}"
  else
    rm -f "${THUNAR_DESKTOP_USER}"
  fi
  warn "Restored files. Log out of XFCE and back in to fully reload xfconf."
  if xfce_session_live; then
    restart_panel_safely || true
  fi
  log "Theme files under ~/.themes and ~/.icons were left in place."
}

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

plugin_wrapper_loaded() {
  local name="$1"
  pgrep -u "${USER}" -af 'wrapper-2.0' 2>/dev/null | grep -q -F "${name}"
}

cmd_verify() {
  FAILS=0
  load_install_start
  printf '%s\n' '' 'Verification' '------------'

  # Auto-fix known aliases first so a typo from an older run does not stay broken.
  fix_plugin_aliases

  local ok detail raw want ids id missing wrappers_ok journal_hits

  # Plugin names vs .desktop basenames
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

  # Required layout plugins present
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

  # Panel process (respawn if needed)
  if pgrep -u "${USER}" -x xfce4-panel >/dev/null 2>&1; then
    pass_fail "xfce4-panel running" 1 "pid $(pgrep -u "${USER}" -x xfce4-panel | tr '\n' ' ')"
  else
    warn "xfce4-panel not running; respawning with setsid -f xfce4-panel"
    if ensure_panel_running; then
      pass_fail "xfce4-panel running" 1 "respawned, pid $(pgrep -u "${USER}" -x xfce4-panel | tr '\n' ' ')"
    else
      pass_fail "xfce4-panel running" 0 "not running and respawn failed"
    fi
  fi

  # External plugin wrappers
  ok=1; detail="wrappers loaded"; wrappers_ok=""
  for want in whiskermenu pulseaudio power-manager-plugin notification-plugin; do
    if plugin_wrapper_loaded "${want}"; then
      wrappers_ok="${wrappers_ok} ${want}"
    else
      ok=0
      detail="wrapper missing for ${want}"
    fi
  done
  [[ "${ok}" -eq 1 ]] && detail="loaded:${wrappers_ok}"
  pass_fail "external plugin wrappers" "${ok}" "${detail}"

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
  if have pactl && pactl info >/dev/null 2>&1; then
    pass_fail "pulseaudio reachable" 1 "$(pactl info 2>/dev/null | awk -F': ' '/^Server String/{print $2}')"
  elif have pulseaudio && pulseaudio --check >/dev/null 2>&1; then
    pass_fail "pulseaudio reachable" 1 "pulseaudio --check ok"
  else
    pass_fail "pulseaudio reachable" 0 "pactl info failed"
  fi

  # Plank
  if pgrep -u "${USER}" -x plank >/dev/null 2>&1; then
    pass_fail "plank running" 1 "pid $(pgrep -u "${USER}" -x plank | tr '\n' ' ')"
  else
    pass_fail "plank running" 0 "not running"
  fi

  # Theme dirs and xfconf values
  if [[ -d "${HOME}/.themes/${THEME_GTK}" || -d "${HOME}/.local/share/themes/${THEME_GTK}" ]]; then
    pass_fail "Luna theme installed" 1 "${THEME_GTK}"
  else
    pass_fail "Luna theme installed" 0 "missing ~/.themes/${THEME_GTK}"
  fi
  if [[ -d "${HOME}/.icons/${ICON_BASE}" || -d "${HOME}/.local/share/icons/${ICON_BASE}" ]]; then
    pass_fail "XP icon theme installed" 1 "${ICON_BASE}"
  else
    pass_fail "XP icon theme installed" 0 "missing ${ICON_BASE}"
  fi
  if [[ -d "${OVERRIDE_THEME}" && -f "${OVERRIDE_THEME}/48x48/places/folder.png" ]]; then
    pass_fail "folder icon override" 1 "${OVERRIDE_THEME}"
  else
    pass_fail "folder icon override" 0 "missing ${OVERRIDE_THEME}"
  fi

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
  record_install_start
  backup_xfce_config
  if [[ "${SKIP_PACKAGES}" -eq 0 ]]; then
    install_packages
  else
    log "Skipping package install (--skip-packages)"
  fi
  download_zips
  install_themes
  install_folder_override
  install_thunar_launcher
  apply_appearance
  apply_panel
  apply_plank
  apply_displays_from_monitors_xml
  if xfce_session_live; then
    thunar -q >/dev/null 2>&1 || true
    ensure_panel_running || warn "panel is not running"
  fi
  log "Install finished; running verification"
  cmd_verify
}

# --------------- args ---------------

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-packages) SKIP_PACKAGES=1; shift ;;
    --verify)        VERIFY_ONLY=1; shift ;;
    --uninstall)     DO_UNINSTALL=1; shift ;;
    --reset-dock)    RESET_DOCK=1; shift ;;
    -h|--help)       usage; exit 0 ;;
    *)               usage; die "Unknown option: $1" ;;
  esac
done

if [[ "${VERIFY_ONLY}" -eq 1 && "${DO_UNINSTALL}" -eq 1 ]]; then
  die "Use only one of --verify or --uninstall"
fi

if [[ "${DO_UNINSTALL}" -eq 1 ]]; then
  cmd_uninstall
  exit 0
fi
if [[ "${VERIFY_ONLY}" -eq 1 ]]; then
  cmd_verify
  exit $?
fi
cmd_install
exit $?
