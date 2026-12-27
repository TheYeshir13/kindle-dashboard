#!/bin/sh
# Stops the dashboard and hands the screen back to the Kindle home screen.
DIR=${DASH_DIR:-/mnt/us/extensions/dashboard}
PROC_ROOT=${PROC_ROOT:-/proc}
RTC_ROOT=${RTC_ROOT:-${RTC:-/sys/class/rtc}}
stop_rc=0

stop_error() {
    echo "stop.sh: $*" >&2
    stop_rc=1
}

proc_root_available() {
    [ -d "$PROC_ROOT" ] && [ -r "$PROC_ROOT" ] && [ -x "$PROC_ROOT" ]
}

rtc_root_available() {
    [ -d "$RTC_ROOT" ] && [ -r "$RTC_ROOT" ] && [ -x "$RTC_ROOT" ]
}

# Return 0 for a matching loop, 1 for none, 2 for an inconclusive scan.
# The bracket pattern does not match the grep process's own cmdline.
scan_loops() {
    proc_root_available || return 2
    for p in "$PROC_ROOT"/[0-9]*; do
        [ -e "$p" ] || continue
        grep -q 'dashboard/loop[.]sh' "$p/cmdline" 2>/dev/null
        rc=$?
        case "$rc" in
            0) return 0 ;;
            1) ;;
            *) return 2 ;;
        esac
    done
    return 1
}

wait_for_no_loops() {
    attempt=0
    while [ "$attempt" -lt 5 ]; do
        scan_loops
        scan_rc=$?
        [ "$scan_rc" -eq 1 ] && return 0
        if [ "$scan_rc" -eq 2 ] && ! proc_root_available; then
            echo "stop.sh: PROC_ROOT unavailable: $PROC_ROOT" >&2
            return 1
        fi
        if [ "$scan_rc" -eq 0 ]; then
            echo "stop.sh: loop process still present" >&2
        else
            echo "stop.sh: loop scan inconclusive (rc=$scan_rc)" >&2
        fi
        attempt=$((attempt + 1))
        [ "$attempt" -lt 5 ] && sleep 1
    done
    return 1
}

rm -f "$DIR/tap" "$DIR/tap.read" 2>/dev/null || stop_error "could not remove touch state"
for f in "$DIR/tap" "$DIR/tap.read"; do
    [ ! -e "$f" ] || stop_error "touch state remains: $f"
done

# Kill every running copy of loop.sh (and its touch watcher), not just the one in the pid
# file: an older copy left running would keep drawing over the screen in its own format.
# An unavailable process root is an error, never proof that no loop exists.
if proc_root_available; then
    for p in "$PROC_ROOT"/[0-9]*; do
        [ -e "$p" ] || continue
        grep -q 'dashboard/loop[.]sh' "$p/cmdline" 2>/dev/null
        rc=$?
        if [ "$rc" -eq 0 ]; then
            pid=${p##*/}
            kill "$pid" 2>/dev/null
            kill_rc=$?
            # ESRCH/already exited is accepted only if the post-kill scan confirms
            # disappearance. Other failures remain visible and fail if it persists.
            [ "$kill_rc" -eq 0 ] || echo "stop.sh: kill $pid returned $kill_rc; verifying exit" >&2
        elif [ "$rc" -gt 1 ]; then
            echo "stop.sh: cannot inspect $p/cmdline (rc=$rc)" >&2
        fi
    done
else
    stop_error "PROC_ROOT unavailable: $PROC_ROOT"
fi
rm -f "$DIR/pid" "$DIR/touch.pid" 2>/dev/null || stop_error "could not remove PID files"
for f in "$DIR/pid" "$DIR/touch.pid"; do
    [ ! -e "$f" ] || stop_error "PID file remains: $f"
done

# Do not resume the UI while an old dashboard writer may still be alive.
# Cleanup below still runs on failure so cvm/WiFi are not left paused/enabled.
if ! wait_for_no_loops; then
    stop_error "loop processes did not stop or could not be verified"
fi
killall -CONT cvm 2>/dev/null || stop_error "could not resume cvm"
# The dashboard turns Wi-Fi off between refreshes and sets wake alarms: undo both.
lipc-set-prop com.lab126.cmd wirelessEnable 0 2>/dev/null || stop_error "could not disable WiFi"
# An existing empty RTC root is valid; an unavailable root is not a successful
# wakealarm cleanup and must fail closed just like an unavailable PROC_ROOT.
if rtc_root_available; then
    for a in "$RTC_ROOT"/rtc*/wakealarm; do
        [ -e "$a" ] || continue
        echo 0 > "$a" 2>/dev/null || stop_error "could not clear $a"
    done
else
    stop_error "RTC_ROOT unavailable: $RTC_ROOT"
fi
lipc-set-prop com.lab126.powerd preventScreenSaver 0 2>/dev/null || stop_error "could not restore powerd"
lipc-set-prop com.lab126.appmgrd start app://com.lab126.booklet.home 2>/dev/null || stop_error "could not open Kindle home"
exit "$stop_rc"
