#!/usr/bin/env bash
set -euo pipefail
SERVICE_USER="openvpn-mcp"
HOME_DIR="/var/lib/openvpn-manager-mcp"
APP_DIR="/opt/openvpn-personal-manager-mcp"
ENV_FILE="/etc/openvpn-manager-mcp.env"
TUNNEL_BIN="/usr/local/bin/tunnel-client"

[[ "$(id -u)" -eq 0 ]] || { echo "Run as root: sudo openvpn-mcp-configure-tunnel" >&2; exit 1; }
[[ -x "$TUNNEL_BIN" ]] || { echo "tunnel-client is not installed." >&2; exit 1; }
id "$SERVICE_USER" >/dev/null 2>&1 || { echo "MCP service account is missing; install MCP first." >&2; exit 1; }

echo "Create a tunnel and a Runtime API key in OpenAI Platform before continuing."
echo "Tunnel management: https://platform.openai.com/settings/organization/tunnels"
echo "Runtime API keys: https://platform.openai.com/settings/organization/api-keys"
read -rp "OpenAI tunnel ID: " TUNNEL_ID
[[ "$TUNNEL_ID" =~ ^tunnel_([a-z0-9]{32}|[a-z0-9]{4}_[a-z0-9]{32})$ ]] || { echo "Invalid tunnel ID format." >&2; exit 1; }
read -rsp "Runtime API key (input hidden): " RUNTIME_KEY
echo
[[ "$RUNTIME_KEY" =~ ^[A-Za-z0-9._-]{20,}$ ]] || { echo "Runtime API key format is invalid." >&2; exit 1; }

install -d -o "$SERVICE_USER" -g "$SERVICE_USER" -m 0700 "$HOME_DIR"
SUPPLEMENTARY_GROUP_SETTING=""
if getent group adm >/dev/null 2>&1; then SUPPLEMENTARY_GROUP_SETTING="SupplementaryGroups=adm"; fi
runuser -u "$SERVICE_USER" -- env HOME="$HOME_DIR" CONTROL_PLANE_API_KEY="$RUNTIME_KEY" CONTROL_PLANE_TUNNEL_ID="$TUNNEL_ID" \
  "$TUNNEL_BIN" init --sample sample_mcp_stdio_local --profile openvpn-manager \
  --tunnel-id "$TUNNEL_ID" --mcp-command "$APP_DIR/.venv/bin/openvpn-manager-mcp"
runuser -u "$SERVICE_USER" -- env HOME="$HOME_DIR" CONTROL_PLANE_API_KEY="$RUNTIME_KEY" CONTROL_PLANE_TUNNEL_ID="$TUNNEL_ID" \
  "$TUNNEL_BIN" doctor --profile openvpn-manager --explain

cat > "$ENV_FILE" <<EOF
CONTROL_PLANE_API_KEY=$RUNTIME_KEY
CONTROL_PLANE_TUNNEL_ID=$TUNNEL_ID
OPENVPN_MCP_ENABLE_VPS_WRITES=false
HEALTH_LISTEN_ADDR=127.0.0.1:8766
EOF
chown root:"$SERVICE_USER" "$ENV_FILE"
chmod 0640 "$ENV_FILE"
unset RUNTIME_KEY

cat > /etc/systemd/system/openvpn-manager-mcp-tunnel.service <<EOF
[Unit]
Description=OpenVPN Personal Manager Secure MCP Tunnel
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$SERVICE_USER
Group=$SERVICE_USER
$SUPPLEMENTARY_GROUP_SETTING
EnvironmentFile=$ENV_FILE
Environment=HOME=$HOME_DIR
WorkingDirectory=$HOME_DIR
ExecStart=$TUNNEL_BIN run --profile openvpn-manager --log.level=info --log.format=struct-text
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
systemctl daemon-reload
systemctl enable --now openvpn-manager-mcp-tunnel.service
sleep 3
if ! systemctl is-active --quiet openvpn-manager-mcp-tunnel.service; then
  journalctl -u openvpn-manager-mcp-tunnel.service -n 80 --no-pager
  exit 1
fi
READY=0
for attempt in $(seq 1 25); do
  if command -v curl >/dev/null 2>&1 && curl -fsS http://127.0.0.1:8766/readyz >/dev/null; then READY=1; break; fi
  if command -v wget >/dev/null 2>&1 && wget -qO- http://127.0.0.1:8766/readyz >/dev/null; then READY=1; break; fi
  sleep 1
done
if [[ "$READY" -eq 1 ]]; then
  echo "Secure MCP Tunnel is healthy and ready."
else
  echo "Tunnel process is active but readiness was not confirmed. Inspect:"
  echo "  sudo journalctl -u openvpn-manager-mcp-tunnel -n 100 --no-pager"
  exit 1
fi
echo "Check: sudo journalctl -u openvpn-manager-mcp-tunnel -n 50 --no-pager"
echo "VPS write actions remain disabled. Enable only after reviewing the approval model."
echo "Edit $ENV_FILE, set OPENVPN_MCP_ENABLE_VPS_WRITES=true, then restart the tunnel service."
