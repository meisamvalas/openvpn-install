# OpenVPN Personal Manager MCP

An optional MCP control plane installed **on the same VPS as OpenVPN**. GitHub is only the development and release home of this project. The running MCP service manages the local OpenVPN installation; it does not expose GitHub maintenance tools.

## Capabilities

- Read-only VPS diagnostics, OpenVPN service status, safe server configuration summary, and client certificate inventory.
- Approval-gated actions: add/revoke clients, restart OpenVPN, change the listening port, switch full/split routing, set client DNS, and set per-client simultaneous connection limits.
- No arbitrary shell command execution. Privileged operations go through the root-owned `openvpn-mcp-action` allowlist wrapper.
- Client private keys, `.ovpn` profiles, passwords, Easy-RSA private material, and credential databases are never returned by MCP tools.
- Client inventory is read through a fixed, root-owned allowlisted helper that parses the Easy-RSA index and returns only certificate name, status, and expiry; the MCP account is not granted direct access to PKI files.
- Diagnostics can include public client IPs, interface addresses, routes, listening ports, and recent service logs. Treat its output as operationally sensitive and redact it before sharing publicly.
- Remote connectivity uses the standard **MCP Streamable HTTP** transport over HTTPS with a per-installation Bearer token. The endpoint is served directly by the VPS; no vendor-specific tunnel or domain name is required.

## Install on the OpenVPN VPS

The main OpenVPN installer offers optional MCP installation after OpenVPN setup and adds an MCP option to the manager menu. Alternatively, download/clone the project and run:

    sudo bash mcp-server/install.sh

The installer:

1. Downloads the project from the `feature/personal-openvpn-manager` branch.
2. Creates a dedicated `openvpn-mcp` system account and Python virtual environment.
3. Installs the MCP server and root-owned allowlisted action wrapper.
4. Detects the VPS public IPv4 address and requests a publicly trusted IP-address TLS certificate from Let's Encrypt using Certbot 5.4+ and the `shortlived` profile.
5. Generates a high-entropy Bearer token and stores the connection details in `/root/openvpn-mcp-client.txt` (root-only permissions).
6. Creates a hardened systemd service and a twice-daily certificate renewal timer.

**No domain or DNS record is required.** Let's Encrypt IP-address certificates are short-lived (about 160 hours), so automated renewal is essential. The installer configures a systemd timer and restarts the MCP service after successful renewal.

### Network requirements

- Allow inbound TCP **80** for the ACME HTTP-01 certificate challenge and renewals.
- Allow inbound TCP **8443** for MCP clients.
- Allow outbound HTTPS for package and certificate operations.
- TCP port 80 must be free while the initial certificate is issued and during renewal. The installer refuses to stop or modify an existing web server if port 80 is already occupied.
- The installer deliberately does not rewrite UFW, firewalld, iptables, nftables, GRE, or other network rules. Open the two required ports in the firewall/provider panel yourself.

If certificate issuance fails, the HTTPS service is not started. Do not switch to plain HTTP or disable TLS verification as a workaround.

## Connect an AI client

After installation, show the connection details on the VPS:

    sudo cat /root/openvpn-mcp-client.txt

Configure any AI application that supports MCP Streamable HTTP and custom Bearer-token authentication:

- **Transport:** Streamable HTTP
- **Server URL:** `https://YOUR_PUBLIC_IP:8443/mcp`
- **Authentication:** Bearer token
- **Token:** copy the generated token from the root-only credentials file

This is interoperable with MCP clients that implement Streamable HTTP and permit a custom Authorization header. It does not imply that every AI product exposes custom remote MCP connections; availability and write permissions are controlled by each product.

If a client sends an HTTP `Origin` header, the server rejects it unless explicitly allowlisted. To permit a known client origin, add its exact origin (scheme + host + optional port) to `OPENVPN_MCP_ALLOWED_ORIGINS` in `/etc/openvpn-manager-mcp.env`, comma-separated, then restart:

    sudo systemctl restart openvpn-manager-mcp

Do not use a wildcard origin.

## Permission model

`OPENVPN_MCP_ENABLE_VPS_WRITES=false` is the default. Read-only tools work immediately. After deciding to enable changes, edit `/etc/openvpn-manager-mcp.env` and set:

    OPENVPN_MCP_ENABLE_VPS_WRITES=true

Then restart the service:

    sudo systemctl restart openvpn-manager-mcp

Each write requires a separate proposal and an exact, five-minute approval phrase. Configure the MCP client to require human confirmation for every write-capable tool invocation; the phrase is not a substitute for client-side confirmation.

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

Username/password credential management, lockout policy, arbitrary firewall changes, protocol-mode changes and uninstall are intentionally not exposed as MCP actions in this release. They remain available through the existing interactive OpenVPN manager. Additional MCP actions require their own validation, impact preview, backup/rollback and verification.

## Useful commands

    sudo systemctl status openvpn-manager-mcp
    sudo journalctl -u openvpn-manager-mcp -n 100 --no-pager
    sudo systemctl restart openvpn-manager-mcp
    sudo systemctl status openvpn-mcp-cert-renew.timer
    sudo systemctl start openvpn-mcp-cert-renew.service

The local development entry point remains available over stdio:

    python3 -m venv .venv
    . .venv/bin/activate
    python -m pip install -e ./mcp-server
    openvpn-manager-mcp

## Security notes

- The HTTPS endpoint requires TLS and a high-entropy Bearer token. It fails closed if the token, IP certificate, Host allowlist, or endpoint configuration is missing.
- The server validates the Host header and rejects unapproved Origin headers to reduce DNS-rebinding and cross-origin risks.
- The service runs unprivileged. Its only sudo permission is the fixed root-owned action wrapper.
- Approval plans expire after five minutes and are held in memory; service restart invalidates pending plans.
- VPS writes remain disabled unless an administrator explicitly enables them in the root-owned environment file.
- The certificate private key stays on the VPS and is never returned by MCP tools. The renewal timer must remain enabled.
- This is not a substitute for VPS backups. Test write actions on a disposable VPS before production use.

## Troubleshooting

- Certificate issuance or renewal failure: inspect `sudo journalctl -u openvpn-mcp-cert-renew.service`; confirm inbound TCP 80 reaches the VPS and is not occupied by another service.
- MCP connection failure: confirm inbound TCP 8443 is allowed, then inspect `sudo journalctl -u openvpn-manager-mcp`.
- TLS hostname/IP mismatch: connect using the exact public IPv4 address in the certificate and credentials file, including port 8443.
- Authentication failure: re-copy the Bearer token from the root-only credentials file. Never paste it into source control or public issue reports.
