"""Local, approval-gated MCP control plane for OpenVPN Personal Manager.

The service runs on the same VPS as OpenVPN. Remote mode is intended to sit
behind a TLS reverse proxy (the installer configures Caddy). No arbitrary
shell command or caller-provided executable is accepted.
"""
from __future__ import annotations

import hmac
import json
import os
import re
import secrets
import subprocess
import time
import uuid
from pathlib import Path
from typing import Any, Awaitable, Callable

from mcp.server.fastmcp import FastMCP

OPENVPN_DIR = Path(os.getenv("OPENVPN_MCP_OPENVPN_DIR", "/etc/openvpn/server"))
INSTALLER = Path(os.getenv("OPENVPN_MCP_INSTALLER", "/usr/local/bin/openvpn-install.sh"))
ACTION_WRAPPER = "/usr/local/sbin/openvpn-mcp-action"
PLAN_TTL_SECONDS = 300
MAX_RESPONSE_CHARS = 24000
PLANS: dict[str, dict[str, Any]] = {}
mcp = FastMCP("OpenVPN Personal Manager")


def _clip(value: str, limit: int = MAX_RESPONSE_CHARS) -> str:
    return value if len(value) <= limit else value[:limit] + "\n...[truncated]"


def _run(argv: list[str], timeout: int = 20) -> subprocess.CompletedProcess[str]:
    """Run a fixed executable/argument vector; never invoke a shell."""
    return subprocess.run(argv, text=True, capture_output=True, timeout=timeout, check=False)


def _redact(text: str) -> str:
    patterns = [
        (r"(?im)^.*(?:password|passwd|secret|token|private.key|BEGIN .*PRIVATE KEY).*$", "[REDACTED SENSITIVE LOG LINE]"),
        (r"(?i)(authorization:\s*bearer\s+)\S+", r"\1[REDACTED]"),
    ]
    for pattern, replacement in patterns:
        text = re.sub(pattern, replacement, text)
    return _clip(text)


def _valid_client_name(name: str) -> str:
    candidate = name.strip()
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,64}", candidate):
        raise ValueError("Client name must be 1-64 characters: letters, digits, _ or -.")
    return candidate


def _client_records() -> list[dict[str, str]]:
    index = OPENVPN_DIR / "easy-rsa/pki/index.txt"
    if not index.is_file():
        raise RuntimeError("OpenVPN PKI index was not found. Is OpenVPN installed?")
    records: list[dict[str, str]] = []
    for line in index.read_text(encoding="utf-8", errors="replace").splitlines():
        fields = line.split("\t")
        if len(fields) < 6 or fields[0] not in ("V", "R", "E"):
            continue
        match = re.search(r"/CN=([^/]+)", fields[5])
        if not match:
            continue
        records.append({
            "name": match.group(1),
            "status": {"V": "valid", "R": "revoked", "E": "expired"}.get(fields[0], "unknown"),
            "expires": fields[1],
        })
    return records


def _service_units() -> list[str]:
    if not (OPENVPN_DIR / "server.conf").is_file():
        raise RuntimeError("OpenVPN server configuration was not found.")
    candidates = ["openvpn-server@server.service", "openvpn@server.service"]
    if (OPENVPN_DIR / "server-tcp.conf").is_file():
        candidates.extend(["openvpn-server@server-tcp.service", "openvpn@server-tcp.service"])
    active = []
    for unit in candidates:
        result = _run(["systemctl", "is-active", unit], timeout=8)
        if result.returncode == 0 and result.stdout.strip() == "active":
            active.append(unit)
    if active:
        return active
    # Return the platform's likely unit names for status reporting; restart
    # actions still require at least one existing unit file.
    return candidates[:1]


def _safe_config() -> dict[str, Any]:
    config = OPENVPN_DIR / "server.conf"
    if not config.is_file():
        raise RuntimeError("OpenVPN server configuration was not found.")
    allowed = {"port", "proto", "dev", "topology", "server", "server-ipv6",
               "max-clients", "keepalive", "cipher", "data-ciphers", "auth",
               "verb", "duplicate-cn", "explicit-exit-notify"}
    values: dict[str, Any] = {}
    for raw in config.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.strip()
        if not line or line.startswith(("#", ";")):
            continue
        key, _, value = line.partition(" ")
        if key in allowed:
            values.setdefault(key, []).append(value.strip())
    if (OPENVPN_DIR / "server-tcp.conf").is_file():
        values["tcp_instance"] = True
    else:
        values["tcp_instance"] = False
    return values


def _local_diagnostics() -> str:
    sections: list[str] = []
    commands = [
        ("HOST", ["hostnamectl"]),
        ("UPTIME", ["uptime"]),
        ("MEMORY", ["free", "-h"]),
        ("DISK", ["df", "-hT", "/"]),
        ("OPENVPN UNITS", ["systemctl", "list-units", "--all", "--type=service", "openvpn*", "--no-pager"]),
        ("LISTENERS", ["ss", "-lntup"]),
        ("ADDRESSES", ["ip", "-brief", "address"]),
        ("ROUTES", ["ip", "-4", "route", "show", "table", "main"]),
    ]
    for label, argv in commands:
        result = _run(argv, timeout=15)
        sections.append(f"=== {label} ===\n{result.stdout}{result.stderr}")
    for unit in _service_units():
        result = _run(["journalctl", "-u", unit, "-n", "35", "--no-pager"], timeout=15)
        sections.append(f"=== RECENT LOGS: {unit} ===\n{result.stdout}{result.stderr}")
    sections.append("=== SAFE OPENVPN CONFIG ===\n" + json.dumps(_safe_config(), indent=2))
    sections.append("=== CLIENT COUNTS ===\n" + json.dumps({
        "clients": len(_client_records()),
        "valid": sum(c["status"] == "valid" for c in _client_records()),
        "revoked": sum(c["status"] == "revoked" for c in _client_records()),
    }, indent=2))
    return _redact("\n\n".join(sections))


@mcp.tool()
def openvpn_diagnostics() -> str:
    """Collect read-only diagnostics from this VPS: OpenVPN, host resources, listeners, routes and recent OpenVPN logs."""
    try:
        return _local_diagnostics()
    except Exception as exc:
        return f"OpenVPN diagnostics failed: {type(exc).__name__}: {exc}"


@mcp.tool()
def openvpn_server_status() -> str:
    """Show OpenVPN service status and safe, non-secret server configuration."""
    try:
        units = _service_units()
        statuses = {}
        for unit in units:
            result = _run(["systemctl", "is-active", unit], timeout=8)
            statuses[unit] = result.stdout.strip() or "unknown"
        return json.dumps({"services": statuses, "configuration": _safe_config()}, ensure_ascii=False, indent=2)
    except Exception as exc:
        return f"OpenVPN status failed: {type(exc).__name__}: {exc}"


@mcp.tool()
def openvpn_list_clients(include_revoked: bool = False) -> str:
    """List certificate common names and status only; never returns profiles, private keys or passwords."""
    try:
        records = _client_records()
        if not include_revoked:
            records = [record for record in records if record["status"] == "valid"]
        return json.dumps({"count": len(records), "clients": records}, ensure_ascii=False, indent=2)
    except Exception as exc:
        return f"Could not list OpenVPN clients: {type(exc).__name__}: {exc}"


@mcp.tool()
def openvpn_propose_action(action: str, client_name: str = "") -> str:
    """Prepare an OpenVPN action without changing anything. Supported actions: add_client, revoke_client, restart_service."""
    try:
        allowed = {"add_client", "revoke_client", "restart_service"}
        if action not in allowed:
            raise ValueError(f"Unsupported action. Allowed: {', '.join(sorted(allowed))}.")
        args: dict[str, str] = {}
        records = _client_records()
        names = {record["name"]: record["status"] for record in records}
        if action in ("add_client", "revoke_client"):
            name = _valid_client_name(client_name)
            if action == "add_client" and name in names:
                raise ValueError("That client name already exists in the certificate database and cannot be reused.")
            if action == "revoke_client" and names.get(name) != "valid":
                raise ValueError("Only an existing valid client certificate can be revoked.")
            args["client_name"] = name
        if action == "restart_service":
            units = _service_units()
            args["units"] = ",".join(units)
        plan_id = uuid.uuid4().hex[:12]
        PLANS[plan_id] = {"action": action, "args": args,
                          "expires": time.monotonic() + PLAN_TTL_SECONDS}
        return json.dumps({
            "status": "prepared_not_applied",
            "plan_id": plan_id,
            "approval_phrase": f"APPROVE {plan_id}",
            "action": action,
            "arguments": args,
            "expires_in_seconds": PLAN_TTL_SECONDS,
            "impact": {
                "add_client": "Creates a client certificate and writes its .ovpn profile to the server export directory. The profile is not returned to the model.",
                "revoke_client": "Revokes the selected certificate, updates the CRL and removes the server-side profile.",
                "restart_service": "Restarts the detected OpenVPN service unit(s); active VPN sessions may be interrupted."
            }[action],
            "warning": "No change has been made. Review the action and require an explicit human confirmation in the MCP client before approving."
        }, ensure_ascii=False, indent=2)
    except Exception as exc:
        return f"Could not prepare OpenVPN action: {type(exc).__name__}: {exc}"


@mcp.tool()
def openvpn_approve_action(plan_id: str, approval_phrase: str) -> str:
    """Execute a prepared OpenVPN action only after the exact approval phrase and server write policy are both satisfied."""
    plan = PLANS.get(plan_id)
    if not plan:
        return "Approval rejected: unknown or already consumed plan."
    if time.monotonic() > plan["expires"]:
        PLANS.pop(plan_id, None)
        return "Approval rejected: plan expired; prepare it again."
    if not hmac.compare_digest(approval_phrase, f"APPROVE {plan_id}"):
        return f"Approval rejected: exact phrase required: APPROVE {plan_id}"
    if os.getenv("OPENVPN_MCP_ENABLE_VPS_WRITES", "false").lower() != "true":
        return "Approval rejected: VPS writes are disabled. Set OPENVPN_MCP_ENABLE_VPS_WRITES=true in the service environment after reviewing the security guidance."
    action = plan["action"]
    args = plan["args"]
    if action in ("add_client", "revoke_client"):
        name = _valid_client_name(args["client_name"])
        current = {record["name"]: record["status"] for record in _client_records()}
        if action == "add_client" and name in current:
            PLANS.pop(plan_id, None)
            return "Approval rejected: client name now exists; prepare a new action."
        if action == "revoke_client" and current.get(name) != "valid":
            PLANS.pop(plan_id, None)
            return "Approval rejected: client is no longer valid; prepare a new action."
        argv = ["sudo", "-n", ACTION_WRAPPER,
                "add-client" if action == "add_client" else "revoke-client", name]
    elif action == "restart_service":
        units = _service_units()
        approved_units = set(args.get("units", "").split(","))
        if not units or not set(units).issubset(approved_units):
            PLANS.pop(plan_id, None)
            return "Approval rejected: OpenVPN service units changed since proposal."
        argv = ["sudo", "-n", ACTION_WRAPPER, "restart", ",".join(units)]
    else:
        return "Approval rejected: unsupported action."
    PLANS.pop(plan_id, None)
    try:
        result = _run(argv, timeout=180)
        output = _redact((result.stdout or "") + (("\nSTDERR:\n" + result.stderr) if result.stderr else ""))
        return json.dumps({"status": "completed" if result.returncode == 0 else "failed",
                           "action": action, "return_code": result.returncode,
                           "result": output or "Action completed with no output.",
                           "follow_up": "Run openvpn_server_status and openvpn_list_clients to verify the result."},
                          ensure_ascii=False, indent=2)
    except Exception as exc:
        return f"OpenVPN action failed: {type(exc).__name__}: {exc}"


def _bearer_guard(app: Callable[..., Awaitable[None]], token: str) -> Callable[..., Awaitable[None]]:
    async def guarded(scope: dict[str, Any], receive: Callable[..., Awaitable[Any]],
                      send: Callable[..., Awaitable[None]]) -> None:
        if scope.get("type") != "http":
            await app(scope, receive, send)
            return
        headers = dict(scope.get("headers", []))
        supplied = headers.get(b"authorization", b"").decode("latin-1")
        expected = f"Bearer {token}"
        if not hmac.compare_digest(supplied, expected):
            body = b'{"error":"unauthorized"}'
            await send({"type": "http.response.start", "status": 401,
                        "headers": [(b"content-type", b"application/json"),
                                    (b"content-length", str(len(body)).encode()),
                                    (b"www-authenticate", b"Bearer")]})
            await send({"type": "http.response.body", "body": body})
            return
        await app(scope, receive, send)
    return guarded


def main() -> None:
    transport = os.getenv("OPENVPN_MCP_TRANSPORT", "stdio").strip().lower()
    if transport == "stdio":
        mcp.run(transport="stdio")
        return
    if transport != "streamable-http":
        raise SystemExit("OPENVPN_MCP_TRANSPORT must be 'stdio' or 'streamable-http'.")
    token = os.getenv("OPENVPN_MCP_BEARER_TOKEN", "").strip()
    if len(token) < 32:
        raise SystemExit("OPENVPN_MCP_BEARER_TOKEN must contain at least 32 characters.")
    try:
        import uvicorn
    except ImportError as exc:
        raise SystemExit("uvicorn is required for Streamable HTTP transport.") from exc
    app = _bearer_guard(mcp.streamable_http_app(host="0.0.0.0"), token)
    uvicorn.run(app, host=os.getenv("OPENVPN_MCP_HOST", "127.0.0.1"),
                port=int(os.getenv("OPENVPN_MCP_PORT", "8765")),
                access_log=False, proxy_headers=False)


if __name__ == "__main__":
    main()
