#!/usr/bin/env python3

# Zero Circle Salt Generator
# Copyright (C) 2026 Maximillian C Smith
# SPDX-License-Identifier: GPL-3.0-or-later

import argparse
import secrets
import base64
import json


class ZeroCircleSalt:

    SUPPORTED_BITS = (
        128,
        256,
        512,
        1024
    )

    def __init__(self, bits=256):

        if bits not in self.SUPPORTED_BITS:
            raise ValueError("Unsupported salt length")

        self.bits = bits
        self.length = bits // 8

    def generate(self):

        # Independent cryptographically secure entropy.
        # No dependency on previous salt values.

        return secrets.token_bytes(self.length)

    def generate_record(self):

        salt = self.generate()

        encoded = base64.b64encode(
            salt
        ).decode("ascii")

        return {
            "framework": "Zero Circle Salt",
            "version": "1.0.0",
            "salt_bits": self.bits,
            "salt_bytes": self.length,
            "salt_hex": salt.hex(),
            "salt_base64": encoded,
            "entropy_source": "OS CSPRNG"
        }


def main():

    parser = argparse.ArgumentParser(
        description="Zero Circle Salt Generator"
    )

    parser.add_argument(
        "bits",
        type=int,
        nargs="?",
        default=256,
        choices=ZeroCircleSalt.SUPPORTED_BITS
    )

    args = parser.parse_args()

    engine = ZeroCircleSalt(args.bits)

    record = engine.generate_record()

    print(json.dumps(record, indent=4))


if __name__ == "__main__":
    main()
