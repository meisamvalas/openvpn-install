#!/usr/bin/env bash
# Install the optional, authenticated HTTPS MCP endpoint on the OpenVPN VPS.
set -euo pipefail

BRANCH="feature/personal-openvpn-manager"
APP_DIR="/opt/openvpn-personal-manager-mcp"
CERTBOT_DIR="/opt/openvpn-mcp-certbot"
SERVICE_USER="openvpn-mcp"
ENV_FILE="/etc/openvpn-manager-mcp.env"
CREDENTIAL_FILE="/root/openvpn-mcp-client.txt"
PUBLIC_PORT="8443"
CERT_NAME="openvpn-mcp-ip"
CERT_DIR="/etc/letsencrypt/live/$CERT_NAME"

[[ "$(id -u)" -eq 0 ]] || { echo "Run as root: sudo bash mcp-server/install.sh" >&2; exit 1; }
[[ -f /etc/openvpn/server/server.conf ]] || { echo "OpenVPN must be installed before MCP." >&2; exit 1; }
command -v systemctl >/dev/null || { echo "systemd is required." >&2; exit 1; }
command -v python3 >/dev/null || { echo "Python 3 is required." >&2; exit 1; }
python3 -c 'import sys; raise SystemExit(0 if sys.version_info >= (3,10) else 1)' || { echo "Python 3.10+ is required." >&2; exit 1; }
for cmd in ss openssl; do command -v "$cmd" >/dev/null || { echo "Required command missing: $cmd" >&2; exit 1; }; done
command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || { echo "curl or wget is required." >&2; exit 1; }

if ! command -v sudo >/dev/null 2>&1 || ! command -v visudo >/dev/null 2>&1; then
  . /etc/os-release
  case "${ID:-}" in
    ubuntu|debian) apt-get update && apt-get install -y sudo ;;
    fedora|rhel|centos|rocky|almalinux|amzn) dnf install -y sudo || yum install -y sudo ;;
    opensuse*|sles) zypper --non-interactive install sudo ;;
    *) echo "Install sudo/visudo before installing MCP." >&2; exit 1 ;;
  esac
fi

if ss -ltnH 'sport = :80' 2>/dev/null | grep -q .; then
  echo "TCP port 80 is already in use. The IP certificate HTTP-01 challenge needs this port." >&2
  echo "No existing web service will be stopped or reconfigured by this installer." >&2
  exit 1
fi
if ss -ltnH "sport = :$PUBLIC_PORT" 2>/dev/null | grep -q .; then
  echo "TCP port $PUBLIC_PORT is already in use; choose another port before installing MCP." >&2
  exit 1
fi

if command -v curl >/dev/null 2>&1; then
  PUBLIC_IP="$(curl -4fsS --max-time 10 https://api.ipify.org || true)"
else
  PUBLIC_IP="$(wget -qO- --timeout=10 https://api.ipify.org || true)"
fi
if [[ -z "$PUBLIC_IP" ]]; then
  read -rp "Enter this VPS public IPv4 address: " PUBLIC_IP
fi
python3 - "$PUBLIC_IP" <<'PY'
import ipaddress, sys
try:
    address = ipaddress.ip_address(sys.argv[1])
except ValueError:
    raise SystemExit("A valid public IPv4 address is required.")
if not isinstance(address, ipaddress.IPv4Address) or address.is_private or address.is_loopback or address.is_link_local:
    raise SystemExit("The address must be a public IPv4 address.")
PY

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
ARCHIVE="$TMP_DIR/source.tar.gz"
if command -v curl >/dev/null 2>&1; then
  curl -fsSL "https://codeload.github.com/meisamvalas/openvpn-install/tar.gz/refs/heads/$BRANCH" -o "$ARCHIVE"
else
  wget -qO "$ARCHIVE" "https://codeload.github.com/meisamvalas/openvpn-install/tar.gz/refs/heads/$BRANCH"
fi
mkdir -p "$TMP_DIR/source"
tar -xzf "$ARCHIVE" -C "$TMP_DIR/source" --strip-components=1
[[ -f "$TMP_DIR/source/mcp-server/pyproject.toml" ]] || { echo "MCP source archive is incomplete." >&2; exit 1; }

id "$SERVICE_USER" >/dev/null 2>&1 || useradd --system --user-group --home-dir /var/lib/openvpn-manager-mcp --create-home --shell /usr/sbin/nologin "$SERVICE_USER"
SUPPLEMENTARY_GROUP_SETTING=""
if getent group adm >/dev/null 2>&1; then
  usermod -a -G adm "$SERVICE_USER"
  SUPPLEMENTARY_GROUP_SETTING="SupplementaryGroups=adm"
fi
install -d -o root -g root -m 0755 "$APP_DIR"
cp -a "$TMP_DIR/source/mcp-server/." "$APP_DIR/"
python3 -m venv "$APP_DIR/.venv"
"$APP_DIR/.venv/bin/python" -m pip install --upgrade pip
"$APP_DIR/.venv/bin/pip" install "$APP_DIR"
chown -R root:root "$APP_DIR"

install -d -o root -g root -m 0755 /usr/local/sbin /usr/local/bin
install -m 0755 "$TMP_DIR/source/mcp-server/openvpn-mcp-action" /usr/local/sbin/openvpn-mcp-action
install -m 0755 "$TMP_DIR/source/openvpn-install.sh" /usr/local/bin/openvpn-install.sh

cat > /etc/sudoers.d/openvpn-manager-mcp <<'SUDOERS'
openvpn-mcp ALL=(root) NOPASSWD: /usr/local/sbin/openvpn-mcp-action
SUDOERS
chmod 0440 /etc/sudoers.d/openvpn-manager-mcp
if command -v visudo >/dev/null 2>&1; then
  visudo -cf /etc/sudoers.d/openvpn-manager-mcp >/dev/null
else
  echo "visudo is required to validate the MCP sudo rule." >&2
  exit 1
fi

# Certbot 5.4+ supports public IP SANs with the shortlived profile.
python3 -m venv "$CERTBOT_DIR"
"$CERTBOT_DIR/bin/python" -m pip install --upgrade pip
"$CERTBOT_DIR/bin/pip" install 'certbot>=5.4,<6'
CERTBOT="$CERTBOT_DIR/bin/certbot"
"$CERTBOT" --version

if [[ ! -s "$CERT_DIR/fullchain.pem" || ! -s "$CERT_DIR/privkey.pem" ]]; then
  echo "Requesting a publicly trusted six-day TLS certificate for $PUBLIC_IP."
  "$CERTBOT" certonly --standalone --http-01-port 80 --preferred-profile shortlived \
    --ip-address "$PUBLIC_IP" --cert-name "$CERT_NAME" --key-type ecdsa \
    --agree-tos --register-unsafely-without-email --non-interactive
else
  openssl x509 -in "$CERT_DIR/fullchain.pem" -noout -checkend 86400 >/dev/null || {
    "$CERTBOT" renew --cert-name "$CERT_NAME" --force-renewal
  }
fi
openssl x509 -in "$CERT_DIR/fullchain.pem" -noout -checkip "$PUBLIC_IP" >/dev/null || {
  echo "Issued certificate does not contain the expected IP SAN." >&2
  exit 1
}

# Certbot keeps private keys root-only. Copy a dedicated group-readable runtime
# key so only the unprivileged MCP service group can read it.
TLS_DIR="/etc/openvpn-manager-mcp/tls"
install -d -o root -g "$SERVICE_USER" -m 0750 "$TLS_DIR"
install -o root -g "$SERVICE_USER" -m 0640 "$CERT_DIR/privkey.pem" "$TLS_DIR/privkey.pem.new"
install -o root -g "$SERVICE_USER" -m 0644 "$CERT_DIR/fullchain.pem" "$TLS_DIR/fullchain.pem.new"
mv -f "$TLS_DIR/privkey.pem.new" "$TLS_DIR/privkey.pem"
mv -f "$TLS_DIR/fullchain.pem.new" "$TLS_DIR/fullchain.pem"

TOKEN="$(python3 -c 'import secrets; print(secrets.token_urlsafe(48))')"
cat > "$ENV_FILE" <<EOF
OPENVPN_MCP_BEARER_TOKEN=$TOKEN
OPENVPN_MCP_ALLOWED_HOSTS=$PUBLIC_IP:$PUBLIC_PORT
OPENVPN_MCP_ALLOWED_ORIGINS=
OPENVPN_MCP_PORT=$PUBLIC_PORT
OPENVPN_MCP_TLS_CERT=$TLS_DIR/fullchain.pem
OPENVPN_MCP_TLS_KEY=$TLS_DIR/privkey.pem
OPENVPN_MCP_ENABLE_VPS_WRITES=false
EOF
chown root:"$SERVICE_USER" "$ENV_FILE"
chmod 0640 "$ENV_FILE"

cat > /usr/local/sbin/openvpn-mcp-cert-deploy <<HOOK
#!/usr/bin/env bash
set -euo pipefail
LINEAGE="\${RENEWED_LINEAGE:-$CERT_DIR}"
install -o root -g $SERVICE_USER -m 0640 "\$LINEAGE/privkey.pem" "$TLS_DIR/privkey.pem.new"
install -o root -g $SERVICE_USER -m 0644 "\$LINEAGE/fullchain.pem" "$TLS_DIR/fullchain.pem.new"
mv -f "$TLS_DIR/privkey.pem.new" "$TLS_DIR/privkey.pem"
mv -f "$TLS_DIR/fullchain.pem.new" "$TLS_DIR/fullchain.pem"
systemctl try-restart openvpn-manager-mcp.service
HOOK
chmod 0755 /usr/local/sbin/openvpn-mcp-cert-deploy

cat > /etc/systemd/system/openvpn-manager-mcp.service <<EOF
[Unit]
Description=OpenVPN Personal Manager MCP HTTPS endpoint
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$SERVICE_USER
Group=$SERVICE_USER
${SUPPLEMENTARY_GROUP_SETTING}
EnvironmentFile=$ENV_FILE
WorkingDirectory=$APP_DIR
ExecStart=$APP_DIR/.venv/bin/openvpn-manager-mcp-http
Restart=on-failure
RestartSec=5
PrivateTmp=true
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
LockPersonality=true
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK
UMask=0077

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/systemd/system/openvpn-mcp-cert-renew.service <<EOF
[Unit]
Description=Renew OpenVPN MCP IP TLS certificate

[Service]
Type=oneshot
ExecStart=$CERTBOT renew --quiet --deploy-hook /usr/local/sbin/openvpn-mcp-cert-deploy
EOF

cat > /etc/systemd/system/openvpn-mcp-cert-renew.timer <<'TIMER'
[Unit]
Description=Twice-daily renewal check for OpenVPN MCP IP TLS certificate

[Timer]
OnCalendar=*-*-* 00,12:00:00
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
TIMER

systemctl daemon-reload
systemctl enable --now openvpn-manager-mcp.service
systemctl enable --now openvpn-mcp-cert-renew.timer

install -o root -g root -m 0600 /dev/null "$CREDENTIAL_FILE"
cat > "$CREDENTIAL_FILE" <<EOF
OpenVPN Personal Manager MCP connection

Endpoint: https://$PUBLIC_IP:$PUBLIC_PORT/mcp
Transport: Streamable HTTP
Authentication: HTTP Bearer token
Token: $TOKEN

The token is sensitive. Do not paste it into public chats, tickets, or source control.
VPS write actions are disabled by default.
EOF
chmod 0600 "$CREDENTIAL_FILE"
unset TOKEN

echo
echo "MCP HTTPS endpoint installed."
echo "Endpoint: https://$PUBLIC_IP:$PUBLIC_PORT/mcp"
echo "Credentials saved with root-only permissions: $CREDENTIAL_FILE"
echo "Open inbound TCP ports 80 (certificate validation) and $PUBLIC_PORT (MCP) in your VPS/network firewall."
echo "No existing firewall rules or services were changed."
echo "Certificate renewal timer: openvpn-mcp-cert-renew.timer"
echo "VPS write actions remain disabled. Review the security guide before enabling them."
echo
echo "Show the one-time connection token with: sudo cat $CREDENTIAL_FILE"
systemctl --no-pager --full status openvpn-manager-mcp.service
