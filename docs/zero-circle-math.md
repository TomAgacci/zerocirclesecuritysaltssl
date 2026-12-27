# Zero Circle Math

Copyright (C) 2026 Maximillian C Smith
SPDX-License-Identifier: GPL-3.0-or-later

## Independent Entropy Architecture

Zero Circle Math defines a parameter-management
framework in which independent salt values are
generated without recursive dependency.

## Variables

```text
P = Password
S = Salt
N = Salt bit length
C = Computational cost
M = Memory parameter
L = Parallel processing lanes
H = Password hash
Q = Possible salt values
```

## Salt Space

```text
Q = 2^N

0 <= S < Q
```

## Independent Generation

```text
S[i] = CSPRNG(N)

S[i+1] = CSPRNG(N)
```

The next salt must not depend on the previous salt.

## Hash Derivation

```text
H[i] = KDF(P[i], S[i], C, M, L)
```

## Zero Circle Record

```text
Z[i] = (S[i], C, M, L, H[i])
```

## Salt Collision Probability

For uniformly generated independent salts:

```text
p ~= 1 - exp(-k(k-1) / (2 * 2^N))
```

Where:

```text
p = Approximate collision probability
k = Number of generated salts
N = Salt bit length
```

## Modular Configuration

Algorithm-specific parameters remain independent
of the random salt generation process.

Zero Circle Math does not introduce a replacement
cryptographic primitive.

## Limitations

- Salts are not secret encryption keys.
- Salt entropy does not increase password entropy.
- Independent salts can theoretically collide.
- Security depends on the selected cryptographic KDF.
- No mathematical guarantee of impenetrability exists.
