# Zero Circle Salt Specification

Version 1.0.0

Copyright (C) 2026 Maximillian C Smith
SPDX-License-Identifier: GPL-3.0-or-later

## Native Apache Profile

```text
Profile: ZCS-128
Algorithm: bcrypt
Salt: 128 bits
Cost: 12
Format: $2y$
Maximum password length: 72 bytes
```

## Extended Apache Profile

```text
Profile: ZCS-128X
Algorithm: bcrypt
Salt: 128 bits
Cost: 14
```

## Experimental Maximum Profile

```text
Profile: ZCS-128-MAX
Algorithm: bcrypt
Salt: 128 bits
Cost: 17
```

Maximum cost is not recommended without testing
authentication latency and resource consumption.

## Argon2id Extended Profile

```text
Profile: ZCS-256X
Algorithm: Argon2id
Salt: 256 bits
Hash: 256 bits
Memory: 262144 KiB
Iterations: 3
Parallelism: 4
```

Argon2id requires a separate authentication engine.
The extended profile is a proposed specification,
not an implemented Apache authentication module.

## Salt Combinations

| Bits | Possible values |
|---|---|
| 128 | 3.402823669 x 10^38 |
| 256 | 1.157920892 x 10^77 |
| 512 | 1.340780793 x 10^154 |
| 1024 | 1.797693135 x 10^308 |

## bcrypt Work Factors

| Cost | Approximate work multiplier |
|---|---|
| 10 | 1024 |
| 12 | 4096 |
| 14 | 16384 |
| 16 | 65536 |
| 17 | 131072 |

Each increment approximately doubles the work.

## Apache Password Creation

```bash
htpasswd -c -B -C 12 .htpasswd administrator
```

Only use -c when creating a new password file.

## Apache Password Updates

```bash
htpasswd -B -C 12 .htpasswd administrator
```

## Salt Requirements

- Cryptographically secure random generation.
- Independent generation for each password.
- Algorithm-compatible salt length.
- No timestamp-based generation.
- No predictable arithmetic sequences.
- No deterministic salt reuse.
