#!/usr/bin/env bash

# ==========================================================
# ZERO CIRCLE SECURITY INSTALLER
# ZCS + ZCT Version 1.0.3
#
# Copyright (C) 2026 Maximillian C Smith
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Platform: Debian / Ubuntu
# ==========================================================

set -Eeuo pipefail

export LC_ALL=C
export PATH="/usr/sbin:/usr/bin:/sbin:/bin"

umask 077

VERSION="1.0.3"

SCRIPT_PATH="$(readlink -f -- "${BASH_SOURCE[0]}")"
SCRIPT_DIR="$(dirname -- "$SCRIPT_PATH")"

CONF="$SCRIPT_DIR/zero-circle-tls.conf"

APACHE_DIR="/etc/apache2"

SITE_NAME="zero-circle-tls.conf"
SITE_PATH="$APACHE_DIR/sites-available/$SITE_NAME"
SITE_LINK="$APACHE_DIR/sites-enabled/$SITE_NAME"

PASSWORD_DIR="$APACHE_DIR/zerocircle"
PASSWORD_FILE="$PASSWORD_DIR/.htpasswd"

WEB_ROOT="/var/www/zerocircle"

LOG_FILE="/var/log/zero-circle-install.log"

CA_BUNDLE="/etc/ssl/certs/ca-certificates.crt"

BCRYPT_COST=12

BACKUP=""
TEMP_PASSWORD=""
TEMP_SITE=""

TRANSACTION=0
ACTIVATION_ATTEMPTED=0

HAD_CONFIG=0
WAS_ENABLED=0
WAS_RUNNING=0

CREATED_PASSWORD=0
CREATED_INDEX=0
CREATED_PASSWORD_DIR=0
CREATED_WEB_ROOT=0

# ----------------------------------------------------------
# OUTPUT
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
# ROOT EXECUTION
# ----------------------------------------------------------

if (( EUID != 0 )); then
    fatal "Run the reviewed installer using sudo."
fi

# ----------------------------------------------------------
# DEPENDENCY VALIDATION
# ----------------------------------------------------------

# Packages are installed separately to prevent unexpected
# package upgrades and unrelated service changes.

REQUIRED_COMMANDS=(
    apache2
    apache2ctl
    a2enmod
    a2ensite
    htpasswd
    openssl
    curl
    systemctl
    flock
    sha256sum
    stat
    awk
    grep
    find
    logger
    tee
)

for ITEM in "${REQUIRED_COMMANDS[@]}"; do

    command -v "$ITEM" >/dev/null 2>&1 ||
        fatal "Missing dependency: $ITEM"

done

[[ -d /run/systemd/system ]] ||
    fatal "Systemd is not running."

# ----------------------------------------------------------
# ROOT-OWNED FILESYSTEM VALIDATION
# ----------------------------------------------------------

secure_path() {

    local path
    local uid
    local mode

    path="$(realpath -e -- "$1")" ||
        fatal "Unable to resolve path: $1"

    while :; do

        uid="$(stat -Lc '%u' -- "$path")"
        mode="$(stat -Lc '%a' -- "$path")"

        [[ "$uid" == "0" ]] ||
            fatal "Path is not root-owned: $path"

        if (( (8#$mode & 0022) != 0 )); then

            fatal "Path is writable by non-root users: $path"

        fi

        [[ "$path" == "/" ]] && break

        path="$(dirname -- "$path")"

    done

}

regular_file() {

    [[ -f "$1" && ! -L "$1" ]] ||
        fatal "Invalid regular file: $1"

    [[ "$(stat -c '%h' -- "$1")" == "1" ]] ||
        fatal "Unexpected hard links: $1"

}

# ----------------------------------------------------------
# SOURCE INTEGRITY
# ----------------------------------------------------------

regular_file "$SCRIPT_PATH"
regular_file "$CONF"

secure_path "$SCRIPT_PATH"
secure_path "$CONF"

EXPECTED_HASH="${1:-}"

[[ "$EXPECTED_HASH" =~ ^[A-Fa-f0-9]{64}$ ]] ||
    fatal "Provide a trusted SHA-256 configuration checksum."

ACTUAL_HASH="$(sha256sum -- "$CONF")"
ACTUAL_HASH="${ACTUAL_HASH%% *}"

[[ "${EXPECTED_HASH,,}" == "$ACTUAL_HASH" ]] ||
    fatal "Configuration checksum mismatch."

success "Configuration checksum verified."

# The expected checksum must come from a trusted release
# or independently reviewed configuration.

# ----------------------------------------------------------
# INSTALLATION LOCK
# ----------------------------------------------------------

secure_path /run/lock

LOCK_FILE="/run/lock/zero-circle-install.lock"

[[ ! -L "$LOCK_FILE" ]] ||
    fatal "Invalid installation lock."

exec 9>>"$LOCK_FILE"

flock -n 9 ||
    fatal "Another installer instance is running."

# ----------------------------------------------------------
# AUDIT LOGGING
# ----------------------------------------------------------

secure_path /var/log

[[ ! -L "$LOG_FILE" ]] ||
    fatal "Invalid audit log path."

if [[ -e "$LOG_FILE" ]]; then

    regular_file "$LOG_FILE"
    secure_path "$LOG_FILE"

else

    install -o root -g root -m 600 \
        /dev/null "$LOG_FILE"

fi

chmod 600 "$LOG_FILE"

exec > >(tee -a "$LOG_FILE") 2>&1

info "Installation started: $(date -u)"
info "Zero Circle Security version $VERSION"
info "Configuration SHA-256: $ACTUAL_HASH"

# ----------------------------------------------------------
# ROLLBACK
# ----------------------------------------------------------

rollback() {

    local failed=0

    warning "Rolling back configuration changes."

    rm -f -- "$SITE_LINK" || failed=1

    if (( HAD_CONFIG )); then

        rm -f -- "$SITE_PATH" || failed=1

        cp -a -- "$BACKUP/site.conf" "$SITE_PATH" ||
            failed=1

    else

        rm -f -- "$SITE_PATH" || failed=1

    fi

    if (( WAS_ENABLED )); then

        cp -a -- "$BACKUP/site-link" "$SITE_LINK" ||
            failed=1

    fi

    # Restore the original module configuration.

    find "$APACHE_DIR/mods-enabled" \
        -mindepth 1 -maxdepth 1 \
        -type l -delete || failed=1

    cp -a -- \
        "$BACKUP/mods-enabled/." \
        "$APACHE_DIR/mods-enabled/" ||
        failed=1

    if (( CREATED_PASSWORD )); then

        rm -f -- "$PASSWORD_FILE" || failed=1

    fi

    if (( CREATED_INDEX )); then

        rm -f -- "$WEB_ROOT/index.html" || failed=1

    fi

    if (( CREATED_PASSWORD_DIR )); then

        rmdir "$PASSWORD_DIR" || failed=1

    fi

    if (( CREATED_WEB_ROOT )); then

        rmdir "$WEB_ROOT" || failed=1

    fi

    if (( ACTIVATION_ATTEMPTED )); then

        if (( WAS_RUNNING )); then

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
# CLEANUP
# ----------------------------------------------------------

cleanup() {

    local status=$?

    trap - EXIT
    trap '' INT TERM

    set +e

    [[ -z "$TEMP_PASSWORD" ]] ||
        rm -f -- "$TEMP_PASSWORD"

    [[ -z "$TEMP_SITE" ]] ||
        rm -f -- "$TEMP_SITE"

    if (( status != 0 && TRANSACTION )); then

        if ! rollback; then

            warning "Rollback was incomplete."
            warning "Backup retained: $BACKUP"

            exit "$status"

        fi

    fi

    if [[ -n "$BACKUP" ]]; then

        rm -rf -- "$BACKUP"

    fi

    logger -t zero-circle \
        "Installer $VERSION exited with status $status"

    exit "$status"

}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ----------------------------------------------------------
# READ APACHE CONFIGURATION
# ----------------------------------------------------------

read_directive() {

    awk -v key="$1" '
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

CONFIG_PASSWORD="$(read_directive AuthUserFile)"
CONFIG_WEB_ROOT="$(read_directive DocumentRoot)"

[[ "$DOMAIN" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*[A-Za-z0-9]$ ]] ||
    fatal "Invalid domain."

[[ "$DOMAIN" != "example.com" ]] ||
    fatal "Replace example.com before installation."

[[ "$CONFIG_PASSWORD" == "$PASSWORD_FILE" ]] ||
    fatal "AuthUserFile mismatch."

[[ "$CONFIG_WEB_ROOT" == "$WEB_ROOT" ]] ||
    fatal "DocumentRoot mismatch."

[[ "$CERT_FILE" == /* && "$KEY_FILE" == /* ]] ||
    fatal "Certificate paths must be absolute."

secure_path "$APACHE_DIR"
secure_path "$APACHE_DIR/sites-available"
secure_path "$APACHE_DIR/sites-enabled"
secure_path "$APACHE_DIR/mods-enabled"
secure_path "$APACHE_DIR/mods-available"

# ----------------------------------------------------------
# CERTIFICATE SECURITY
# ----------------------------------------------------------

[[ -s "$CERT_FILE" ]] ||
    fatal "Certificate missing."

[[ -s "$KEY_FILE" ]] ||
    fatal "Private key missing."

[[ -s "$CA_BUNDLE" ]] ||
    fatal "System CA bundle missing."

secure_path "$CERT_FILE"
secure_path "$KEY_FILE"
secure_path "$CA_BUNDLE"

KEY_MODE="$(stat -Lc '%a' -- "$KEY_FILE")"

if (( (8#$KEY_MODE & 0077) != 0 )); then

    fatal "Private key must have root-only permissions."

fi

# Check certificate trust, validity period, hostname,
# intermediate chain and SSL server certificate purpose.

openssl verify \
    -CAfile "$CA_BUNDLE" \
    -untrusted "$CERT_FILE" \
    -purpose sslserver \
    -verify_hostname "$DOMAIN" \
    "$CERT_FILE" ||
        fatal "Certificate trust validation failed."

# Check certificate and private key correspondence.

CERT_PUBLIC="$(
    openssl x509 \
        -in "$CERT_FILE" \
        -noout \
        -pubkey |
    openssl pkey -pubin -outform DER |
    openssl dgst -sha256
)"

KEY_PUBLIC="$(
    openssl pkey \
        -in "$KEY_FILE" \
        -passin pass: \
        -pubout \
        -outform DER |
    openssl dgst -sha256
)" || fatal "Invalid or encrypted private key."

[[ "$CERT_PUBLIC" == "$KEY_PUBLIC" ]] ||
    fatal "Certificate and private key mismatch."

if ! openssl x509 \
    -in "$CERT_FILE" \
    -checkend 2592000 \
    -noout
then

    warning "Certificate expires within 30 days."

fi

success "Certificate and private key validated."

# ----------------------------------------------------------
# TLS CAPABILITY
# ----------------------------------------------------------

TLS_CIPHERS="$(openssl ciphers -s -tls1_3)"

[[ -n "$TLS_CIPHERS" ]] ||
    fatal "TLS 1.3 support unavailable."

# ----------------------------------------------------------
# BACKUP TRANSACTION
# ----------------------------------------------------------

secure_path /var/backups

BACKUP="$(mktemp -d /var/backups/zero-circle.XXXXXX)"

chmod 700 "$BACKUP"

cp -a -- "$APACHE_DIR/mods-enabled" "$BACKUP/"

[[ ! -L "$SITE_PATH" ]] ||
    fatal "Unexpected site configuration symlink."

if [[ -e "$SITE_PATH" ]]; then

    regular_file "$SITE_PATH"
    secure_path "$SITE_PATH"

    cp -a -- "$SITE_PATH" "$BACKUP/site.conf"

    HAD_CONFIG=1

fi

if [[ -L "$SITE_LINK" ]]; then

    cp -a -- "$SITE_LINK" "$BACKUP/site-link"

    WAS_ENABLED=1

elif [[ -e "$SITE_LINK" ]]; then

    fatal "Invalid enabled site entry."

fi

if systemctl is-active --quiet apache2; then

    WAS_RUNNING=1

fi

TRANSACTION=1

# ----------------------------------------------------------
# APACHE MODULES
# ----------------------------------------------------------

STATIC_MODULES="$(apache2 -l)"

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

    if grep -Eq \
        "^[[:space:]]*mod_${MODULE}\.c[[:space:]]*$" \
        <<< "$STATIC_MODULES"
    then

        continue

    fi

    [[ -f "$APACHE_DIR/mods-available/$MODULE.load" ]] ||
        fatal "Required module unavailable: $MODULE"

    a2enmod "$MODULE"

done

# ----------------------------------------------------------
# DIRECTORY SECURITY
# ----------------------------------------------------------

[[ ! -L "$PASSWORD_DIR" ]] ||
    fatal "Invalid password directory."

[[ ! -L "$WEB_ROOT" ]] ||
    fatal "Invalid web root."

if [[ ! -e "$PASSWORD_DIR" ]]; then

    install -d \
        -o root \
        -g www-data \
        -m 750 \
        "$PASSWORD_DIR"

    CREATED_PASSWORD_DIR=1

fi

if [[ ! -e "$WEB_ROOT" ]]; then

    install -d \
        -o root \
        -g root \
        -m 755 \
        "$WEB_ROOT"

    CREATED_WEB_ROOT=1

fi

secure_path "$PASSWORD_DIR"
secure_path "$WEB_ROOT"

# ----------------------------------------------------------
# PASSWORD AND SALT GENERATION
# ----------------------------------------------------------

[[ ! -L "$PASSWORD_FILE" ]] ||
    fatal "Password file cannot be a symlink."

if [[ ! -e "$PASSWORD_FILE" ]]; then

    TEMP_PASSWORD="$(
        mktemp "$PASSWORD_DIR/.htpasswd.new.XXXXXX"
    )"

    # Generate a 256-bit random administrator password.
    # Display through the terminal, never the audit log.

    [[ -t 0 ]] ||
        fatal "An interactive terminal is required."

    PASSWORD="$(openssl rand -hex 32)"

    printf '\nAdministrator password: %s\n\n' \
        "$PASSWORD" >/dev/tty

    printf 'Save this password securely.\n' >/dev/tty

    printf '%s\n' "$PASSWORD" |
        htpasswd \
            -i -c -B \
            -C "$BCRYPT_COST" \
            "$TEMP_PASSWORD" \
            administrator

    unset PASSWORD

    [[ -s "$TEMP_PASSWORD" ]] ||
        fatal "Password creation failed."

    chown root:www-data "$TEMP_PASSWORD"
    chmod 640 "$TEMP_PASSWORD"

    CREATED_PASSWORD=1

    mv -T -- "$TEMP_PASSWORD" "$PASSWORD_FILE"

    TEMP_PASSWORD=""

else

    regular_file "$PASSWORD_FILE"
    secure_path "$PASSWORD_FILE"

    info "Existing bcrypt salts preserved."

fi

# ----------------------------------------------------------
# BCRYPT DATABASE VALIDATION
# ----------------------------------------------------------

[[ -s "$PASSWORD_FILE" ]] ||
    fatal "Password database is empty."

awk -F: '
    NF != 2 ||
    $1 == "" ||
    length($2) != 60 ||
    $2 !~ /^\$2[aby]\$[0-9][0-9]\$/ ||
    substr($2, 7) ~ /[^A-Za-z0-9.\/]/ ||
    substr($2, 5, 2) + 0 < 10 ||
    substr($2, 5, 2) + 0 > 17 ||
    seen[$1]++ {
        exit 1
    }
' "$PASSWORD_FILE" ||
    fatal "Invalid bcrypt database."

chown root:www-data "$PASSWORD_FILE"
chmod 640 "$PASSWORD_FILE"

success "bcrypt password database validated."

# ----------------------------------------------------------
# DEFAULT LANDING PAGE
# ----------------------------------------------------------

if [[ ! -e "$WEB_ROOT/index.html" &&
      ! -L "$WEB_ROOT/index.html" ]]
then

    CREATED_INDEX=1

    cat > "$WEB_ROOT/index.html" <<'HTML'
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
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
# VIRTUAL HOST INSTALLATION
# ----------------------------------------------------------

TEMP_SITE="$(
    mktemp "$APACHE_DIR/sites-available/.zct.XXXXXX"
)"

install -o root -g root -m 644 \
    "$CONF" "$TEMP_SITE"

STAGED_HASH="$(sha256sum -- "$TEMP_SITE")"
STAGED_HASH="${STAGED_HASH%% *}"

[[ "$STAGED_HASH" == "$ACTUAL_HASH" ]] ||
    fatal "Configuration changed during installation."

mv -T -- "$TEMP_SITE" "$SITE_PATH"

TEMP_SITE=""

a2ensite "$SITE_NAME"

apache2ctl configtest ||
    fatal "Apache configuration validation failed."

apache2ctl -M
apache2ctl -S

# ----------------------------------------------------------
# ACTIVATE APACHE
# ----------------------------------------------------------

ACTIVATION_ATTEMPTED=1

if (( WAS_RUNNING )); then

    systemctl reload apache2 ||
        fatal "Apache reload failed."

else

    systemctl start apache2 ||
        fatal "Apache startup failed."

fi

systemctl is-active --quiet apache2 ||
    fatal "Apache is not running."

# ----------------------------------------------------------
# LIVE HTTPS SECURITY VERIFICATION
# ----------------------------------------------------------

test_https() {

    local version="$1"
    local result
    local attempt

    for attempt in 1 2 3 4 5; do

        if result="$(
            curl --disable \
                --silent \
                --show-error \
                --noproxy '*' \
                --connect-timeout 3 \
                --max-time 10 \
                --cacert "$CA_BUNDLE" \
                --resolve "$DOMAIN:443:127.0.0.1" \
                --tlsv"$version" \
                --tls-max "$version" \
                --output /dev/null \
                --write-out '%{http_code}' \
                "https://$DOMAIN/"
        )"
        then

            [[ "$result" == "401" ]] ||
                fatal "Unexpected HTTPS response: $result"

            success "TLS $version: trusted HTTPS, access denied without credentials."

            return 0

        fi

        sleep 2

    done

    fatal "TLS $version verification failed."

}

test_https "1.2"
test_https "1.3"

# ----------------------------------------------------------
# CERTIFICATE RENEWAL STATUS
# ----------------------------------------------------------

if systemctl is-enabled --quiet certbot.timer; then

    success "Certbot renewal timer enabled."

else

    warning "Automatic certificate renewal not confirmed."

fi

# ----------------------------------------------------------
# RATE-LIMITING STATUS
# ----------------------------------------------------------

if systemctl is-active --quiet fail2ban; then

    info "Fail2ban service detected."

    warning "Verify Apache authentication jail coverage."

else

    warning "Authentication rate limiting not configured."

fi

# ----------------------------------------------------------
# COMMIT INSTALLATION
# ----------------------------------------------------------

TRANSACTION=0

logger -t zero-circle \
    "Installation successful: $DOMAIN version $VERSION"

echo
echo "============================================"
echo "ZERO CIRCLE SECURITY INSTALLATION COMPLETE"
echo "============================================"
echo "Version:           $VERSION"
echo "Domain:            $DOMAIN"
echo "HTTPS:             https://$DOMAIN/"
echo "TLS 1.2:           VERIFIED"
echo "TLS 1.3:           VERIFIED"
echo "Certificate trust: VERIFIED"
echo "Anonymous access:  DENIED ON TESTED URL"
echo "Password hashing:  bcrypt"
echo "Salt size:         128 bits"
echo "New account cost:  $BCRYPT_COST"
echo "Audit log:         $LOG_FILE"
echo "Copyright:         Maximillian C Smith"
echo "License:           GPL-3.0-or-later"
echo "============================================"

exit 0
