# Changelog

## Version 1.0.1

Copyright (C) 2026 Maximillian C Smith
SPDX-License-Identifier: GPL-3.0-or-later

### Changed

- Simplified TLS cipher-suite configuration.
- Retained secure OpenSSL TLS 1.3 defaults.
- Added required Apache module instructions.
- Quoted certificate and directory paths.
- Disabled directory options.
- Preserved independent bcrypt salt generation.
- Corrected password file permission instructions.
- Added configuration validation before reload.
- Added Apache diagnostic commands.

### Security

- TLS 1.2 and TLS 1.3.
- AES-GCM authenticated encryption.
- Forward secrecy.
- bcrypt 128-bit independent salts.
- HTTPS enforcement.
- Restricted credential file permissions.

### License

GNU General Public License v3.0 or later.
