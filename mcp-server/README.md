# OpenVPN Personal Manager MCP

Approval-gated MCP server for inspecting the OpenVPN Personal Manager VPS and maintaining the pinned development branch.

## Safety model

- VPS access is read-only in this initial release.
- SSH connects only to a configured SSH alias. No caller-supplied shell command, password, or private-key content is accepted.
- GitHub access is pinned to meisamvalas/openvpn-install and feature/personal-openvpn-manager. No operation targets master, merges branches, or force-pushes.
- GitHub writes are disabled unless OPENVPN_MCP_ENABLE_GITHUB_WRITES=true is explicitly set by the server administrator. When enabled, writes require a prepare call and a separate approval call with the exact one-time phrase. Approval re-fetches the file and compares its blob SHA; stale proposals are rejected. The phrase is not proof of human identity: configure the MCP client to require human confirmation for every write-tool invocation.
- Approval plans expire after ten minutes and are held in process memory.
- Never expose private keys, .ovpn profiles, passwords, Easy-RSA PKI material, or other secrets to the model.

Review the complete proposed content/diff before approving it. An approval phrase is an authorization gate, not a substitute for review.

## Requirements

- Python 3.10+
- SSH client and a verified SSH config entry for the VPS
- Fine-grained GitHub token with Contents read/write permission for this repository. Read-only use requires only Contents: read.
- Store credentials in the MCP host's secret manager/environment, never in this repository.

## Install

From the repository root:

    python3 -m venv .venv
    . .venv/bin/activate
    python -m pip install --upgrade pip
    python -m pip install -e ./mcp-server

Configure secrets in the MCP host environment:

    export GITHUB_TOKEN="YOUR_FINE_GRAINED_GITHUB_TOKEN"
    export OPENVPN_MCP_SSH_TARGET="my-openvpn-vps"
    # Enable only after configuring human approval for write tools in the MCP client:
    export OPENVPN_MCP_ENABLE_GITHUB_WRITES="true"

Example SSH config alias:

    Host my-openvpn-vps
        HostName YOUR_VPS_ADDRESS
        User YOUR_LIMITED_USER
        IdentityFile ~/.ssh/openvpn_mcp_ed25519
        IdentitiesOnly yes
        StrictHostKeyChecking yes

Prefer a dedicated non-root SSH account. Ensure the SSH host key is verified before use. The diagnostic collector uses read-only commands.

## MCP client configuration

Example stdio configuration; inject the token from a secret manager rather than committing it:

    {
      "mcpServers": {
        "openvpn-personal-manager": {
          "command": "/absolute/path/to/repository/.venv/bin/openvpn-manager-mcp",
          "args": [],
          "env": {
            "GITHUB_TOKEN": "INJECT_FROM_SECRET_MANAGER",
            "OPENVPN_MCP_SSH_TARGET": "my-openvpn-vps",
            "OPENVPN_MCP_ENABLE_GITHUB_WRITES": "false"
          }
        }
      }
    }

## Tools

| Tool | Access | Purpose |
| --- | --- | --- |
| vps_diagnostics | Read-only | Host, resources, OpenVPN units, listeners, addresses, routes, policy rules, firewalld, iptables NAT and recent logs |
| github_branch_status | Read-only | Pinned branch head |
| github_read_file | Read-only | Read project files from the pinned feature branch |
| github_propose_file_update | Prepare only | Stage a file replacement and return an expiring approval phrase |
| github_approve_file_update | Explicit write | Re-fetch, reject stale SHA, then update only the pinned feature branch |

## Limitations in v0.1

This release intentionally does not execute VPS repairs, change routing/firewall rules, restart services, install packages, or run arbitrary shell commands. Those operations require action-specific impact previews, rollback plans, and explicit approval. This protects existing GRE and Backhaul connectivity while the diagnostic layer is validated.

## Run

    openvpn-manager-mcp

The server communicates over MCP stdio. Keep stdout reserved for MCP protocol messages.
