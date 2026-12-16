#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
readonly SCRIPT_VERSION="2026-12-16.1"
# Add a real installer adapter here to extend the numbered menu.
readonly -a PROTOCOLS=(trojan hysteria2)
declare -Ar REPOSITORIES=([trojan]=trojan-installer [hysteria2]=hysteria2-installer)
declare -Ar REVISIONS=([trojan]=35a5d219f3a47ee244e6f56ba358bdad9032f182 [hysteria2]=1a40ce8b2cc0a7fbe4577250b35896088ab8a592)
declare -Ar CHECKSUMS=([trojan]=8a7ae4e71469fcf319fe7c4c69fdfd81173fd4b779d707780265177dfd22cf27 [hysteria2]=a886dbaa1fc827d261d7fd534c7582e4f5cf87975fad22efed8d3192306749ce)
declare -Ar CONFIGS=([trojan]=/etc/trojan/server.json [hysteria2]=/etc/hysteria/config.yaml)
TARGET=""
ACTION=install
ADD_PASS=""
SHORT_FORM=0
DOMAIN=""
EMAIL=""
ACME_WEBROOT=""
SINGLE_PORT=""
SINGLE_PASSWORD_FILE=""
PASSWORD_STDIN=0
REINSTALL=0
YES=0
DRY_RUN=0
NO_BBR=0
NO_MASQUERADE=0
HTTPS_PORT=0
WORK_DIR=""
declare -A INPUTS=()
declare -A DOMAINS=([trojan]="" [hysteria2]="")
declare -A WEBROOTS=([trojan]="" [hysteria2]="")
declare -A PORTS=([trojan]=443 [hysteria2]=443)
declare -A VERSIONS=([trojan]=latest [hysteria2]="")
declare -A PASSWORD_FILES=([trojan]="" [hysteria2]="")
declare -a SELECTED=() PENDING=()

die() { printf 'mofatizi-installer: %s\n' "$*" >&2; exit 1; }
info() { printf '%s\n' "$*"; }
usage() {
  cat <<EOF
mofatizi-installer ${SCRIPT_VERSION}
Usage: install.sh trojan|hy2|all DOMAIN EMAIL  [--add-pass OLD1,OLD2]
       install.sh add-password trojan|hy2 [--add-pass LIST | --password-file PATH | --password-stdin]
       install.sh passwords trojan|hy2
       install.sh [install] [all|trojan|hysteria2] [options]
No selection: show 1) all, 2) trojan, 3) hysteria2.

  --protocol NAME             all, trojan, hysteria2 (hy2 alias)
  --domain DOMAIN             Default domain for selected protocols
  --trojan-domain DOMAIN      Override Trojan domain
  --hysteria2-domain DOMAIN   Override Hysteria domain
  --email EMAIL               Certificate account email
  --acme-webroot DIR         Existing HTTP website root for selected protocols
  --trojan-acme-webroot DIR / --hysteria2-acme-webroot DIR  Override per protocol
  --port PORT                 Port for a single selected protocol
  --trojan-port PORT          TCP port, default 443
  --hysteria2-port PORT       UDP port, default 443
  --hysteria2-https-port PORT Optional TCP HTTPS page, default disabled
  --add-pass LIST            Comma-separated passwords (6-128 characters each)
  --password-stdin           Original password for a single protocol
  --password-file PATH       One password per line for a single protocol
  --trojan-password-file PATH / --hysteria2-password-file PATH
  --trojan-version VERSION   Default latest stable Trojan-GFW
  --hysteria2-version VERSION  Default official Hysteria version
  --no-bbr                   Skip Trojan kernel TCP BBR setup
  --no-masquerade            Omit Hysteria HTTP/3/HTTPS page
  --reinstall                Replace selected existing installs (backs up config)
  --yes                      Skip child overwrite confirmation; requires --reinstall
  --dry-run                  Show plan; no downloads or installation
  -h, --help                 Show help

New installs generate a random password in addition to any imported passwords.
Existing configurations are preserved/skipped unless --reinstall is supplied.
TCP 80 is needed for certificates. Allow selected TCP/UDP proxy ports too.
EOF
}
set_target() {
  local value="$1"
  [[ "$value" != hy2 ]] || value=hysteria2
  [[ -z "$TARGET" || "$TARGET" == "$value" ]] || die "Conflicting protocol selections."
  case "$value" in all|trojan|hysteria2) TARGET="$value" ;; *) die "Unknown protocol: $value" ;; esac
}
parse_args() {
  local key value
  if (($# >= 3)) && [[ "$1" =~ ^(trojan|hy2|hysteria2|all)$ && "$2" != -* && "$3" != -* ]]; then
    set_target "$1"
    DOMAIN="${2,,}"
    EMAIL="$3"
    SHORT_FORM=1
    shift 3
  fi
  while (($#)); do
    key="$1"
    case "$key" in
      install|add-password|passwords) ACTION="$key"; shift; continue ;;
      --add-pass)
        (($# >= 2)) && [[ -n "$2" && "$2" != ,* && "$2" != *, && "$2" != *,,* &&
          "$2" != *$'\n'* && "$2" != *$'\r'* ]] || die "--add-pass 需要英文逗号分隔的非空密码。"
        ADD_PASS+="${ADD_PASS:+,}$2"
        shift 2; continue
        ;;
      all|trojan|hysteria2|hy2) set_target "$key"; shift; continue ;;
      --password-stdin) PASSWORD_STDIN=1; shift; continue ;;
      --reinstall) REINSTALL=1; shift; continue ;;
      --yes|-y) YES=1; shift; continue ;;
      --dry-run) DRY_RUN=1; shift; continue ;;
      --no-bbr) NO_BBR=1; shift; continue ;;
      --no-masquerade) NO_MASQUERADE=1; shift; continue ;;
      --help|-h) usage; exit 0 ;;
      --protocol|--domain|--email|--acme-webroot|--trojan-acme-webroot|--hysteria2-acme-webroot|--port|--password-file|--trojan-domain|--hysteria2-domain|--trojan-port|--hysteria2-port|--hysteria2-https-port|--trojan-password-file|--hysteria2-password-file|--trojan-version|--hysteria2-version)
        (($# >= 2)) || die "Missing value for $key"
        value="$2"
        [[ -n "$value" ]] || die "Empty value for $key"
        ;;
      *) die "Unknown argument: $key" ;;
    esac
    case "$key" in
      --protocol) set_target "$value" ;;
      --domain) DOMAIN="${value,,}" ;;
      --email) EMAIL="$value" ;;
      --acme-webroot) ACME_WEBROOT="$value" ;;
      --trojan-acme-webroot) WEBROOTS[trojan]="$value" ;;
      --hysteria2-acme-webroot) WEBROOTS[hysteria2]="$value" ;;
      --port) SINGLE_PORT="$value" ;;
      --password-file) SINGLE_PASSWORD_FILE="$value" ;;
      --trojan-domain) DOMAINS[trojan]="${value,,}" ;;
      --hysteria2-domain) DOMAINS[hysteria2]="${value,,}" ;;
      --trojan-port) PORTS[trojan]="$value" ;;
      --hysteria2-port) PORTS[hysteria2]="$value" ;;
      --hysteria2-https-port) HTTPS_PORT="$value" ;;
      --trojan-password-file) PASSWORD_FILES[trojan]="$value" ;;
      --hysteria2-password-file) PASSWORD_FILES[hysteria2]="$value" ;;
      --trojan-version) VERSIONS[trojan]="$value" ;;
      --hysteria2-version) VERSIONS[hysteria2]="$value" ;;
    esac
    shift 2
  done
}
prompt() {
  local destination="$1" message="$2" fd
  if [[ -t 0 ]] && (( ! PASSWORD_STDIN )); then
    exec {fd}<&0
  elif ! { exec {fd}</dev/tty; } 2>/dev/null; then
    die "No terminal; specify protocol, domain and email as arguments."
  fi
  IFS= read -r -u "$fd" -p "$message" "$destination" || die "Input cancelled."
  exec {fd}<&-
}
choose_protocol() {
  [[ -z "$TARGET" ]] || return 0
  local choice i
  info '1: all'
  for i in "${!PROTOCOLS[@]}"; do printf '%s: %s\n' "$((i+2))" "${PROTOCOLS[i]}"; done
  prompt choice 'Select: '
  case "$choice" in
    1|all) TARGET=all ;;
    *)
      for i in "${!PROTOCOLS[@]}"; do
        if [[ "$choice" == "$((i+2))" || "$choice" == "${PROTOCOLS[i]}" ]]; then
          TARGET="${PROTOCOLS[i]}"; return 0
        fi
      done
      die "Invalid selection: $choice"
      ;;
  esac
}
valid_domain() {
  local name="$1" label
  local -a labels
  [[ "$name" != *$'\n'* && "$name" != *$'\r'* ]] || return 1
  [[ "$name" != .* && "$name" != *. && "$name" != *..* && ${#name} -le 220 ]] || return 1
  IFS=. read -r -a labels <<<"$name"
  ((${#labels[@]} >= 2)) || return 1
  for label in "${labels[@]}"; do
    [[ "$label" =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]] || return 1
  done
}
validate_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && ((10#$1 >= 1 && 10#$1 <= 65535))
}
read_password_input() {
  local protocol="$1" path="${PASSWORD_FILES[$1]}" value="" contents="" LC_ALL=C
  local -a lines=()
  if [[ -n "$path" ]]; then
    [[ -f "$path" && -r "$path" ]] || die "Cannot read password file: $path"
    if IFS= read -r -d '' contents <"$path"; then die "Invalid password file."; fi
    mapfile -t lines <<<"${contents%$'\n'}"
  elif [[ -n "$ADD_PASS" ]]; then
    IFS=, read -ra lines <<<"$ADD_PASS"
  elif ((DRY_RUN)); then
    return 0
  elif ((PASSWORD_STDIN)); then
    IFS= read -rs value || [[ -n "$value" ]] || die "No password on stdin."
    lines=("$value")
  else
    return 0
  fi
  for value in "${lines[@]}"; do
    value="${value%$'\r'}"
    [[ "$value" =~ ^[A-Za-z0-9._-]{6,128}$ ]] || die "Password requires 6-128 letters, digits, '.', '_' or '-'."
    INPUTS[$protocol]+="$value"$'\n'
  done
}
prepare_plan() {
  local protocol port
  if ((SHORT_FORM)); then
    [[ -n "$DOMAIN" && -n "$EMAIL" ]] || die "Domain and email are required."
  fi
  [[ -z "$ADD_PASS" || "$PASSWORD_STDIN" == 0 ]] || die "Choose one password source."
  # Repeating the short command on one configured server is a management
  # operation. Never overwrite its domain, port, certificates or other settings.
  if [[ "$ACTION" == install && "$TARGET" != all && -f "${CONFIGS[$TARGET]}" && "$REINSTALL" == 0 ]]; then
    if [[ -n "$ADD_PASS" ]]; then
      ACTION=add-password
      DOMAIN=""
    elif ((SHORT_FORM)) && [[ -z "$SINGLE_PASSWORD_FILE${PASSWORD_FILES[$TARGET]}" && "$PASSWORD_STDIN" == 0 ]]; then
      ACTION=passwords
      DOMAIN=""
    fi
  fi
  if [[ "$ACTION" != install ]]; then
    [[ "$TARGET" != all && "$REINSTALL" == 0 ]] || die "Select a single installed protocol for password management."
    if [[ "$ACTION" == add-password && -z "$ADD_PASS$SINGLE_PASSWORD_FILE${PASSWORD_FILES[$TARGET]}" && "$PASSWORD_STDIN" == 0 ]]; then
      die "Use --add-pass LIST, --password-file PATH or --password-stdin."
    fi
    if [[ "$ACTION" == passwords ]]; then
      [[ -z "$SINGLE_PASSWORD_FILE${PASSWORD_FILES[$TARGET]}" && -z "$ADD_PASS" && "$PASSWORD_STDIN" == 0 ]] || die "Use add-password to import passwords."
    fi
  fi
  if [[ "$TARGET" == all ]]; then
    SELECTED=("${PROTOCOLS[@]}")
    [[ -z "$SINGLE_PORT" && -z "$SINGLE_PASSWORD_FILE" && "$PASSWORD_STDIN" == 0 ]] ||
      die "For all, use protocol-specific ports and password files."
  else
    SELECTED=("$TARGET")
    if [[ "$TARGET" == trojan && -n "${PASSWORD_FILES[hysteria2]}" ]] ||
       [[ "$TARGET" == hysteria2 && -n "${PASSWORD_FILES[trojan]}" ]]; then
      die "Password file does not match selected protocol."
    fi
    [[ -z "$SINGLE_PORT" ]] || PORTS[$TARGET]="$SINGLE_PORT"
    [[ -z "$SINGLE_PASSWORD_FILE" || -z "${PASSWORD_FILES[$TARGET]}" ]] || die "Choose one password file."
    [[ -z "$SINGLE_PASSWORD_FILE" ]] || PASSWORD_FILES[$TARGET]="$SINGLE_PASSWORD_FILE"
  fi
  for protocol in "${SELECTED[@]}"; do
    [[ "$PASSWORD_STDIN" == 0 && -z "$ADD_PASS" ]] || [[ -z "${PASSWORD_FILES[$protocol]}" ]] || die "Choose one password source."
    if [[ "$ACTION" != install ]]; then
      [[ -f "${CONFIGS[$protocol]}" ]] || die "Missing configuration: ${CONFIGS[$protocol]}"
      PENDING+=("$protocol")
      read_password_input "$protocol"
      return 0
    fi
    if [[ -e "${CONFIGS[$protocol]}" ]] && (( ! REINSTALL )); then
      info "SKIP $protocol: existing configuration preserved (${CONFIGS[$protocol]})."
      info "To add a password, use add-password $protocol. To refresh QR codes, use passwords $protocol."
      info "Configuration presence is not a health check. After a failed install, fix the cause and retry only $protocol with --reinstall and the intended credentials."
      continue
    fi
    PENDING+=("$protocol")
    [[ -n "${WEBROOTS[$protocol]}" ]] || WEBROOTS[$protocol]="$ACME_WEBROOT"
    if [[ -n "${WEBROOTS[$protocol]}" ]]; then
      [[ "${WEBROOTS[$protocol]}" == /* && -d "${WEBROOTS[$protocol]}" && "${WEBROOTS[$protocol]}" != *$'\n'* && "${WEBROOTS[$protocol]}" != *$'\r'* ]] || die "ACME webroot must be an existing absolute directory."
    fi
    port="${PORTS[$protocol]}"
    validate_port "$port" || die "Invalid $protocol port."
    PORTS[$protocol]=$((10#$port))
    if [[ "$protocol" == trojan ]]; then
      ((PORTS[$protocol] != 80 && PORTS[$protocol] != 18080)) || die "Trojan TCP 80/18080 are reserved."
      [[ "${VERSIONS[$protocol]}" == latest || "${VERSIONS[$protocol]}" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "Invalid Trojan version."
    else
      [[ -z "${VERSIONS[$protocol]}" || "${VERSIONS[$protocol]}" =~ ^v?2\.[0-9]+\.[0-9]+$ ]] || die "Invalid Hysteria version."
      if [[ -n "${VERSIONS[$protocol]}" ]]; then VERSIONS[$protocol]="v${VERSIONS[$protocol]#v}"; fi
      [[ "$HTTPS_PORT" =~ ^[0-9]{1,5}$ ]] || die "Invalid HTTPS port."
      HTTPS_PORT=$((10#$HTTPS_PORT))
      ((HTTPS_PORT == 0)) || { validate_port "$HTTPS_PORT" && ((HTTPS_PORT != 80)); } || die "Invalid HTTPS port."
      (( ! NO_MASQUERADE || HTTPS_PORT == 0 )) || die "HTTPS page cannot be enabled with --no-masquerade."
    fi
    [[ -n "${DOMAINS[$protocol]}" ]] || DOMAINS[$protocol]="$DOMAIN"
    if [[ -z "${DOMAINS[$protocol]}" ]]; then
      local value
      prompt value "$protocol domain: "
      DOMAINS[$protocol]="${value,,}"
    fi
    valid_domain "${DOMAINS[$protocol]}" || die "Invalid $protocol domain."
    read_password_input "$protocol"
  done
  ((${#PENDING[@]})) || return 0
  [[ -n "$EMAIL" ]] || prompt EMAIL 'Certificate email: '
  [[ "$EMAIL" =~ ^[A-Za-z0-9.!_%+\-]+@[A-Za-z0-9.-]+$ ]] && valid_domain "${EMAIL#*@}" || die "Invalid email."
  local localpart="${EMAIL%@*}"
  [[ "$localpart" != .* && "$localpart" != *. && "$localpart" != *..* ]] || die "Invalid email."
  if [[ " ${PENDING[*]} " == *' trojan '* && " ${PENDING[*]} " == *' hysteria2 '* ]] && ((HTTPS_PORT == PORTS[trojan])); then
    die "Hysteria TCP HTTPS page conflicts with Trojan TCP port. Change --hysteria2-https-port or leave it disabled."
  fi
}
download_installer() {
  local protocol="$1" destination="$2"
  local revision="${REVISIONS[$protocol]}" digest="${CHECKSUMS[$protocol]}"
  [[ "$revision" =~ ^[0-9a-f]{40}$ && "$digest" =~ ^[0-9a-f]{64}$ ]] || die "Installer manifest is incomplete."
  curl -q -fL --proto '=https' --tlsv1.2 --retry 2 --connect-timeout 15 --max-time 120 \
    "https://raw.githubusercontent.com/sxmad/${REPOSITORIES[$protocol]}/${revision}/install.sh" -o "$destination" || die "Download failed: $protocol"
  printf '%s  %s\n' "$digest" "$destination" | sha256sum -c - >/dev/null || die "Installer checksum mismatch: $protocol"
  bash -n "$destination" || die "Invalid installer syntax: $protocol"
}
run_installer() {
  local protocol="$1" script="$2"
  local credentials="${INPUTS[$1]:-}"
  local -a args=("$ACTION")
  if [[ "$ACTION" == install ]]; then
    if [[ -e "${CONFIGS[$protocol]}" ]] && (( ! REINSTALL )); then
      die "Configuration appeared during setup, please run again."
    fi
    args+=(--domain "${DOMAINS[$protocol]}" --email "$EMAIL" --port "${PORTS[$protocol]}")
    [[ -z "${WEBROOTS[$protocol]}" ]] || args+=(--acme-webroot "${WEBROOTS[$protocol]}")
    [[ -z "${VERSIONS[$protocol]}" ]] || args+=(--version "${VERSIONS[$protocol]}")
    if [[ "$protocol" == trojan ]]; then
      (( ! NO_BBR )) || args+=(--no-bbr)
    else
      ((HTTPS_PORT == 0)) || args+=(--https-port "$HTTPS_PORT")
      (( ! NO_MASQUERADE )) || args+=(--no-masquerade)
    fi
    (( ! SHORT_FORM )) || args+=(--non-interactive)
    (( ! YES )) || args+=(--yes)
  else
    [[ -z "$DOMAIN" ]] || args+=(--domain "$DOMAIN")
  fi
  if [[ "${credentials%$'\n'}" == *$'\n'* ]]; then
    local file="$WORK_DIR/$protocol.passwords"
    printf '%s' "$credentials" >"$file" || return 1
    bash "$script" "${args[@]}" --password-file "$file"
  elif [[ -n "$credentials" ]]; then
    printf '%s' "$credentials" | bash "$script" "${args[@]}" --password-stdin
  else
    bash "$script" "${args[@]}"
  fi
}
main() {
  parse_args "$@"
  choose_protocol
  prepare_plan
  local protocol completed=""
  for protocol in "${PENDING[@]}"; do
    if [[ "$ACTION" != install ]]; then
      info "$ACTION $protocol: ${CONFIGS[$protocol]}"
      continue
    fi
    info "INSTALL $protocol: domain=${DOMAINS[$protocol]} port=${PORTS[$protocol]}"
    [[ -z "${WEBROOTS[$protocol]}" ]] || info "  HTTP-01 webroot: ${WEBROOTS[$protocol]} (also used for renewal)"
  done
  if ((DRY_RUN)) || ((${#PENDING[@]} == 0)); then return 0; fi
  [[ "$EUID" == 0 ]] || die "Run with sudo or as root."
  command -v curl >/dev/null && command -v sha256sum >/dev/null && command -v flock >/dev/null || die "Install curl, coreutils and util-linux first."
  exec 8>/run/lock/mofatizi-installer.lock
  flock -n 8 || die "Another unified installer is running."
  WORK_DIR="$(mktemp -d)"
  trap 'rm -rf -- "$WORK_DIR"' EXIT
  # Validate every download before the first installer makes changes.
  for protocol in "${PENDING[@]}"; do download_installer "$protocol" "$WORK_DIR/$protocol.sh"; done
  for protocol in "${PENDING[@]}"; do
    if run_installer "$protocol" "$WORK_DIR/$protocol.sh"; then
      completed+=" $protocol"
    else
      [[ "$ACTION" == install ]] || die "$ACTION failed for $protocol."
      die "Failed: $protocol. Completed:${completed:- none}. Existing/other successful services are retained; fix the reported error before retrying. A failed child may leave a config: retry only $protocol with --reinstall and the intended domain, port and password; do not reinstall all to recover one protocol."
    fi
  done
  [[ "$ACTION" == install ]] || return 0
  info "Installation completed:${completed}. Verify public connectivity in Shadowrocket."
}
if [[ "${BASH_SOURCE[0]:-$0}" == "$0" ]]; then main "$@"; fi
