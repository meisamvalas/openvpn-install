"""Authenticated HTTPS Streamable HTTP entry point for remote MCP clients."""
from __future__ import annotations

import hmac
import os
import ipaddress

import uvicorn
from starlette.types import ASGIApp, Message, Receive, Scope, Send

from .server import mcp


class PublicEndpointSecurity:
    """Fail-closed bearer, Host and Origin checks around the MCP ASGI app."""

    def __init__(self, app: ASGIApp, token: str, hosts: set[str], origins: set[str]) -> None:
        self.app = app
        self.token = token.encode("utf-8")
        self.hosts = hosts
        self.origins = origins

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        headers = {key.lower(): value for key, value in scope.get("headers", [])}
        path = scope.get("path", "")
        if path != "/mcp":
            await self._respond(send, 404, b'{"error":"not_found"}')
            return

        host = headers.get(b"host", b"").decode("latin-1").lower()
        if host not in self.hosts:
            await self._respond(send, 421, b'{"error":"invalid_host"}')
            return

        origin = headers.get(b"origin")
        if origin is not None and origin.decode("latin-1") not in self.origins:
            await self._respond(send, 403, b'{"error":"origin_not_allowed"}')
            return

        authorization = headers.get(b"authorization", b"")
        expected = b"Bearer " + self.token
        if not hmac.compare_digest(authorization, expected):
            await self._respond(
                send, 401, b'{"error":"unauthorized"}',
                extra=[(b"www-authenticate", b'Bearer realm="OpenVPN MCP"')],
            )
            return

        await self.app(scope, receive, send)

    @staticmethod
    async def _respond(
        send: Send, status: int, body: bytes,
        extra: list[tuple[bytes, bytes]] | None = None,
    ) -> None:
        headers = [
            (b"content-type", b"application/json"),
            (b"content-length", str(len(body)).encode("ascii")),
            (b"cache-control", b"no-store"),
        ]
        if extra:
            headers.extend(extra)
        await send({"type": "http.response.start", "status": status, "headers": headers})
        await send({"type": "http.response.body", "body": body})


def _csv_set(name: str) -> set[str]:
    return {item.strip() for item in os.getenv(name, "").split(",") if item.strip()}


def main() -> None:
    token = os.getenv("OPENVPN_MCP_BEARER_TOKEN", "")
    if len(token) < 64:
        raise SystemExit("OPENVPN_MCP_BEARER_TOKEN must be at least 64 characters.")
    hosts = {item.lower() for item in _csv_set("OPENVPN_MCP_ALLOWED_HOSTS")}
    if not hosts:
        raise SystemExit("OPENVPN_MCP_ALLOWED_HOSTS must contain the public IP and port.")
    for host in hosts:
        name = host.rsplit(":", 1)[0].strip("[]")
        try:
            ipaddress.ip_address(name)
        except ValueError as exc:
            raise SystemExit(f"Allowed Host must be an IP address with port: {host}") from exc

    cert = os.getenv("OPENVPN_MCP_TLS_CERT", "")
    key = os.getenv("OPENVPN_MCP_TLS_KEY", "")
    if not cert or not key or not os.path.isfile(cert) or not os.path.isfile(key):
        raise SystemExit("A valid IP TLS certificate and private key are required.")

    app = mcp.streamable_http_app(host="0.0.0.0")
    secured_app = PublicEndpointSecurity(app, token, hosts, _csv_set("OPENVPN_MCP_ALLOWED_ORIGINS"))
    uvicorn.run(
        secured_app,
        host="0.0.0.0",
        port=int(os.getenv("OPENVPN_MCP_PORT", "8443")),
        ssl_certfile=cert,
        ssl_keyfile=key,
        proxy_headers=False,
        server_header=False,
        date_header=False,
        access_log=False,
        log_level="info",
    )


if __name__ == "__main__":
    main()
