import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from openvpn_manager_mcp import server


class ClientNameTests(unittest.TestCase):
    def test_valid_names(self):
        self.assertEqual(server._valid_client_name("client_01"), "client_01")

    def test_rejects_shell_metacharacters(self):
        for value in ("x;id", "../root", "a b", "", "a" * 65):
            with self.subTest(value=value), self.assertRaises(ValueError):
                server._valid_client_name(value)


class ClientInventoryTests(unittest.TestCase):
    @patch.object(server, "_run")
    def test_uses_privileged_allowlisted_helper_for_sanitized_metadata(self, run):
        run.return_value.returncode = 0
        run.return_value.stdout = json.dumps([
            {"name": "valid-client", "status": "valid", "expires": "20301231235959Z"},
            {"name": "revoked-client", "status": "revoked", "expires": "20301231235959Z"},
        ])
        rows = server._client_records()
        self.assertEqual(rows[0]["name"], "valid-client")
        self.assertEqual(rows[0]["status"], "valid")
        self.assertEqual(rows[1]["status"], "revoked")
        self.assertEqual(run.call_args.args[0], ["sudo", "-n", server.ACTION_WRAPPER, "list-clients"])
        self.assertNotIn("private_key", rows[0])

    @patch.object(server, "_run")
    def test_rejects_unexpected_inventory_schema(self, run):
        run.return_value.returncode = 0
        run.return_value.stdout = json.dumps([{"name": "client", "status": "valid", "private_key": "secret"}])
        with self.assertRaises(RuntimeError):
            server._client_records()


class DiagnosticsTests(unittest.TestCase):
    def test_diagnostics_reads_client_inventory_once_and_counts_expired(self):
        rows = [
            {"name": "active", "status": "valid", "expires": "20301231235959Z"},
            {"name": "old", "status": "expired", "expires": "20200101000000Z"},
        ]
        with (
            patch.object(server, "_client_records", return_value=rows) as inventory,
            patch.object(server, "_safe_config", return_value={}),
            patch.object(server, "_service_units", return_value=[]),
            patch.object(server, "_run") as run,
        ):
            run.return_value.stdout = ""
            run.return_value.stderr = ""
            output = server._local_diagnostics()

        inventory.assert_called_once_with()
        counts_text = output.split("=== CLIENT COUNTS ===\n", 1)[1]
        counts = json.loads(counts_text)
        self.assertEqual(counts, {"clients": 2, "valid": 1, "revoked": 0, "expired": 1})


class ActionWrapperInventoryTests(unittest.TestCase):
    def test_embedded_parser_reads_tab_delimited_easy_rsa_index(self):
        wrapper = Path(__file__).parents[1] / "openvpn-mcp-action"
        source = wrapper.read_text(encoding="utf-8")
        marker = "    python3 - \"$index\" <<'PY'\n"
        start = source.index(marker) + len(marker)
        end = source.index("\nPY\n", start)
        parser = source[start:end]

        rows = (
            "V\t20301231235959Z\t\t01\tunknown\t/CN=valid-client\n"
            "R\t20311231235959Z\t20250101000000Z\t02\tunknown\t/CN=revoked-client\n"
            "E\t20200101000000Z\t\t03\tunknown\t/CN=expired-client\n"
        )
        with tempfile.NamedTemporaryFile("w", encoding="utf-8") as index:
            index.write(rows)
            index.flush()
            result = subprocess.run(
                [sys.executable, "-c", parser, index.name],
                check=True, capture_output=True, text=True,
            )

        records = json.loads(result.stdout)
        self.assertEqual(
            [(row["name"], row["status"]) for row in records],
            [
                ("valid-client", "valid"),
                ("revoked-client", "revoked"),
                ("expired-client", "expired"),
            ],
        )
        self.assertEqual(records[0]["expires"], "20301231235959Z")


class ProposalTests(unittest.TestCase):
    def setUp(self):
        server.PLANS.clear()

    def tearDown(self):
        server.PLANS.clear()

    @patch.object(server, "_client_records", return_value=[{"name": "client1", "status": "valid", "expires": ""}])
    @patch.object(server, "_config_fingerprint", return_value="test-fingerprint")
    def test_routing_proposal_is_dry_run(self, _fingerprint, _clients):
        proposal = json.loads(server.openvpn_propose_action("set_routing", value="full"))
        self.assertEqual(proposal["status"], "prepared_not_applied")
        self.assertEqual(proposal["action"], "set_routing")
        self.assertEqual(proposal["arguments"]["value"], "full")
        self.assertIn(proposal["plan_id"], server.PLANS)

    @patch.object(server, "_client_records", return_value=[{"name": "client1", "status": "valid", "expires": ""}])
    @patch.object(server, "_config_fingerprint", return_value="test-fingerprint")
    def test_invalid_dns_is_rejected(self, _fingerprint, _clients):
        result = server.openvpn_propose_action("set_dns", value="999.1.1.1")
        self.assertIn("valid IPv4 addresses", result)

    @patch.object(server, "_client_records", return_value=[{"name": "client1", "status": "valid", "expires": ""}])
    @patch.object(server, "_config_fingerprint", return_value="test-fingerprint")
    def test_approval_is_blocked_when_writes_disabled(self, _fingerprint, _clients):
        proposal = json.loads(server.openvpn_propose_action("set_routing", value="split"))
        with patch.dict(os.environ, {"OPENVPN_MCP_ENABLE_VPS_WRITES": "false"}):
            result = server.openvpn_approve_action(proposal["plan_id"], proposal["approval_phrase"])
        self.assertIn("VPS writes are disabled", result)


    @patch.object(server, "_client_records", return_value=[{"name": "client1", "status": "valid", "expires": ""}])
    @patch.object(server, "_config_fingerprint", return_value="test-fingerprint")
    def test_port_proposal_validates_range(self, _fingerprint, _clients):
        proposal = json.loads(server.openvpn_propose_action("set_port", value="1194"))
        self.assertEqual(proposal["action"], "set_port")
        self.assertEqual(proposal["arguments"]["value"], "1194")

    @patch.object(server, "_client_records", return_value=[{"name": "client1", "status": "valid", "expires": ""}])
    @patch.object(server, "_config_fingerprint", return_value="test-fingerprint")
    def test_port_proposal_rejects_out_of_range(self, _fingerprint, _clients):
        result = server.openvpn_propose_action("set_port", value="70000")
        self.assertIn("1 to 65535", result)


class HttpSecurityTests(unittest.IsolatedAsyncioTestCase):

    def test_fastmcp_streamable_http_app_builds(self):
        app = server.mcp.streamable_http_app()
        self.assertIsNotNone(app)

    async def _request(self, headers):
        from openvpn_manager_mcp.http_server import PublicEndpointSecurity
        calls = []
        async def app(scope, receive, send):
            calls.append("called")
            await send({"type": "http.response.start", "status": 200, "headers": []})
            await send({"type": "http.response.body", "body": b"ok"})
        middleware = PublicEndpointSecurity(app, "a" * 64, {"198.51.100.10:8443"}, {"https://trusted.example"})
        sent = []
        async def send(message):
            sent.append(message)
        scope = {"type": "http", "path": "/mcp", "headers": headers}
        async def receive():
            return {"type": "http.request", "body": b"", "more_body": False}
        await middleware(scope, receive, send)
        return sent[0]["status"], calls

    async def test_missing_bearer_is_rejected(self):
        status, calls = await self._request([(b"host", b"198.51.100.10:8443")])
        self.assertEqual(status, 401)
        self.assertEqual(calls, [])

    async def test_wrong_host_is_rejected(self):
        status, calls = await self._request([
            (b"host", b"attacker.example"),
            (b"authorization", b"Bearer " + b"a" * 64),
        ])
        self.assertEqual(status, 421)
        self.assertEqual(calls, [])

    async def test_unapproved_origin_is_rejected(self):
        status, calls = await self._request([
            (b"host", b"198.51.100.10:8443"),
            (b"origin", b"https://evil.example"),
            (b"authorization", b"Bearer " + b"a" * 64),
        ])
        self.assertEqual(status, 403)
        self.assertEqual(calls, [])

    async def test_valid_bearer_and_host_reach_mcp(self):
        status, calls = await self._request([
            (b"host", b"198.51.100.10:8443"),
            (b"authorization", b"Bearer " + b"a" * 64),
        ])
        self.assertEqual(status, 200)
        self.assertEqual(calls, ["called"])


if __name__ == "__main__":
    unittest.main()
