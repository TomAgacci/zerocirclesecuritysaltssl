#!/usr/bin/env bash

# Copyright (C) 2026 Maximillian C Smith
# SPDX-License-Identifier: GPL-3.0-or-later

set -Eeuo pipefail

if (( EUID != 0 )); then
    exec sudo -- bash "$(readlink -f "$0")" "$@"
fi

apt-get update

apt-get install -y \
    apache2 \
    apache2-utils \
    openssl \
    ca-certificates \
    curl \
    python3 \
    util-linux \
    coreutils \
    fail2ban
