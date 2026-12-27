#!/usr/bin/env bash
# Copyright (C) 2026 Maximillian C Smith
# SPDX-License-Identifier: GPL-3.0-or-later
set -Eeuo pipefail
umask 077
(( EUID != 0 )) || exit 1
LIB=$(cd "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/recovery-lock-v1.0.18.sh
WORK=$(mktemp -d /tmp/zcs-lock-test.XXXXXX)
trap 'rc=$?; if [[ $rc == 0 ]]; then rm -rf -- "$WORK"; else echo "Test data retained: $WORK" >&2; fi' EXIT
mkdir -m 700 "$WORK/state"
source "$LIB"
ZCS_RUNTIME_DIR=$WORK ZCS_LOCK_FILE=$WORK/install.lock
expect_status() { local wanted=$1 rc=0; shift; "$@" || rc=$?; [[ $rc == "$wanted" ]] || { echo "Expected $wanted, got $rc" >&2; exit 1; }; }
fresh() { bash -c 'source "$1"; ZCS_RUNTIME_DIR=$2 ZCS_LOCK_FILE=$2/install.lock; zcs_acquire_lock || exit $?; zcs_finish_transaction committed && zcs_release_lock' _ "$LIB" "$WORK"; }
recover_fresh() { bash -c 'source "$1"; ZCS_RUNTIME_DIR=$2 ZCS_LOCK_FILE=$2/install.lock; zcs_acquire_recovery && zcs_finish_transaction recovered && zcs_release_lock' _ "$LIB" "$WORK"; }
zcs_acquire_lock
owner=$ZCS_LOCK_OWNER
expected=$(zcs_process_start_time "$owner"); actual=$(IFS=:; zcs_process_start_time "$owner"); [[ $expected == "$actual" ]]
fd=$ZCS_LOCK_FD; source "$LIB"; [[ $fd == "$ZCS_LOCK_FD" ]]; zcs_assert_lock
expect_status 8 bash -c 'exit 8'
if (zcs_acquire_lock); then exit 1; fi
if (zcs_release_lock); then exit 1; fi
zcs_run_without_lock bash -c '[[ ! -e /proc/self/fd/$1 ]]' _ "$fd"
zcs_run_without_lock true & child=$!; expect_status 8 wait "$child"
expect_status 8 fresh
zcs_finish_transaction committed; zcs_release_lock
fresh
echo PASS_original_lock_mechanisms
# Gate survives even if owner loses descriptor.
zcs_acquire_lock; fd=$ZCS_LOCK_FD; exec {fd}>&-
expect_status 8 zcs_release_lock
[[ -d $WORK/state/pending && $ZCS_LOCK_STATE == RECOVERY_REQUIRED ]]
expect_status 10 fresh
recover_fresh; fresh
echo PASS_missing_descriptor_blocks_fresh_process
# Reset only unused test shell state after simulated recovery elsewhere.
zcs_reset_lock_state
zcs_acquire_lock; expect_status 10 zcs_release_lock
expect_status 10 fresh; recover_fresh
zcs_reset_lock_state
echo PASS_unfinished_release_preserves_gate
# Child retains kernel lock, so no competing installer can overlap its write.
zcs_acquire_lock
( while [[ ! -e $WORK/go ]]; do sleep .02; done; printf late > "$WORK/late" ) & child=$!
zcs_finish_transaction committed; zcs_release_lock
expect_status 8 fresh
[[ ! -e $WORK/late ]]; touch "$WORK/go"; wait "$child"; [[ -f $WORK/late ]]; fresh
echo PASS_inherited_writer_excludes_competitor_until_exit
# A process killed after begin leaves durable marker.
bash -c 'source "$1"; ZCS_RUNTIME_DIR=$2 ZCS_LOCK_FILE=$2/install.lock; zcs_acquire_lock || exit; kill -KILL "$BASHPID"' _ "$LIB" "$WORK" && exit 1
expect_status 10 fresh; recover_fresh; fresh
echo PASS_killed_owner_gate_survives
# Legacy journal prevents completion and cannot be silently ignored.
zcs_acquire_lock; touch "$WORK/state/transaction.state"; expect_status 10 zcs_finish_transaction committed
expect_status 10 zcs_release_lock; expect_status 10 fresh
rm "$WORK/state/transaction.state"; recover_fresh
zcs_reset_lock_state
echo PASS_unresolved_legacy_journal_blocks_completion
zcs_acquire_lock
assert_recovery_lock
zcs_finish_transaction committed
expect_status 10 assert_recovery_lock
zcs_assert_lock
zcs_release_lock
echo PASS_post_commit_transaction_authorization_denied
zcs_acquire_lock
touch "$WORK/state/pending/unexpected"
expect_status 10 zcs_release_lock
zcs_reset_lock_state
expect_status 10 zcs_acquire_recovery
rm "$WORK/state/pending/unexpected"
recover_fresh
echo PASS_nonempty_marker_rejected
printf 'legacy test fixture\n' > "$WORK/state/transaction.state"
expect_status 10 zcs_acquire_lock
expect_status 10 zcs_acquire_recovery
zcs_migrate_legacy_transaction
[[ -f $WORK/state/transaction.state && -d $WORK/state/pending ]]
assert_recovery_lock
expect_status 10 zcs_finish_transaction recovered
# Simulated administrator resolution of test fixture, not actual rollback.
rm "$WORK/state/transaction.state"
zcs_finish_transaction recovered
zcs_release_lock
fresh
echo PASS_legacy_migration_preserves_journal
