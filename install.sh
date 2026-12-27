#!/usr/bin/env bash

# ==========================================================
# ZERO CIRCLE SECURITY INSTALLER
# ZCS + ZCT Version 1.0.2
#
# Copyright (C) 2026 Maximillian C Smith
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Platform: Debian / Ubuntu
# ==========================================================

set -Eeuo pipefail

export LC_ALL=C
umask 027

VERSION="1.0.2"

# Resolve absolute paths before changing directories
# or requesting elevated privileges.

SCRIPT_PATH="$(readlink -f -- "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(dirname -- "$SCRIPT_PATH")"

if (( EUID != 0 )); then
    exec sudo -- /bin/bash "$SCRIPT_PATH" "$@"
fi

cd "$SCRIPT_DIR"

CONF="$SCRIPT_DIR/zero-circle-tls.conf"

APACHE_DIR="/etc/apache2"
SITE_NAME="zero-circle-tls.conf"

SITE_PATH="$APACHE_DIR/sites-available/$SITE_NAME"
SITE_LINK="$APACHE_DIR/sites-enabled/$SITE_NAME"

PASSWORD_DIR="$APACHE_DIR/zerocircle"
PASSWORD_FILE="$PASSWORD_DIR/.htpasswd"

WEB_ROOT="/var/www/zerocircle"

BCRYPT_COST=12

BACKUP_DIR=""
TEMP_PASSWORD=""
TEMP_SITE=""
TRANSACTION=0
ACTIVATION_ATTEMPTED=0
HAD_CONFIG=0
WAS_ENABLED=0
WAS_RUNNING=0

# ----------------------------------------------------------
# OUTPUT FUNCTIONS
# ----------------------------------------------------------

info() {
    printf '[INFO] %s\n' "$*"
}

success() {
    printf '[OK] %s\n' "$*"
}

warning() {
    printf '[WARNING] %s\n' "$*" >&2
}

fatal() {
    printf '[ERROR] %s\n' "$*" >&2
    exit 1
}

# ----------------------------------------------------------
# ROLLBACK
# ----------------------------------------------------------

rollback() {

    warning "Restoring previous Apache site configuration."

    local failed=0

    rm -f -- "$SITE_LINK" || failed=1

    if (( HAD_CONFIG == 1 )); then

        cp -a -- \
            "$BACKUP_DIR/site.conf" \
            "$SITE_PATH" || failed=1

    else

        rm -f -- "$SITE_PATH" || failed=1

    fi

    if (( WAS_ENABLED == 1 )); then

        cp -a -- \
            "$BACKUP_DIR/site-link" \
            "$SITE_LINK" || failed=1

    fi

    if (( ACTIVATION_ATTEMPTED == 1 && failed == 0 )); then

        if (( WAS_RUNNING == 1 )); then

            if apache2ctl configtest; then
                systemctl restart apache2 || failed=1
            else
                failed=1
            fi

        else

            systemctl stop apache2 || failed=1

        fi

    fi

    return "$failed"

}

# ----------------------------------------------------------
# AUTOMATIC CLEANUP
# ----------------------------------------------------------

cleanup() {

    local status=$?

    trap - EXIT
    trap '' INT TERM

    set +e

    if [[ -n "$TEMP_PASSWORD" ]]; then
        rm -f -- "$TEMP_PASSWORD"
    fi

    if [[ -n "$TEMP_SITE" ]]; then
        rm -f -- "$TEMP_SITE"
    fi

    if (( status != 0 && TRANSACTION == 1 )); then

        if ! rollback; then

            warning "Automatic rollback was incomplete."
            warning "Backup retained at: $BACKUP_DIR"

            exit "$status"

        fi

    fi

    if [[ -n "$BACKUP_DIR" ]]; then
        rm -rf -- "$BACKUP_DIR"
    fi

    exit "$status"

}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ----------------------------------------------------------
# INSTALLER BANNER
# ----------------------------------------------------------

echo "============================================"
echo "ZERO CIRCLE SECURITY"
echo "Installer version: $VERSION"
echo "Copyright (C) 2026 Maximillian C Smith"
echo "License: GPL-3.0-or-later"
echo "============================================"

# ----------------------------------------------------------
# PLATFORM CHECKS
# ----------------------------------------------------------

command -v apt-get >/dev/null 2>&1 ||
    fatal "Debian or Ubuntu is required."

command -v systemctl >/dev/null 2>&1 ||
    fatal "Systemd is required."

[[ -d /run/systemd/system ]] ||
    fatal "Systemd is not running."

command -v flock >/dev/null 2>&1 ||
    fatal "The flock utility is required."

# Prevent simultaneous installer executions.

exec 9>/run/lock/zero-circle-install.lock

flock -n 9 ||
    fatal "Another Zero Circle installer is running."

# ----------------------------------------------------------
# VERIFY SOURCE CONFIGURATION
# ----------------------------------------------------------

[[ -f "$CONF" && -r "$CONF" ]] ||
    fatal "Missing or unreadable configuration: $CONF"

if grep -Eq '^[[:space:]]*[^#].*example\.com' "$CONF"; then

    fatal "Replace all example.com placeholders."

fi

# Read the first matching Apache directive.
# Handles quoted paths and ordinary spaces.

read_directive() {

    local directive="$1"

    awk -v key="$directive" '
        $1 == key {
            sub(/^[[:space:]]*[^[:space:]]+[[:space:]]+/, "")
            sub(/[[:space:]]+$/, "")
            sub(/^"/, "")
            sub(/"$/, "")
            print
            exit
        }
    ' "$CONF"

}

DOMAIN="$(read_directive ServerName)"
CERT_FILE="$(read_directive SSLCertificateFile)"
KEY_FILE="$(read_directive SSLCertificateKeyFile)"
CONFIG_PASSWORD_FILE="$(read_directive AuthUserFile)"
CONFIG_WEB_ROOT="$(read_directive DocumentRoot)"

[[ -n "$DOMAIN" ]] ||
    fatal "Missing ServerName."

[[ "$DOMAIN" =~ ^[A-Za-z0-9.-]+$ ]] ||
    fatal "Invalid ServerName."

[[ "$CERT_FILE" == /* ]] ||
    fatal "Certificate path must be absolute."

[[ "$KEY_FILE" == /* ]] ||
    fatal "Private key path must be absolute."

[[ "$CONFIG_PASSWORD_FILE" == "$PASSWORD_FILE" ]] ||
    fatal "AuthUserFile does not match installer."

[[ "$CONFIG_WEB_ROOT" == "$WEB_ROOT" ]] ||
    fatal "DocumentRoot does not match installer."

[[ -f "$CERT_FILE" && -s "$CERT_FILE" && -r "$CERT_FILE" ]] ||
    fatal "Certificate missing or unreadable: $CERT_FILE"

[[ -f "$KEY_FILE" && -s "$KEY_FILE" && -r "$KEY_FILE" ]] ||
    fatal "Private key missing or unreadable: $KEY_FILE"

success "Configuration paths accepted."

# ----------------------------------------------------------
# INSTALL DEPENDENCIES
# ----------------------------------------------------------

info "Installing required packages."

apt-get update

DEBIAN_FRONTEND=noninteractive apt-get install -y \
    apache2 \
    apache2-utils \
    openssl \
    ca-certificates \
    python3

# ----------------------------------------------------------
# CRYPTOGRAPHIC SUPPORT
# ----------------------------------------------------------

info "Checking Apache and OpenSSL."

apache2 -v
openssl version

TLS_CIPHERS="$(openssl ciphers -s -tls1_3)"

[[ -n "$TLS_CIPHERS" ]] ||
    fatal "TLS 1.3 cipher support is unavailable."

# ----------------------------------------------------------
# CERTIFICATE VALIDATION
# ----------------------------------------------------------

openssl x509 \
    -in "$CERT_FILE" \
    -noout \
    -checkend 0 ||
    fatal "Certificate is invalid or expired."

HOST_CHECK="$(
    openssl x509 \
        -in "$CERT_FILE" \
        -noout \
        -checkhost "$DOMAIN"
)"

[[ "$HOST_CHECK" == *"does match certificate"* ]] ||
    fatal "Certificate hostname does not match $DOMAIN."

# Warn when the certificate expires within 30 days.

if ! openssl x509 \
    -in "$CERT_FILE" \
    -noout \
    -checkend 2592000 >/dev/null 2>&1
then

    warning "Certificate expires within 30 days."

fi

# Compare public keys without exposing the private key.

CERT_PUBLIC_KEY="$(
    openssl x509 \
        -in "$CERT_FILE" \
        -pubkey \
        -noout |
    openssl pkey \
        -pubin \
        -outform DER |
    openssl dgst -sha256
)"

KEY_PUBLIC_KEY="$(
    openssl pkey \
        -in "$KEY_FILE" \
        -passin pass: \
        -pubout \
        -outform DER |
    openssl dgst -sha256
)" || fatal "Private key invalid or passphrase protected."

[[ "$CERT_PUBLIC_KEY" == "$KEY_PUBLIC_KEY" ]] ||
    fatal "Certificate and private key do not match."

success "Certificate and key validation passed."

# ----------------------------------------------------------
# APACHE MODULE HANDLING
# ----------------------------------------------------------

# Some Apache modules are statically compiled.
# Do not attempt to enable them as shared modules.

STATIC_MODULES="$(apache2 -l)"

enable_module() {

    local module="$1"

    if grep -Eq \
        "^[[:space:]]*mod_${module}\.c[[:space:]]*$" \
        <<< "$STATIC_MODULES"
    then

        success "$module is statically compiled."
        return 0

    fi

    if [[ -f "$APACHE_DIR/mods-available/$module.load" ]]; then

        a2enmod "$module"

    else

        fatal "Required Apache module unavailable: $module"

    fi

}

MODULES=(
    socache_shmcb
    ssl
    headers
    alias
    auth_basic
    authn_core
    authn_file
    authz_core
    authz_user
    log_config
    dir
    mime
)

for MODULE in "${MODULES[@]}"; do

    enable_module "$MODULE"

done

success "Required Apache modules configured."

# ----------------------------------------------------------
# SECURE DIRECTORIES
# ----------------------------------------------------------

[[ ! -L "$PASSWORD_DIR" ]] ||
    fatal "Password directory cannot be a symbolic link."

[[ ! -L "$WEB_ROOT" ]] ||
    fatal "Web directory cannot be a symbolic link."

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
# ZERO CIRCLE PASSWORD DATABASE
# ----------------------------------------------------------

[[ ! -L "$PASSWORD_FILE" ]] ||
    fatal "Password database cannot be a symbolic link."

if [[ ! -e "$PASSWORD_FILE" ]]; then

    info "Creating the administrator password."

    # Create the database temporarily.
    # Publish only after successful password entry.

    TEMP_PASSWORD="$(
        mktemp "$PASSWORD_DIR/.htpasswd.new.XXXXXX"
    )"

    chmod 600 "$TEMP_PASSWORD"

    htpasswd \
        -c \
        -B \
        -C "$BCRYPT_COST" \
        "$TEMP_PASSWORD" \
        administrator

    [[ -s "$TEMP_PASSWORD" ]] ||
        fatal "Password generation failed."

    chown root:www-data "$TEMP_PASSWORD"
    chmod 640 "$TEMP_PASSWORD"

    mv -T -- "$TEMP_PASSWORD" "$PASSWORD_FILE"

    TEMP_PASSWORD=""

    success "bcrypt password and random salt generated."

else

    [[ -f "$PASSWORD_FILE" && -s "$PASSWORD_FILE" ]] ||
        fatal "Existing password database is invalid."

    info "Existing passwords and salts preserved."

fi

# Verify bcrypt record format.
# Reject unsupported or legacy password hashes.

if ! awk -F: '
    NF != 2 ||
    $1 == "" ||
    length($2) != 60 ||
    $2 !~ /^\$2[aby]\$[0-9][0-9]\$/ {
        exit 1
    }
' "$PASSWORD_FILE"
then

    fatal "Password database contains non-bcrypt records."

fi

chown root:www-data "$PASSWORD_FILE"
chmod 640 "$PASSWORD_FILE"

success "Password database secured."

# ----------------------------------------------------------
# DEFAULT WEB PAGE
# ----------------------------------------------------------

if [[ ! -e "$WEB_ROOT/index.html" &&
      ! -L "$WEB_ROOT/index.html" ]]
then

    cat > "$WEB_ROOT/index.html" <<'HTML'
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport"
          content="width=device-width, initial-scale=1">
    <title>Zero Circle Security</title>
</head>
<body>
    <h1>Zero Circle Security</h1>
    <p>ZCS + ZCT</p>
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
# PREPARE CONFIGURATION TRANSACTION
# ----------------------------------------------------------

[[ ! -L "$SITE_PATH" ]] ||
    fatal "Unexpected symbolic link at site configuration."

BACKUP_DIR="$(
    mktemp -d /var/backups/zero-circle.XXXXXX
)"

chmod 700 "$BACKUP_DIR"

if [[ -e "$SITE_PATH" ]]; then

    [[ -f "$SITE_PATH" ]] ||
        fatal "Invalid existing site configuration."

    cp -a -- "$SITE_PATH" "$BACKUP_DIR/site.conf"

    HAD_CONFIG=1

fi

if [[ -L "$SITE_LINK" ]]; then

    cp -a -- "$SITE_LINK" "$BACKUP_DIR/site-link"

    WAS_ENABLED=1

elif [[ -e "$SITE_LINK" ]]; then

    fatal "Unexpected file in sites-enabled."

fi

if systemctl is-active --quiet apache2; then

    WAS_RUNNING=1

fi

TRANSACTION=1

# ----------------------------------------------------------
# ATOMIC CONFIGURATION INSTALLATION
# ----------------------------------------------------------

TEMP_SITE="$(
    mktemp "$APACHE_DIR/sites-available/.zct.XXXXXX"
)"

install \
    -o root \
    -g root \
    -m 644 \
    "$CONF" \
    "$TEMP_SITE"

mv -T -- "$TEMP_SITE" "$SITE_PATH"

TEMP_SITE=""

a2ensite "$SITE_NAME"

# ----------------------------------------------------------
# APACHE VALIDATION
# ----------------------------------------------------------

info "Validating complete Apache configuration."

apache2ctl configtest ||
    fatal "Apache configuration validation failed."

LOADED_MODULES="$(apache2ctl -M 2>&1)"

for MODULE in "${MODULES[@]}"; do

    if ! grep -Eq \
        "^[[:space:]]*${MODULE}_module[[:space:]]" \
        <<< "$LOADED_MODULES"
    then

        fatal "Required Apache module not loaded: $MODULE"

    fi

done

apache2ctl -S

success "Apache configuration and modules validated."

# ----------------------------------------------------------
# ACTIVATE APACHE
# ----------------------------------------------------------

ACTIVATION_ATTEMPTED=1

if (( WAS_RUNNING == 1 )); then

    info "Reloading Apache."

    systemctl reload apache2 ||
        fatal "Apache reload failed."

else

    info "Starting Apache."

    systemctl start apache2 ||
        fatal "Apache startup failed."

fi

systemctl is-active --quiet apache2 ||
    fatal "Apache is not running after activation."

# ----------------------------------------------------------
# COMMIT INSTALLATION
# ----------------------------------------------------------

TRANSACTION=0

success "Apache service is running."

echo
echo "============================================"
echo "ZERO CIRCLE INSTALLATION COMPLETE"
echo "============================================"
echo "Installer:        $VERSION"
echo "Domain:           $DOMAIN"
echo "HTTPS:            https://$DOMAIN/"
echo "TLS protocols:    TLS 1.2 / TLS 1.3"
echo "Password hashing: bcrypt"
echo "Salt size:        128 bits"
echo "New account cost: $BCRYPT_COST"
echo "Password file:    $PASSWORD_FILE"
echo "Certificate:      $CERT_FILE"
echo "Configuration:    $SITE_PATH"
echo "Copyright:        Maximillian C Smith"
echo "License:          GPL-3.0-or-later"
echo "============================================"

exit 0
