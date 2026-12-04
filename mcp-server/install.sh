#!/usr/bin/env bash
# Install the optional local OpenVPN MCP service on the OpenVPN VPS.
set -euo pipefail

REPO="https://github.com/meisamvalas/openvpn-install"
BRANCH="feature/personal-openvpn-manager"
RAW="https://raw.githubusercontent.com/meisamvalas/openvpn-install/$BRANCH"
APP_DIR="/opt/openvpn-personal-manager-mcp"
SERVICE_USER="openvpn-mcp"
ENV_FILE="/etc/openvpn-manager-mcp.env"
DOMAIN="${1:-}"

[[ "$(id -u)" -eq 0 ]] || { echo "Run as root: sudo bash mcp-server/install.sh [vpn-mcp.example.com]" >&2; exit 1; }
[[ -f /etc/openvpn/server/server.conf ]] || { echo "OpenVPN must be installed before MCP." >&2; exit 1; }
command -v systemctl >/dev/null || { echo "systemd is required." >&2; exit 1; }
command -v python3 >/dev/null || { echo "Python 3 is required." >&2; exit 1; }
python3 -c 'import sys; raise SystemExit(0 if sys.version_info >= (3,10) else 1)' || { echo "Python 3.10+ is required." >&2; exit 1; }
command -v curl >/dev/null || command -v wget >/dev/null || { echo "curl or wget is required." >&2; exit 1; }

if [[ -z "$DOMAIN" ]]; then
  read -rp "Enter the DNS name for the MCP HTTPS endpoint (e.g. mcp.example.com): " DOMAIN
fi
[[ "$DOMAIN" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,}$ ]] || {
  echo "A valid fully-qualified DNS name is required for a public HTTPS endpoint." >&2; exit 1;
}
getent ahostsv4 "$DOMAIN" >/dev/null 2>&1 || { echo "DNS for $DOMAIN does not resolve yet. Create an A record to this VPS and retry." >&2; exit 1; }

if ! command -v caddy >/dev/null 2>&1; then
  . /etc/os-release
  case "${ID:-}" in
    ubuntu|debian)
      apt-get update
      apt-get install -y debian-keyring debian-archive-keyring apt-transport-https curl gnupg
      install -d -m 0755 /usr/share/keyrings
      curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/gpg.key | gpg --dearmor -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
      curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt | tee /etc/apt/sources.list.d/caddy-stable.list
      apt-get update
      apt-get install -y caddy
      ;;
    *)
      echo "Caddy is not installed. Install Caddy from https://caddyserver.com/docs/install for this OS, then rerun." >&2
      exit 1
      ;;
  esac
fi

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

id "$SERVICE_USER" >/dev/null 2>&1 || useradd --system --home-dir /var/lib/openvpn-manager-mcp --create-home --shell /usr/sbin/nologin "$SERVICE_USER"
usermod -a -G adm "$SERVICE_USER" 2>/dev/null || true
install -d -o root -g root -m 0755 "$APP_DIR"
rm -rf "$APP_DIR/openvpn_manager_mcp" "$APP_DIR/pyproject.toml" "$APP_DIR/README.md"
cp -a "$TMP_DIR/source/mcp-server/." "$APP_DIR/"
python3 -m venv "$APP_DIR/.venv"
"$APP_DIR/.venv/bin/python" -m pip install --upgrade pip
"$APP_DIR/.venv/bin/pip" install "$APP_DIR"
chown -R root:root "$APP_DIR"
install -d -o root -g root -m 0755 /usr/local/sbin
install -m 0755 "$TMP_DIR/source/mcp-server/openvpn-mcp-action" /usr/local/sbin/openvpn-mcp-action
install -m 0755 "$TMP_DIR/source/openvpn-install.sh" /usr/local/bin/openvpn-install.sh

cat > /etc/sudoers.d/openvpn-manager-mcp <<'SUDOERS'
openvpn-mcp ALL=(root) NOPASSWD: /usr/local/sbin/openvpn-mcp-action
SUDOERS
chmod 0440 /etc/sudoers.d/openvpn-manager-mcp
visudo -cf /etc/sudoers.d/openvpn-manager-mcp >/dev/null

TOKEN="$(python3 -c 'import secrets; print(secrets.token_urlsafe(48))')"
cat > "$ENV_FILE" <<EOF
OPENVPN_MCP_TRANSPORT=streamable-http
OPENVPN_MCP_HOST=127.0.0.1
OPENVPN_MCP_PORT=8765
OPENVPN_MCP_BEARER_TOKEN=$TOKEN
OPENVPN_MCP_ENABLE_VPS_WRITES=false
EOF
chown root:"$SERVICE_USER" "$ENV_FILE"
chmod 0640 "$ENV_FILE"

cat > /etc/systemd/system/openvpn-manager-mcp.service <<EOF
[Unit]
Description=OpenVPN Personal Manager MCP service
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$SERVICE_USER
Group=$SERVICE_USER
SupplementaryGroups=adm
EnvironmentFile=$ENV_FILE
WorkingDirectory=$APP_DIR
ExecStart=$APP_DIR/.venv/bin/openvpn-manager-mcp
Restart=on-failure
RestartSec=5
PrivateTmp=true
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
LockPersonality=true
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6
UMask=0077

[Install]
WantedBy=multi-user.target
EOF

cat > /etc/caddy/Caddyfile <<EOF
$DOMAIN {
    encode zstd gzip
    reverse_proxy 127.0.0.1:8765
}
EOF
systemctl daemon-reload
systemctl enable --now openvpn-manager-mcp.service
systemctl enable --now caddy.service
systemctl reload caddy.service || systemctl restart caddy.service
sleep 2
systemctl is-active --quiet openvpn-manager-mcp.service || { journalctl -u openvpn-manager-mcp.service -n 60 --no-pager; exit 1; }
systemctl is-active --quiet caddy.service || { journalctl -u caddy.service -n 60 --no-pager; exit 1; }

echo
echo "OpenVPN MCP installed and running."
echo "MCP endpoint: https://$DOMAIN/mcp"
echo "Bearer token (shown once; store it securely):"
echo "$TOKEN"
echo
echo "VPS write actions are DISABLED by default."
echo "After reviewing the security policy, enable them with:"
echo "  sudo sed -i 's/OPENVPN_MCP_ENABLE_VPS_WRITES=false/OPENVPN_MCP_ENABLE_VPS_WRITES=true/' $ENV_FILE"
echo "  sudo systemctl restart openvpn-manager-mcp"
echo
echo "Do not paste the bearer token into chat or commit it to Git."
