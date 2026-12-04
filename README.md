# OpenVPN Personal Manager

An independently maintained, interactive OpenVPN server installer and management tool.

## Features

- Guided, step-by-step installation; there is no unattended installation mode
- Interactive server management menu
- Add, export, list and revoke client certificates and profiles
- Optional per-client username/password authentication in addition to certificates
- Per-client simultaneous connection limits
- OpenVPN listening-port changes with firewall updates and rollback handling
- UDP, TCP, or both protocols on the same port using separate tunnel interfaces and subnets

## Supported systems

The installer contains platform detection and package-management paths for Ubuntu, Debian, AlmaLinux, Rocky Linux, CentOS, RHEL, Fedora, openSUSE and Amazon Linux. Minimum supported versions are checked by the script. Review the current support checks in `openvpn-install.sh` before using older distributions.

## Installation

Run the following commands on the target Linux server. The installation must be performed from an interactive SSH terminal; do not pipe the script into a shell or run it from a non-interactive job.

```bash
wget -O openvpn-install.sh https://raw.githubusercontent.com/meisamvalas/openvpn-install/feature/personal-openvpn-manager/openvpn-install.sh
chmod 700 openvpn-install.sh
sudo bash ./openvpn-install.sh
```

If logged in as root, run `bash ./openvpn-install.sh` without `sudo`.

The installer guides you through these steps:

1. Checks root privileges, Linux distribution/version, kernel and TUN availability.
2. Detects the server's IPv4 address and asks you to choose the connection address. If the server is behind NAT and the public address cannot be detected, it asks you to enter it. You can also specify a DNS name.
3. Choose UDP, TCP, or both. UDP is the recommended default; selecting both creates two separate OpenVPN server instances.
4. Choose the listening port (default: `1194`).
5. Choose the DNS resolvers pushed to VPN clients, or enter custom IPv4 DNS servers.
6. Choose the first client name (default: `client`).
7. Review the complete configuration summary. No OpenVPN installation or server configuration begins until you explicitly answer `y` to the final confirmation prompt.

If a required utility such as `iproute` or `wget` is missing, the script asks before installing that prerequisite. Declining a prerequisite installation safely aborts setup.

**There is no `--auto` option or unattended server-installation path.** Installation options are selected interactively so that network, firewall and protocol choices are reviewed before changes are made.

## After installation

Run the script again as root to open the interactive management menu. It supports:

- Adding and exporting client profiles
- Listing and revoking clients
- Setting per-client simultaneous connection limits
- Managing optional per-client username/password authentication
- Changing the server port
- Removing OpenVPN (with an explicit confirmation)

Client management also supports these command-line operations:

```bash
sudo bash ./openvpn-install.sh --addclient CLIENT_NAME
sudo bash ./openvpn-install.sh --exportclient CLIENT_NAME
sudo bash ./openvpn-install.sh --listclients
sudo bash ./openvpn-install.sh --revokeclient CLIENT_NAME
```

Revocation and uninstall actions require confirmation. Use `sudo bash ./openvpn-install.sh --help` for the supported options.

Treat exported `.ovpn` files as credentials: they contain private key material. Transfer them securely, store them with restrictive permissions and revoke a client if its profile is exposed.

## Network and firewall

Open the selected VPN port in both the VPS/provider firewall and the host firewall. When both protocols are enabled, allow both UDP and TCP on that port. Confirm that the provider permits VPN traffic and that the server has a working TUN device.

The dual-protocol configuration uses separate tunnel interfaces and IPv4 client subnets: UDP uses `tun0` / `10.8.0.0/24`, while TCP uses `tun1` / `10.9.0.0/24`. Review the generated configuration and host routing/NAT policy before combining this setup with custom tunnels, policy routing, containers or other VPN software.

## Validation

Run a local syntax check before deployment:

```bash
bash -n openvpn-install.sh
```

GitHub Actions also checks installer syntax, command-line argument behavior, legacy download references and the generated authentication hook scripts.

## Security

- Run the installer only on systems you administer.
- Read the final summary before confirming installation.
- Review firewall, routing and authentication changes before production use.
- Use unique, strong passwords if username/password authentication is enabled.
- Treat generated client profiles and private keys as secrets.
- Back up the OpenVPN PKI and configuration securely before significant changes.
- See [SECURITY.md](SECURITY.md) for vulnerability reporting guidance.

## Project history and attribution

This repository is maintained independently and builds on prior open-source work by Nyr, hwdsl2 and other contributors. Original copyright notices and the MIT license are retained. See [LICENSE.txt](LICENSE.txt).

## License

MIT. See [LICENSE.txt](LICENSE.txt).
