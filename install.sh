#!/usr/bin/env bash

# Zero Circle Security Installer
# Copyright (C) 2026 Maximillian C Smith
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

cd "$(dirname "$0")"

CONF="zero-circle-tls.conf"
PASSWORD_FILE="/etc/apache2/zerocircle/.htpasswd"

echo "Zero Circle Security 1.0.0"

if [ ! -f "$CONF" ]; then
    echo "Configuration file not found."
    exit 1
fi

if grep -q "example.com" "$CONF"; then
    echo "Replace example.com with your actual domain."
    exit 1
fi

while read -r directive path rest; do
    case "$directive" in
        SSLCertificateFile|SSLCertificateKeyFile)
            path="${path//\"/}"
            if ! sudo test -r "$path"; then
                echo "Certificate or key missing: $path"
                exit 1
            fi
            ;;
    esac
done < "$CONF"

sudo apt-get update

sudo apt-get install -y \
    apache2 \
    apache2-utils \
    openssl \
    python3

sudo a2enmod ssl
sudo a2enmod headers
sudo a2enmod auth_basic
sudo a2enmod authn_file
sudo a2enmod authz_user

sudo install -d \
    -o root \
    -g www-data \
    -m 750 \
    /etc/apache2/zerocircle

sudo install -d \
    -o root \
    -g root \
    -m 755 \
    /var/www/zerocircle

if ! sudo test -f "$PASSWORD_FILE"; then

    echo "Create administrator password."

    sudo htpasswd -c -B -C 12 \
        "$PASSWORD_FILE" administrator

fi

sudo chown root:www-data "$PASSWORD_FILE"
sudo chmod 640 "$PASSWORD_FILE"

sudo install -m 644 "$CONF" \
    /etc/apache2/sites-available/zero-circle-tls.conf

sudo a2ensite zero-circle-tls.conf

if ! sudo apache2ctl configtest; then
    sudo a2dissite zero-circle-tls.conf
    echo "Configuration validation failed."
    exit 1
fi

sudo systemctl reload apache2

echo "Zero Circle Security installation complete."
