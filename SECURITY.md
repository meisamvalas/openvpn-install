# Security Policy

## Supported version

Security fixes should be made against the actively maintained `feature/personal-openvpn-manager` branch. Other branches may not contain the latest security changes.

## Reporting a vulnerability

Do not publish private keys, client certificates, `.ovpn` profiles, passwords, password hashes, server addresses, or exploit details in a public issue or pull request.

If GitHub private vulnerability reporting is enabled for this repository, use it to submit a report. Otherwise, contact the repository maintainer privately through the GitHub profile: https://github.com/meisamvalas.

Include the affected commit, operating system and version, deployment context, impact, and concise reproduction steps. Redact credentials and identifying server information.

## Operational guidance

- Treat exported `.ovpn` profiles as secrets because they contain private key material.
- Use unique credentials for each client and revoke compromised certificates promptly.
- Keep OpenVPN, EasyRSA, and the host operating system updated.
- Review firewall and routing changes before applying them to production servers.
- Back up the PKI and server configuration securely; never commit backups to this repository.
