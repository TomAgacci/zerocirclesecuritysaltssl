# zerocirclesecuritysaltssl
Combined Salts and SSL scripts for apache to update wordpress deployments and other apache servers.
# Zero Circle Security

Version 1.0.0

Copyright (C) 2026 Maximillian C Smith
SPDX-License-Identifier: GPL-3.0-or-later

## Description

Zero Circle Security combines two security frameworks:

- ZCS: Zero Circle Salt
- ZCT: Zero Circle TLS

ZCS protects stored passwords using independently
generated cryptographic salts and configurable
password hashing parameters.

ZCT protects network communications using established
TLS encryption protocols.

## Architecture

```text
CLIENT
  |
  v
ZERO CIRCLE TLS
  |
  +-- TLS 1.3
  +-- TLS 1.2
  +-- AES-GCM
  +-- ChaCha20-Poly1305
  |
  v
APACHE HTTP SERVER
  |
  v
ZERO CIRCLE SALT
  |
  +-- Password
  +-- Independent Salt
  +-- Computational Cost
  +-- bcrypt
  |
  v
AUTHENTICATION
```

## Requirements

- Debian or Ubuntu Linux
- Apache HTTP Server 2.4
- OpenSSL 1.1.1 or later with TLS 1.3 support
- Apache htpasswd
- Python 3
- Bash
- Valid domain name
- Valid TLS certificate

Use currently supported versions of all dependencies.

## Installation

Replace example.com in zero-circle-tls.conf with
your actual domain.

Obtain a valid TLS certificate before installation.

```bash
chmod +x install.sh
chmod +x generate-password.sh
chmod +x test-tls.sh

sudo bash install.sh
```

## Password Generation

```bash
./generate-password.sh
```

## Independent Salt Generation

```bash
python3 generate-salt.py 128
python3 generate-salt.py 256
python3 generate-salt.py 512
```

The standalone salt generator is experimental.
Apache bcrypt generates its own compatible salts.

## TLS Testing

```bash
./test-tls.sh example.com
```

## Security Profiles

| Profile | Algorithm | Salt | Cost |
|---|---|---|---|
| ZCS-128 | bcrypt | 128-bit | 12 |
| ZCS-128X | bcrypt | 128-bit | 14 |
| ZCS-128-MAX | bcrypt | 128-bit | 17 |
| ZCS-256 | Argon2id | 256-bit | 64 MiB |
| ZCS-256X | Argon2id | 256-bit | 256 MiB |
| ZCS-256-ULTRA | Argon2id | 256-bit | 2 GiB |

Argon2id profiles require a separate authentication
implementation and are not implemented by Apache
Basic Authentication in this repository.

Benchmark all cost parameters before deployment.

## Zero Circle Mathematical Principle

```text
S[i] = CSPRNG(N)

H[i] = KDF(P[i], S[i], C, M, L)

Z[i] = (S[i], C, M, L, H[i])
```

Salts must be generated independently and must never
be derived from previous salts or passwords.

## Security Notice

Never commit production passwords, private keys,
password databases or secret credentials to Git.

Zero Circle Math is an experimental security
parameter-management framework.

It does not replace established cryptographic
algorithms or provide a guarantee of impenetrability.

## License

GNU General Public License v3.0 or later.

Copyright (C) 2026 Maximillian C Smith

https://www.gnu.org/licenses/gpl-3.0.html
