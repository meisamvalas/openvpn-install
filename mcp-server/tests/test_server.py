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


if __name__ == "__main__":
    unittest.main()
