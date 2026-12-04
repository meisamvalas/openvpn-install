# OpenVPN Personal Manager

A standalone, interactive OpenVPN server installer and management script maintained in this repository.

## Highlights

- Interactive installation and a repeatable management menu
- Add, export, list, and revoke client certificates and profiles
- Optional per-client username/password authentication in addition to certificates
- Per-client connection limits
- Change the OpenVPN listening port with firewall updates and rollback handling
- Optional simultaneous UDP and TCP server instances on the same port, using separate tunnel interfaces and IPv4 client subnets
- Generated client profiles with the appropriate connection and authentication settings
- Bash syntax checks for the installer and generated authentication hooks

## Supported systems

The installer includes platform detection and package-management paths for Ubuntu, Debian, AlmaLinux, Rocky Linux, CentOS, RHEL, Fedora, openSUSE, and Amazon Linux. Minimum supported versions are enforced by the script; check the installer before deploying on older distributions.

## Installation

Run these commands on a supported Linux server with root or sudo access:

```bash
wget -O openvpn-install.sh https://raw.githubusercontent.com/meisamvalas/openvpn-install/feature/personal-openvpn-manager/openvpn-install.sh
chmod +x openvpn-install.sh
sudo bash openvpn-install.sh
```

For unattended installation with defaults:

```bash
sudo bash openvpn-install.sh --auto
```

Example using both transport protocols:

```bash
sudo bash openvpn-install.sh --auto --proto both --port 1194
```

Run `sudo bash openvpn-install.sh --help` for current command-line options. The interactive menu is the primary interface for managing an installed server.

## Client and server management

After installation, run the script again as root. The menu provides client creation, profile export, client listing, certificate revocation, per-client connection limits, optional client authentication management, listening-port changes, and uninstall controls.

Treat exported `.ovpn` profiles and client passwords as credentials. Store them securely and revoke access immediately if a profile or password is exposed.

## Network and firewall notes

Open the selected VPN port in both the VPS/provider firewall and the host firewall. When both protocols are enabled, allow both UDP and TCP on the configured port. Confirm that your hosting provider permits VPN traffic and that the server has a working TUN device.

The optional TCP and UDP instances use separate tunnel interfaces and IPv4 client subnets. Review the generated server configuration and host routing/NAT policy before combining this setup with custom tunnels, policy routing, containers, or other VPN software.

## Validation

The repository includes a GitHub Actions workflow that checks Bash syntax for the main installer and generated authentication hook scripts.

Run the basic syntax check locally:

```bash
bash -n openvpn-install.sh
```

## Security

- Run the installer only on systems you administer.
- Review firewall, routing, and authentication changes before production use.
- Use unique, strong passwords when optional username/password authentication is enabled.
- Treat generated client profiles as secrets; they contain private key material.
- Keep the operating system and OpenVPN packages updated.
- Back up the OpenVPN PKI and configuration securely before significant changes.
- See [SECURITY.md](SECURITY.md) for vulnerability reporting guidance.

## Project history and attribution

This repository is maintained independently. It builds on prior open-source work by Nyr and contributors and incorporates work from the hwdsl2 OpenVPN installer. Original copyright notices and the MIT license are retained in the source and license file. See [LICENSE.txt](LICENSE.txt).

## License

MIT. See [LICENSE.txt](LICENSE.txt).
