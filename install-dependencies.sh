#!/usr/bin/env bash

# Zero Circle Security v1.0.6
# Copyright (C) 2026 Maximillian C Smith
# SPDX-License-Identifier: GPL-3.0-or-later

set -Eeuo pipefail

export PATH="/usr/sbin:/usr/bin:/sbin:/bin"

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
    gnupg \
    gpgv \
    fail2ban

echo "Zero Circle dependencies installed."
