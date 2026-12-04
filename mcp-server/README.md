# OpenVPN Personal Manager MCP

An optional MCP control plane installed **on the same VPS as OpenVPN**. GitHub is the development home of this project; the running MCP service manages the local OpenVPN installation and does not expose GitHub maintenance tools.

## Capabilities

- Local VPS diagnostics, OpenVPN service status, safe server configuration summary, and client certificate inventory.
- Approval-gated actions: add a client, revoke a client, and restart OpenVPN.
- No arbitrary shell command execution. The only privileged operations go through the root-owned `openvpn-mcp-action` allowlist wrapper.
- Client private keys, `.ovpn` profiles, passwords, Easy-RSA private material, and credential databases are never returned by MCP tools.
- Remote transport uses Streamable HTTP with a bearer token. The installer configures Caddy for automatic HTTPS and binds the MCP application to loopback only.

## Install on the OpenVPN VPS

The main OpenVPN installer offers optional MCP installation after OpenVPN setup and adds an MCP option to the manager menu. Alternatively, after cloning/downloading the project:

    sudo bash mcp-server/install.sh mcp.example.com

Create an A record for the chosen hostname pointing to this VPS first. The installer supports Debian/Ubuntu Caddy installation automatically; on other distributions, install Caddy first. Ports 80 and 443 must be reachable for automatic TLS certificate issuance.

The installer:
1. Downloads the pinned feature branch source.
2. Creates a dedicated `openvpn-mcp` system account and Python virtual environment.
3. Installs a systemd service bound to `127.0.0.1:8765`.
4. Configures Caddy as the HTTPS reverse proxy.
5. Generates a high-entropy bearer token and displays it once.
6. Installs a root-owned allowlisted action wrapper and a narrow sudoers entry.

## Connect from ChatGPT

Use the custom MCP server connection flow available to your ChatGPT account/workspace:
- Endpoint: `https://YOUR_HOSTNAME/mcp`
- Authentication: Bearer token (the token printed at installation)

ChatGPT custom MCP connection availability and authentication choices depend on account/workspace policy. If the connection UI requires OAuth rather than bearer-token/API-key authentication, this release does not implement an OAuth authorization server; do not expose the endpoint without an authentication method supported by your client. See OpenAI's current custom MCP connection documentation.

## Permission model

`OPENVPN_MCP_ENABLE_VPS_WRITES=false` is the default. Read-only tools work immediately. After deciding to enable changes, edit `/etc/openvpn-manager-mcp.env` and set:

    OPENVPN_MCP_ENABLE_VPS_WRITES=true

Then restart the service. Each write still requires a separate proposal and an exact, short-lived approval phrase. Configure the MCP client to require human confirmation for every write-capable tool invocation; the phrase is not a substitute for client-side confirmation.

Supported approved actions in this release:

| Action | Effect |
| --- | --- |
| `add_client` | Creates a certificate and server-side profile; profile contents are not returned to AI |
| `revoke_client` | Revokes a valid client certificate, regenerates CRL and removes its server-side profile |
| `restart_service` | Restarts detected OpenVPN unit(s), interrupting active sessions |

Port, DNS, routing, authentication policy, firewall and uninstall changes are intentionally not exposed as MCP actions in this first remote-control release. They remain available through the existing interactive OpenVPN manager. Additional actions should be added with their own validation, impact preview, backup/rollback and verification.

## Useful commands

    sudo systemctl status openvpn-manager-mcp
    sudo journalctl -u openvpn-manager-mcp -n 100 --no-pager
    sudo systemctl restart openvpn-manager-mcp
    sudo systemctl status caddy
    sudo cat /etc/openvpn-manager-mcp.env

Never share the bearer token, private keys, client profiles or credential files.

## Local stdio development

    python3 -m venv .venv
    . .venv/bin/activate
    python -m pip install -e ./mcp-server
    openvpn-manager-mcp

By default the executable uses stdio. Set `OPENVPN_MCP_TRANSPORT=streamable-http` and a 32+ character `OPENVPN_MCP_BEARER_TOKEN` to run the authenticated HTTP service manually.

## Security notes

- The HTTP service must only be exposed through HTTPS. The installer binds it to loopback and uses Caddy.
- Keep the bearer token secret and rotate it by replacing `OPENVPN_MCP_BEARER_TOKEN` in the root-owned environment file, then restarting the service.
- The service runs unprivileged. Its only sudo permission is the fixed root-owned action wrapper.
- Approval plans expire after five minutes and are held in memory; service restart invalidates pending plans.
- This is not a substitute for VPS backups. Test write actions on a disposable VPS before production use.
