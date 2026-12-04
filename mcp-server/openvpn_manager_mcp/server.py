"""Approval-gated MCP control plane for OpenVPN, hosted on the same VPS.

Supports local stdio and a separately authenticated HTTPS Streamable HTTP entry point.
No arbitrary shell command or caller-provided executable is accepted.
"""
from __future__ import annotations

import hashlib
import hmac
import ipaddress
import json
import os
import re
import subprocess
import time
import uuid
from pathlib import Path
from typing import Any

from mcp.server.fastmcp import FastMCP

OPENVPN_DIR = Path(os.getenv("OPENVPN_MCP_OPENVPN_DIR", "/etc/openvpn/server"))
INSTALLER = Path(os.getenv("OPENVPN_MCP_INSTALLER", "/usr/local/bin/openvpn-install.sh"))
ACTION_WRAPPER = "/usr/local/sbin/openvpn-mcp-action"
PLAN_TTL_SECONDS = 300
MAX_RESPONSE_CHARS = 24000
PLANS: dict[str, dict[str, Any]] = {}
mcp = FastMCP("OpenVPN Personal Manager", host="0.0.0.0", stateless_http=True)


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
    # PKI files are intentionally root-only. Ask the fixed, allowlisted helper
    # for a sanitized inventory instead of granting the MCP account filesystem
    # access to the Easy-RSA directory.
    result = _run(["sudo", "-n", ACTION_WRAPPER, "list-clients"], timeout=10)
    if result.returncode != 0:
        detail = _redact((result.stderr or result.stdout or "privileged inventory helper failed").strip())
        raise RuntimeError(detail)
    try:
        records = json.loads(result.stdout)
    except json.JSONDecodeError as exc:
        raise RuntimeError("Client inventory helper returned invalid data.") from exc
    if not isinstance(records, list) or any(
        not isinstance(row, dict)
        or set(row) != {"name", "status", "expires"}
        or not isinstance(row["name"], str)
        or not isinstance(row["status"], str)
        or not isinstance(row["expires"], str)
        for row in records
    ):
        raise RuntimeError("Client inventory helper returned an unexpected schema.")
    return records

def _service_units() -> list[str]:
    if not (OPENVPN_DIR / "server.conf").is_file():
        raise RuntimeError("OpenVPN server configuration was not found.")
    candidates = ["openvpn-server@server.service", "openvpn@server.service"]
    if (OPENVPN_DIR / "server-tcp.conf").is_file():
        candidates.extend(["openvpn-server@server-tcp.service", "openvpn@server-tcp.service"])
    active = []
    available = []
    for unit in candidates:
        result = _run(["systemctl", "is-active", unit], timeout=8)
        if result.returncode == 0 and result.stdout.strip() == "active":
            active.append(unit)
        elif _run(["systemctl", "cat", unit], timeout=8).returncode == 0:
            available.append(unit)
    if active:
        return active
    # If all instances are stopped, choose one service family only. Some
    # distributions ship both templates; restarting both could duplicate work.
    family = "openvpn-server@" if any(u.startswith("openvpn-server@") for u in available) else "openvpn@"
    selected = [u for u in available if u.startswith(family)]
    return selected or candidates[:1]


def _config_fingerprint() -> str:
    digest = hashlib.sha256()
    for path in (OPENVPN_DIR / "server.conf", OPENVPN_DIR / "server-tcp.conf",
                 OPENVPN_DIR / "client-common.txt", OPENVPN_DIR / "client-common-udp.txt",
                 OPENVPN_DIR / "client-common-tcp.txt"):
        if path.is_file():
            digest.update(path.name.encode("utf-8"))
            digest.update(path.read_bytes())
    return digest.hexdigest()


def _safe_config() -> dict[str, Any]:
    config = OPENVPN_DIR / "server.conf"
    if not config.is_file():
        raise RuntimeError("OpenVPN server configuration was not found.")
    allowed = {"port", "proto", "dev", "topology", "server", "server-ipv6",
               "max-clients", "keepalive", "cipher", "data-ciphers", "auth", "push",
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
        ("HOST", ["hostname"]),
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
    client_records = _client_records()
    sections.append("=== CLIENT COUNTS ===\n" + json.dumps({
        "clients": len(client_records),
        "valid": sum(c["status"] == "valid" for c in client_records),
        "revoked": sum(c["status"] == "revoked" for c in client_records),
        "expired": sum(c["status"] == "expired" for c in client_records),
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
def openvpn_propose_action(
    action: str,
    client_name: str = "",
    value: str = "",
    secondary_value: str = "",
) -> str:
    """Prepare a supported OpenVPN change without applying it.

    Actions: add_client, revoke_client, restart_service, set_port,
    set_routing, set_dns, set_client_limit. Every change requires a separate approval call.
    """
    try:
        allowed = {"add_client", "revoke_client", "restart_service",
                   "set_port", "set_routing", "set_dns", "set_client_limit"}
        if action not in allowed:
            raise ValueError(f"Unsupported action. Allowed: {', '.join(sorted(allowed))}.")
        args: dict[str, str] = {}
        records = _client_records()
        names = {record["name"]: record["status"] for record in records}
        if action in ("add_client", "revoke_client", "set_client_limit"):
            name = _valid_client_name(client_name)
            if action == "add_client" and name in names:
                raise ValueError("That client name already exists in the certificate database and cannot be reused.")
            if action in ("revoke_client", "set_client_limit") and names.get(name) != "valid":
                raise ValueError("The selected operation requires an existing valid client certificate.")
            args["client_name"] = name
        if action == "restart_service":
            args["units"] = ",".join(_service_units())
        elif action == "set_port":
            if not re.fullmatch(r"[0-9]{1,5}", value) or not 1 <= int(value) <= 65535:
                raise ValueError("Port must be an integer from 1 to 65535.")
            args["value"] = str(int(value))
            args["config_fingerprint"] = _config_fingerprint()
        elif action == "set_routing":
            if value not in ("full", "split"):
                raise ValueError("Routing mode must be 'full' or 'split'.")
            args["value"] = value
            args["config_fingerprint"] = _config_fingerprint()
        elif action == "set_dns":
            try:
                first = str(ipaddress.IPv4Address(value.strip()))
                second = str(ipaddress.IPv4Address(secondary_value.strip())) if secondary_value.strip() else ""
            except ipaddress.AddressValueError as exc:
                raise ValueError("DNS values must be valid IPv4 addresses.") from exc
            if second and second == first:
                raise ValueError("Primary and secondary DNS addresses must be different.")
            args["value"] = first
            args["secondary_value"] = second
            args["config_fingerprint"] = _config_fingerprint()
        elif action == "set_client_limit":
            if not re.fullmatch(r"[0-9]{1,4}", value) or not 1 <= int(value) <= 1000:
                raise ValueError("Client connection limit must be an integer from 1 to 1000.")
            args["value"] = str(int(value))
        plan_id = uuid.uuid4().hex[:12]
        PLANS[plan_id] = {"action": action, "args": args,
                          "expires": time.monotonic() + PLAN_TTL_SECONDS}
        impacts = {
            "add_client": "Creates a client certificate and writes its .ovpn profile to the server export directory. The profile is not returned to the model.",
            "revoke_client": "Revokes the selected certificate, updates the CRL and removes its server-side profile.",
            "restart_service": "Restarts the detected OpenVPN service unit(s); active VPN sessions may be interrupted.",
            "set_port": f"Changes the OpenVPN listening port to {args.get('value')}, updates firewall and SELinux rules and client endpoint templates, and restarts OpenVPN. Existing client profiles must be re-exported.",
            "set_routing": f"Changes client routing to {value} tunnel on all configured OpenVPN instances, then restarts the affected service(s).",
            "set_dns": f"Changes pushed client DNS to {args.get('value')} {args.get('secondary_value', '')}; existing client sessions may need reconnecting.",
            "set_client_limit": f"Sets {client_name}'s simultaneous connection limit to {args.get('value')} and restarts OpenVPN."
        }
        return json.dumps({
            "status": "prepared_not_applied",
            "plan_id": plan_id,
            "approval_phrase": f"APPROVE {plan_id}",
            "action": action,
            "arguments": args,
            "expires_in_seconds": PLAN_TTL_SECONDS,
            "impact": impacts[action],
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
    if action in ("add_client", "revoke_client", "set_client_limit"):
        name = _valid_client_name(args["client_name"])
        current = {record["name"]: record["status"] for record in _client_records()}
        if action == "add_client" and name in current:
            PLANS.pop(plan_id, None)
            return "Approval rejected: client name now exists; prepare a new action."
        if action in ("revoke_client", "set_client_limit") and current.get(name) != "valid":
            PLANS.pop(plan_id, None)
            return "Approval rejected: client is no longer valid; prepare a new action."
        if action == "add_client":
            argv = ["sudo", "-n", ACTION_WRAPPER, "add-client", name]
        elif action == "revoke_client":
            argv = ["sudo", "-n", ACTION_WRAPPER, "revoke-client", name]
        else:
            argv = ["sudo", "-n", ACTION_WRAPPER, "set-client-limit", name, args["value"]]
    elif action == "restart_service":
        units = _service_units()
        approved_units = set(args.get("units", "").split(","))
        if not units or not set(units).issubset(approved_units):
            PLANS.pop(plan_id, None)
            return "Approval rejected: OpenVPN service units changed since proposal."
        argv = ["sudo", "-n", ACTION_WRAPPER, "restart", ",".join(units)]
    elif action in ("set_port", "set_routing", "set_dns"):
        if not hmac.compare_digest(args.get("config_fingerprint", ""), _config_fingerprint()):
            PLANS.pop(plan_id, None)
            return "Approval rejected: server configuration changed after the proposal; prepare a new action."
        if action == "set_port":
            if not re.fullmatch(r"[0-9]{1,5}", args.get("value", "")) or not 1 <= int(args["value"]) <= 65535:
                return "Approval rejected: invalid port in plan."
            argv = ["sudo", "-n", ACTION_WRAPPER, "set-port", args["value"]]
        elif action == "set_routing":
            if args.get("value") not in ("full", "split"):
                return "Approval rejected: invalid routing mode in plan."
            argv = ["sudo", "-n", ACTION_WRAPPER, "set-routing", args["value"]]
        else:
            try:
                ipaddress.IPv4Address(args["value"])
                if args.get("secondary_value"):
                    ipaddress.IPv4Address(args["secondary_value"])
            except ipaddress.AddressValueError:
                return "Approval rejected: invalid DNS address in plan."
            argv = ["sudo", "-n", ACTION_WRAPPER, "set-dns", args["value"], args.get("secondary_value", "")]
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


def main() -> None:
    # Secure MCP Tunnel launches this process over stdio on the same VPS.
    mcp.run(transport="stdio")


if __name__ == "__main__":
    main()
