# OpenVPN Personal Manager — Client Guide

OpenVPN clients are available for [Windows, macOS, iOS, Android, and Linux](https://openvpn.net/vpn-client/). macOS users may also use [Tunnelblick](https://tunnelblick.net).

## Import a profile

1. Create a client from the server's OpenVPN Personal Manager menu (option 1).
2. Transfer the generated `.ovpn` file to the device using a secure channel.
3. Import the profile into your OpenVPN client application.
4. If username/password authentication is enabled for that client, enter the separate credentials when prompted.

An `.ovpn` file contains private key material. Treat it as a password: do not email it in plain text, publish it, or store it in an unprotected location.

## Manage clients

Run the script again as root: `sudo bash openvpn-install.sh`. The interactive menu supports adding clients, exporting profiles, listing clients, revoking certificates, setting per-client simultaneous connection limits, managing optional username/password authentication, changing the server port, and uninstalling OpenVPN.

When a server port is changed, existing client profiles do not update automatically. Re-export each profile so it contains the new endpoint.

## Command-line options

Run `sudo bash openvpn-install.sh --help` for the authoritative options supported by the installed script. Current client-related options include `--addclient`, `--exportclient`, `--listclients`, and `--revokeclient`; uninstall is available through `--uninstall`.

## Related documentation

See [the main README](../README.md) for installation, protocol, firewall, security, and validation notes. For client application setup, use the official [OpenVPN client documentation](https://openvpn.net/vpn-client/).
