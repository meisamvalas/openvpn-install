#!/usr/bin/env bash
# Install the optional OpenVPN MCP control plane on the same VPS.
set -euo pipefail

BRANCH="feature/personal-openvpn-manager"
APP_DIR="/opt/openvpn-personal-manager-mcp"
SERVICE_USER="openvpn-mcp"

[[ "$(id -u)" -eq 0 ]] || { echo "Run as root: sudo bash mcp-server/install.sh" >&2; exit 1; }
[[ -f /etc/openvpn/server/server.conf ]] || { echo "OpenVPN must be installed before MCP." >&2; exit 1; }
command -v systemctl >/dev/null || { echo "systemd is required." >&2; exit 1; }
command -v python3 >/dev/null || { echo "Python 3 is required." >&2; exit 1; }
python3 -c 'import sys; raise SystemExit(0 if sys.version_info >= (3,10) else 1)' || { echo "Python 3.10+ is required." >&2; exit 1; }
command -v curl >/dev/null || command -v wget >/dev/null || { echo "curl or wget is required." >&2; exit 1; }

if ! command -v sudo >/dev/null 2>&1 || ! command -v visudo >/dev/null 2>&1; then
  . /etc/os-release
  case "${ID:-}" in
    ubuntu|debian) apt-get update && apt-get install -y sudo ;;
    fedora|rhel|centos|rocky|almalinux|amzn) dnf install -y sudo || yum install -y sudo ;;
    opensuse*|sles) zypper --non-interactive install sudo ;;
    *) echo "Install sudo/visudo before installing MCP." >&2; exit 1 ;;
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

id "$SERVICE_USER" >/dev/null 2>&1 || useradd --system --user-group --home-dir /var/lib/openvpn-manager-mcp --create-home --shell /usr/sbin/nologin "$SERVICE_USER"
if getent group adm >/dev/null 2>&1; then usermod -a -G adm "$SERVICE_USER"; fi
install -d -o root -g root -m 0755 "$APP_DIR"
cp -a "$TMP_DIR/source/mcp-server/." "$APP_DIR/"
python3 -m venv "$APP_DIR/.venv"
"$APP_DIR/.venv/bin/python" -m pip install --upgrade pip
"$APP_DIR/.venv/bin/pip" install "$APP_DIR"
chown -R root:root "$APP_DIR"

install -d -o root -g root -m 0755 /usr/local/sbin /usr/local/bin
install -m 0755 "$TMP_DIR/source/mcp-server/openvpn-mcp-action" /usr/local/sbin/openvpn-mcp-action
install -m 0755 "$TMP_DIR/source/mcp-server/configure-tunnel.sh" /usr/local/sbin/openvpn-mcp-configure-tunnel
install -m 0755 "$TMP_DIR/source/openvpn-install.sh" /usr/local/bin/openvpn-install.sh

cat > /etc/sudoers.d/openvpn-manager-mcp <<'SUDOERS'
openvpn-mcp ALL=(root) NOPASSWD: /usr/local/sbin/openvpn-mcp-action
SUDOERS
chmod 0440 /etc/sudoers.d/openvpn-manager-mcp
visudo -cf /etc/sudoers.d/openvpn-manager-mcp >/dev/null

echo
echo "OpenVPN MCP control plane installed locally."
echo "The MCP process runs as the restricted openvpn-mcp account."
echo "Only the root-owned allowlisted action wrapper can perform approved changes."

if ! command -v tunnel-client >/dev/null 2>&1; then
  echo
  echo "Downloading the official OpenAI Secure MCP Tunnel client and verifying its SHA256 checksum..."
  case "$(uname -m)" in
    x86_64|amd64) TUNNEL_ARCH="amd64" ;;
    aarch64|arm64) TUNNEL_ARCH="arm64" ;;
    *) echo "Unsupported CPU architecture for automatic tunnel-client install: $(uname -m)" >&2; exit 1 ;;
  esac
  RELEASE_JSON="$TMP_DIR/tunnel-release.json"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL https://api.github.com/repos/openai/tunnel-client/releases/latest -o "$RELEASE_JSON"
  else
    wget -qO "$RELEASE_JSON" https://api.github.com/repos/openai/tunnel-client/releases/latest
  fi
  ASSET_DATA="$(python3 - "$RELEASE_JSON" "$TUNNEL_ARCH" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
tag = data["tag_name"]
wanted = f"tunnel-client-{tag}-linux-{sys.argv[2]}.zip"
assets = {item["name"]: item["browser_download_url"] for item in data.get("assets", [])}
checksum = assets.get("SHA256SUMS.txt")
archive = assets.get(wanted)
if not archive or not checksum:
    raise SystemExit(f"Official release is missing expected asset {wanted} or SHA256SUMS.txt; download the supported binary from https://platform.openai.com/settings/organization/tunnels")
print(tag)
print(wanted)
print(archive)
print(checksum)
PY
)"
  TUNNEL_TAG="$(printf '%s\n' "$ASSET_DATA" | sed -n '1p')"
  TUNNEL_ASSET="$(printf '%s\n' "$ASSET_DATA" | sed -n '2p')"
  TUNNEL_URL="$(printf '%s\n' "$ASSET_DATA" | sed -n '3p')"
  CHECKSUM_URL="$(printf '%s\n' "$ASSET_DATA" | sed -n '4p')"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL "$TUNNEL_URL" -o "$TMP_DIR/$TUNNEL_ASSET"
    curl -fsSL "$CHECKSUM_URL" -o "$TMP_DIR/SHA256SUMS.txt"
  else
    wget -qO "$TMP_DIR/$TUNNEL_ASSET" "$TUNNEL_URL"
    wget -qO "$TMP_DIR/SHA256SUMS.txt" "$CHECKSUM_URL"
  fi
  (cd "$TMP_DIR" && grep -E "^[a-fA-F0-9]{64}[[:space:]]+\\*?$TUNNEL_ASSET$" SHA256SUMS.txt | sha256sum -c -)
  mkdir -p "$TMP_DIR/tunnel-unpack"
  python3 - "$TMP_DIR/$TUNNEL_ASSET" "$TMP_DIR/tunnel-unpack" <<'PY'
import pathlib, sys, zipfile
archive, target = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
with zipfile.ZipFile(archive) as z:
    for item in z.infolist():
        path = pathlib.PurePosixPath(item.filename)
        if path.is_absolute() or ".." in path.parts:
            raise SystemExit("Unsafe path in tunnel-client archive")
    z.extractall(target)
PY
  TUNNEL_BINARY="$(find "$TMP_DIR/tunnel-unpack" -type f -name tunnel-client -print -quit)"
  [[ -n "$TUNNEL_BINARY" ]] || { echo "tunnel-client binary not found in verified archive." >&2; exit 1; }
  install -m 0755 "$TUNNEL_BINARY" /usr/local/bin/tunnel-client
  echo "Installed official tunnel-client release $TUNNEL_TAG."
fi

echo
if systemctl cat openvpn-manager-mcp-tunnel.service >/dev/null 2>&1; then
  systemctl restart openvpn-manager-mcp-tunnel.service
  echo "Updated MCP files and restarted the existing Secure MCP Tunnel service."
  echo "To inspect it: sudo systemctl status openvpn-manager-mcp-tunnel"
else
  read -rp "Configure the Secure MCP Tunnel now? You need a Tunnel ID and Runtime API key. [y/N]: " CONNECT_NOW
  case "$CONNECT_NOW" in
    [yY]|[yY][eE][sS]) /usr/local/sbin/openvpn-mcp-configure-tunnel ;;
    *) echo "MCP is installed locally. To connect it later, run: sudo openvpn-mcp-configure-tunnel" ;;
  esac
fi
