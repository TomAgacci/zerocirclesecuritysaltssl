#!/usr/bin/env bash

# Zero Circle Password Generator
# Copyright (C) 2026 Maximillian C Smith
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

# Generate 48 independent random bytes.
# Entropy: 384 bits.
# Base64 output: 64 characters.
# Fits within bcrypt's 72-byte input limit.

openssl rand -base64 48
