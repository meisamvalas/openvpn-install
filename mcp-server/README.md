# OpenVPN Personal Manager MCP

An optional MCP control plane installed **on the same VPS as OpenVPN**. GitHub is only the development home of this project. The running MCP service manages the local OpenVPN installation and does not expose GitHub maintenance tools.

## Capabilities

- Local VPS diagnostics, OpenVPN service status, safe server configuration summary, and client certificate inventory.
- Approval-gated actions: add/revoke clients, restart OpenVPN, change the listening port, switch full/split routing, set client DNS, and set per-client simultaneous connection limits.
- No arbitrary shell command execution. Privileged operations go through the root-owned `openvpn-mcp-action` allowlist wrapper.
- Client private keys, `.ovpn` profiles, passwords, Easy-RSA private material, and credential databases are never returned by MCP tools.
- MCP uses stdio and is connected to ChatGPT through OpenAI Secure MCP Tunnel. The MCP service is not exposed on a public port.

## Install on the OpenVPN VPS

The main OpenVPN installer offers optional MCP installation after OpenVPN setup and adds an MCP option to the manager menu. Alternatively, download/clone the project and run:

    sudo bash mcp-server/install.sh

The installer:
1. Downloads the pinned project feature branch.
2. Creates a dedicated `openvpn-mcp` system account and Python virtual environment.
3. Installs the MCP server and root-owned allowlisted action wrapper.
4. Installs the official OpenAI `tunnel-client` binary for Linux amd64/arm64 from its latest public release and verifies its SHA256 checksum.
5. Optionally configures a Secure MCP Tunnel using a Tunnel ID and Runtime API key entered locally on the VPS.
6. Creates a systemd service for the tunnel client.

No inbound port, public DNS name, Caddy, or public MCP endpoint is required. The VPS needs outbound HTTPS access to `api.openai.com:443`.

## Create the OpenAI tunnel credentials

Before connecting, open:
- Tunnels: https://platform.openai.com/settings/organization/tunnels
- Runtime API keys: https://platform.openai.com/settings/organization/api-keys

Create or select a tunnel and create a **Runtime API key** with Tunnels Read + Use for that tunnel. Do not use an admin key for the long-running service. Enter the Tunnel ID and Runtime API key only into the VPS prompt; never paste them into ChatGPT or commit them to Git.

If you skipped tunnel setup during installation, run:

    sudo openvpn-mcp-configure-tunnel

The configuration uses the official `sample_mcp_stdio_local` profile and starts `tunnel-client` as a systemd service. Keep that service running for ChatGPT tool discovery and calls.

## Connect from ChatGPT

In ChatGPT web, open Plugins / Apps and choose **Add custom MCP server**. Select **Tunnel**, then choose the tunnel you created or enter its ID. Review the risk warning and create the connection. The target ChatGPT workspace must have permission to create and use custom MCP servers; availability depends on the plan and workspace policy. OpenAI currently documents full read/write custom MCP support for Business and Enterprise/Edu workspaces. Pro can connect custom MCP servers with read/fetch permissions only; Free does not have custom MCP connections in ChatGPT web. Business workspace admins/owners and authorized Enterprise/Edu members must also have the required workspace permissions.

The connection is not complete until ChatGPT discovers the tools and successfully calls a read-only tool such as `openvpn_server_status`.

## Permission model

`OPENVPN_MCP_ENABLE_VPS_WRITES=false` is the default. Read-only tools work immediately. After deciding to enable changes, edit `/etc/openvpn-manager-mcp.env` and set:

    OPENVPN_MCP_ENABLE_VPS_WRITES=true

Then restart the tunnel service:

    sudo systemctl restart openvpn-manager-mcp-tunnel

Each write requires a separate proposal and an exact, five-minute approval phrase. Configure the ChatGPT MCP connection to require human confirmation for every write-capable tool invocation; the phrase is not a substitute for client-side confirmation.

Supported approved actions in this release:

| Action | Effect |
| --- | --- |
| `add_client` | Creates a client certificate and server-side profile; profile contents are not returned to AI |
| `revoke_client` | Revokes a valid client certificate, regenerates the CRL and removes its server-side profile |
| `restart_service` | Restarts the approved OpenVPN unit(s); active VPN sessions may be interrupted |
| `set_port` | Changes the listener port, updates firewall/SELinux and client endpoint templates, with rollback on failure |
| `set_routing` | Switches between full and split tunnel, with configuration backup and rollback if restart fails |
| `set_dns` | Changes DNS addresses pushed to clients, with backup and rollback if restart fails |
| `set_client_limit` | Sets a client's simultaneous connection limit, with rollback if restart fails |

Username/password credential management, lockout policy, arbitrary firewall changes, protocol-mode changes and uninstall are intentionally not exposed as MCP actions in this first remote-control release. They remain available through the existing interactive OpenVPN manager. Additional actions should be added with their own validation, impact preview, backup/rollback and verification. They remain available through the existing interactive OpenVPN manager. Additional actions should be added with their own validation, impact preview, backup/rollback and verification.

## Useful commands

    sudo systemctl status openvpn-manager-mcp-tunnel
    sudo journalctl -u openvpn-manager-mcp-tunnel -n 100 --no-pager
    sudo systemctl restart openvpn-manager-mcp-tunnel
    curl -fsS http://127.0.0.1:8766/readyz

## Security notes

- The tunnel client opens an outbound-only HTTPS connection. No inbound firewall rule is added by this MCP installer.
- The service runs unprivileged. Its only sudo permission is the fixed root-owned action wrapper.
- Approval plans expire after five minutes and are held in memory; service restart invalidates pending plans.
- The install script verifies the downloaded tunnel-client ZIP against the release's SHA256SUMS file. For high-assurance deployments, additionally verify the release's published Sigstore provenance using the official tunnel-client release instructions.
- This is not a substitute for VPS backups. Test write actions on a disposable VPS before production use.

## Local stdio development

    python3 -m venv .venv
    . .venv/bin/activate
    python -m pip install -e ./mcp-server
    openvpn-manager-mcp
