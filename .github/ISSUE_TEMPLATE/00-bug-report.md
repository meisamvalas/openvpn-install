---
name: Bug report
about: Report a reproducible problem with OpenVPN Personal Manager
title: ''
labels: ''
assignees: ''

---

**Checklist**

- [ ] I read the [README](https://github.com/meisamvalas/openvpn-install/blob/feature/personal-openvpn-manager/README.md)
- [ ] I followed the [client configuration guide](https://github.com/meisamvalas/openvpn-install/blob/feature/personal-openvpn-manager/docs/clients.md)
- [ ] I searched existing [Issues](https://github.com/meisamvalas/openvpn-install/issues)
- [ ] This report concerns this installer/manager rather than OpenVPN itself

Before posting logs or configuration, remove private keys, client certificates, `.ovpn` profiles, passwords, hashes, public addresses you do not want disclosed and other secrets.

## Problem description

## Steps to reproduce

1.
2.

## Expected behavior

## Logs

Include relevant redacted logs. Useful commands:

```bash
sudo systemctl status openvpn-server@server
sudo journalctl -u openvpn-server@server -n 50
sudo systemctl status openvpn-iptables
sudo journalctl -u openvpn-iptables -n 50
```

On some distributions the service is named `openvpn@server`.

## Server information

- OS and version:
- Architecture:
- Hosting provider:
- External firewall/NAT:
- Installer revision/commit:
- Installation choices (protocol, port, DNS):

## Client information

- Device and OS:
- OpenVPN client application/version:
- Connection protocol:

## Configuration

If relevant, include redacted snippets from `/etc/openvpn/server/server.conf`. Never attach full `.ovpn` profiles, private keys, client certificates or passwords.

## Additional context
