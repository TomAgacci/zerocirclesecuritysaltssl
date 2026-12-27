#!/usr/bin/env bash

# Zero Circle TLS Test Utility
# Copyright (C) 2026 Maximillian C Smith
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

HOST="${1:-}"
PORT="${2:-443}"

if [ -z "$HOST" ]; then
    echo "Usage: $0 hostname [port]"
    exit 1
fi

if [[ ! "$HOST" =~ ^[a-zA-Z0-9.-]+$ ]]; then
    echo "Invalid hostname."
    exit 1
fi

if [[ ! "$PORT" =~ ^[0-9]{1,5}$ ]] ||
   (( 10#$PORT < 1 || 10#$PORT > 65535 )); then
    echo "Invalid port."
    exit 1
fi

echo "================================="
echo "ZERO CIRCLE TLS TEST"
echo "================================="
echo "Host: $HOST"
echo "Port: $PORT"

test_protocol() {

    local protocol="$1"

    echo
    echo "Testing $protocol"

    if timeout 15 openssl s_client \
        -connect "$HOST:$PORT" \
        -servername "$HOST" \
        -verify_hostname "$HOST" \
        -verify_return_error \
        "$protocol" \
        -brief < /dev/null
    then
        echo "PASS: Connection verified."
        return 0
    else
        echo "FAIL: Connection not verified."
        return 1
    fi
}

STATUS=0

test_protocol "-tls1_2" || STATUS=1
test_protocol "-tls1_3" || STATUS=1

echo
echo "Zero Circle TLS tests completed."

exit "$STATUS"
