#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
readonly SCRIPT_VERSION="2026-12-19.1"
# The original pair shares ACME and password handling. VLESS uses UUIDs.
readonly -a CERT_PROTOCOLS=(trojan hysteria2)
declare -Ar REPOSITORIES=([trojan]=trojan-installer [hysteria2]=hysteria2-installer [vless]=vless-installer)
declare -Ar REVISIONS=([trojan]=1517e88a60b0dee583dd0174a3fae08a9397b0c4 [hysteria2]=9fa43b556f9a8244ce5e5280d9eee49676285ea5 [vless]=67ad55faca93192e83e33e1029121b658a6e2e6d)
declare -Ar CHECKSUMS=([trojan]=3a531fa202057e38f707c41dd3a26f9249d37c0e1bfcf53d4cf6a2d0cfc9ad43 [hysteria2]=21332da9867a2c2fb79a81b3e51c56f507b966deff5f4ff51ce8ca1e7f5d2201 [vless]=1456e5376f1e3911b5f2574ea5589e58a17b06a4484f8bdfbbc2eb4fac083eff)
declare -Ar CONFIGS=([trojan]=/etc/trojan/server.json [hysteria2]=/etc/hysteria/config.yaml [vless]=/etc/vless/config.json)
declare -Ar STATES=([trojan]=/var/lib/trojan-installer/state [hysteria2]=/var/lib/hysteria2-installer/state [vless]=/etc/systemd/system/vless.service)
TARGET=""
ACTION=install
ADD_PASS=""
ADD_UUID=""
WITH_VLESS=0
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
PHONE_CHECK=0
NO_BBR=0
NO_MASQUERADE=0
HTTPS_PORT=0
WORK_DIR=""
declare -A INPUTS=()
declare -A DOMAINS=([trojan]="" [hysteria2]="" [vless]="")
declare -A WEBROOTS=([trojan]="" [hysteria2]="" [vless]="")
declare -A PORTS=([trojan]="" [hysteria2]="" [vless]="")
declare -A VERSIONS=([trojan]=latest [hysteria2]="")
declare -A PASSWORD_FILES=([trojan]="" [hysteria2]="")
declare -a SELECTED=() PENDING=()

die() { printf 'mofatizi-installer: %s\n' "$*" >&2; exit 1; }
info() { printf '%s\n' "$*"; }
usage() {
  cat <<EOF
mofatizi-installer ${SCRIPT_VERSION}
Usage: install.sh trojan|hy2|all DOMAIN EMAIL  [--add-pass OLD1,OLD2]
       install.sh vless HOST [--port 443] [--add-uuid UUID,...]
       install.sh all DOMAIN EMAIL --with-vless [--vless-port 8443]
       install.sh trojan|hy2|vless --port PORT     Change an existing listener
       install.sh reinstall trojan|hy2|all DOMAIN EMAIL --yes [options]
       install.sh uninstall trojan|hy2|vless|all --yes [--dry-run]
       install.sh reinstall vless [HOST] --yes
       install.sh add-user vless [--add-uuid UUID,...]
       install.sh add-password trojan|hy2|all --add-pass LIST
       install.sh passwords trojan|hy2|vless|all
       install.sh check trojan|hy2|vless|all       Test installed services without changes
       install.sh check trojan --phone       Check HTTPS arrival with a unique test URL
       install.sh [install] [all|trojan|hysteria2|vless] [options]
No selection: show 1) all, 2) trojan, 3) hysteria2, 4) vless, 5) all three.

  --protocol NAME             all, trojan, hysteria2 (hy2 alias), vless
  --domain DOMAIN             Default domain for selected protocols
  --trojan-domain DOMAIN      Override Trojan domain
  --hy2-domain DOMAIN         Override Hysteria domain (--hysteria2-* also accepted)
  --email EMAIL               Certificate account email
  --acme-webroot DIR         Existing HTTP website root for selected protocols
  --trojan-acme-webroot DIR / --hysteria2-acme-webroot DIR  Override per protocol
  --port PORT                 Single protocol, default 443 on a fresh install
  --trojan-port PORT          TCP port, default 443
  --with-vless                Include VLESS when installing all
  --vless-port PORT           VLESS TCP port for all --with-vless, default 8443
  --add-uuid LIST             Import VLESS users (comma-separated UUIDs)
  --hy2-port PORT             UDP port, default 443
  --hysteria2-https-port PORT Optional TCP HTTPS page, default disabled
  --add-pass LIST            Comma-separated passwords (6-128 characters each)
  --password-stdin           Original password for a single protocol
  --password-file PATH       One password per line
  --trojan-password-file PATH / --hysteria2-password-file PATH
  --trojan-version VERSION   Default latest stable Trojan-GFW
  --hysteria2-version VERSION  Default official Hysteria version
  --no-bbr                   Skip Trojan kernel TCP BBR setup
  --no-masquerade            Omit Hysteria HTTP/3/HTTPS page
  --reinstall                Replace selected existing installs (backs up config)
  --yes                      Confirm reinstall or uninstall
  --dry-run                  Show plan; no downloads or installation
  -h, --help                 Show help

all installs missing Trojan and HY2 services. Add --with-vless for all three.
check all, passwords all and uninstall all include installed VLESS services.
Trojan/HY2 use passwords and TCP 80 for ACME. VLESS uses UUIDs and local TLS.
All single installs default to 443. HY2 uses UDP. In all mode, Trojan and
VLESS use separate TCP ports (443 and 8443), respecting saved listeners.
For an installed service, --port changes its listener in place.
EOF
}
set_target() {
  local value="$1"
  [[ "$value" != hy2 ]] || value=hysteria2
  [[ -z "$TARGET" || "$TARGET" == "$value" ]] || die "Conflicting protocol selections."
  case "$value" in all|trojan|hysteria2|vless) TARGET="$value" ;; *) die "Unknown protocol: $value" ;; esac
}
parse_args() {
  local key value
  if [[ "${1:-}" == uninstall || ( "${2:-}" == uninstall && "${1:-}" =~ ^(trojan|hy2|hysteria2|vless|all)$ ) ]]; then
    ACTION=uninstall
    (($# >= 2)) || die "Specify the protocol to uninstall."
    if [[ "$1" == uninstall ]]; then set_target "$2"; else set_target "$1"; fi
    shift 2
    for key in "$@"; do
      case "$key" in
        --yes|-y) YES=1 ;;
        --dry-run) DRY_RUN=1 ;;
        *) die "Use uninstall trojan|hy2|vless|all --yes [--dry-run]." ;;
      esac
    done
    ((YES || DRY_RUN)) || die "Uninstall removes services and configuration. Add --yes to confirm."
    return 0
  fi
  if [[ "${1:-}" == reinstall ]]; then
    REINSTALL=1
    shift
  fi
  if [[ "${1:-}" == install && "${2:-}" == vless ]]; then shift; fi
  if [[ "${1:-}" == vless && -n "${2:-}" && "$2" != -* ]]; then
    set_target vless
    DOMAIN="${2,,}"
    shift 2
  fi
  if (($# >= 3)) && [[ "$1" =~ ^(trojan|hy2|hysteria2|all)$ && "$2" != -* && "$3" != -* ]]; then
    set_target "$1"
    DOMAIN="${2,,}"
    EMAIL="$3"
    SHORT_FORM=1
    shift 3
  fi
  while (($#)); do
    key="${1/#--hy2-/--hysteria2-}"
    case "$key" in
      install|set-port|add-password|add-user|passwords|check) ACTION="$key"; shift; continue ;;
      --with-vless) WITH_VLESS=1; shift; continue ;;
      --add-uuid)
        (($# >= 2)) && [[ -n "$2" ]] || die "Provide --add-uuid UUID,..."
        ADD_UUID+="${ADD_UUID:+,}$2"
        shift 2; continue ;;
      --add-pass)
        (($# >= 2)) && [[ -n "$2" && "$2" != ,* && "$2" != *, && "$2" != *,,* &&
          "$2" != *$'\n'* && "$2" != *$'\r'* ]] || die "--add-pass 需要英文逗号分隔的非空密码。"
        ADD_PASS+="${ADD_PASS:+,}$2"
        shift 2; continue
        ;;
      all|trojan|hysteria2|hy2|vless) set_target "$key"; shift; continue ;;
      --password-stdin) PASSWORD_STDIN=1; shift; continue ;;
      --phone) PHONE_CHECK=1; shift; continue ;;
      --reinstall) REINSTALL=1; shift; continue ;;
      --yes|-y) YES=1; shift; continue ;;
      --dry-run) DRY_RUN=1; shift; continue ;;
      --no-bbr) NO_BBR=1; shift; continue ;;
      --no-masquerade) NO_MASQUERADE=1; shift; continue ;;
      --help|-h) usage; exit 0 ;;
      --protocol|--domain|--email|--acme-webroot|--trojan-acme-webroot|--hysteria2-acme-webroot|--port|--vless-port|--password-file|--trojan-domain|--hysteria2-domain|--trojan-port|--hysteria2-port|--hysteria2-https-port|--trojan-password-file|--hysteria2-password-file|--trojan-version|--hysteria2-version)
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
      --vless-port) PORTS[vless]="$value" ;;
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
  info '1: all (Trojan + Hysteria 2)'
  for i in "${!CERT_PROTOCOLS[@]}"; do printf '%s: %s\n' "$((i+2))" "${CERT_PROTOCOLS[i]}"; done
  info '4: vless'
  info '5: Trojan + Hysteria 2 + VLESS'
  prompt choice 'Select: '
  case "$choice" in
    1|all) TARGET=all ;;
    4|vless) TARGET=vless ;;
    5) TARGET=all; WITH_VLESS=1 ;;
    hy2) TARGET=hysteria2 ;;
    *)
      for i in "${!CERT_PROTOCOLS[@]}"; do
        if [[ "$choice" == "$((i+2))" || "$choice" == "${CERT_PROTOCOLS[i]}" ]]; then
          TARGET="${CERT_PROTOCOLS[i]}"; return 0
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
normalize_port() {
  local protocol="$1" port="${PORTS[$1]:-443}"
  validate_port "$port" || die "Invalid $protocol port."
  PORTS[$protocol]=$((10#$port))
  if [[ "$protocol" == trojan ]]; then
    ((PORTS[$protocol] != 80 && PORTS[$protocol] != 18080)) || die "Trojan TCP 80/18080 are reserved."
  fi
}
has_managed_state() {
  local state="${STATES[$1]}"
  [[ -f "$state" && ! -L "$state" ]] && grep -Eq '^state_version=[12]$' "$state"
}
# Read only the numeric listener. Never source config files or print credentials.
saved_tcp_port() {
  python3 -I - "${CONFIGS[$1]}" "$2" <<'PYPORT'
import json, sys
try:
    with open(sys.argv[1]) as f:
        port = json.load(f)[sys.argv[2]]
    if type(port) is not int or not 1 <= port <= 65535:
        raise ValueError()
    print(port)
except (OSError, ValueError, KeyError, TypeError):
    sys.exit("Cannot read TCP listener from " + sys.argv[1])
PYPORT
}
plan_all_tcp_ports() {
  local trojan="${PORTS[trojan]}" vless="${PORTS[vless]}" add_trojan=1 add_vless="$WITH_VLESS"
  if [[ -f "${CONFIGS[trojan]}" && "$REINSTALL" == 0 ]]; then add_trojan=0; fi
  if [[ -f "${CONFIGS[vless]}" && "$REINSTALL" == 0 ]]; then add_vless=0; fi
  (( add_trojan || add_vless )) || return 0
  (( add_vless )) || [[ -f "${CONFIGS[vless]}" ]] || return 0

  # A previously installed service keeps its port, even when installed first by itself.
  if (( ! add_trojan )); then
    trojan="$(saved_tcp_port trojan local_port)" || die "Check the existing Trojan configuration."
  fi
  if (( ! add_vless )) || [[ -z "$vless" && -f "${CONFIGS[vless]}" ]]; then
    vless="$(saved_tcp_port vless port)" || die "Check the existing VLESS configuration."
  fi
  if [[ -n "$vless" ]]; then
    validate_port "$vless" || die "Invalid VLESS port."
    vless=$((10#$vless))
  fi
  if [[ -n "$trojan" ]]; then
    validate_port "$trojan" || die "Invalid Trojan port."
    trojan=$((10#$trojan))
  elif [[ "$vless" == 443 ]]; then
    trojan=8443
  else
    trojan=443
  fi
  if [[ -z "$vless" ]]; then
    if [[ "$trojan" == 8443 ]]; then vless=443; else vless=8443; fi
  fi
  [[ "$trojan" != "$vless" ]] || die "Trojan and VLESS cannot both use TCP $trojan. Change --trojan-port or --vless-port."
  if (( add_trojan )); then PORTS[trojan]="$trojan"; fi
  if (( add_vless )); then PORTS[vless]="$vless"; fi
}
prepare_vless() {
  local host="${DOMAIN:-${DOMAINS[trojan]:-${DOMAINS[hysteria2]}}}" port="${PORTS[vless]}" existing=0
  [[ ! -f "${CONFIGS[vless]}" ]] || existing=1
  if [[ "$TARGET" == vless ]]; then
    [[ -z "$ADD_PASS$SINGLE_PASSWORD_FILE$EMAIL$ACME_WEBROOT${PASSWORD_FILES[trojan]}${PASSWORD_FILES[hysteria2]}" &&
       -z "${PORTS[trojan]}${PORTS[hysteria2]}${DOMAINS[trojan]}${DOMAINS[hysteria2]}${WEBROOTS[trojan]}${WEBROOTS[hysteria2]}" &&
       "$PASSWORD_STDIN" == 0 && "$NO_BBR" == 0 && "$NO_MASQUERADE" == 0 && "$HTTPS_PORT" == 0 &&
       "${VERSIONS[trojan]}" == latest && -z "${VERSIONS[hysteria2]}" ]] || die "VLESS uses a host and UUIDs only."
    [[ -z "$port" ]] || die "Use --port for VLESS alone."
    port="$SINGLE_PORT"
    [[ "$ACTION" != add-password ]] || die "Use add-user vless --add-uuid UUID,..."
    if [[ "$ACTION" != install ]]; then
      (( ! REINSTALL )) && [[ -z "$host" ]] || die "Unexpected VLESS installation arguments."
      [[ -z "$port" || "$ACTION" == set-port ]] || die "Use vless --port PORT."
      [[ "$ACTION" != set-port || -n "$port" ]] || die "Specify --port."
    fi
  fi
  if [[ "$ACTION" == install ]]; then
    if [[ "$TARGET" == all ]] && (( existing && ! REINSTALL )); then
      info "SKIP vless: existing configuration preserved (${CONFIGS[vless]})."
      return 0
    fi
    (( ! REINSTALL || YES || DRY_RUN )) || die "Confirm VLESS reinstall with --yes."
    if (( ! existing )); then
      [[ -n "$host" ]] || prompt host 'VLESS domain or IPv4: '
      port="${port:-443}"
    fi
    if [[ "$host" =~ ^[0-9.]+$ ]]; then
      local octet
      local -a octets
      IFS=. read -ra octets <<<"$host"
      [[ "${#octets[@]}" == 4 && "$host" != *. ]] || die "Invalid IPv4 address."
      for octet in "${octets[@]}"; do
        [[ "$octet" =~ ^(0|[1-9][0-9]{0,2})$ ]] && ((10#$octet <= 255)) || die "Invalid IPv4 address."
      done
    else
      [[ -z "$host" ]] || valid_domain "$host" || die "Invalid VLESS host."
    fi
    DOMAINS[vless]="$host"
  elif (( ! existing )); then
    if [[ -f "${STATES[vless]}" ]]; then
      [[ "$ACTION" == uninstall ]] || die "Missing ${CONFIGS[vless]}. Restore configuration or preview uninstall."
    elif [[ "$TARGET" == all || "$ACTION" == uninstall ]]; then
      return 0
    else
      die "Missing configuration: ${CONFIGS[vless]}"
    fi
  fi
  if [[ -n "$port" ]]; then
    validate_port "$port" || die "Invalid VLESS port."
    PORTS[vless]=$((10#$port))
    if [[ "$TARGET" == all ]]; then
      (( PORTS[vless] != 80 && PORTS[vless] != 18080 )) || die "TCP 80/18080 are reserved by the combined install."
      if [[ " ${PENDING[*]} " == *' hysteria2 '* && "$HTTPS_PORT" == "${PORTS[vless]}" ]]; then
        die "VLESS TCP port conflicts with another TCP listener."
      fi
    fi
  fi
  PENDING+=(vless)
}
prepare_management() {
  local protocol has_input
  (( ! REINSTALL )) || die "Do not combine a management command with --reinstall."
  if [[ "$ACTION" == set-port ]]; then
    [[ "$TARGET" != all && -n "${PORTS[$TARGET]:-}" ]] || die "Use set-port trojan|hy2 --port PORT."
  fi
  if [[ "$TARGET" == all && -n "$DOMAIN" ]]; then
    die "Omit --domain to read each installed domain, or use --trojan-domain and --hy2-domain."
  fi
  for protocol in "${SELECTED[@]}"; do
    if [[ -n "${PORTS[$protocol]}" ]]; then
      [[ "$ACTION" == set-port || "$ACTION" == add-password ]] || die "Use set-port to change a listener."
      [[ "$TARGET" != all ]] || die "Change one listener at a time."
      normalize_port "$protocol"
    fi
    has_input="$ADD_PASS${PASSWORD_FILES[$protocol]}"
    if [[ "$ACTION" == add-password && -z "$has_input" && "$PASSWORD_STDIN" == 0 ]]; then
      die "Provide passwords for $protocol with --add-pass or a password file."
    fi
    if [[ ( "$ACTION" == passwords || "$ACTION" == check ) && ( -n "$has_input" || "$PASSWORD_STDIN" == 1 ) ]]; then
      die "Use add-password to import passwords."
    fi
    if [[ ! -f "${CONFIGS[$protocol]}" ]]; then
      # A failed install or manual config deletion can leave services and timers.
      if has_managed_state "$protocol"; then
        if [[ "$ACTION" == uninstall ]]; then
          info "Found $protocol installer state without configuration: ${STATES[$protocol]}."
          PENDING+=("$protocol")
          continue
        fi
        die "Incomplete $protocol installation: missing ${CONFIGS[$protocol]}. Restore the configuration or use uninstall $protocol --dry-run to review cleanup."
      fi
      if [[ "$ACTION" == uninstall || ( "$TARGET" == all && ( "$ACTION" == passwords || "$ACTION" == check ) ) ]]; then
        info "SKIP $protocol: no configuration at ${CONFIGS[$protocol]}."
        continue
      fi
      die "Missing configuration: ${CONFIGS[$protocol]}"
    fi
    [[ -n "${DOMAINS[$protocol]}" ]] || DOMAINS[$protocol]="$DOMAIN"
    read_password_input "$protocol"
    PENDING+=("$protocol")
  done
  if [[ "$TARGET" == all && "$ACTION" != add-password ]]; then prepare_vless; fi
  if [[ "$ACTION" != uninstall && ${#PENDING[@]} == 0 ]]; then die "No installed configurations found."; fi
}
prepare_plan() {
  local protocol other
  if ((PHONE_CHECK)) && [[ "$ACTION" != check || "$TARGET" != trojan ]]; then
    die "Use check trojan --phone."
  fi
  if ((WITH_VLESS)); then
    [[ "$TARGET" == all && "$ACTION" == install ]] || die "Use all DOMAIN EMAIL --with-vless."
  else
    [[ -z "${PORTS[vless]}" ]] || die "--vless-port needs all --with-vless."
  fi
  if [[ -n "$ADD_UUID" ]]; then
    local id='[a-fA-F0-9]{8}(-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}'
    [[ "$ACTION" =~ ^(install|add-user)$ && ( "$TARGET" == vless || "$WITH_VLESS" == 1 ) &&
       "$ADD_UUID" =~ ^${id}(,${id})*$ && "$ADD_UUID" != *00000000-0000-0000-0000-000000000000* ]] ||
       die "Use --add-uuid with VLESS and valid comma-separated UUIDs."
  fi
  if [[ "$TARGET" == vless ]]; then prepare_vless; return 0; fi
  [[ "$ACTION" != add-user ]] || die "Use add-user vless."
  if ((SHORT_FORM)); then
    [[ -n "$DOMAIN" && -n "$EMAIL" ]] || die "Domain and email are required."
  fi
  [[ -z "$ADD_PASS" || "$PASSWORD_STDIN" == 0 ]] || die "Choose one password source."
  if [[ "$TARGET" == all ]]; then
    SELECTED=("${CERT_PROTOCOLS[@]}")
    [[ -z "$SINGLE_PORT" ]] || die "For all, use --trojan-port and --hy2-port."
    (( ! PASSWORD_STDIN )) || die "For all, use --add-pass or password files."
  else
    SELECTED=("$TARGET")
    for other in "${CERT_PROTOCOLS[@]}"; do
      [[ "$other" == "$TARGET" || -z "${PASSWORD_FILES[$other]}${PORTS[$other]}${DOMAINS[$other]}${WEBROOTS[$other]}" ]] ||
        die "Options for $other do not apply to $TARGET."
    done
    if [[ -n "$SINGLE_PORT" ]]; then
      [[ -z "${PORTS[$TARGET]}" ]] || die "Specify the port only once."
      PORTS[$TARGET]="$SINGLE_PORT"
    fi
  fi
  for protocol in "${SELECTED[@]}"; do
    if [[ -n "$SINGLE_PASSWORD_FILE" ]]; then
      [[ -z "${PASSWORD_FILES[$protocol]}" ]] || die "Choose one password file."
      PASSWORD_FILES[$protocol]="$SINGLE_PASSWORD_FILE"
    fi
    [[ "$PASSWORD_STDIN" == 0 && -z "$ADD_PASS" ]] || [[ -z "${PASSWORD_FILES[$protocol]}" ]] || die "Choose one password source."
  done
  # Keep explicit port changes distinct from the default for fresh installs.
  if [[ "$ACTION" == install && "$TARGET" != all && -f "${CONFIGS[$TARGET]}" && "$REINSTALL" == 0 ]]; then
    if [[ -n "${PORTS[$TARGET]}" ]]; then
      ACTION=set-port
    elif [[ -n "$ADD_PASS" ]]; then
      ACTION=add-password
    elif ((SHORT_FORM)) && [[ -z "${PASSWORD_FILES[$TARGET]}" && "$PASSWORD_STDIN" == 0 ]]; then
      ACTION=passwords
    fi
    # A repeated install must export the existing identity, even if the input changed.
    DOMAIN=""
    DOMAINS[$TARGET]=""
  fi
  if [[ "$ACTION" != install ]]; then
    prepare_management
    return 0
  fi
  if [[ "$TARGET" == all ]]; then plan_all_tcp_ports; fi
  for protocol in "${SELECTED[@]}"; do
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
    normalize_port "$protocol"
    if [[ "$protocol" == trojan ]]; then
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
      if [[ "$protocol" == hysteria2 && "${PENDING[0]}" == trojan ]]; then
        prompt value "hysteria2 domain [${DOMAINS[trojan]}]: "
        value="${value:-${DOMAINS[trojan]}}"
      else
        prompt value "$protocol domain: "
      fi
      DOMAINS[$protocol]="${value,,}"
    fi
    valid_domain "${DOMAINS[$protocol]}" || die "Invalid $protocol domain."
    read_password_input "$protocol"
  done
  if (( WITH_VLESS )); then prepare_vless; fi
  [[ " ${PENDING[*]} " == *' trojan '* || " ${PENDING[*]} " == *' hysteria2 '* ]] || return 0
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
# Use the pinned child in its own shell so its globals and traps stay isolated.
# Credentials never leave the child process tree or appear in diagnostic output.
check_service() {
  bash -s -- "$1" "$2" "$3" "${4:-0}" <<'CHECK'
set -Eeuo pipefail
source "$1"
protocol="$2"
DOMAIN="$3"
for metadata in "$STATE_FILE" "$RENEW_SCRIPT"; do
  if [[ -z "$DOMAIN" && -f "$metadata" ]]; then
    DOMAIN="$(sed -n 's/^domain=//p' "$metadata" | head -n1)"
  fi
done
systemctl is-active --quiet "$SERVICE" || die "$SERVICE 未运行，请检查 systemctl status $SERVICE。"
if [[ "$protocol" == trojan ]]; then
  valid_domain "$DOMAIN" || die "无法识别域名，请提供 --domain。"
  load_installed_port
  port_ready || die "$SERVICE 没有监听 TCP $PORT。"
  info "OK $SERVICE TCP $PORT"
  timeout 10 openssl s_client -connect "127.0.0.1:$PORT" -servername "$DOMAIN" \
    -verify_hostname "$DOMAIN" -verify_return_error -alpn h2,http/1.1 -brief </dev/null >/dev/null 2>&1 ||
    die "本机 TLS 握手失败，请检查 $DOMAIN 的证书、证书链和系统时间。"
  info "OK TLS $DOMAIN"
  if [[ "$4" == 1 ]]; then
    # Verify logging with a separate local request before interpreting a missing phone request.
    systemctl is-active --quiet "$FALLBACK_SERVICE" || die "回落网页服务未运行。"
    started="$(date +%s)"
    token="$(openssl rand -hex 8)"
    url="https://$DOMAIN:$PORT/?mft=$token"
    status="$(curl -q -sS --noproxy '*' --max-time 8 --resolve "$DOMAIN:$PORT:127.0.0.1" \
      -o /dev/null -w '%{http_code}' "$url-local")" || die "本机 HTTPS 回落测试失败。"
    [[ "$status" == 200 ]] || die "本机回落网页返回 HTTP $status，请检查 $FALLBACK_SERVICE。"
    log_status() {
      journalctl --no-pager -o cat -u "$FALLBACK_SERVICE" --since "@$started" |
        awk -v query="/?mft=$1" '$2=="-" && $3=="-" && $6=="\"GET" && $7==query && $9~/^[0-9][0-9][0-9]$/ {code=$9} END {print code}'
    }
    for attempt in 1 2 3; do
      [[ "$(log_status "$token-local")" == 200 ]] && break
      ((attempt < 3)) || die "本机 HTTPS 正常，但无法验证网页日志，无法判断手机请求。"
      sleep 1
    done
    info "OK 本机 HTTPS 200。关闭手机 VPN，60 秒内用手机浏览器打开以下测试地址："
    info "$url"
    if [[ -t 1 ]] && command -v qrencode >/dev/null; then
      printf '%s' "$url" | qrencode -t UTF8 -m 2 || true
    fi
    for ((attempt=0; attempt<30; attempt++)); do
      sleep 2
      status="$(log_status "$token")" || die "无法读取网页日志。"
      if [[ -n "$status" ]]; then
        info "测试请求到达回落网页，服务端记录 HTTP $status。请在手机核对页面是否显示。"
        [[ "$status" == 200 ]] && exit 0
        exit 1
      fi
    done
    die "未看到本次手机测试的 HTTP 请求。请核对 DNS、网络路径和 TLS 握手。"
  fi
  STATIC_PAGE=0
  probe=local_selftest
else
  is_valid_domain "$DOMAIN" || die "无法识别域名，请提供 --domain。"
  load_installed_ports
  service_port_is_listening || die "$SERVICE 没有监听 UDP $PORT。"
  info "OK $SERVICE UDP $PORT ($DOMAIN)"
  NO_MASQUERADE=1
  probe=local_connection_selftest
fi
saved="$(installed_passwords)" || die "无法读取密码配置。"
mapfile -t entries <<<"$saved"
validate_passwords "${entries[@]}"
index=0
for PASSWORD in "${PASSWORDS[@]}"; do
  ((index+=1))
  if ! "$probe" >/dev/null 2>&1; then
    code="$(curl -q -s --noproxy '*' --max-time 10 -o /dev/null -w '%{http_code}' https://www.google.com/generate_204)" || code=000
    [[ "$code" == 204 ]] || die "VM 直连 Google 204 也失败（HTTP $code），请检查 DNS 和出站网络。"
    die "VM 直连正常，密码 #$index 的本机代理测试失败。请检查认证、转发和运行中的配置。"
  fi
  info "OK 密码 #$index 本机认证及代理出站 HTTP 204"
done
info "本机自检通过。公网入站及客户端连接需从外部验证。"
CHECK
}
run_installer() {
  local protocol="$1" script="$2"
  local credentials="${INPUTS[$1]:-}"
  local -a args=("$ACTION")
  if [[ "$protocol" == vless ]]; then
    if [[ "$ACTION" == install ]]; then
      (( ! REINSTALL )) || args=(reinstall --yes)
      [[ -z "${DOMAINS[vless]}" ]] || args+=(--domain "${DOMAINS[vless]}")
    elif [[ "$ACTION" == uninstall ]]; then
      args+=(--yes)
    fi
    [[ -z "${PORTS[vless]}" ]] || args+=(--port "${PORTS[vless]}")
    [[ -z "$ADD_UUID" ]] || args+=(--add-uuid "$ADD_UUID")
    bash "$script" "${args[@]}"
    return $?
  fi
  if [[ "$ACTION" == check ]]; then
    check_service "$script" "$protocol" "${DOMAINS[$protocol]}" "$PHONE_CHECK"
    return $?
  fi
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
    if (( SHORT_FORM || ! REINSTALL || YES )); then args+=(--non-interactive); fi
    (( ! YES )) || args+=(--yes)
  elif [[ "$ACTION" == uninstall ]]; then
    args+=(--yes)
  else
    [[ -z "${PORTS[$protocol]}" ]] || args+=(--port "${PORTS[$protocol]}")
    [[ -z "${DOMAINS[$protocol]}" ]] || args+=(--domain "${DOMAINS[$protocol]}")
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
  local protocol completed="" failed=""
  for protocol in "${PENDING[@]}"; do
    if [[ "$ACTION" != install ]]; then
      info "$ACTION $protocol: ${CONFIGS[$protocol]}${PORTS[$protocol]:+ port=${PORTS[$protocol]}}"
      continue
    fi
    info "INSTALL $protocol: domain=${DOMAINS[$protocol]:-(saved)} port=${PORTS[$protocol]:-(saved)}"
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
    elif [[ "$ACTION" == check ]]; then
      failed+=" $protocol"
    else
      [[ "$protocol" != vless ]] || die "VLESS $ACTION failed. Completed:${completed:- none}. Check the error above."
      [[ "$ACTION" == install ]] || die "$ACTION failed for $protocol. Completed:${completed:- none}."
      die "Failed: $protocol. Completed:${completed:- none}. Existing/other successful services are retained; fix the reported error before retrying. A failed child may leave a config: retry only $protocol with --reinstall and the intended domain, port and password; do not reinstall all to recover one protocol."
    fi
  done
  [[ -z "$failed" ]] || die "Checks failed:$failed"
  if [[ "$ACTION" == uninstall ]]; then info "Uninstalled:${completed}."; return 0; fi
  [[ "$ACTION" == install ]] || return 0
  info "Installation completed:${completed}. Verify public connectivity in Shadowrocket."
  if [[ "$TARGET" == all ]]; then
    for protocol in "${PENDING[@]}"; do
      if [[ "$protocol" == vless ]]; then info "vless: ${CONFIGS[vless]}  /etc/vless/links.txt"; continue; fi
      info "$protocol: ${CONFIGS[$protocol]}  /root/$protocol-${DOMAINS[$protocol]}.txt"
    done
    info "Refresh all links and QR codes: curl -fsSL https://raw.githubusercontent.com/sxmad/mofatizi-installer/main/install.sh | sudo bash -s -- passwords all"
  fi
}
if [[ "${BASH_SOURCE[0]:-$0}" == "$0" ]]; then main "$@"; fi
