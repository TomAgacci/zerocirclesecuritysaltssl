# Zero Circle TLS Specification

Version 1.0.0

Copyright (C) 2026 Maximillian C Smith
SPDX-License-Identifier: GPL-3.0-or-later

## Supported Protocols

- TLS 1.3
- TLS 1.2

## Disabled Protocols

- SSL 2.0
- SSL 3.0
- TLS 1.0
- TLS 1.1

## TLS 1.3 Cipher Suites

```text
TLS_AES_256_GCM_SHA384
TLS_CHACHA20_POLY1305_SHA256
TLS_AES_128_GCM_SHA256
```

## Cryptographic Layers

```text
Layer 1: TLS certificate authentication
Layer 2: Ephemeral key agreement
Layer 3: Authenticated encryption
Layer 4: Apache Basic Authentication
Layer 5: bcrypt password verification
Layer 6: Independent password salts
```

## Modular Security Parameters

```text
T = TLS protocol
E = Encryption algorithm
K = Session key
S = Password salt
C = Password hashing cost
H = Password hash
```

```text
ZCT = (T, E, certificate configuration)

ZCS = (S, C, H)
```

TLS keys must not be derived from password salts.

TLS session keys must be established by the
standard TLS protocol implementation.

## Certificate Requirements

- Valid hostname.
- Valid certificate chain.
- Protected private key.
- Trusted certificate authority for public services.
- Automated certificate renewal.
- Supported OpenSSL implementation.

## Server Requirements

- HTTPS redirection.
- Directory indexing disabled.
- TLS compression disabled.
- Session tickets disabled by default.
- Password database outside the web root.
- Authentication rate limiting recommended.
- Restricted server file permissions.

## References

Apache mod_ssl:
https://httpd.apache.org/docs/2.4/mod/mod_ssl.html

Apache htpasswd:
https://httpd.apache.org/docs/2.4/programs/htpasswd.html

TLS 1.3 RFC 8446:
https://www.rfc-editor.org/rfc/rfc8446

Argon2 RFC 9106:
https://www.rfc-editor.org/rfc/rfc9106

OWASP Password Storage:
https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html

## License

GPL-3.0-or-later

Copyright (C) 2026 Maximillian C Smith
