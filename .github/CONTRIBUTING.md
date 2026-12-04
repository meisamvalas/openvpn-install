# Contributing to OpenVPN Personal Manager

Thanks for helping improve this project. Contributions should focus on the installer, client management, security, reliability, and documentation maintained in this repository.

## Before you start

- Search this repository's existing issues and pull requests.
- Keep changes focused and explain operational impact.
- For OpenVPN, EasyRSA, Linux distribution, or systemd behavior, consult the relevant upstream documentation.
- Never include private keys, client certificates, `.ovpn` profiles, VPN credentials, password hashes, or unredacted server logs.

## Pull requests

- Update `README.md` and relevant files under `docs/` when behavior, options, service names, paths, or defaults change.
- State the Linux distribution, version, architecture, hosting environment, protocol, and port used for testing.
- Describe which paths were tested: installation, client creation/export/revocation, authentication, connection limits, port changes, and uninstall.
- Explain any firewall, routing, authentication, or persistent system configuration changes.

## Testing

- Run `bash -n openvpn-install.sh`.
- Run the GitHub Actions syntax workflow.
- Run ShellCheck when changing shell code and address new findings where practical.
- Test on a disposable VM before using destructive or system-level changes on a production server.
- Verify OpenVPN services and inspect relevant `journalctl` output after installation or configuration changes.
