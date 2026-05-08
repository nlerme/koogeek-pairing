#!/usr/bin/env bash
# Copyright (C) 2026 Nicolas Lermé
# SPDX-License-Identifier: LGPL-3.0-only
set -Eeuo pipefail

APP_NAME="koogeek-pairing"
APP_VERSION="1.0.0"
WAC_REPO="https://github.com/BertoldVdb/WACResearch.git"
WAC_REF="${WAC_REF:-master}"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
DEFAULT_CACHE_DIR="${XDG_CACHE_HOME:-${HOME}/.cache}/${APP_NAME}"
WAC_DIR="${DEFAULT_CACHE_DIR}/WACResearch"
WAC_CLIENT="${WAC_DIR}/bin/koogeek-wac-client"
NO_INSTALL=0
KEEP_NETWORK=0
DEBUG=0
STEP_INDEX=0
TOTAL_STEPS=10
TMP_FILES=()

# Global values filled during the interactive flow.
WIFI_IFACE=""
AP_SSID=""
AP_BSSID=""
TARGET_SSID=""
TARGET_SECURITY=""
WAC_IP=""

usage() {
  cat <<EOF_USAGE
${APP_NAME} ${APP_VERSION}

Pair a Koogeek HomeKit Wi-Fi accessory on Linux without an Apple device.

Scope:
  Tested only with Koogeek O1EU.
  Tested on: Linux with NetworkManager.

Usage:
  ./pair-koogeek.sh [options]

Options:
  --help              Show this help message and exit.
  --version           Show the script version and exit.
  --no-install        Do not offer to install missing dependencies.
  --keep-network      Do not disconnect non-Wi-Fi interfaces.
  --wac-dir DIR       Directory used to clone/build WACResearch.
                      Default: ${WAC_DIR}
  --wac-ref REF       WACResearch branch, tag, or commit to checkout.
                      Default: ${WAC_REF}
  --debug             Enable shell tracing.

Environment:
  WAC_REF             Same as --wac-ref.

EOF_USAGE
}

log() { printf '%s\n' "$*" >&2; }
info() { printf '  • %s\n' "$*" >&2; }
warn() { printf '  ! %s\n' "$*" >&2; }
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }

have_cmd() {
  command -v "$1" >/dev/null 2>&1
}

sudo_cmd() {
  if [[ "${EUID}" -eq 0 ]]; then
    "$@"
  else
    sudo "$@"
  fi
}

cleanup() {
  if ((${#TMP_FILES[@]} > 0)); then
    rm -f -- "${TMP_FILES[@]}" 2>/dev/null || true
  fi
}
trap cleanup EXIT

make_tmp() {
  local tmp
  tmp="$(mktemp)" || die "Could not create a temporary file."
  TMP_FILES+=("${tmp}")
  printf '%s\n' "${tmp}"
}

section() {
  local title="$1"
  STEP_INDEX=$((STEP_INDEX + 1))
  printf '\n' >&2
  printf '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n' >&2
  printf 'Step %02d/%02d — %s\n' "${STEP_INDEX}" "${TOTAL_STEPS}" "${title}" >&2
  printf '━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n' >&2
}

prompt_yes_no() {
  local prompt="$1"
  local default="${2:-N}"
  local answer suffix

  if [[ "${default}" =~ ^[Yy]$ ]]; then
    suffix='[Y/n]'
  else
    suffix='[y/N]'
  fi

  read -r -p "${prompt} ${suffix} " answer
  answer="${answer:-${default}}"
  case "${answer}" in
    y|Y|yes|YES|Yes) return 0 ;;
    *) return 1 ;;
  esac
}

parse_args() {
  while (($# > 0)); do
    case "$1" in
      --help|-h)
        usage
        exit 0
        ;;
      --version)
        printf '%s\n' "${APP_VERSION}"
        exit 0
        ;;
      --no-install)
        NO_INSTALL=1
        shift
        ;;
      --keep-network)
        KEEP_NETWORK=1
        shift
        ;;
      --wac-dir)
        [[ $# -ge 2 ]] || die "--wac-dir requires a directory."
        WAC_DIR="$2"
        WAC_CLIENT="${WAC_DIR}/bin/koogeek-wac-client"
        shift 2
        ;;
      --wac-ref)
        [[ $# -ge 2 ]] || die "--wac-ref requires a branch, tag, or commit."
        WAC_REF="$2"
        shift 2
        ;;
      --debug)
        DEBUG=1
        shift
        ;;
      *)
        die "Unknown option: $1. Run ./pair-koogeek.sh --help."
        ;;
    esac
  done

  if ((DEBUG)); then
    set -x
  fi
}

print_intro() {
  cat >&2 <<'EOF_INTRO'
koogeek-pairing

Interactive Linux pairing helper for Koogeek HomeKit Wi-Fi accessories.

Important scope:
  • Tested only with Koogeek O1EU.
  • Tested on: Linux with NetworkManager.
  • Your target Wi-Fi network should usually be 2.4 GHz.

Network warning:
  This script needs to control the local Wi-Fi interface. It may temporarily
  disconnect Ethernet, WWAN, VPN, or other non-Wi-Fi interfaces unless you use
  --keep-network. Do not run it through SSH unless you know exactly what you are
  doing.
EOF_INTRO
}

explain_admin_rights() {
  cat >&2 <<'EOF_ADMIN'
The script may ask for your administrator password at the beginning.

This is required because Linux protects operations such as:
  • installing missing packages;
  • enabling Wi-Fi through NetworkManager;
  • scanning Wi-Fi networks and connecting to the accessory setup access point;
  • starting avahi-daemon for mDNS/WAC discovery.

The Wi-Fi password you enter later is not printed and is not passed as a command
line argument to the WAC client.
EOF_ADMIN

  if [[ "${EUID}" -ne 0 ]]; then
    sudo -v || die "Administrator authentication failed."
  fi
}

install_deps_if_needed() {
  local missing_cmds=()
  local apt_pkgs=()
  local dnf_pkgs=()
  local pacman_pkgs=()

  have_cmd nmcli || { missing_cmds+=("nmcli"); apt_pkgs+=("network-manager"); dnf_pkgs+=("NetworkManager"); pacman_pkgs+=("networkmanager"); }
  have_cmd avahi-browse || { missing_cmds+=("avahi-browse"); apt_pkgs+=("avahi-utils"); dnf_pkgs+=("avahi-tools"); pacman_pkgs+=("avahi"); }
  have_cmd git || { missing_cmds+=("git"); apt_pkgs+=("git"); dnf_pkgs+=("git"); pacman_pkgs+=("git"); }
  have_cmd go || { missing_cmds+=("go"); apt_pkgs+=("golang-go"); dnf_pkgs+=("golang"); pacman_pkgs+=("go"); }
  have_cmd python3 || { missing_cmds+=("python3"); apt_pkgs+=("python3"); dnf_pkgs+=("python3"); pacman_pkgs+=("python"); }
  have_cmd ip || { missing_cmds+=("ip"); apt_pkgs+=("iproute2"); dnf_pkgs+=("iproute"); pacman_pkgs+=("iproute2"); }
  have_cmd timeout || { missing_cmds+=("timeout"); apt_pkgs+=("coreutils"); dnf_pkgs+=("coreutils"); pacman_pkgs+=("coreutils"); }

  if ((${#missing_cmds[@]} == 0)); then
    info "All required commands are available."
    return
  fi

  warn "Missing commands: ${missing_cmds[*]}"

  if ((NO_INSTALL)); then
    die "Missing dependencies and --no-install was specified."
  fi

  if have_cmd apt-get; then
    log ""
    log "Proposed command:"
    log "  sudo apt-get update && sudo apt-get install -y ${apt_pkgs[*]}"
    prompt_yes_no "Install missing dependencies now?" "N" || die "Missing dependencies were not installed."
    sudo_cmd apt-get update
    sudo_cmd apt-get install -y "${apt_pkgs[@]}"
  elif have_cmd dnf; then
    log ""
    log "Proposed command:"
    log "  sudo dnf install -y ${dnf_pkgs[*]}"
    prompt_yes_no "Install missing dependencies now?" "N" || die "Missing dependencies were not installed."
    sudo_cmd dnf install -y "${dnf_pkgs[@]}"
  elif have_cmd pacman; then
    log ""
    log "Proposed command:"
    log "  sudo pacman -Sy --needed ${pacman_pkgs[*]}"
    prompt_yes_no "Install missing dependencies now?" "N" || die "Missing dependencies were not installed."
    sudo_cmd pacman -Sy --needed "${pacman_pkgs[@]}"
  else
    die "No supported package manager found. Install manually: ${missing_cmds[*]}."
  fi
}

build_wac_client() {
  local helper_src helper_dst
  helper_src="${SCRIPT_DIR}/cmd/koogeek-wac-client/main.go"
  helper_dst="${WAC_DIR}/koogeek-pairing-client/main.go"

  [[ -f "${helper_src}" ]] || die "Missing helper source: ${helper_src}"

  if [[ -x "${WAC_CLIENT}" ]]; then
    info "Using existing WAC client: ${WAC_CLIENT}"
    return
  fi

  mkdir -p "$(dirname -- "${WAC_DIR}")"

  if [[ ! -d "${WAC_DIR}/.git" ]]; then
    info "Cloning WACResearch into ${WAC_DIR}."
    if ! git clone --depth 1 --branch "${WAC_REF}" "${WAC_REPO}" "${WAC_DIR}"; then
      warn "Shallow clone failed. Retrying with a regular clone."
      rm -rf -- "${WAC_DIR}"
      git clone "${WAC_REPO}" "${WAC_DIR}"
      git -C "${WAC_DIR}" checkout "${WAC_REF}"
    fi
  else
    info "Using existing WACResearch checkout: ${WAC_DIR}"
    git -C "${WAC_DIR}" fetch --all --tags --prune || true
    git -C "${WAC_DIR}" checkout "${WAC_REF}"
    git -C "${WAC_DIR}" pull --ff-only || true
  fi

  mkdir -p "$(dirname -- "${helper_dst}")" "$(dirname -- "${WAC_CLIENT}")"
  cp -- "${helper_src}" "${helper_dst}"

  info "Building local WAC client wrapper."
  (
    cd "${WAC_DIR}"
    go build -o "${WAC_CLIENT}" ./koogeek-pairing-client
  )

  [[ -x "${WAC_CLIENT}" ]] || die "WAC client build failed."
}

get_wifi_iface() {
  nmcli -t -f DEVICE,TYPE,STATE dev status \
    | awk -F: '$2 == "wifi" { print $1; exit }'
}

prepare_network() {
  local wifi_iface="$1"

  if [[ -n "${SSH_CONNECTION:-}" || -n "${SSH_CLIENT:-}" ]]; then
    warn "An SSH session was detected. Continuing may disconnect you."
    read -r -p "Type YES to continue: " confirm
    [[ "${confirm}" == "YES" ]] || die "Stopped by user."
  else
    prompt_yes_no "Continue with local Wi-Fi preparation?" "Y" || die "Stopped by user."
  fi

  info "Enabling networking and Wi-Fi."
  sudo_cmd nmcli networking on || true
  sudo_cmd nmcli radio wifi on || true
  sudo_cmd nmcli radio wwan off || true
  sudo_cmd nmcli dev set "${wifi_iface}" managed yes || true

  if ((KEEP_NETWORK)); then
    info "Keeping non-Wi-Fi interfaces connected because --keep-network was used."
    return
  fi

  info "Disconnecting non-Wi-Fi interfaces to reduce routing/discovery ambiguity."
  while IFS=: read -r dev type state; do
    [[ -n "${dev}" ]] || continue
    [[ "${type}" == "wifi" || "${type}" == "loopback" ]] && continue
    [[ "${state}" == "disconnected" || "${state}" == "unavailable" ]] && continue
    sudo_cmd nmcli dev disconnect "${dev}" >/dev/null 2>&1 || true
  done < <(nmcli -t -f DEVICE,TYPE,STATE dev status)
}

ask_reset_accessory() {
  cat >&2 <<'EOF_RESET'
Put the Koogeek accessory into setup mode.

For Koogeek O1EU, the tested procedure is usually:
  1. Plug in the power strip.
  2. Hold the button of outlet #1 for about 10 seconds.
  3. Release it when the green LED starts blinking slowly.
  4. Wait a few seconds for the temporary open Wi-Fi access point to appear.

For another Koogeek HomeKit Wi-Fi accessory, use its own reset/setup procedure.
EOF_RESET

  read -r -p "Press Enter when the accessory is in setup mode..."
}

scan_wifi_networks() {
  local wifi_iface="$1"
  local mode="$2"
  local raw_file
  raw_file="$(make_tmp)"

  sudo_cmd nmcli dev wifi rescan ifname "${wifi_iface}" >/dev/null 2>&1 || true
  sleep 3

  nmcli -t --escape yes \
    -f SSID,BSSID,CHAN,SIGNAL,SECURITY \
    dev wifi list ifname "${wifi_iface}" --rescan yes > "${raw_file}"

  python3 - "${raw_file}" "${mode}" <<'PY'
import sys

raw_path, mode = sys.argv[1], sys.argv[2]

def split_nmcli_escaped(line):
    fields = []
    buf = []
    esc = False
    for ch in line.rstrip("\n"):
        if esc:
            buf.append(ch)
            esc = False
        elif ch == "\\":
            esc = True
        elif ch == ":":
            fields.append("".join(buf))
            buf = []
        else:
            buf.append(ch)
    fields.append("".join(buf))
    return fields

def signal_as_int(value):
    try:
        return int(value)
    except Exception:
        return -1

rows = []
with open(raw_path, "r", encoding="utf-8", errors="replace") as f:
    for line in f:
        if not line.strip():
            continue
        parts = split_nmcli_escaped(line)
        if len(parts) < 5:
            continue
        ssid, bssid, chan, signal, security = parts[:5]
        ssid = ssid.strip()
        security = security.strip()
        if not ssid:
            continue
        is_open = security in ("", "--")
        if mode == "open" and not is_open:
            continue
        security_label = "OPEN" if is_open else security
        rows.append((ssid, bssid, chan, signal, security_label))

if mode == "target":
    best_by_ssid = {}
    for row in rows:
        ssid = row[0]
        prev = best_by_ssid.get(ssid)
        if prev is None or signal_as_int(row[3]) > signal_as_int(prev[3]):
            best_by_ssid[ssid] = row
    rows = list(best_by_ssid.values())

rows.sort(key=lambda r: signal_as_int(r[3]), reverse=True)
for row in rows:
    print("\t".join(row))
PY
}

print_network_table() {
  local title="$1"
  shift
  local rows=("$@")

  log ""
  log "${title}"
  printf '%4s  %-34s  %-20s  %-7s  %-7s  %-18s\n' "No." "SSID" "BSSID" "Channel" "Signal" "Security" >&2
  printf '%4s  %-34s  %-20s  %-7s  %-7s  %-18s\n' "----" "----------------------------------" "--------------------" "-------" "-------" "------------------" >&2

  local i ssid bssid chan signal security
  for i in "${!rows[@]}"; do
    IFS=$'\t' read -r ssid bssid chan signal security <<< "${rows[$i]}"
    printf '%4d  %-34s  %-20s  %-7s  %-7s  %-18s\n' \
      "$((i + 1))" "${ssid:0:34}" "${bssid:0:20}" "${chan:0:7}" "${signal:0:7}" "${security:0:18}" >&2
  done
}

choose_number() {
  local max="$1"
  local prompt="$2"
  local choice

  while true; do
    read -r -p "${prompt}: " choice
    if [[ "${choice}" =~ ^[0-9]+$ ]] && ((choice >= 1 && choice <= max)); then
      printf '%s\n' "$((choice - 1))"
      return
    fi
    log "Invalid choice."
  done
}

choose_setup_access_point() {
  local rows=()
  local idx selected ssid bssid chan signal security

  info "Scanning for open Wi-Fi access points."
  mapfile -t rows < <(scan_wifi_networks "${WIFI_IFACE}" open)

  if ((${#rows[@]} == 0)); then
    die "No open Wi-Fi access point was found. Check that the accessory is in setup mode."
  fi

  print_network_table "Open Wi-Fi access points" "${rows[@]}"
  idx="$(choose_number "${#rows[@]}" "Temporary Koogeek/HomeKit access point number")"
  selected="${rows[$idx]}"
  IFS=$'\t' read -r ssid bssid chan signal security <<< "${selected}"

  AP_SSID="${ssid}"
  AP_BSSID="${bssid}"
  info "Selected setup access point: ${AP_SSID} (${AP_BSSID})"
}

connect_to_setup_access_point() {
  info "Disconnecting current Wi-Fi connection."
  sudo_cmd nmcli dev disconnect "${WIFI_IFACE}" >/dev/null 2>&1 || true
  sleep 2

  info "Connecting to the accessory setup access point."
  if [[ -n "${AP_BSSID}" ]]; then
    sudo_cmd nmcli -w 45 dev wifi connect "${AP_SSID}" bssid "${AP_BSSID}" ifname "${WIFI_IFACE}"
  else
    sudo_cmd nmcli -w 45 dev wifi connect "${AP_SSID}" ifname "${WIFI_IFACE}"
  fi
  sleep 4
}

discover_wac_ip() {
  local output ip_addr gateway

  info "Looking for WAC service: _mfi-config._tcp."
  if have_cmd systemctl; then
    sudo_cmd systemctl start avahi-daemon >/dev/null 2>&1 || true
  fi

  output="$(timeout 25s avahi-browse -rt _mfi-config._tcp 2>&1 || true)"
  if [[ -n "${output}" ]]; then
    printf '\n%s\n' "${output}" >&2
  fi

  ip_addr="$(
    printf '%s\n' "${output}" \
      | grep -m1 -Eo 'address = \[[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+\]' \
      | sed -E 's/address = \[([^]]+)\]/\1/'
  )"

  if [[ -n "${ip_addr}" ]]; then
    WAC_IP="${ip_addr}"
    info "WAC address detected via mDNS: ${WAC_IP}"
    return
  fi

  warn "WAC address was not detected via mDNS."
  gateway="$(ip -4 route show default dev "${WIFI_IFACE}" 2>/dev/null | awk '/default/ { print $3; exit }')"

  if [[ -n "${gateway}" ]]; then
    WAC_IP="${gateway}"
    warn "Using Wi-Fi gateway as WAC destination fallback: ${WAC_IP}"
    return
  fi

  read -r -p "Accessory local IP address, for example 192.168.10.1: " WAC_IP
  [[ -n "${WAC_IP}" ]] || die "No WAC address provided."
}

choose_target_wifi() {
  local rows=()
  local idx selected ssid bssid chan signal security

  cat >&2 <<'EOF_TARGET'
Choose the home Wi-Fi network that the accessory should join.

Recommendations:
  • use a 2.4 GHz network, or a combined 2.4/5 GHz SSID if your router handles it well;
  • WPA2-Personal is recommended;
  • avoid WPA3-only networks;
  • avoid isolated guest networks.
EOF_TARGET

  info "Scanning visible Wi-Fi networks."
  mapfile -t rows < <(scan_wifi_networks "${WIFI_IFACE}" target)

  if ((${#rows[@]} == 0)); then
    die "No visible Wi-Fi network was found. Move closer to the router and retry."
  fi

  print_network_table "Visible Wi-Fi networks" "${rows[@]}"
  idx="$(choose_number "${#rows[@]}" "Home Wi-Fi network number")"
  selected="${rows[$idx]}"
  IFS=$'\t' read -r ssid bssid chan signal security <<< "${selected}"

  TARGET_SSID="${ssid}"
  TARGET_SECURITY="${security}"
  info "Selected target network: ${TARGET_SSID} (${TARGET_SECURITY})"
}

send_wifi_credentials() {
  local target_password retry

  if [[ "${TARGET_SECURITY}" == "OPEN" ]]; then
    warn "The selected target network appears to be open. Leave the password empty unless this is wrong."
  fi

  read -r -s -p "Wi-Fi password for ${TARGET_SSID}: " target_password
  printf '\n' >&2

  info "Sending Wi-Fi credentials through WAC. The password is sent through stdin and is not printed."
  if printf '%s' "${target_password}" | "${WAC_CLIENT}" -password-stdin -destination "${WAC_IP}" -ssid "${TARGET_SSID}"; then
    info "WAC configuration completed."
    return
  fi

  warn "WAC configuration failed."
  prompt_yes_no "Retry with WAC insecure mode?" "N" || die "WAC configuration failed."

  retry="insecure"
  info "Retrying in insecure mode. The password is still sent through stdin and is not printed."
  if printf '%s' "${target_password}" | "${WAC_CLIENT}" -password-stdin -insecure -destination "${WAC_IP}" -ssid "${TARGET_SSID}"; then
    info "WAC configuration completed in ${retry} mode."
  else
    die "WAC configuration failed even in insecure mode."
  fi
}

print_final_message() {
  cat >&2 <<'EOF_DONE'
Done.

If pairing succeeded:
  1. the accessory should leave its temporary setup access point;
  2. it should join the selected home Wi-Fi network;
  3. you can check HomeKit advertisement with:

       avahi-browse -rt _hap._tcp

  4. in Home Assistant, add it through:

       Settings → Devices & services → HomeKit Device

Use the HomeKit code printed on the accessory.
EOF_DONE
}

main() {
  parse_args "$@"
  print_intro

  section "Administrator rights"
  explain_admin_rights

  section "Dependency check"
  install_deps_if_needed

  section "WAC client build"
  build_wac_client

  section "Wi-Fi interface detection"
  WIFI_IFACE="$(get_wifi_iface)"
  [[ -n "${WIFI_IFACE}" ]] || die "No Wi-Fi interface was detected by NetworkManager."
  info "Using Wi-Fi interface: ${WIFI_IFACE}"

  section "Local network preparation"
  prepare_network "${WIFI_IFACE}"

  section "Accessory setup mode"
  ask_reset_accessory

  section "Temporary accessory access point"
  choose_setup_access_point
  connect_to_setup_access_point

  section "WAC service discovery"
  discover_wac_ip

  section "Target home Wi-Fi selection"
  choose_target_wifi

  section "WAC configuration"
  send_wifi_credentials
  print_final_message
}

main "$@"
