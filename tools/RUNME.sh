#!/bin/sh
# Starts the dashboard on the Kindle via ";log runme" (LanguageBreak).
# This file lives on the device as /mnt/us/RUNME.sh and is versioned here so
# the start path stays reviewable.
#
# Normal start only: stop any running dashboard instance, then start loop.sh
# and verify the PID and cmdline that loop.sh itself reports. Every start
# claims DASHBOARD-START.lock atomically with mkdir and holds it until the
# loop.sh start check has passed. Any failure keeps the lock so the next
# start fails closed instead of piling onto an uncertain state; after a
# crashed run, remove the lock manually only once no RUNME/loop.sh is active.
# One exception: a failed final sync happens after the checked lock release,
# so the lock stays released and the verified loop.sh keeps running; only
# the start confirmation aborts (nonzero exit, no done line).
#
# IMPORTANT when copying to the device: LF line endings only, no CRLF and
# no BOM (shell scripts on the Kindle need LF).
ROOT=${RUNME_ROOT:-/mnt/us}
DIR=${DASH_DIR:-$ROOT/extensions/dashboard}
PROC_ROOT=${PROC_ROOT:-/proc}
RTC_ROOT=${RTC_ROOT:-${RTC:-/sys/class/rtc}}
DASH_DIR=$DIR
export DASH_DIR PROC_ROOT RTC_ROOT
# Append: a lock-conflict process must not truncate the lock owner's diagnostics.
exec >> "$DIR/launcher.log" 2>&1

echo "--- launcher"
date
LOCK="$ROOT/DASHBOARD-START.lock"

# An active or stale lock always wins over a new start. The atomic mkdir
# below is authoritative; this check only improves the message.
if [ -e "$LOCK" ]; then
    echo "--- runme aborted: dashboard start lock exists: $LOCK"
    exit 1
fi
if ! mkdir "$LOCK"; then
    echo "--- runme aborted: could not claim dashboard start lock"
    exit 1
fi

cleanup_lock() {
    rmdir "$LOCK"
    rc=$?
    [ ! -e "$LOCK" ] || rc=1
    echo "lock_cleanup_exit=$rc"
    return "$rc"
}

sh "$DIR/stop.sh"
stop_rc=$?
if [ "$stop_rc" -ne 0 ]; then
    echo "--- runme aborted: stop.sh failed (rc=$stop_rc); lock retained"
    exit "$stop_rc"
fi

# This instance has owned the lock since before stop.sh. Keep it through
# initialization and verification of loop.sh's own PID and cmdline.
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
cleanup_lock
lock_rc=$?
if [ "$lock_rc" -ne 0 ]; then
    echo "--- runme aborted: lock cleanup failed after dashboard start"
    exit "$lock_rc"
fi
# Final durability flush before declaring the start done. The lock has
# already been released by the checked cleanup above and the verified
# loop.sh keeps running, so a sync failure aborts only the confirmation:
# the diagnostic documents that lock/process state instead of retaining
# the lock or stopping the dashboard.
sync
sync_rc=$?
if [ "$sync_rc" -ne 0 ]; then
    echo "--- runme aborted: final sync failed (rc=$sync_rc); lock already released, loop.sh pid $loop_pid left running"
    exit "$sync_rc"
fi
echo "--- done"
