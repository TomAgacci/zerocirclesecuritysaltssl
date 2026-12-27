#!/usr/bin/env bash

# ==========================================================
# ZERO CIRCLE SECURITY
# COMPLETE ZCS + ZCT INSTALLER
#
# Version: 1.0.6
# Copyright (C) 2026 Maximillian C Smith
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Platform: Debian / Ubuntu
# ==========================================================

set -Eeuo pipefail

# Never trace credentials.
set +x

export LC_ALL=C
export PATH="/usr/sbin:/usr/bin:/sbin:/bin"

umask 077

VERSION="1.0.6"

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

RUNTIME_DIR="/run/zero-circle"
STATE_DIR="/var/lib/zero-circle"
JOURNAL="$STATE_DIR/transaction.state"

KEYRING="/etc/zero-circle/release-signing.gpg"
MANIFEST="$SCRIPT_DIR/SHA256SUMS"
SIGNATURE="$SCRIPT_DIR/SHA256SUMS.sig"

CA_BUNDLE="/etc/ssl/certs/ca-certificates.crt"

BCRYPT_MIN=10
BCRYPT_COST=12
BCRYPT_MAX=14

BACKUP=""
TEMP_PASSWORD=""
TEMP_SITE=""
TEMP_INDEX=""

TRANSACTION=0
ACTIVATION_ATTEMPTED=0

HAD_CONFIG=0
WAS_ENABLED=0
WAS_RUNNING=0

CREATED_PASSWORD=0
CREATED_PASSWORD_DIR=0
CREATED_WEB_ROOT=0
CREATED_INDEX=0

# ==========================================================
# LOGGING
# ==========================================================

log_message() {

    local level="$1"

    shift

    printf '[%s] %s\n' "$level" "$*"

    logger -t zero-circle \
        "[$level] $*" 9>&- 2>/dev/null || true

}

info() {
    log_message INFO "$@"
}

success() {
    log_message OK "$@"
}

warning() {
    log_message WARNING "$@" >&2
}

fatal() {
    log_message ERROR "$@" >&2
    exit 1
}

# ==========================================================
# ROOT REQUIREMENT
# ==========================================================

(( EUID == 0 )) ||
    fatal "Run the verified installer using sudo."

# ==========================================================
# DEPENDENCIES
# ==========================================================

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
    gpgv
    stat
    awk
    grep
    logger
    realpath
    readlink
    install
    mktemp
    cp
    mv
    rm
    ln
    chmod
    chown
    rmdir
    dirname
    date
    sleep
    timeout
    sync
)

for ITEM in "${REQUIRED_COMMANDS[@]}"; do

    command -v "$ITEM" >/dev/null 2>&1 ||
        fatal "Missing dependency: $ITEM"

done

[[ -d /run/systemd/system ]] ||
    fatal "Systemd is not running."

# ==========================================================
# SECURE FILESYSTEM VALIDATION
# ==========================================================

secure_path() {

    local target="$1"
    local allow_links="${2:-no}"

    local resolved
    local current
    local component
    local uid
    local mode
    local candidate

    local -a parts

    [[ "$target" == /* ]] ||
        fatal "Path must be absolute: $target"

    resolved="$(realpath -e -- "$target")" ||
        fatal "Cannot resolve path: $target"

    for candidate in "$target" "$resolved"; do

        current="/"

        IFS='/' read -r -a parts <<< "$candidate"

        for component in "${parts[@]}"; do

            [[ -n "$component" ]] || continue

            [[ "$component" != "." &&
               "$component" != ".." ]] ||
                fatal "Unsafe path component."

            current="${current%/}/$component"

            if [[ -L "$current" ]]; then

                [[ "$allow_links" == "yes" ]] ||
                    fatal "Unexpected symbolic link: $current"

                [[ "$(stat -c '%u' -- "$current")" == "0" ]] ||
                    fatal "Untrusted symbolic link."

            fi

            uid="$(stat -Lc '%u' -- "$current")"
            mode="$(stat -Lc '%a' -- "$current")"

            [[ "$uid" == "0" ]] ||
                fatal "Non-root owner: $current"

            if (( (8#$mode & 0022) != 0 )); then

                fatal "Unsafe writable path: $current"

            fi

        done

    done

}

regular_file() {

    [[ -f "$1" && ! -L "$1" ]] ||
        fatal "Invalid regular file: $1"

    [[ "$(stat -c '%h' -- "$1")" == "1" ]] ||
        fatal "Unexpected hard links: $1"

}

private_directory() {

    local target="$1"

    [[ ! -L "$target" ]] ||
        fatal "Invalid directory symlink: $target"

    if [[ ! -e "$target" ]]; then

        install -d \
            -o root \
            -g root \
            -m 700 \
            "$target"

    fi

    [[ -d "$target" ]] ||
        fatal "Invalid directory: $target"

    secure_path "$target"

    [[ "$(stat -c '%u:%g:%a' "$target")" == "0:0:700" ]] ||
        fatal "Directory requires root:root 700: $target"

}

# ==========================================================
# INSTALLER SOURCE TRUST
# ==========================================================

regular_file "$SCRIPT_PATH"
regular_file "$CONF"
regular_file "$MANIFEST"
regular_file "$SIGNATURE"
regular_file "$KEYRING"

secure_path "$SCRIPT_PATH"
secure_path "$CONF"
secure_path "$MANIFEST"
secure_path "$SIGNATURE"
secure_path "$KEYRING"

# Verify the manifest using an independently trusted keyring.

gpgv \
    --keyring "$KEYRING" \
    "$SIGNATURE" \
    "$MANIFEST" ||
        fatal "Release signature verification failed."

manifest_verify_file() {

    local filename="$1"
    local expected
    local actual

    expected="$(
        awk -v file="$filename" '

            $2 == file || $2 == "*" file {
                print $1
                count++
            }

            END {
                if (count != 1)
                    exit 1
            }

        ' "$MANIFEST"
    )" || fatal "Missing or duplicate manifest entry: $filename"

    [[ "$expected" =~ ^[A-Fa-f0-9]{64}$ ]] ||
        fatal "Invalid release checksum."

    actual="$(sha256sum -- "$SCRIPT_DIR/$filename")"
    actual="${actual%% *}"

    [[ "${expected,,}" == "$actual" ]] ||
        fatal "Release checksum mismatch: $filename"

}

manifest_verify_file "install.sh"
manifest_verify_file "zero-circle-tls.conf"

ACTUAL_HASH="$(sha256sum -- "$CONF")"
ACTUAL_HASH="${ACTUAL_HASH%% *}"

success "Signed release verified."

# ==========================================================
# PRIVATE INSTALLATION LOCK
# ==========================================================

secure_path /run
secure_path /var/lib

private_directory "$RUNTIME_DIR"
private_directory "$STATE_DIR"

LOCK_FILE="$RUNTIME_DIR/install.lock"

[[ ! -L "$LOCK_FILE" ]] ||
    fatal "Invalid installation lock."

if [[ -e "$LOCK_FILE" ]]; then

    regular_file "$LOCK_FILE"
    secure_path "$LOCK_FILE"

fi

exec 9>>"$LOCK_FILE"

flock -n 9 ||
    fatal "Another installation is in progress."

# ==========================================================
# PERSISTENT RECOVERY GUARD
# ==========================================================

[[ ! -L "$JOURNAL" ]] ||
    fatal "Invalid transaction journal."

if [[ -e "$JOURNAL" ]]; then

    regular_file "$JOURNAL"
    secure_path "$JOURNAL"

    warning "An unfinished transaction exists."
    warning "Journal: $JOURNAL"

    fatal "Inspect the journal and recover the previous transaction."

fi

# ==========================================================
# CONFIGURATION PARSER
# ==========================================================

read_directive() {

    awk -v key="$1" '

        tolower($1) == tolower(key) {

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
    fatal "Invalid hostname."

[[ "$DOMAIN" == *.* && "$DOMAIN" != *..* ]] ||
    fatal "A fully qualified hostname is required."

(( ${#DOMAIN} <= 253 )) ||
    fatal "Hostname exceeds maximum length."

[[ "${DOMAIN,,}" != "example.com" ]] ||
    fatal "Replace example.com before signing the configuration."

DOMAIN="${DOMAIN,,}"

IFS='.' read -r -a LABELS <<< "$DOMAIN"

for LABEL in "${LABELS[@]}"; do

    (( ${#LABEL} >= 1 && ${#LABEL} <= 63 )) ||
        fatal "Invalid DNS label length."

    [[ "$LABEL" != -* && "$LABEL" != *- ]] ||
        fatal "Invalid DNS label."

done

# Both ServerName directives must agree.

awk -v domain="$DOMAIN" '

    tolower($1) == "servername" {

        name=$2

        gsub(/"/, "", name)

        if (tolower(name) != domain)
            invalid=1

        count++

    }

    END {

        if (count != 2 || invalid)
            exit 1

    }

' "$CONF" ||
    fatal "HTTP and HTTPS hostnames do not agree."

[[ "$CONFIG_PASSWORD" == "$PASSWORD_FILE" ]] ||
    fatal "AuthUserFile mismatch."

[[ "$CONFIG_WEB_ROOT" == "$WEB_ROOT" ]] ||
    fatal "DocumentRoot mismatch."

[[ "$CERT_FILE" == /* && "$KEY_FILE" == /* ]] ||
    fatal "Certificate paths must be absolute."

# ==========================================================
# APACHE DIRECTORY VALIDATION
# ==========================================================

secure_path "$APACHE_DIR"
secure_path "$APACHE_DIR/sites-available"
secure_path "$APACHE_DIR/sites-enabled"
secure_path "$APACHE_DIR/mods-available"
secure_path "$APACHE_DIR/mods-enabled"

secure_path /var/www
secure_path /var/backups

# ==========================================================
# CERTIFICATE SECURITY
# ==========================================================

[[ -f "$CERT_FILE" && -s "$CERT_FILE" ]] ||
    fatal "Certificate missing."

[[ -f "$KEY_FILE" && -s "$KEY_FILE" ]] ||
    fatal "Private key missing."

[[ -f "$CA_BUNDLE" && -s "$CA_BUNDLE" ]] ||
    fatal "CA bundle missing."

secure_path "$CERT_FILE" yes
secure_path "$KEY_FILE" yes
secure_path "$CA_BUNDLE" yes

KEY_MODE="$(stat -Lc '%a' -- "$KEY_FILE")"

if (( (8#$KEY_MODE & 0077) != 0 )); then

    fatal "TLS private key requires root-only permissions."

fi

openssl verify \
    -CAfile "$CA_BUNDLE" \
    -untrusted "$CERT_FILE" \
    -purpose sslserver \
    -verify_hostname "$DOMAIN" \
    "$CERT_FILE" ||
        fatal "Certificate chain verification failed."

CERT_PUBLIC="$(
    openssl x509 \
        -in "$CERT_FILE" \
        -pubkey \
        -noout |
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
    -noout \
    -checkend 2592000
then

    warning "Certificate expires within 30 days."

fi

TLS_CIPHERS="$(openssl ciphers -s -tls1_3)"

[[ -n "$TLS_CIPHERS" ]] ||
    fatal "TLS 1.3 support unavailable."

success "Certificate and TLS preflight passed."

# ==========================================================
# TRANSACTION JOURNAL
# ==========================================================

write_journal() {

    local phase="$1"
    local temporary

    temporary="$(mktemp "$STATE_DIR/.journal.XXXXXX")"

    {
        printf 'version=%s\n' "$VERSION"
        printf 'phase=%s\n' "$phase"
        printf 'backup=%s\n' "$BACKUP"
        printf 'domain=%s\n' "$DOMAIN"

        printf 'had_config=%s\n' "$HAD_CONFIG"
        printf 'was_enabled=%s\n' "$WAS_ENABLED"
        printf 'was_running=%s\n' "$WAS_RUNNING"

        printf 'created_password=%s\n' "$CREATED_PASSWORD"
        printf 'created_password_dir=%s\n' "$CREATED_PASSWORD_DIR"
        printf 'created_web_root=%s\n' "$CREATED_WEB_ROOT"
        printf 'created_index=%s\n' "$CREATED_INDEX"

        printf 'timestamp=%s\n' "$(date -u +%FT%TZ)"

    } > "$temporary"

    chmod 600 "$temporary"

    sync "$temporary"

    mv -T -- "$temporary" "$JOURNAL"

    sync -f "$STATE_DIR"

}

# ==========================================================
# ROLLBACK
# ==========================================================

rollback() {

    local failed=0
    local link
    local name

    warning "Restoring previous Apache configuration."

    rm -f -- "$SITE_LINK" || failed=1

    if (( HAD_CONFIG )); then

        rm -f -- "$SITE_PATH" || failed=1

        cp -a -- \
            "$BACKUP/site.conf" "$SITE_PATH" ||
                failed=1

    else

        rm -f -- "$SITE_PATH" || failed=1

    fi

    if (( WAS_ENABLED )); then

        cp -a -- \
            "$BACKUP/site-link" "$SITE_LINK" ||
                failed=1

    fi

    # Remove modules newly enabled by this transaction.

    for link in "$APACHE_DIR/mods-enabled/"*; do

        [[ -L "$link" ]] || continue

        name="${link##*/}"

        if [[ ! -e "$BACKUP/mods-enabled/$name" &&
              ! -L "$BACKUP/mods-enabled/$name" ]]
        then

            rm -f -- "$link" || failed=1

        fi

    done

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

            if apache2ctl configtest 9>&-; then

                systemctl restart apache2 9>&- ||
                    failed=1

            else

                failed=1

            fi

        else

            systemctl stop apache2 9>&- ||
                failed=1

        fi

    fi

    return "$failed"

}

# ==========================================================
# AUTOMATIC CLEANUP
# ==========================================================

cleanup() {

    local status=$?

    trap - EXIT
    trap '' INT TERM

    set +e

    [[ -z "$TEMP_PASSWORD" ]] ||
        rm -f -- "$TEMP_PASSWORD"

    [[ -z "$TEMP_SITE" ]] ||
        rm -f -- "$TEMP_SITE"

    [[ -z "$TEMP_INDEX" ]] ||
        rm -f -- "$TEMP_INDEX"

    if (( status != 0 && TRANSACTION )); then

        if ! rollback; then

            warning "Automatic rollback incomplete."
            warning "Backup retained: $BACKUP"
            warning "Journal retained: $JOURNAL"

            exit "$status"

        fi

        rm -f -- "$JOURNAL"
        sync -f "$STATE_DIR"

    fi

    if [[ -n "$BACKUP" && -d "$BACKUP" ]]; then

        rm -rf -- "$BACKUP"

    fi

    logger -t zero-circle \
        "Installer $VERSION exited with status $status" \
        9>&- || true

    exit "$status"

}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# ==========================================================
# BACKUP ORIGINAL APACHE STATE
# ==========================================================

BACKUP="$(mktemp -d /var/backups/zero-circle.XXXXXX)"

chmod 700 "$BACKUP"

cp -a -- \
    "$APACHE_DIR/mods-enabled" \
    "$BACKUP/"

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

    fatal "Unexpected enabled site file."

fi

if systemctl is-active --quiet apache2; then

    WAS_RUNNING=1

fi

sync -f "$BACKUP"

write_journal PREPARED

TRANSACTION=1

# ==========================================================
# APACHE MODULES
# ==========================================================

write_journal MODULE_CONFIGURATION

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
        fatal "Required Apache module unavailable: $MODULE"

    a2enmod "$MODULE" 9>&-

done

# ==========================================================
# DIRECTORY CREATION
# ==========================================================

write_journal DIRECTORY_CONFIGURATION

[[ ! -L "$PASSWORD_DIR" ]] ||
    fatal "Invalid password directory."

[[ ! -L "$WEB_ROOT" ]] ||
    fatal "Invalid web root."

if [[ ! -e "$PASSWORD_DIR" ]]; then

    CREATED_PASSWORD_DIR=1

    write_journal CREATING_PASSWORD_DIRECTORY

    install -d \
        -o root \
        -g www-data \
        -m 750 \
        "$PASSWORD_DIR"

fi

if [[ ! -e "$WEB_ROOT" ]]; then

    CREATED_WEB_ROOT=1

    write_journal CREATING_WEB_ROOT

    install -d \
        -o root \
        -g root \
        -m 755 \
        "$WEB_ROOT"

fi

[[ -d "$PASSWORD_DIR" && -d "$WEB_ROOT" ]] ||
    fatal "Invalid installation directories."

secure_path "$PASSWORD_DIR"
secure_path "$WEB_ROOT"

[[ "$(stat -c '%U:%G:%a' "$PASSWORD_DIR")" \
    == "root:www-data:750" ]] ||
        fatal "Password directory requires root:www-data 750."

# ==========================================================
# PASSWORD DATABASE
# ==========================================================

write_journal PASSWORD_CONFIGURATION

[[ ! -L "$PASSWORD_FILE" ]] ||
    fatal "Invalid password database symlink."

if [[ ! -e "$PASSWORD_FILE" ]]; then

    [[ -t 0 ]] ||
        fatal "An interactive terminal is required."

    TEMP_PASSWORD="$(
        mktemp "$PASSWORD_DIR/.htpasswd.new.XXXXXX"
    )"

    # Generate 256 bits of random password entropy.
    # Output remains below bcrypt's 72-byte limit.

    PASSWORD="$(openssl rand -hex 32)"

    printf '\nAdministrator password: %s\n\n' \
        "$PASSWORD" >/dev/tty

    printf 'Store this in your password manager.\n' >/dev/tty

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

    sync "$TEMP_PASSWORD"

    CREATED_PASSWORD=1

    write_journal PUBLISHING_PASSWORD_DATABASE

    ln -T -- "$TEMP_PASSWORD" "$PASSWORD_FILE" ||
        fatal "Password database already exists."

    rm -f -- "$TEMP_PASSWORD"

    TEMP_PASSWORD=""

    sync -f "$PASSWORD_DIR"

else

    regular_file "$PASSWORD_FILE"
    secure_path "$PASSWORD_FILE"

    info "Existing bcrypt passwords and salts preserved."

fi

[[ "$(stat -c '%U:%G:%a' "$PASSWORD_FILE")" \
    == "root:www-data:640" ]] ||
        fatal "Password database requires root:www-data 640."

# ==========================================================
# BCRYPT FORMAT AND COST VALIDATION
# ==========================================================

awk -F: \
    -v minimum="$BCRYPT_MIN" \
    -v maximum="$BCRYPT_MAX" '

    NF != 2 ||
    $1 == "" ||
    $1 ~ /[[:cntrl:]]/ ||
    length($2) != 60 ||
    $2 !~ /^\$2[aby]\$[0-9][0-9]\$/ ||
    substr($2, 7) ~ /[^A-Za-z0-9.\/]/ ||
    substr($2, 5, 2) + 0 < minimum ||
    substr($2, 5, 2) + 0 > maximum ||
    seen[$1]++ {

        exit 1

    }

    END {

        if (NR == 0)
            exit 1

    }

' "$PASSWORD_FILE" ||
    fatal "Invalid bcrypt database or unsupported work factor."

success "bcrypt database validated."

# ==========================================================
# WEB CONTENT
# ==========================================================

[[ ! -L "$WEB_ROOT/index.html" ]] ||
    fatal "Invalid index.html symlink."

if [[ ! -e "$WEB_ROOT/index.html" ]]; then

    TEMP_INDEX="$(mktemp "$WEB_ROOT/.index.XXXXXX")"

    cat > "$TEMP_INDEX" <<'HTML'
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

    chown root:root "$TEMP_INDEX"
    chmod 644 "$TEMP_INDEX"

    sync "$TEMP_INDEX"

    CREATED_INDEX=1

    write_journal PUBLISHING_WEB_PAGE

    ln -T -- "$TEMP_INDEX" "$WEB_ROOT/index.html" ||
        fatal "Web page already exists."

    rm -f -- "$TEMP_INDEX"

    TEMP_INDEX=""

    sync -f "$WEB_ROOT"

else

    regular_file "$WEB_ROOT/index.html"
    secure_path "$WEB_ROOT/index.html"

fi

# ==========================================================
# ATOMIC SITE INSTALLATION
# ==========================================================

write_journal SITE_INSTALLATION

TEMP_SITE="$(
    mktemp "$APACHE_DIR/sites-available/.zct.XXXXXX"
)"

install -o root -g root -m 644 \
    "$CONF" "$TEMP_SITE"

STAGED_HASH="$(sha256sum -- "$TEMP_SITE")"
STAGED_HASH="${STAGED_HASH%% *}"

[[ "$STAGED_HASH" == "$ACTUAL_HASH" ]] ||
    fatal "Configuration changed during installation."

sync "$TEMP_SITE"

mv -T -- "$TEMP_SITE" "$SITE_PATH"

TEMP_SITE=""

a2ensite "$SITE_NAME" 9>&-

sync -f "$APACHE_DIR"

# ==========================================================
# APACHE CONFIGURATION VALIDATION
# ==========================================================

apache2ctl configtest 9>&- ||
    fatal "Apache configuration validation failed."

LOADED_MODULES="$(apache2ctl -M 2>&1)"

for MODULE in "${MODULES[@]}"; do

    grep -Eq \
        "^[[:space:]]*${MODULE}_module[[:space:]]" \
        <<< "$LOADED_MODULES" ||
            fatal "Required module not loaded: $MODULE"

done

VHOST_DUMP="$(apache2ctl -S 2>&1)"

printf '%s\n' "$VHOST_DUMP"

# Detect duplicate explicit namevhost entries.

for PORT in 80 443; do

    COUNT="$(
        awk -v domain="$DOMAIN" -v port="$PORT" '

            $1 == "port" &&
            $2 == port &&
            $3 == "namevhost" &&
            tolower($4) == domain {

                count++

            }

            END {
                print count + 0
            }

        ' <<< "$VHOST_DUMP"
    )"

    (( COUNT <= 1 )) ||
        fatal "Duplicate explicit virtual host on port $PORT."

done

success "Apache configuration validated."

# ==========================================================
# ACTIVATE APACHE
# ==========================================================

write_journal APACHE_ACTIVATION

ACTIVATION_ATTEMPTED=1

if (( WAS_RUNNING )); then

    systemctl reload apache2 9>&- ||
        fatal "Apache reload failed."

else

    systemctl start apache2 9>&- ||
        fatal "Apache startup failed."

fi

systemctl is-active --quiet apache2 ||
    fatal "Apache is not running."

# ==========================================================
# LIVE HTTPS TESTS
# ==========================================================

write_journal HTTPS_VERIFICATION

CURL_OPTIONS=(
    --silent
    --show-error
    --noproxy '*'
    --connect-timeout 3
    --max-time 15
    --cacert "$CA_BUNDLE"
    --resolve "$DOMAIN:443:127.0.0.1"
)

test_https() {

    local version="$1"
    local result
    local attempt

    local headers="$BACKUP/headers.txt"

    for attempt in 1 2 3 4 5; do

        if result="$(
            curl --disable \
                "${CURL_OPTIONS[@]}" \
                --tlsv"$version" \
                --tls-max "$version" \
                --dump-header "$headers" \
                --output /dev/null \
                --write-out '%{http_code}' \
                "https://$DOMAIN/" \
                9>&-
        )"
        then

            if [[ "$result" == "401" ]] &&
                grep -Eiq \
                '^WWW-Authenticate:[[:space:]]*Basic[[:space:]]+realm="Zero Circle Authentication"' \
                "$headers"
            then

                success "TLS $version and authentication challenge verified."

                return 0

            fi

        fi

        sleep 2

    done

    fatal "TLS $version HTTPS verification failed."

}

test_https "1.2"
test_https "1.3"

# ==========================================================
# LIVE CERTIFICATE FINGERPRINT
# ==========================================================

EXPECTED_CERT="$(
    openssl x509 \
        -in "$CERT_FILE" \
        -noout \
        -fingerprint \
        -sha256
)"

LIVE_CERT="$(
    timeout 15 openssl s_client \
        -connect 127.0.0.1:443 \
        -servername "$DOMAIN" \
        -verify_hostname "$DOMAIN" \
        -verify_return_error \
        -CAfile "$CA_BUNDLE" \
        </dev/null 2>/dev/null |
    openssl x509 \
        -noout \
        -fingerprint \
        -sha256
)" || fatal "Unable to verify live certificate."

[[ "$EXPECTED_CERT" == "$LIVE_CERT" ]] ||
    fatal "Apache presented an unexpected certificate."

success "Live certificate fingerprint verified."

# ==========================================================
# AUTHENTICATED LOGIN VERIFICATION
# ==========================================================

[[ -t 0 ]] ||
    fatal "Authentication verification requires a terminal."

printf 'Enter a valid ZCS username: ' >/dev/tty

IFS= read -r TEST_USER </dev/tty

[[ "$TEST_USER" =~ ^[A-Za-z0-9_.-]+$ ]] ||
    fatal "Invalid username."

# Verify that the account exists locally.

awk -F: -v user="$TEST_USER" '

    $1 == user {
        found=1
    }

    END {
        exit !found
    }

' "$PASSWORD_FILE" ||
    fatal "Test account not found."

# Incorrect credentials are supplied through stdin rather
# than exposed through process command-line arguments.

BAD_PASSWORD="$(openssl rand -hex 32)"

BAD_RESULT="$(
    printf 'user = "%s:%s"\n' \
        "$TEST_USER" "$BAD_PASSWORD" |
    curl --disable \
        --config - \
        "${CURL_OPTIONS[@]}" \
        --output /dev/null \
        --write-out '%{http_code}' \
        "https://$DOMAIN/" \
        9>&-
)"

unset BAD_PASSWORD

[[ "$BAD_RESULT" == "401" ]] ||
    fatal "Incorrect credentials were not rejected."

success "Incorrect credentials rejected."

printf '\nEnter the correct account password when prompted.\n' \
    >/dev/tty

GOOD_RESULT="$(
    curl --disable \
        "${CURL_OPTIONS[@]}" \
        --user "$TEST_USER" \
        --output /dev/null \
        --write-out '%{http_code}' \
        "https://$DOMAIN/" \
        9>&-
)"

[[ "$GOOD_RESULT" == "200" ]] ||
    fatal "Valid account authentication failed."

success "Valid credentials accepted."

# ==========================================================
# HTTP REDIRECTION
# ==========================================================

HTTP_RESULT="$(
    curl --disable \
        --silent \
        --show-error \
        --noproxy '*' \
        --connect-timeout 3 \
        --max-time 10 \
        --resolve "$DOMAIN:80:127.0.0.1" \
        --output /dev/null \
        --write-out '%{http_code} %{redirect_url}' \
        "http://$DOMAIN/" \
        9>&-
)"

[[ "$HTTP_RESULT" == "301 https://$DOMAIN/" ]] ||
    fatal "Incorrect HTTP-to-HTTPS redirection."

success "HTTP redirection verified."

# ==========================================================
# OPERATIONAL SECURITY CHECKS
# ==========================================================

if systemctl is-enabled --quiet certbot.timer &&
   systemctl is-active --quiet certbot.timer
then

    success "Certbot renewal timer active."

else

    warning "Certificate renewal mechanism not confirmed."

fi

if command -v fail2ban-client >/dev/null 2>&1 &&
   systemctl is-active --quiet fail2ban &&
   fail2ban-client status apache-auth >/dev/null 2>&1
then

    success "Apache authentication jail detected."

    warning "Confirm jail log coverage and ban behavior."

else

    warning "Authentication rate limiting not confirmed."

fi

# ==========================================================
# COMMIT INSTALLATION
# ==========================================================

write_journal COMMITTED

TRANSACTION=0

rm -f -- "$JOURNAL"

sync -f "$STATE_DIR"

success "Zero Circle Security installation completed."

echo
echo "============================================"
echo "ZERO CIRCLE SECURITY"
echo "============================================"
echo "Version:           $VERSION"
echo "Domain:            $DOMAIN"
echo "HTTPS:             https://$DOMAIN/"
echo "TLS 1.2:           VERIFIED"
echo "TLS 1.3:           VERIFIED"
echo "Certificate:       VERIFIED"
echo "Invalid password:  REJECTED"
echo "Valid password:    ACCEPTED"
echo "HTTP redirection:  VERIFIED"
echo "Password hashing:  bcrypt"
echo "Salt size:         128 bits"
echo "Default cost:      $BCRYPT_COST"
echo "Maximum cost:      $BCRYPT_MAX"
echo "Release signature: VERIFIED"
echo "License:           GPL-3.0-or-later"
echo "Copyright:         Maximillian C Smith"
echo "============================================"

exit 0
