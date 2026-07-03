#!/usr/bin/env bash
set -Eeuo pipefail

APP_NAME="socks5-onekey"
CONFIG_DIR="/etc/socks5-onekey"
DANTED_CONFIG="/etc/danted.conf"
CREDENTIAL_FILE="${CONFIG_DIR}/credentials"
MANAGED_USER_FILE="${CONFIG_DIR}/managed-user"
ORIGINAL_CONFIG="${CONFIG_DIR}/original-danted.conf"

PORT="1080"
LISTEN_ADDR="0.0.0.0"
ALLOW_CIDR="0.0.0.0/0"
PROXY_USER="socks5proxy"
PROXY_PASS=""
PUBLIC_HOST=""
EXTERNAL_IFACE=""
NO_FIREWALL="0"
ALLOW_PRIVATE_DEST="0"
MODE="install"

die() {
    printf 'ERROR: %s\n' "$*" >&2
    exit 1
}

info() {
    printf '[%s] %s\n' "$APP_NAME" "$*"
}

usage() {
    cat <<'EOF'
Usage:
  install.sh [options]
  install.sh --show
  install.sh --uninstall

Options:
  --port PORT              SOCKS5 listen port. Default: 1080
  --user USER              Linux user used for SOCKS5 auth. Default: socks5proxy
  --password PASSWORD      SOCKS5 password. Default: generated random password
  --listen ADDR            Listen address. Default: 0.0.0.0
  --allow-cidr CIDR        Client source CIDR allowed to connect. Default: 0.0.0.0/0
  --host HOST              Public host/IP printed in the final connection string
  --external IFACE         Outbound network interface. Default: auto-detected
  --allow-private-dest     Allow proxying to private/link-local destination networks
  --no-firewall            Do not add port rules to active ufw/firewalld
  --show                   Show saved SOCKS5 connection details
  --uninstall              Stop service and restore/remove files managed by this script
  -h, --help               Show this help

Examples:
  bash install.sh
  bash install.sh --port 10808 --user myproxy
  bash install.sh --allow-cidr 203.0.113.10/32
EOF
}

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --port)
                [ "$#" -ge 2 ] || die "--port requires a value"
                PORT="${2:-}"
                shift 2
                ;;
            --user)
                [ "$#" -ge 2 ] || die "--user requires a value"
                PROXY_USER="${2:-}"
                shift 2
                ;;
            --password)
                [ "$#" -ge 2 ] || die "--password requires a value"
                PROXY_PASS="${2:-}"
                shift 2
                ;;
            --listen)
                [ "$#" -ge 2 ] || die "--listen requires a value"
                LISTEN_ADDR="${2:-}"
                shift 2
                ;;
            --allow-cidr)
                [ "$#" -ge 2 ] || die "--allow-cidr requires a value"
                ALLOW_CIDR="${2:-}"
                shift 2
                ;;
            --host)
                [ "$#" -ge 2 ] || die "--host requires a value"
                PUBLIC_HOST="${2:-}"
                shift 2
                ;;
            --external)
                [ "$#" -ge 2 ] || die "--external requires a value"
                EXTERNAL_IFACE="${2:-}"
                shift 2
                ;;
            --allow-private-dest)
                ALLOW_PRIVATE_DEST="1"
                shift
                ;;
            --no-firewall)
                NO_FIREWALL="1"
                shift
                ;;
            --show)
                MODE="show"
                shift
                ;;
            --uninstall)
                MODE="uninstall"
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                die "unknown option: $1"
                ;;
        esac
    done
}

require_root() {
    if [ "${EUID:-$(id -u)}" -ne 0 ]; then
        die "please run as root, for example: curl -fsSL <url> | sudo bash"
    fi
}

validate_inputs() {
    [[ "$PORT" =~ ^[0-9]+$ ]] || die "--port must be a number"
    [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || die "--port must be between 1 and 65535"

    [[ "$PROXY_USER" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || die "--user must match: ^[a-z_][a-z0-9_-]{0,31}$"

    [ -n "$LISTEN_ADDR" ] || die "--listen cannot be empty"
    [ -n "$ALLOW_CIDR" ] || die "--allow-cidr cannot be empty"

    if [ -n "$PROXY_PASS" ]; then
        case "$PROXY_PASS" in
            *$'\n'*|*:*)
                die "--password cannot contain newline or colon"
                ;;
        esac
    fi
}

install_packages() {
    if command -v apt-get >/dev/null 2>&1; then
        export DEBIAN_FRONTEND=noninteractive
        info "installing packages with apt"
        apt-get update
        apt-get install -y dante-server curl ca-certificates iproute2 openssl passwd
        return
    fi

    die "unsupported OS: this installer currently supports Debian/Ubuntu systems with apt-get"
}

generate_password() {
    if [ -z "$PROXY_PASS" ]; then
        PROXY_PASS="$(openssl rand -hex 16)"
    fi
}

detect_external_iface() {
    if [ -n "$EXTERNAL_IFACE" ]; then
        return
    fi

    EXTERNAL_IFACE="$(ip route get 1.1.1.1 2>/dev/null | awk '{for (i = 1; i <= NF; i++) if ($i == "dev") {print $(i + 1); exit}}')"
    [ -n "$EXTERNAL_IFACE" ] || die "failed to detect outbound network interface; pass --external IFACE"
}

detect_public_host() {
    if [ -n "$PUBLIC_HOST" ]; then
        return
    fi

    PUBLIC_HOST="$(curl -4fsS --max-time 5 https://api.ipify.org 2>/dev/null || true)"
    if [ -z "$PUBLIC_HOST" ]; then
        PUBLIC_HOST="$(ip route get 1.1.1.1 2>/dev/null | awk '{for (i = 1; i <= NF; i++) if ($i == "src") {print $(i + 1); exit}}')"
    fi

    [ -n "$PUBLIC_HOST" ] || PUBLIC_HOST="<server-ip>"
}

url_encode() {
    local LC_ALL=C
    local raw="$1"
    local out=""
    local char=""
    local encoded=""
    local i

    for ((i = 0; i < ${#raw}; i++)); do
        char="${raw:i:1}"
        case "$char" in
            [a-zA-Z0-9.~_-])
                out+="$char"
                ;;
            *)
                printf -v encoded '%%%02X' "'$char"
                out+="$encoded"
                ;;
        esac
    done

    printf '%s' "$out"
}

ensure_config_dir() {
    install -d -m 700 "$CONFIG_DIR"
}

create_or_update_proxy_user() {
    local nologin
    nologin="$(command -v nologin || true)"
    [ -n "$nologin" ] || nologin="/usr/sbin/nologin"

    if id "$PROXY_USER" >/dev/null 2>&1; then
        if [ ! -f "$MANAGED_USER_FILE" ] || ! grep -qx "$PROXY_USER" "$MANAGED_USER_FILE"; then
            die "Linux user '$PROXY_USER' already exists and is not managed by this installer; pass --user with a new name"
        fi
        info "updating password for managed user $PROXY_USER"
    else
        info "creating auth-only Linux user $PROXY_USER"
        useradd -M -s "$nologin" "$PROXY_USER"
    fi

    printf '%s:%s\n' "$PROXY_USER" "$PROXY_PASS" | chpasswd
    printf '%s\n' "$PROXY_USER" > "$MANAGED_USER_FILE"
    chmod 600 "$MANAGED_USER_FILE"
}

backup_existing_config() {
    if [ -f "$DANTED_CONFIG" ] && [ ! -f "$ORIGINAL_CONFIG" ]; then
        cp -a "$DANTED_CONFIG" "$ORIGINAL_CONFIG"
        chmod 600 "$ORIGINAL_CONFIG" || true
    fi
}

write_danted_config() {
    local tmp_config
    tmp_config="$(mktemp)"

    {
        printf 'logoutput: syslog\n'
        printf 'internal: %s port = %s\n' "$LISTEN_ADDR" "$PORT"
        printf 'external: %s\n\n' "$EXTERNAL_IFACE"
        printf 'socksmethod: username\n'
        printf 'clientmethod: none\n\n'
        printf 'user.privileged: root\n'
        printf 'user.unprivileged: nobody\n'
        printf 'user.libwrap: nobody\n\n'
        printf 'client pass {\n'
        printf '    from: %s to: 0.0.0.0/0\n' "$ALLOW_CIDR"
        printf '    log: connect disconnect error\n'
        printf '}\n\n'

        if [ "$ALLOW_PRIVATE_DEST" != "1" ]; then
            printf 'socks block {\n'
            printf '    from: 0.0.0.0/0 to: 127.0.0.0/8\n'
            printf '    log: connect error\n'
            printf '}\n\n'
            printf 'socks block {\n'
            printf '    from: 0.0.0.0/0 to: 10.0.0.0/8\n'
            printf '    log: connect error\n'
            printf '}\n\n'
            printf 'socks block {\n'
            printf '    from: 0.0.0.0/0 to: 172.16.0.0/12\n'
            printf '    log: connect error\n'
            printf '}\n\n'
            printf 'socks block {\n'
            printf '    from: 0.0.0.0/0 to: 192.168.0.0/16\n'
            printf '    log: connect error\n'
            printf '}\n\n'
            printf 'socks block {\n'
            printf '    from: 0.0.0.0/0 to: 169.254.0.0/16\n'
            printf '    log: connect error\n'
            printf '}\n\n'
        fi

        printf 'socks pass {\n'
        printf '    from: %s to: 0.0.0.0/0\n' "$ALLOW_CIDR"
        printf '    command: connect\n'
        printf '    protocol: tcp\n'
        printf '    socksmethod: username\n'
        printf '    log: connect disconnect error\n'
        printf '}\n'
    } > "$tmp_config"

    install -m 644 "$tmp_config" "$DANTED_CONFIG"
    rm -f "$tmp_config"
}

save_credentials() {
    local encoded_user
    local encoded_pass
    local socks5_link

    encoded_user="$(url_encode "$PROXY_USER")"
    encoded_pass="$(url_encode "$PROXY_PASS")"
    socks5_link="socks5://${encoded_user}:${encoded_pass}@${PUBLIC_HOST}:${PORT}"

    umask 077
    {
        printf 'SOCKS5_HOST=%s\n' "$PUBLIC_HOST"
        printf 'SOCKS5_PORT=%s\n' "$PORT"
        printf 'SOCKS5_USER=%s\n' "$PROXY_USER"
        printf 'SOCKS5_PASSWORD=%s\n' "$PROXY_PASS"
        printf 'SOCKS5_LINK=%s\n' "$socks5_link"
        printf 'SOCKS5_URI=%s\n' "$socks5_link"
        printf 'DANTED_CONFIG=%s\n' "$DANTED_CONFIG"
    } > "$CREDENTIAL_FILE"
    chmod 600 "$CREDENTIAL_FILE"
}

open_firewall_port() {
    if [ "$NO_FIREWALL" = "1" ]; then
        info "skipping firewall changes"
        return
    fi

    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q '^Status: active'; then
        info "allowing tcp/$PORT in ufw"
        ufw allow "${PORT}/tcp"
    fi

    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        info "allowing tcp/$PORT in firewalld"
        firewall-cmd --permanent --add-port="${PORT}/tcp"
        firewall-cmd --reload
    fi
}

use_systemctl() {
    command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]
}

restart_service() {
    if use_systemctl; then
        systemctl enable danted >/dev/null
        systemctl restart danted
        sleep 1
        if ! systemctl is-active --quiet danted; then
            journalctl -u danted -n 60 --no-pager >&2 || true
            die "danted failed to start"
        fi
        return
    fi

    service danted restart
}

show_credentials() {
    if [ ! -f "$CREDENTIAL_FILE" ]; then
        die "no saved credentials found at $CREDENTIAL_FILE"
    fi

    printf '\nSOCKS5 connection details:\n'
    awk -F= '/^SOCKS5_/ {key = $1; sub(/^[^=]*=/, "", $0); printf "  %s: %s\n", key, $0}' "$CREDENTIAL_FILE"
    printf '\nService:\n'
    if use_systemctl; then
        systemctl --no-pager --full status danted | sed -n '1,12p' || true
    else
        service danted status || true
    fi
}

uninstall_all() {
    local managed_user=""

    if [ -f "$MANAGED_USER_FILE" ]; then
        managed_user="$(sed -n '1p' "$MANAGED_USER_FILE")"
    fi

    if use_systemctl; then
        systemctl stop danted >/dev/null 2>&1 || true
        systemctl disable danted >/dev/null 2>&1 || true
    else
        service danted stop >/dev/null 2>&1 || true
    fi

    if [ -f "$ORIGINAL_CONFIG" ]; then
        cp -a "$ORIGINAL_CONFIG" "$DANTED_CONFIG"
    else
        rm -f "$DANTED_CONFIG"
    fi

    if [ -n "$managed_user" ] && id "$managed_user" >/dev/null 2>&1; then
        userdel "$managed_user" >/dev/null 2>&1 || true
    fi

    rm -rf "$CONFIG_DIR"
    info "uninstalled files managed by this installer"
}

install_all() {
    require_root
    validate_inputs
    install_packages
    generate_password
    detect_external_iface
    detect_public_host
    ensure_config_dir
    create_or_update_proxy_user
    backup_existing_config
    write_danted_config
    save_credentials
    open_firewall_port
    restart_service
    show_credentials
}

main() {
    parse_args "$@"

    case "$MODE" in
        install)
            install_all
            ;;
        show)
            require_root
            show_credentials
            ;;
        uninstall)
            require_root
            uninstall_all
            ;;
        *)
            die "invalid mode: $MODE"
            ;;
    esac
}

main "$@"
