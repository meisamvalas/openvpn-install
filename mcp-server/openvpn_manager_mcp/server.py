"""Approval-gated MCP server for OpenVPN Personal Manager.

Read-only VPS diagnostics and GitHub branch inspection are available by default.
GitHub writes require a separately prepared plan and exact approval phrase.
No arbitrary remote shell commands are accepted.
"""
from __future__ import annotations
import base64, json, os, re, subprocess, time, uuid
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from mcp.server.fastmcp import FastMCP

REPOSITORY = os.getenv("OPENVPN_MCP_REPOSITORY", "meisamvalas/openvpn-install")
BRANCH = "feature/personal-openvpn-manager"
SSH_TARGET = os.getenv("OPENVPN_MCP_SSH_TARGET", "").strip()
GITHUB_TOKEN = os.getenv("GITHUB_TOKEN", "").strip()
PLAN_TTL_SECONDS = 600
MAX_RESPONSE_CHARS = 24000
PLANS: dict[str, dict[str, Any]] = {}
mcp = FastMCP("OpenVPN Personal Manager")

def _clip(value: str, limit: int = MAX_RESPONSE_CHARS) -> str:
    return value if len(value) <= limit else value[:limit] + "\n...[truncated]"

def _github_request(path: str, method: str = "GET", payload: dict[str, Any] | None = None) -> dict[str, Any]:
    if not GITHUB_TOKEN:
        raise RuntimeError("GITHUB_TOKEN environment variable is not configured.")
    body = None if payload is None else json.dumps(payload).encode("utf-8")
    request = Request("https://api.github.com" + path, data=body, method=method, headers={
        "Accept": "application/vnd.github+json",
        "Authorization": f"Bearer {GITHUB_TOKEN}",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "openvpn-personal-manager-mcp",
        **({"Content-Type": "application/json"} if body is not None else {}),
    })
    try:
        with urlopen(request, timeout=20) as response:
            raw = response.read().decode("utf-8")
            return json.loads(raw) if raw else {}
    except HTTPError as exc:
        detail = exc.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"GitHub API HTTP {exc.code}: {detail[:1000]}") from exc
    except (URLError, TimeoutError) as exc:
        raise RuntimeError(f"GitHub API request failed: {exc}") from exc

def _safe_repo_path(path: str) -> str:
    candidate = path.strip().lstrip("/")
    if not candidate or "\\" in candidate or any(p in ("", ".", "..") for p in candidate.split("/")):
        raise ValueError("Invalid repository path.")
    allowed = (candidate in ("openvpn-install.sh", "README.md", "LICENSE.txt")
               or candidate.startswith(".github/workflows/")
               or candidate.startswith("mcp-server/"))
    if not allowed:
        raise ValueError("Path is outside the MCP project-file allowlist.")
    return candidate

def _ssh_diagnostics() -> str:
    if not SSH_TARGET:
        return "Not configured. Set OPENVPN_MCP_SSH_TARGET to a verified SSH config alias."
    if not re.fullmatch(r"[A-Za-z0-9_.@:-]{1,128}", SSH_TARGET):
        raise ValueError("SSH target must be a simple SSH host alias.")
    remote_script = r"""
set +e
echo '=== HOST ==='; hostnamectl 2>/dev/null || hostname
echo '=== OS ==='; cat /etc/os-release 2>/dev/null
echo '=== UPTIME / LOAD ==='; uptime
echo '=== MEMORY ==='; free -h 2>/dev/null
echo '=== DISK ==='; df -hT /
echo '=== OPENVPN UNITS ==='; systemctl list-units --all --type=service 'openvpn*' --no-pager 2>&1
echo '=== OPENVPN STATUS ==='
for unit in openvpn-server@server.service openvpn@server.service openvpn-server@server-udp.service openvpn-server@server-tcp.service; do
  systemctl is-active "$unit" 2>/dev/null | sed "s#^#$unit: #"
done
echo '=== LISTENERS ==='; ss -lntup 2>&1
echo '=== ADDRESSES ==='; ip -brief address 2>&1
echo '=== ROUTES ==='; ip -4 route show table main 2>&1
echo '=== POLICY RULES ==='; ip -4 rule show 2>&1
echo '=== FIREWALLD ==='; if command -v firewall-cmd >/dev/null 2>&1; then firewall-cmd --state; firewall-cmd --list-all; else echo 'firewalld not installed'; fi
echo '=== IPTABLES NAT ==='; if command -v iptables-save >/dev/null 2>&1; then iptables-save -t nat; else echo 'iptables-save unavailable'; fi
echo '=== RECENT OPENVPN LOGS ==='; journalctl -u 'openvpn*' -n 80 --no-pager 2>&1
"""
    result = subprocess.run(
        ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "--", SSH_TARGET, "bash", "-s"],
        input=remote_script, text=True, capture_output=True, timeout=75, check=False)
    output = (result.stdout or "") + (("\nSTDERR:\n" + result.stderr) if result.stderr else "")
    if result.returncode:
        output += f"\nSSH exit code: {result.returncode}"
    return _clip(output)

@mcp.tool()
def vps_diagnostics() -> str:
    """Collect read-only VPS, OpenVPN, route, firewall and recent-log diagnostics over SSH."""
    try:
        return _ssh_diagnostics()
    except Exception as exc:
        return f"VPS diagnostics failed: {exc}"

@mcp.tool()
def github_branch_status() -> str:
    """Read the pinned development branch head; never accesses master."""
    try:
        data = _github_request(f"/repos/{REPOSITORY}/branches/{BRANCH}")
        return json.dumps({"repository": REPOSITORY, "branch": BRANCH,
            "commit_sha": data.get("commit", {}).get("sha"),
            "protected": data.get("protected"),
            "commit_url": data.get("commit", {}).get("html_url")}, indent=2)
    except Exception as exc:
        return f"GitHub branch check failed: {exc}"

@mcp.tool()
def github_read_file(path: str) -> str:
    """Read a project file from the pinned feature branch."""
    try:
        safe = _safe_repo_path(path)
        data = _github_request(f"/repos/{REPOSITORY}/contents/{safe}?ref={BRANCH}")
        content = base64.b64decode(data.get("content", "")).decode("utf-8", errors="replace")
        return json.dumps({"repository": REPOSITORY, "branch": BRANCH, "path": safe,
            "blob_sha": data.get("sha"), "content": _clip(content)}, ensure_ascii=False, indent=2)
    except Exception as exc:
        return f"GitHub file read failed: {exc}"

@mcp.tool()
def github_propose_file_update(path: str, content: str, reason: str) -> str:
    """Prepare a file update without writing; return a one-time approval phrase."""
    try:
        safe = _safe_repo_path(path)
        if not reason.strip() or len(reason) > 1000:
            raise ValueError("Reason must contain 1-1000 characters.")
        if len(content.encode("utf-8")) > 900_000:
            raise ValueError("Proposed file exceeds 900 KB.")
        current = _github_request(f"/repos/{REPOSITORY}/contents/{safe}?ref={BRANCH}")
        plan_id = uuid.uuid4().hex[:12]
        PLANS[plan_id] = {"path": safe, "content": content, "expected_sha": current.get("sha"),
            "reason": reason.strip(), "expires": time.monotonic() + PLAN_TTL_SECONDS}
        return json.dumps({"status": "prepared_not_applied", "plan_id": plan_id,
            "approval_phrase": f"APPLY {plan_id}", "repository": REPOSITORY, "branch": BRANCH,
            "path": safe, "current_blob_sha": current.get("sha"),
            "expires_in_seconds": PLAN_TTL_SECONDS, "reason": reason.strip(),
            "warning": "No write occurred. Approval is a separate tool call and stale SHAs are rejected."},
            ensure_ascii=False, indent=2)
    except Exception as exc:
        return f"Could not prepare GitHub update: {exc}"

@mcp.tool()
def github_approve_file_update(plan_id: str, approval_phrase: str) -> str:
    """Apply a prepared update only with its exact phrase; re-fetch and reject stale file SHA."""
    plan = PLANS.get(plan_id)
    if not plan:
        return "Approval rejected: unknown or consumed plan."
    if time.monotonic() > plan["expires"]:
        PLANS.pop(plan_id, None)
        return "Approval rejected: plan expired; prepare a new proposal."
    if approval_phrase != f"APPLY {plan_id}":
        return f"Approval rejected: exact phrase required: APPLY {plan_id}"
    if os.getenv("OPENVPN_MCP_ENABLE_GITHUB_WRITES", "").lower() != "true":
        return "GitHub writes are disabled by server policy. Administrator must explicitly enable OPENVPN_MCP_ENABLE_GITHUB_WRITES."
    try:
        path = _safe_repo_path(plan["path"])
        current = _github_request(f"/repos/{REPOSITORY}/contents/{path}?ref={BRANCH}")
        if current.get("sha") != plan["expected_sha"]:
            PLANS.pop(plan_id, None)
            return "Approval rejected: file changed since proposal. Re-read and prepare a fresh patch."
        payload = {"message": f"mcp: {plan['reason'][:60]}",
            "content": base64.b64encode(plan["content"].encode("utf-8")).decode("ascii"),
            "sha": plan["expected_sha"], "branch": BRANCH}
        result = _github_request(f"/repos/{REPOSITORY}/contents/{path}", method="PUT", payload=payload)
        PLANS.pop(plan_id, None)
        return json.dumps({"status": "applied", "repository": REPOSITORY, "branch": BRANCH,
            "path": path, "commit_sha": result.get("commit", {}).get("sha"),
            "new_blob_sha": result.get("content", {}).get("sha")}, indent=2)
    except Exception as exc:
        return f"GitHub update failed: {exc}"

def main() -> None:
    mcp.run(transport="stdio")

if __name__ == "__main__":
    main()
