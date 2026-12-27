#!/usr/bin/env bash
# Zero Circle Security v1.0.18
# Copyright (C) 2026 Maximillian C Smith
# SPDX-License-Identifier: GPL-3.0-or-later
# Source only from a trusted, sanitized Bash entry point.
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then exit 8; fi
# Reject imported marker/functions in ordinary fresh shells. An exec with
# deliberately forged state is outside the trusted caller contract.
if [[ ${ZCS_LIBRARY_SHELL-} == "$$" && ${ZCS_LOCK_VERSION-} == 1.0.18 ]] &&
   declare -F zcs_assert_lock zcs_acquire_lock zcs_release_lock >/dev/null; then
    return 0
fi
ZCS_LIBRARY_SHELL=$$
ZCS_LOCK_VERSION=1.0.18
export -n ZCS_LIBRARY_SHELL ZCS_LOCK_VERSION
ZCS_LOCK_OK=0 ZCS_LOCK_STORAGE=5 ZCS_LOCK_FAILURE=8
ZCS_RUNTIME_DIR=/run/zero-circle
ZCS_LOCK_FILE=$ZCS_RUNTIME_DIR/install.lock
ZCS_LOCK_STATE=UNLOCKED ZCS_LOCK_HELD=0 ZCS_LOCK_FD='' ZCS_LOCK_OWNER=''
ZCS_LOCK_INODE='' ZCS_LOCK_OWNER_START='' ZCS_LOCK_BOOT_ID='' ZCS_CHILD_ACTIVE=0

zcs_reset_lock_state() {
    ZCS_LOCK_STATE=UNLOCKED ZCS_LOCK_HELD=0 ZCS_LOCK_FD='' ZCS_LOCK_OWNER=''
    ZCS_LOCK_INODE='' ZCS_LOCK_OWNER_START='' ZCS_LOCK_BOOT_ID='' ZCS_CHILD_ACTIVE=0
}
zcs_process_start_time() {
    local pid=${1-} record rest
    local -a fields=()
    [[ $pid =~ ^[1-9][0-9]*$ ]] || return 8
    record=$(/usr/bin/cat -- "/proc/$pid/stat") || return 8
    rest=${record##*) }
    [[ $rest != "$record" ]] || return 8
    IFS=' ' read -r -a fields <<< "$rest" || return 8
    [[ ${fields[19]-} =~ ^[0-9]+$ ]] || return 8
    printf '%s\n' "${fields[19]}" || return 8
}
zcs_boot_id() {
    local value
    value=$(/usr/bin/cat /proc/sys/kernel/random/boot_id) || return 8
    [[ $value =~ ^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$ ]] || return 8
    printf '%s\n' "$value" || return 8
}
zcs_descriptor_inode() {
    [[ ${1-} =~ ^[1-9][0-9]*$ && ${2-} =~ ^[0-9]+$ ]] || return 8
    /usr/bin/stat -Lc '%d:%i' -- "/proc/$1/fd/$2" || return 8
}
zcs_validate_directory() {
    local p uid mode meta
    if (( EUID == 0 )); then
        [[ $ZCS_RUNTIME_DIR == /run/zero-circle && $ZCS_LOCK_FILE == /run/zero-circle/install.lock ]] || return 5
        for p in / /run; do
            [[ -d $p && ! -L $p ]] || return 5
            uid=$(/usr/bin/stat -c %u -- "$p") || return 5
            mode=$(/usr/bin/stat -c %a -- "$p") || return 5
            [[ $uid == 0 && $mode =~ ^[0-7]{3,4}$ ]] || return 5
            (( (8#$mode & 0022) == 0 )) || return 5
        done
    else
        # Non-root test mode cannot touch production paths.
        [[ $ZCS_RUNTIME_DIR =~ ^/tmp/zcs-lock-test\.[A-Za-z0-9]+$ && $ZCS_LOCK_FILE == "$ZCS_RUNTIME_DIR/install.lock" ]] || return 5
        [[ -d /tmp && ! -L /tmp ]] || return 5
        [[ $(/usr/bin/stat -c '%u:%a' /tmp) == 0:1777 ]] || return 5
    fi
    [[ -d $ZCS_RUNTIME_DIR && ! -L $ZCS_RUNTIME_DIR ]] || return 5
    meta=$(/usr/bin/stat -c '%u:%a' -- "$ZCS_RUNTIME_DIR") || return 5
    [[ $meta == "$EUID:700" ]] || return 5
}
zcs_validate_lock_file() {
    local meta
    [[ -f $ZCS_LOCK_FILE && ! -L $ZCS_LOCK_FILE ]] || return 8
    meta=$(/usr/bin/stat -c '%u:%a:%h' -- "$ZCS_LOCK_FILE") || return 8
    [[ $meta == "$EUID:600:1" ]] || return 8
}
zcs_kernel_lock_present() {
    [[ ${1-} =~ ^[1-9][0-9]*$ && ${2-} =~ ^[0-9]+$ ]] || return 8
    /usr/bin/awk '$1=="lock:" && $3=="FLOCK" && $4=="ADVISORY" && $5=="WRITE" {found=1} END {exit !found}' "/proc/$1/fdinfo/$2" || return 8
}
zcs_assert_lock() {
    local pid=$BASHPID a b c start boot
    [[ $ZCS_LOCK_STATE == LOCKED && $ZCS_LOCK_HELD == 1 ]] || return 8
    zcs_validate_directory && zcs_validate_lock_file || return 8
    start=$(zcs_process_start_time "$ZCS_LOCK_OWNER") || return 8
    boot=$(zcs_boot_id) || return 8
    [[ $start == "$ZCS_LOCK_OWNER_START" && $boot == "$ZCS_LOCK_BOOT_ID" ]] || return 8
    a=$(zcs_descriptor_inode "$pid" "$ZCS_LOCK_FD") || return 8
    b=$(zcs_descriptor_inode "$ZCS_LOCK_OWNER" "$ZCS_LOCK_FD") || return 8
    c=$(/usr/bin/stat -Lc '%d:%i' -- "$ZCS_LOCK_FILE") || return 8
    [[ $a == "$ZCS_LOCK_INODE" && $b == "$a" && $c == "$a" ]] || return 8
    zcs_kernel_lock_present "$pid" "$ZCS_LOCK_FD" && zcs_kernel_lock_present "$ZCS_LOCK_OWNER" "$ZCS_LOCK_FD" || return 8
}
zcs_close_descriptor() {
    local fd=$ZCS_LOCK_FD actual
    [[ $ZCS_LOCK_OWNER == "$BASHPID" && $fd =~ ^[0-9]+$ && -n $ZCS_LOCK_INODE ]] || return 8
    actual=$(zcs_descriptor_inode "$BASHPID" "$fd") || return 8
    [[ $actual == "$ZCS_LOCK_INODE" ]] || return 8
    exec {fd}>&- || return 8
    [[ ! -e /proc/$BASHPID/fd/$ZCS_LOCK_FD ]] || return 8
}
zcs_acquire_failed() {
    local rc=${1:-8}
    [[ $ZCS_LOCK_OWNER == "$BASHPID" ]] || return 8
    if [[ -n $ZCS_LOCK_FD ]]; then
        if ! zcs_close_descriptor; then ZCS_LOCK_STATE=FAILED; return 8; fi
    fi
    zcs_reset_lock_state
    return "$rc"
}
zcs_acquire_kernel_lock() {
    local pid=$BASHPID old rc=0 actual
    if [[ $ZCS_LOCK_STATE == LOCKED ]]; then
        [[ $ZCS_LOCK_OWNER == "$pid" ]] || return 8
        zcs_assert_lock || return 8
        return 0
    fi
    [[ $ZCS_LOCK_STATE == UNLOCKED && $ZCS_LOCK_HELD == 0 && -z $ZCS_LOCK_FD ]] || return 8
    if (( EUID == 0 )) && [[ $ZCS_RUNTIME_DIR == /run/zero-circle && ! -e $ZCS_RUNTIME_DIR && ! -L $ZCS_RUNTIME_DIR ]]; then
        [[ -d /run && ! -L /run && $(/usr/bin/stat -c '%u:%a' /run) == 0:755 ]] || return 5
        /usr/bin/mkdir -m 700 -- "$ZCS_RUNTIME_DIR" || zcs_validate_directory || return 5
    fi
    zcs_validate_directory || return 5
    if [[ -e $ZCS_LOCK_FILE || -L $ZCS_LOCK_FILE ]]; then zcs_validate_lock_file || return 8; fi
    old=$(umask) || return 5
    ZCS_LOCK_STATE=ACQUIRING ZCS_LOCK_OWNER=$pid
    umask 077 || { zcs_reset_lock_state; return 5; }
    { exec {ZCS_LOCK_FD}>>"$ZCS_LOCK_FILE"; } || rc=8
    umask "$old" || rc=5
    if [[ -n $ZCS_LOCK_FD ]]; then
        ZCS_LOCK_INODE=$(zcs_descriptor_inode "$pid" "$ZCS_LOCK_FD") || { ZCS_LOCK_STATE=FAILED; return 8; }
    fi
    if (( rc != 0 )); then zcs_acquire_failed "$rc" || return $?; fi
    zcs_validate_lock_file || { zcs_acquire_failed 8 || return $?; }
    actual=$(/usr/bin/stat -Lc '%d:%i' -- "$ZCS_LOCK_FILE") || { zcs_acquire_failed 8 || return $?; }
    [[ $actual == "$ZCS_LOCK_INODE" ]] || { zcs_acquire_failed 8 || return $?; }
    /usr/bin/flock -nx "$ZCS_LOCK_FD" || { zcs_acquire_failed 8 || return $?; }
    ZCS_LOCK_OWNER_START=$(zcs_process_start_time "$pid") || { zcs_acquire_failed 8 || return $?; }
    ZCS_LOCK_BOOT_ID=$(zcs_boot_id) || { zcs_acquire_failed 8 || return $?; }
    ZCS_LOCK_STATE=LOCKED ZCS_LOCK_HELD=1
    zcs_assert_lock || { zcs_acquire_failed 8 || return $?; }
}
zcs_run_without_lock() {
    local rc=0
    [[ $ZCS_GATE_MODE == install || $ZCS_GATE_MODE == recover ]] || return 8
    [[ $# -gt 0 && -n $1 && $BASHPID == "$ZCS_LOCK_OWNER" && $ZCS_CHILD_ACTIVE == 0 ]] || return 8
    zcs_assert_transaction || return $?
    ZCS_CHILD_ACTIVE=1
    ( local fd=$ZCS_LOCK_FD; exec {fd}>&- || exit 8; [[ ! -e /proc/$BASHPID/fd/$ZCS_LOCK_FD ]] || exit 8; exec "$@" ) || rc=$?
    ZCS_CHILD_ACTIVE=0
    zcs_assert_transaction || return $?
    return "$rc"
}
# Durable intent gate. This is a conservative root-protected marker, not an
# authenticated PCF/PULSE journal. The installer must verify its transaction
# data independently and call finish only after durable commit or rollback.
ZCS_GATE_DIR=''
ZCS_GATE_INODE=''
ZCS_GATE_MODE=''

zcs_gate_directory() {
    local p meta mode
    if (( EUID == 0 )); then
        for p in / /var /var/lib; do
            [[ -d $p && ! -L $p ]] || return 5
            meta=$(/usr/bin/stat -c '%u:%a' -- "$p") || return 5
            mode=${meta#*:}
            [[ ${meta%%:*} == 0 && $mode =~ ^[0-7]{3,4}$ ]] || return 5
            (( (8#$mode & 0022) == 0 )) || return 5
        done
        ZCS_GATE_DIR=/var/lib/zero-circle
    else
        ZCS_GATE_DIR=$ZCS_RUNTIME_DIR/state
    fi
    # Production state directory must be provisioned before installation.
    [[ -d $ZCS_GATE_DIR && ! -L $ZCS_GATE_DIR ]] || return 5
    meta=$(/usr/bin/stat -c '%u:%a' -- "$ZCS_GATE_DIR") || return 5
    [[ $meta == "$EUID:700" ]] || return 5
}
zcs_pending_valid() {
    local meta
    [[ -d $ZCS_GATE_DIR/pending && ! -L $ZCS_GATE_DIR/pending ]] || return 10
    meta=$(/usr/bin/stat -c '%u:%a' -- "$ZCS_GATE_DIR/pending") || return 5
    [[ $meta == "$EUID:700" ]] || return 10
    # The marker must be empty; unexpected contents inhibit completion.
    local entry
    entry=$(/usr/bin/find "$ZCS_GATE_DIR/pending" -mindepth 1 -maxdepth 1 -printf x -quit) || return 5
    [[ -z $entry ]] || return 10
    return 0
}
zcs_drop_kernel_lock() {
    # Never force unlock: inherited open descriptions retain mutual exclusion.
    local rc=0 fd=$ZCS_LOCK_FD
    [[ $BASHPID == "$ZCS_LOCK_OWNER" && $ZCS_CHILD_ACTIVE == 0 ]] || return 8
    zcs_assert_lock || rc=8
    if [[ $fd =~ ^[0-9]+$ && -d /proc/$BASHPID/fd && -r /proc/$BASHPID/fd && -x /proc/$BASHPID/fd && ! -L /proc/$BASHPID/fd/$fd ]]; then
        zcs_reset_lock_state
        ZCS_LOCK_STATE=RECOVERY_REQUIRED
        return 8
    fi
    zcs_close_descriptor || { ZCS_LOCK_STATE=FAILED; return 8; }
    zcs_reset_lock_state
    if (( rc != 0 )); then ZCS_LOCK_STATE=RECOVERY_REQUIRED; fi
    return "$rc"
}
zcs_begin() {
    local requested=${1-} rc=0
    [[ $requested == install || $requested == recover || $requested == migrate ]] || return 8
    [[ $ZCS_LOCK_STATE == UNLOCKED ]] || return 8
    zcs_acquire_kernel_lock || return $?
    if ! zcs_gate_directory; then rc=5
    elif [[ -e $ZCS_GATE_DIR/pending || -L $ZCS_GATE_DIR/pending ]]; then
        if [[ $requested != recover ]]; then rc=10
        else zcs_pending_valid || rc=$?; fi
    elif [[ $requested == migrate ]]; then
        if [[ -f $ZCS_GATE_DIR/transaction.state && ! -L $ZCS_GATE_DIR/transaction.state ]]; then
            local legacy_meta
            legacy_meta=$(/usr/bin/stat -c "%u:%a:%h" -- "$ZCS_GATE_DIR/transaction.state") || rc=5
            if (( rc == 0 )) && [[ $legacy_meta != "$EUID:600:1" ]]; then rc=10; fi
            if (( rc == 0 )); then
                /usr/bin/mkdir -m 700 -- "$ZCS_GATE_DIR/pending" && /usr/bin/sync -f -- "$ZCS_GATE_DIR" || rc=5
            fi
        else rc=10; fi
    elif [[ $requested == recover ]]; then
        rc=10
    elif [[ -e $ZCS_GATE_DIR/transaction.state || -L $ZCS_GATE_DIR/transaction.state ]]; then
        # Legacy unfinished transaction must be reviewed/migrated separately.
        rc=10
    else
        /usr/bin/mkdir -m 700 -- "$ZCS_GATE_DIR/pending" || rc=5
        if (( rc == 0 )); then /usr/bin/sync -f -- "$ZCS_GATE_DIR" || rc=5; fi
    fi
    if (( rc == 0 )); then
        ZCS_GATE_INODE=$(/usr/bin/stat -c '%d:%i' -- "$ZCS_GATE_DIR/pending") || rc=5
    fi
    if (( rc != 0 )); then
        zcs_drop_kernel_lock || return 8
        return "$rc"
    fi
    ZCS_GATE_MODE=$requested
    if [[ $requested == migrate ]]; then ZCS_GATE_MODE=recover; fi
    return 0
}
zcs_acquire_lock() {
    if [[ $ZCS_LOCK_STATE == LOCKED && $ZCS_GATE_MODE == install && $ZCS_LOCK_OWNER == "$BASHPID" ]]; then
        zcs_assert_transaction || return $?
        return 0
    fi
    zcs_begin install
}
zcs_acquire_recovery() {
    # Explicit recovery entry point, not authorization to restore arbitrary files.
    # Caller must authenticate PCF/PULSE records and validate rollback ownership.
    zcs_begin recover
}
zcs_finish_transaction() {
    local outcome=${1-} actual
    [[ $BASHPID == "$ZCS_LOCK_OWNER" && $ZCS_CHILD_ACTIVE == 0 ]] || return 8
    case "$ZCS_GATE_MODE:$outcome" in install:committed|install:rolled-back|recover:recovered) ;; *) return 10;; esac
    zcs_assert_lock || return 8
    zcs_gate_directory || return 5
    zcs_pending_valid || return $?
    actual=$(/usr/bin/stat -c '%d:%i' -- "$ZCS_GATE_DIR/pending") || return 5
    [[ $actual == "$ZCS_GATE_INODE" ]] || return 10
    # Legacy journal must have been durably resolved by the caller.
    [[ ! -e $ZCS_GATE_DIR/transaction.state && ! -L $ZCS_GATE_DIR/transaction.state ]] || return 10
    # Caller attests that all transaction work is complete and synchronized.
    /usr/bin/sync -f -- "$ZCS_GATE_DIR" || return 5
    /usr/bin/rmdir -- "$ZCS_GATE_DIR/pending" || return 10
    if ! /usr/bin/sync -f -- "$ZCS_GATE_DIR"; then
        # Best effort to reinstate a conservative gate; no new work permitted.
        /usr/bin/mkdir -m 700 -- "$ZCS_GATE_DIR/pending" && /usr/bin/sync -f -- "$ZCS_GATE_DIR" || :
        ZCS_GATE_MODE=uncertain
        return 3
    fi
    ZCS_GATE_MODE=finished
    return 0
}
zcs_release_lock() {
    local rc=0 mode=$ZCS_GATE_MODE
    case $ZCS_LOCK_STATE in
        UNLOCKED) [[ -z $ZCS_LOCK_FD && $ZCS_LOCK_HELD == 0 ]] || return 8; return 0;;
        ACQUIRING) zcs_acquire_failed 8 || return $?; return 8;;
        LOCKED) ;;
        *) return 8;;
    esac
    [[ $BASHPID == "$ZCS_LOCK_OWNER" && $ZCS_CHILD_ACTIVE == 0 ]] || return 8
    zcs_drop_kernel_lock || rc=$?
    ZCS_GATE_MODE='' ZCS_GATE_INODE=''
    if (( rc != 0 )); then
        printf '%s\n' '[LOCK] 1408 ownership lost; persistent recovery gate retained if transaction unfinished.' >&2 || :
        return "$rc"
    fi
    if [[ $mode != finished ]]; then
        ZCS_LOCK_STATE=RECOVERY_REQUIRED
        printf '%s\n' '[LOCK] 1403 unfinished transaction; persistent recovery gate retained.' >&2 || :
        return 10
    fi
    return 0
}
# Kernel ownership alone does not authorize checkpoint writes.
zcs_assert_transaction() {
    local actual
    zcs_assert_lock || return 8
    [[ $ZCS_GATE_MODE == install || $ZCS_GATE_MODE == recover ]] || return 10
    zcs_gate_directory || return 5
    zcs_pending_valid || return $?
    actual=$(/usr/bin/stat -c '%d:%i' -- "$ZCS_GATE_DIR/pending") || return 5
    [[ $actual == "$ZCS_GATE_INODE" ]] || return 10
}
zcs_migrate_legacy_transaction() {
    # Quarantine legacy state under a durable gate before inspection.
    # Caller must authenticate the legacy PCF and validate rollback before writes.
    zcs_begin migrate
}
assert_recovery_lock() { zcs_assert_transaction "$@"; }
acquire_recovery_lock() { zcs_acquire_lock "$@"; }
release_recovery_lock() { zcs_release_lock "$@"; }
