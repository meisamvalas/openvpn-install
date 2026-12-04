import json
import os
import unittest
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
    @patch.object(server.Path, "is_file", return_value=True)
    @patch.object(server.Path, "read_text", return_value=(
        "V\t20301231235959Z\t\t01\tunknown\t/CN=valid-client\n"
        "R\t20301231235959Z\t250101000000Z\t02\tunknown\t/CN=revoked-client\n"))
    def test_parses_only_certificate_metadata(self, _read, _exists):
        rows = server._client_records()
        self.assertEqual(rows[0]["name"], "valid-client")
        self.assertEqual(rows[0]["status"], "valid")
        self.assertEqual(rows[1]["status"], "revoked")
        self.assertNotIn("private_key", rows[0])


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


if __name__ == "__main__":
    unittest.main()
