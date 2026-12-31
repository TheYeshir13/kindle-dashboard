#!/bin/sh
# Starts the dashboard on the Kindle via ";log runme" (LanguageBreak).
# This file lives on the device as /mnt/us/RUNME.sh.
#
# Normal start: stop any running dashboard instance, then start loop.sh and
# verify the PID and cmdline that loop.sh itself reports. Every start claims
# OEPNV-PROBE.lock atomically with mkdir and holds it until the start check
# has passed. Any failure keeps the lock so the next start fails closed.
# Optional: OEPNV-PROBE in the Kindle root runs exactly one connectivity probe
# instead of the normal dashboard start. The lock is held until the probe ends.
# A failed final sync happens after the checked lock release; only the start
# confirmation aborts and the verified loop.sh keeps running.
#
# IMPORTANT when copying to the device: LF line endings only, no CRLF and no BOM.
ROOT=${RUNME_ROOT:-/mnt/us}
DIR=${DASH_DIR:-$ROOT/extensions/dashboard}
PROC_ROOT=${PROC_ROOT:-/proc}
RTC_ROOT=${RTC_ROOT:-${RTC:-/sys/class/rtc}}
OEPNV_ROOT=$ROOT
DASH_DIR=$DIR
export OEPNV_ROOT DASH_DIR PROC_ROOT RTC_ROOT
# Append: a lock-conflict process must not truncate the lock owner's diagnostics.
exec >> "$DIR/launcher.log" 2>&1

echo "--- launcher"
date
LOCK="$ROOT/OEPNV-PROBE.lock"
RESULT="$ROOT/PROBE-OEPNV.txt"
probe_requested=0
stop_called=0

# An active or stale lock always wins over a new start. After a crashed run,
# remove it manually only after verifying that no RUNME/probe/loop.sh is active.
# The atomic mkdir below is authoritative; this check only improves the message.
if [ -e "$LOCK" ]; then
    echo "--- runme aborted: OEPNV probe lock exists: $LOCK"
    exit 1
fi
if ! mkdir "$LOCK"; then
    echo "--- runme aborted: could not claim OEPNV probe lock"
    exit 1
fi

cleanup_probe_lock() {
    rmdir "$LOCK"
    rc=$?
    [ ! -e "$LOCK" ] || rc=1
    echo "probe_lock_cleanup_exit=$rc"
    return "$rc"
}

# Outer failures become the last result line, which is authoritative for the
# documented retrieval workflow even when an earlier write said https_ok.
append_probe_result() {
    printf 'result=%s\n' "$1" >> "$RESULT" 2>/dev/null
    rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "probe result status write failed (rc=$rc)"
    fi
    return "$rc"
}
invalidate_probe_result() {
    rm -f "$RESULT"
    rc=$?
    # A corrupted result path may be an empty directory; never recurse.
    if [ -d "$RESULT" ]; then
        rmdir "$RESULT"
        rc=$?
    fi
    [ ! -e "$RESULT" ] || rc=1
    echo "probe result invalidate_exit=$rc"
    return "$rc"
}
finalize_outer_result() {
    outer_status=$1
    original_rc=$2
    append_probe_result "$outer_status"
    append_rc=$?
    invalidate_rc=0
    if [ "$append_rc" -ne 0 ]; then
        echo "outer result append failed (rc=$append_rc)"
        invalidate_probe_result
        invalidate_rc=$?
    fi
    # Every successful outer write is followed by a checked sync. If that sync
    # fails, invalidate the file and sync the invalidation as well.
    sync
    final_sync_rc=$?
    invalidate_sync_rc=0
    if [ "$final_sync_rc" -ne 0 ]; then
        echo "outer result sync failed (rc=$final_sync_rc)"
        invalidate_probe_result
        invalidate_rc=$?
        sync
        invalidate_sync_rc=$?
        echo "probe result invalidate_sync_exit=$invalidate_sync_rc"
    fi
    # Preserve the original failure status; helper failures are logged and
    # invalidated above rather than being replaced by a success-looking file.
    if [ "$original_rc" -ne 0 ]; then return "$original_rc"; fi
    if [ "$append_rc" -ne 0 ]; then return "$append_rc"; fi
    if [ "$final_sync_rc" -ne 0 ]; then return "$final_sync_rc"; fi
    if [ "$invalidate_rc" -ne 0 ]; then return "$invalidate_rc"; fi
    return "$invalidate_sync_rc"
}

if [ -f "$ROOT/OEPNV-PROBE" ]; then
    probe_requested=1
    LIPC_GET=${LIPC_GET:-lipc-get-prop}
    LIPC_SET=${LIPC_SET:-lipc-set-prop}

    restore_probe_wifi() {
        "$LIPC_SET" com.lab126.cmd wirelessEnable "$OEPNV_OLD_WIFI" 2>/dev/null
        rc=$?
        echo "wifi_restore_exit=$rc"
        return "$rc"
    }
    abort_probe() {
        abort_rc=$1
        restore_rc=0
        if [ "$stop_called" = 1 ]; then
            restore_probe_wifi
            restore_rc=$?
            # Keep the lock if restoration failed: another start could make
            # the WiFi state worse and would hide the required manual cleanup.
            if [ "$restore_rc" -ne 0 ]; then
                echo "--- oepnv probe lock retained after WiFi restore failure"
                finalize_outer_result runme_wifi_restore_failed "$restore_rc"
                exit $?
            fi
        fi
        cleanup_probe_lock
        lock_rc=$?
        if [ "$lock_rc" -ne 0 ]; then
            finalize_outer_result runme_lock_cleanup_failed "$lock_rc"
            exit $?
        fi
        exit "$abort_rc"
    }
    abort_probe_retained() {
        abort_rc=$1
        result_status=$2
        restore_probe_wifi
        restore_rc=$?
        if [ "$restore_rc" -ne 0 ]; then
            echo "--- oepnv probe lock retained after WiFi restore failure"
            finalize_outer_result runme_wifi_restore_failed "$restore_rc"
            exit $?
        fi
        finalize_outer_result "$result_status" "$abort_rc"
        exit $?
    }

    # Once this instance owns the lock, no other probe can be writing the
    # result. Remove an earlier result so a pre-probe abort cannot leave a
    # stale https_ok looking like the outcome of this attempt. If the lock was
    # not acquired, RUNME exits above without touching a possibly active file.
    rm -f "$RESULT"
    result_rm_rc=$?
    if [ "$result_rm_rc" -ne 0 ] || [ -e "$RESULT" ]; then
        echo "--- oepnv probe aborted: old result could not be removed (rc=$result_rm_rc)"
        finalize_outer_result runme_result_reset_failed 1
        abort_probe "$?"
    fi

    OEPNV_OLD_WIFI=$("$LIPC_GET" com.lab126.cmd wirelessEnable 2>/dev/null)
    OEPNV_WIFI_STATUS_RC=$?
    if [ "$OEPNV_WIFI_STATUS_RC" -ne 0 ]; then
        echo "--- oepnv probe aborted: WiFi state unknown (rc=$OEPNV_WIFI_STATUS_RC)"
        abort_probe "$OEPNV_WIFI_STATUS_RC"
    fi
    case "$OEPNV_OLD_WIFI" in
        0|1) ;;
        *)
            echo "--- oepnv probe aborted: invalid WiFi state '$OEPNV_OLD_WIFI'"
            abort_probe 2
            ;;
    esac
    export OEPNV_OLD_WIFI OEPNV_WIFI_STATUS_RC
fi

sh "$DIR/stop.sh"
stop_rc=$?
stop_called=1
if [ "$stop_rc" -ne 0 ]; then
    if [ "$probe_requested" = 1 ]; then
        echo "--- oepnv probe aborted: stop.sh failed (rc=$stop_rc); lock retained"
        abort_probe_retained "$stop_rc" runme_stop_failed
    fi
    echo "--- runme aborted: stop.sh failed (rc=$stop_rc); lock retained"
    exit "$stop_rc"
fi

if [ "$probe_requested" = 1 ]; then
    rm -f "$ROOT/OEPNV-PROBE"
    marker_rc=$?
    if [ "$marker_rc" -ne 0 ] || [ -e "$ROOT/OEPNV-PROBE" ]; then
        echo "--- oepnv probe aborted: marker could not be removed (rc=$marker_rc)"
        abort_probe 1
    fi
    echo "--- oepnv probe (one shot)"
    sh "$DIR/probe-oepnv.sh"
    probe_rc=$?
    outer_rc=0
    if [ "$probe_rc" -ne 0 ]; then
        echo "--- oepnv probe failed (rc=$probe_rc)"
        # The probe restores on its own paths; retry after any failure so an
        # early output/exec error or a failed restore cannot leave WiFi wrong.
        restore_probe_wifi
        restore_rc=$?
        if [ "$restore_rc" -ne 0 ]; then
            echo "--- oepnv probe lock retained after WiFi restore failure"
            finalize_outer_result runme_wifi_restore_failed "$restore_rc"
            exit $?
        fi
        # Every failed probe gets a failure finalization, even when the WiFi
        # retry succeeds. The finalizer also syncs the probe's earlier write.
        finalize_outer_result runme_probe_failed "$probe_rc"
        outer_rc=$?
    else
        # First sync after a successful probe's final result write.
        sync
        sync_rc=$?
        if [ "$sync_rc" -ne 0 ]; then
            echo "--- oepnv probe final sync failed (rc=$sync_rc)"
            finalize_outer_result runme_sync_failed "$sync_rc"
            outer_rc=$?
        fi
    fi
    cleanup_probe_lock
    lock_rc=$?
    if [ "$lock_rc" -ne 0 ]; then
        # A later lock cleanup failure intentionally takes precedence over
        # outer_rc; its status becomes both the last result line and exit code.
        finalize_outer_result runme_lock_cleanup_failed "$lock_rc"
        exit $?
    fi
    [ "$outer_rc" -eq 0 ] || exit "$outer_rc"
    echo "--- oepnv probe done"
    exit $?
fi

# Normal start: this instance has owned the lock since before stop.sh. Keep it
# through initialization and verification of loop.sh's own PID and cmdline.
abort_start() {
    reason=$1
    # The child state is uncertain: never release the lock automatically.
    echo "--- runme aborted: $reason; lock retained"
    sh "$DIR/stop.sh"
    cleanup_stop_rc=$?
    echo "startup_cleanup_stop_exit=$cleanup_stop_rc"
    [ "$cleanup_stop_rc" -eq 0 ] || exit "$cleanup_stop_rc"
    exit 1
}
# Invalidate the previous generation ourselves: stop.sh's status alone must
# never let a stale matching pid file prove this launch.
rm -f "$DIR/pid"
pid_rm_rc=$?
if [ "$pid_rm_rc" -ne 0 ] || [ -e "$DIR/pid" ]; then
    abort_start "old loop pid file $DIR/pid could not be removed (rc=$pid_rm_rc)"
fi
nohup sh "$DIR/loop.sh" > "$DIR/dashboard.log" 2>&1 &
launcher_pid=$!
echo "started launcher_pid=$launcher_pid"
sleep 8

echo "--- dashboard log"
cat "$DIR/dashboard.log" 2>&1
# loop.sh writes its own PID here; do not rely on nohup/$! wrapper semantics.
loop_pid=$(cat "$DIR/pid" 2>/dev/null)
case "$loop_pid" in
    ''|*[!0-9]*)
        abort_start "loop.sh pid file $DIR/pid missing or invalid after startup"
        ;;
esac
echo "loop_pid=$loop_pid"
echo "--- loop cmdline"
loop_cmdline="$PROC_ROOT/$loop_pid/cmdline"
# stop.sh uses this same procfs source; unlike ps output it needs no column or
# command-line formatting assumptions on the Kindle's busybox.
grep -q 'dashboard/loop[.]sh' "$loop_cmdline" 2>/dev/null
cmdline_rc=$?
if [ "$cmdline_rc" -ne 0 ]; then
    abort_start "loop.sh pid $loop_pid not confirmed in $loop_cmdline after startup (rc=$cmdline_rc)"
fi
echo "loop_cmdline_match=1"
cleanup_probe_lock
lock_rc=$?
if [ "$lock_rc" -ne 0 ]; then
    echo "--- runme aborted: lock cleanup failed after dashboard start"
    exit "$lock_rc"
fi
# Final durability flush before declaring the start done. The lock has
# already been released by the checked cleanup above and the verified
# loop.sh keeps running, so a sync failure aborts only the confirmation.
sync
sync_rc=$?
if [ "$sync_rc" -ne 0 ]; then
    echo "--- runme aborted: final sync failed (rc=$sync_rc); lock already released, loop.sh pid $loop_pid left running"
    exit "$sync_rc"
fi
echo "--- done"
