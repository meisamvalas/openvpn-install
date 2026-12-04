# OpenVPN Personal Manager

An independently maintained, interactive OpenVPN server installer and management tool.

## Features

- Guided installation with explicit recommendations, defaults, input validation and a final confirmation before system changes
- Arrow-key terminal interface (Up/Down, Enter, Esc), with a numbered fallback when a real TTY is unavailable
- Server summary showing IP, OS, CPU/RAM and OpenVPN service status
- UDP, TCP, or both protocols; dual mode runs two server instances with separate tunnel interfaces and subnets
- Separate client profiles for UDP and TCP when dual mode is enabled
- Full-tunnel or split-tunnel routing
- IPv4 subnet selection with private-range, canonical-CIDR and overlap checks against local routes/interfaces
- Port availability checks for the selected transport(s), with firewall updates and rollback on port changes
- Client DNS selection, including custom resolvers
- Configurable certificate lifetime and certificate revocation
- Optional per-client username/password authentication in addition to certificates
- Configurable password minimum length and failed-login lockout policy
- Per-client simultaneous connection limits
- Server configuration inspection and OpenVPN uninstall with confirmation
- Preservation of existing sysctl configuration, `/etc/rc.local` contents and pre-existing firewalld rules during installation/removal

## Supported systems

The installer contains platform detection and package-management paths for Ubuntu, Debian, AlmaLinux, Rocky Linux, CentOS, RHEL, Fedora, openSUSE and Amazon Linux. Minimum supported versions are checked by the script. Review the current support checks in `openvpn-install.sh` before using older distributions.

## Installation

Run the following commands on the target Linux server. Installation must be performed from an interactive SSH terminal. Download the script first; do not pipe it directly into a shell.

```bash
wget -O openvpn-install.sh https://raw.githubusercontent.com/meisamvalas/openvpn-install/feature/personal-openvpn-manager/openvpn-install.sh
chmod 700 openvpn-install.sh
sudo bash ./openvpn-install.sh
```

If logged in as root, run `bash ./openvpn-install.sh` without `sudo`.

For a single-command installation from an interactive SSH terminal:

```bash
sudo bash -c 'wget -O /usr/local/sbin/openvpn-install https://raw.githubusercontent.com/meisamvalas/openvpn-install/feature/personal-openvpn-manager/openvpn-install.sh && chmod 700 /usr/local/sbin/openvpn-install && /usr/local/sbin/openvpn-install'
```

### Installation wizard

The wizard performs preflight checks and then guides you through:

1. Server address selection: detects the local IPv4 address, checks for NAT/public IPv4, and supports a DNS hostname as the client connection address.
2. Protocol: UDP (recommended), TCP, or both.
3. VPN subnet(s): validates private IPv4 CIDRs and checks overlap with routes and local interface networks. Dual mode requires two non-overlapping subnets.
4. Listening port: validates the range and checks whether the selected UDP/TCP socket is already bound.
5. Client DNS: system resolvers, Google, Cloudflare, OpenDNS, Quad9, AdGuard, or custom IPv4 DNS servers.
6. Routing: full tunnel (default) or split tunnel.
7. Certificate lifetime: 825 days by default; configurable from 30 to 36,500 days.
8. Authentication policy: minimum password length (12 by default), failed attempts (5 by default), and lockout duration (15 minutes by default).
9. First client: client name, certificate-only or certificate plus username/password, and simultaneous connection limit (1 by default).
10. A configuration summary, including protocol, port, address, DNS, subnets, routing, certificate lifetime, authentication policy and security settings.

The installer does not install OpenVPN or change the server configuration until you explicitly confirm the final summary. Secure data-channel defaults are AES-256-GCM, TLS 1.2 minimum and `tls-crypt`; the installer does not offer weaker cipher choices.

If a required utility such as `iproute` or `wget` is missing, the script asks before installing that prerequisite. Declining a required prerequisite safely aborts setup.

**There is no `--auto` option or unattended server-installation path.** Installation options are selected interactively so that network, firewall and protocol choices are reviewed before changes are made.

## Client profile files

- UDP only: `CLIENT_NAME.ovpn`
- TCP only: `CLIENT_NAME.ovpn`
- Both protocols: two independent files, `CLIENT_NAME-udp.ovpn` and `CLIENT_NAME-tcp.ovpn`

Each dual-mode profile contains only its own protocol and endpoint; it does not contain a multi-connection fallback block. Exported profiles contain private key material and must be treated as credentials.

## After installation

Run the script again as root to open the interactive management menu.

**Client Management**
- Add a new client
- Export a client's profile
- List existing clients
- Revoke a client certificate and remove its associated credentials, limits and exported profiles
- Set a per-client simultaneous connection limit

**Server Settings**
- Change the OpenVPN port, update firewall rules and roll back if restart fails
- Change full-tunnel/split-tunnel routing
- Change client DNS resolvers
- View the active server configuration and service status

**Authentication Settings**
- Enable, update or disable per-client username/password authentication
- Configure minimum password length, failed-login threshold and lockout duration

The menu uses Up/Down to move, Enter to select and Esc to go back or open the exit confirmation. If the process is not attached to a TTY, a numbered menu is shown instead.

Client management also supports these command-line operations:

```bash
sudo bash ./openvpn-install.sh --addclient CLIENT_NAME
sudo bash ./openvpn-install.sh --exportclient CLIENT_NAME
sudo bash ./openvpn-install.sh --listclients
sudo bash ./openvpn-install.sh --revokeclient CLIENT_NAME
sudo bash ./openvpn-install.sh --uninstall
```

Revocation and uninstall actions require confirmation. Use `sudo bash ./openvpn-install.sh --help` for the supported options.

## Network and firewall

Open the selected VPN port in both the VPS/provider firewall and the host firewall. When both protocols are enabled, allow both UDP and TCP on that port. Confirm that the provider permits VPN traffic and that the server has a working TUN device.

Dual mode uses separate tunnel interfaces and IPv4 client subnets: UDP uses `tun0` / `10.8.0.0/24`, while TCP uses `tun1` / `10.9.0.0/24` by default. You can choose other non-overlapping private subnets during installation.

The installer enables IP forwarding and configures host firewall/NAT rules. It tracks only firewalld rules it adds, records and restores the previous forwarding and TCP-tuning values, backs up pre-existing managed sysctl files and preserves the original `/etc/rc.local` file when applicable. It does not intentionally disable unrelated GRE, Backhaul, WireGuard, IPsec or container networking. Still review routing/NAT policy before combining this setup with custom tunnels, policy routing, containers or other VPN software.

## Validation

Run a local syntax check before deployment:

```bash
bash -n openvpn-install.sh
```

GitHub Actions checks installer syntax, command-line argument behavior, legacy download references, generated authentication-hook syntax, CIDR/subnet helpers, protocol/profile invariants and UDP/TCP listening-port detection.

CI checks do not replace a real installation test on a disposable VM/VPS. Test installation, client connectivity, reboot persistence, port changes, authentication, revocation and uninstall before production deployment.

## Security

- Run the installer only on systems you administer.
- Read the final summary before confirming installation.
- Use unique, strong passwords if username/password authentication is enabled; authentication credential temporary files are directed to `/dev/shm`.
- Treat generated client profiles and private keys as secrets; transfer them securely and use restrictive file permissions.
- Revoke a client immediately if its profile or private key is exposed.
- Back up the OpenVPN PKI and configuration securely before significant changes.
- See [SECURITY.md](SECURITY.md) for vulnerability reporting guidance.

## Project history and attribution

This repository is maintained independently and builds on prior open-source work by Nyr, hwdsl2 and other contributors. Original copyright notices and the MIT license are retained. See [LICENSE.txt](LICENSE.txt).

## License

MIT. See [LICENSE.txt](LICENSE.txt).
