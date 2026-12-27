#!/usr/bin/env bash

# ==========================================================
# ZERO CIRCLE SECURITY INSTALLER
# ZCS + ZCT Version 1.0.1
#
# Copyright (C) 2026 Maximillian C Smith
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Platform: Debian / Ubuntu
# ==========================================================

set -Eeuo pipefail

cd "$(dirname "$0")"

VERSION="1.0.1"
CONF="zero-circle-tls.conf"

SITE_NAME="zero-circle-tls.conf"
SITE_PATH="/etc/apache2/sites-available/$SITE_NAME"
SITE_LINK="/etc/apache2/sites-enabled/$SITE_NAME"

PASSWORD_DIR="/etc/apache2/zerocircle"
PASSWORD_FILE="$PASSWORD_DIR/.htpasswd"

WEB_ROOT="/var/www/zerocircle"
BCRYPT_COST=12

BACKUP=""
WAS_ENABLED=0
HAD_CONFIG=0

# ----------------------------------------------------------
# DISPLAY FUNCTIONS
# ----------------------------------------------------------

info() {
    printf '[INFO] %s\n' "$*"
}

success() {
    printf '[OK] %s\n' "$*"
}

fatal() {
    printf '[ERROR] %s\n' "$*" >&2
    exit 1
}

echo "============================================"
echo "ZERO CIRCLE SECURITY INSTALLER"
echo "Version: $VERSION"
echo "Copyright (C) 2026 Maximillian C Smith"
echo "License: GPL-3.0-or-later"
echo "============================================"

# ----------------------------------------------------------
# ROOT PRIVILEGES
# ----------------------------------------------------------

if [[ "$EUID" -ne 0 ]]; then
    exec sudo bash "$0" "$@"
fi

# ----------------------------------------------------------
# PLATFORM VALIDATION
# ----------------------------------------------------------

command -v apt-get >/dev/null 2>&1 ||
    fatal "Debian or Ubuntu is required."

command -v systemctl >/dev/null 2>&1 ||
    fatal "Systemd is required."

# ----------------------------------------------------------
# CONFIGURATION VALIDATION
# ----------------------------------------------------------

[[ -f "$CONF" ]] ||
    fatal "Missing configuration: $CONF"

if grep -Eq '^[[:space:]]*ServerName[[:space:]]+example\.com' "$CONF"; then
    fatal "Replace example.com with your actual domain."
fi

# ----------------------------------------------------------
# CERTIFICATE VALIDATION
# ----------------------------------------------------------

CERT_FILE="$(
    awk '$1 == "SSLCertificateFile" {
        gsub(/"/, "", $2)
        print $2
        exit
    }' "$CONF"
)"

KEY_FILE="$(
    awk '$1 == "SSLCertificateKeyFile" {
        gsub(/"/, "", $2)
        print $2
        exit
    }' "$CONF"
)"

[[ -n "$CERT_FILE" ]] ||
    fatal "SSLCertificateFile is missing."

[[ -n "$KEY_FILE" ]] ||
    fatal "SSLCertificateKeyFile is missing."

[[ -s "$CERT_FILE" && -r "$CERT_FILE" ]] ||
    fatal "Certificate missing or unreadable: $CERT_FILE"

[[ -s "$KEY_FILE" && -r "$KEY_FILE" ]] ||
    fatal "Private key missing or unreadable: $KEY_FILE"

success "Certificate and private key located."

# ----------------------------------------------------------
# INSTALL DEPENDENCIES
# ----------------------------------------------------------

info "Installing Apache and OpenSSL dependencies."

apt-get update

apt-get install -y \
    apache2 \
    apache2-utils \
    openssl \
    ca-certificates \
    python3

# ----------------------------------------------------------
# VERIFY CRYPTOGRAPHIC SUPPORT
# ----------------------------------------------------------

info "Checking Apache and OpenSSL versions."

apache2 -v
openssl version

openssl ciphers -s -tls1_3 >/dev/null 2>&1 ||
    fatal "TLS 1.3 support is unavailable."

# ----------------------------------------------------------
# VERIFY CERTIFICATE
# ----------------------------------------------------------

openssl x509 \
    -in "$CERT_FILE" \
    -noout \
    -checkend 0 ||
    fatal "Certificate is invalid or expired."

CERT_PUBLIC_KEY="$(
    openssl x509 \
        -in "$CERT_FILE" \
        -pubkey \
        -noout |
    openssl pkey -pubin -outform DER |
    openssl dgst -sha256
)"

PRIVATE_PUBLIC_KEY="$(
    openssl pkey \
        -in "$KEY_FILE" \
        -pubout \
        -outform DER |
    openssl dgst -sha256
)"

[[ "$CERT_PUBLIC_KEY" == "$PRIVATE_PUBLIC_KEY" ]] ||
    fatal "Certificate and private key do not match."

success "Certificate and private key match."

# ----------------------------------------------------------
# ENABLE APACHE MODULES
# ----------------------------------------------------------

info "Enabling required Apache modules."

MODULES=(
    ssl
    headers
    alias
    auth_basic
    authn_core
    authn_file
    authz_core
    authz_user
    log_config
)

for MODULE in "${MODULES[@]}"; do
    a2enmod "$MODULE"
done

success "Apache modules enabled."

# ----------------------------------------------------------
# CREATE SECURE DIRECTORIES
# ----------------------------------------------------------

info "Creating Zero Circle directories."

install -d \
    -o root \
    -g www-data \
    -m 750 \
    "$PASSWORD_DIR"

install -d \
    -o root \
    -g root \
    -m 755 \
    "$WEB_ROOT"

# ----------------------------------------------------------
# ZERO CIRCLE SALT INITIALIZATION
# ----------------------------------------------------------

if [[ ! -e "$PASSWORD_FILE" ]]; then

    info "Creating Zero Circle administrator."

    umask 027

    htpasswd \
        -c \
        -B \
        -C "$BCRYPT_COST" \
        "$PASSWORD_FILE" \
        administrator

    success "Independent bcrypt salt generated."

else

    [[ -f "$PASSWORD_FILE" && ! -L "$PASSWORD_FILE" ]] ||
        fatal "Invalid existing password file."

    info "Existing password database preserved."
    info "Existing passwords and salts remain unchanged."

fi

[[ -s "$PASSWORD_FILE" ]] ||
    fatal "Password database is empty."

chown root:www-data "$PASSWORD_FILE"
chmod 640 "$PASSWORD_FILE"

success "Password file permissions configured."

# ----------------------------------------------------------
# DEFAULT WEB PAGE
# ----------------------------------------------------------

if [[ ! -e "$WEB_ROOT/index.html" ]]; then

    cat > "$WEB_ROOT/index.html" <<'HTML'
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <title>Zero Circle Security</title>
</head>
<body>
    <h1>Zero Circle Security</h1>
    <p>ZCS + ZCT Version 1.0.1</p>
    <p>Authentication successful.</p>
    <p>Copyright (C) 2026 Maximillian C Smith</p>
    <p>GPL-3.0-or-later</p>
</body>
</html>
HTML

    chown root:root "$WEB_ROOT/index.html"
    chmod 644 "$WEB_ROOT/index.html"

fi

# ----------------------------------------------------------
# BACKUP EXISTING CONFIGURATION
# ----------------------------------------------------------

if [[ -f "$SITE_PATH" ]]; then

    HAD_CONFIG=1

    BACKUP="$(mktemp /etc/apache2/zero-circle-backup.XXXXXX)"

    cp -p "$SITE_PATH" "$BACKUP"

    chmod 600 "$BACKUP"

    info "Previous configuration backed up."

fi

if [[ -L "$SITE_LINK" ]]; then
    WAS_ENABLED=1
fi

# ----------------------------------------------------------
# ROLLBACK FUNCTION
# ----------------------------------------------------------

rollback() {

    info "Restoring previous site configuration."

    a2dissite "$SITE_NAME" >/dev/null 2>&1 || true

    if [[ "$HAD_CONFIG" -eq 1 ]]; then

        cp -p "$BACKUP" "$SITE_PATH"

    else

        rm -f "$SITE_PATH"

    fi

    if [[ "$WAS_ENABLED" -eq 1 ]]; then

        a2ensite "$SITE_NAME" >/dev/null 2>&1 || true

    fi

    if [[ -n "$BACKUP" ]]; then
        rm -f "$BACKUP"
    fi

}

# ----------------------------------------------------------
# INSTALL APACHE CONFIGURATION
# ----------------------------------------------------------

info "Installing Zero Circle TLS configuration."

if ! install -m 644 "$CONF" "$SITE_PATH"; then

    rollback
    fatal "Configuration installation failed."

fi

if ! a2ensite "$SITE_NAME"; then

    rollback
    fatal "Site activation failed."

fi

# ----------------------------------------------------------
# APACHE SYNTAX VALIDATION
# ----------------------------------------------------------

info "Validating Apache configuration."

if ! apache2ctl configtest; then

    rollback
    fatal "Apache configuration validation failed."

fi

success "Apache configuration syntax accepted."

# ----------------------------------------------------------
# ACTIVATE APACHE
# ----------------------------------------------------------

info "Activating Apache service."

if systemctl is-active --quiet apache2; then

    if ! systemctl reload apache2; then

        rollback

        systemctl reload apache2 || true

        fatal "Apache reload failed."

    fi

else

    if ! systemctl start apache2; then

        rollback
        fatal "Apache startup failed."

    fi

fi

# ----------------------------------------------------------
# CLEANUP
# ----------------------------------------------------------

if [[ -n "$BACKUP" ]]; then
    rm -f "$BACKUP"
fi

# ----------------------------------------------------------
# FINAL STATUS
# ----------------------------------------------------------

apache2ctl -S

echo
echo "============================================"
echo "ZERO CIRCLE INSTALLATION COMPLETE"
echo "============================================"
echo "Version:          $VERSION"
echo "TLS protocols:    TLS 1.2 / TLS 1.3"
echo "Password hashing: bcrypt"
echo "Salt size:        128 bits"
echo "Default cost:     $BCRYPT_COST"
echo "Password file:    $PASSWORD_FILE"
echo "Web root:         $WEB_ROOT"
echo "Configuration:    $SITE_PATH"
echo "License:          GPL-3.0-or-later"
echo "Copyright:        Maximillian C Smith"
echo "============================================"

exit 0
