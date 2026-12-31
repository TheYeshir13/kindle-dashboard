#!/bin/sh
# Host-only tests for the RUNME.sh normal start and optional OEPNV probe.
# All network and power commands are explicit stubs; no device or external service is used.
TMP=
cleanup_test() {
    cleanup_rc=$?
    trap - 0
    if [ -n "$TMP" ]; then
        if [ "$cleanup_rc" -eq 0 ]; then
            rm -rf "$TMP" || cleanup_rc=$?
        else
            printf 'Test aborted; leaving %s for manual cleanup\n' "$TMP" >&2
        fi
    fi
    exit "$cleanup_rc"
}
trap cleanup_test 0
trap 'exit 1' 1 2 3 15

cd "$(dirname "$0")/.." || exit 1
TMP=$(mktemp -d) || exit 1
mkdir -p "$TMP/bin" "$TMP/extensions/dashboard" "$TMP/proc" "$TMP/rtc" || exit 1
cat > "$TMP/extensions/dashboard/config.local.sh" <<'EOF'
OEPNV_STOP_ID="de-DELFI_de:example:123"
OEPNV_USER_AGENT="kindle-dashboard-test/0.1 (+https://example.invalid/kindle-dashboard)"
EOF

cat > "$TMP/bin/curl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$TEST_TMP/curl.log"
if [ "${1:-}" = "--version" ]; then echo 'curl 7.61.0 (test)'; exit 0; fi
case "$*" in
    *http://*) echo 'http_code=301 redirect=https://example.invalid'; exit 0 ;;
    *https://*)
        if [ "${STUB_HTTPS_RC:-0}" -ne 0 ]; then
            echo 'curl: (60) test TLS failure'
            exit "$STUB_HTTPS_RC"
        fi
        echo 'http_code=200 ssl_verify=0'
        exit 0
        ;;
esac
echo 'http_code=000'
exit 1
EOF
cat > "$TMP/bin/lipc-get-prop" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$TEST_TMP/wifi-get.log"
echo "${STUB_WIFI_OLD:-0}"
exit "${STUB_WIFI_GET_RC:-0}"
EOF
cat > "$TMP/bin/lipc-set-prop" <<'EOF'
#!/bin/sh
count=0
[ ! -f "$TEST_TMP/wifi-count" ] || count=$(cat "$TEST_TMP/wifi-count")
count=$((count + 1))
echo "$count" > "$TEST_TMP/wifi-count"
printf '%s\n' "$*" >> "$TEST_TMP/wifi.log"
[ "${STUB_WIFI_SET_FAIL_CALL:-0}" -ne "$count" ] || exit 1
exit 0
EOF
cat > "$TMP/bin/nohup" <<'EOF'
#!/bin/sh
# Record the old process state at the exact launch boundary when requested.
if [ -n "${STUB_OLD_PROC_PID:-}" ]; then
    old_root=${STUB_OLD_PROC_ROOT:-$TEST_TMP/proc}
    if [ -e "$old_root/$STUB_OLD_PROC_PID" ]; then
        touch "$TEST_TMP/old-proc-present-at-nohup"
    else
        touch "$TEST_TMP/old-proc-gone-at-nohup"
    fi
fi
# Optionally model the fork/exec window before loop.sh becomes recognizable.
if [ "${STUB_NOHUP_BARRIER:-0}" = 1 ]; then
    touch "$TEST_TMP/nohup-entered"
    i=0
    while [ ! -f "$TEST_TMP/nohup-release" ] && [ "$i" -lt 200 ]; do
        /bin/sleep 0.05
        i=$((i + 1))
    done
    if [ ! -f "$TEST_TMP/nohup-release" ]; then
        touch "$TEST_TMP/nohup-timeout"
        exit 98
    fi
fi
echo "$$" > "$TEST_TMP/loop.pid"
loop_pid=$(($$ + ${STUB_LOOP_PID_OFFSET:-0}))
echo "$loop_pid" > "$DASH_DIR/pid"
/bin/mkdir -p "$TEST_TMP/proc/$loop_pid"
if [ "${STUB_CMDLINE_STALE:-0}" = 1 ]; then
    printf '%s\0' 'sh' '/old/script' > "$TEST_TMP/proc/$loop_pid/cmdline"
    /bin/mkdir -p "$TEST_TMP/proc/999999"
    printf '%s\0' 'sh' '/mnt/us/extensions/dashboard/loop.sh' > "$TEST_TMP/proc/999999/cmdline"
else
    printf '%s\0' 'sh' '/mnt/us/extensions/dashboard/loop.sh' > "$TEST_TMP/proc/$loop_pid/cmdline"
fi
touch "$TEST_TMP/loop-started"
exit 0
EOF
cat > "$TMP/bin/sleep" <<'EOF'
#!/bin/sh
if [ "${STUB_OLD_PROC_EXIT_ON_SLEEP:-0}" = 1 ]; then
    old_root=${STUB_OLD_PROC_ROOT:-$TEST_TMP/proc}
    /bin/rm -rf "$old_root/${STUB_OLD_PROC_PID:-424242}"
fi
if [ "${STUB_SLEEP_BARRIER:-0}" = 1 ]; then
    touch "$TEST_TMP/sleep-entered"
    i=0
    while [ ! -f "$TEST_TMP/sleep-release" ] && [ "$i" -lt 200 ]; do
        /bin/sleep 0.05
        i=$((i + 1))
    done
    if [ ! -f "$TEST_TMP/sleep-release" ]; then
        touch "$TEST_TMP/sleep-timeout"
        exit 98
    fi
fi
# RUNME's initialization sleep waits until the background stub is recognizable.
if [ "${STUB_SLEEP_WAIT_LOOP:-0}" = 1 ]; then
    i=0
    while [ ! -f "$TEST_TMP/loop-started" ] && [ "$i" -lt 100 ]; do
        /bin/sleep 0.05
        i=$((i + 1))
    done
    [ -f "$TEST_TMP/loop-started" ] || touch "$TEST_TMP/sleep-timeout"
fi
exit 0
EOF
cat > "$TMP/bin/sync" <<'EOF'
#!/bin/sh
count=0
[ ! -f "$TEST_TMP/sync-count" ] || count=$(cat "$TEST_TMP/sync-count")
count=$((count + 1))
echo "$count" > "$TEST_TMP/sync-count"
# Optionally make the result file unwritable only after all earlier log writes.
if [ "${STUB_SYNC_BREAK_OUTPUT:-0}" = 1 ]; then
    /bin/rm -f "$TEST_TMP/PROBE-OEPNV.txt"
    /bin/mkdir "$TEST_TMP/PROBE-OEPNV.txt"
fi
if [ "${STUB_SYNC_RC:-0}" -ne 0 ]; then exit "$STUB_SYNC_RC"; fi
if [ "${STUB_SYNC_FAIL_CALL:-0}" -eq "$count" ]; then exit 1; fi
exit 0
EOF
cat > "$TMP/bin/mkdir" <<'EOF'
#!/bin/sh
# Simulate a competing RUNME winning the atomic lock claim.
if [ "${STUB_MKDIR_CLAIM_RACE:-0}" = 1 ] && [ "${1:-}" = "$TEST_TMP/OEPNV-PROBE.lock" ]; then
    /bin/mkdir "$1"
    exit 1
fi
/bin/mkdir "$@"
EOF
cat > "$TMP/bin/rmdir" <<'EOF'
#!/bin/sh
if [ "${STUB_RMDIR_RC:-0}" -ne 0 ]; then exit "$STUB_RMDIR_RC"; fi
/bin/rmdir "$@"
EOF
cat > "$TMP/bin/rm" <<'EOF'
#!/bin/sh
last=
for arg in "$@"; do last=$arg; done
if [ "$last" = "$TEST_TMP/OEPNV-PROBE" ] && [ "${STUB_RM_RC:-0}" -ne 0 ]; then
    exit "$STUB_RM_RC"
fi
if [ "$last" = "$TEST_TMP/PROBE-OEPNV.txt" ] && [ "${STUB_RM_RESULT_RC:-0}" -ne 0 ]; then
    exit "$STUB_RM_RESULT_RC"
fi
if [ "$last" = "$DASH_DIR/pid" ] && [ "${STUB_RM_PID_RC:-0}" -ne 0 ]; then
    exit "$STUB_RM_PID_RC"
fi
/bin/rm "$@"
EOF
cat > "$TMP/bin/killall" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$TEST_TMP/killall.log"
exit 0
EOF
chmod +x "$TMP/bin/"*

cat > "$TMP/extensions/dashboard/stop.sh" <<'EOF'
#!/bin/sh
if [ "${STUB_STOP_KEEP_PID:-0}" != 1 ]; then /bin/rm -f "$DASH_DIR/pid"; fi
"$LIPC_SET" com.lab126.cmd wirelessEnable 0
if [ "${STUB_MARKER_DURING_STOP:-0}" = 1 ]; then : > "$TEST_TMP/OEPNV-PROBE"; fi
touch "$TEST_TMP/stop-called"
printf '%s\n' "$$" >> "$TEST_TMP/stop-calls.log"
stop_calls=$(wc -l < "$TEST_TMP/stop-calls.log")
if [ "$stop_calls" -ge 2 ]; then touch "$TEST_TMP/stop-second-called"; fi
if [ "${STUB_STOP_BARRIER:-0}" = 1 ]; then
    i=0
    while [ ! -f "$TEST_TMP/stop-release" ] && [ "$i" -lt 200 ]; do
        /bin/sleep 0.05
        i=$((i + 1))
    done
    if [ ! -f "$TEST_TMP/stop-release" ]; then
        touch "$TEST_TMP/stop-barrier-timeout"
        exit 98
    fi
fi
exit "${STUB_STOP_RC:-0}"
EOF
cat > "$TMP/extensions/dashboard/probe-oepnv.sh" <<'EOF'
#!/bin/sh
printf '%s|%s\n' "${OEPNV_OLD_WIFI:-unset}" "${OEPNV_WIFI_STATUS_RC:-unset}" > "$TEST_TMP/probe-env"
touch "$TEST_TMP/probe-ran"
if [ "${STUB_PROBE_WRITE_OK:-0}" = 1 ]; then
    printf 'result=https_ok\n' > "$TEST_TMP/PROBE-OEPNV.txt"
fi
if [ "${STUB_PROBE_APPEND_FAILURE:-0}" = 1 ]; then
    printf 'result=https_ok\n' > "$TEST_TMP/PROBE-OEPNV.txt"
    /bin/rm -f "$TEST_TMP/PROBE-OEPNV.txt"
    /bin/mkdir "$TEST_TMP/PROBE-OEPNV.txt"
fi
if [ "${STUB_PROBE_RC:-0}" -eq 0 ]; then
    "$LIPC_SET" com.lab126.cmd wirelessEnable "${OEPNV_OLD_WIFI:-0}"
fi
exit "${STUB_PROBE_RC:-0}"
EOF
chmod +x "$TMP/extensions/dashboard/"*.sh
mkdir -p "$TMP/real-dashboard" || exit 1
cp "$TMP/extensions/dashboard/stop.sh" "$TMP/real-dashboard/stop.sh" || exit 1
cp extensions/dashboard/probe-oepnv.sh "$TMP/real-dashboard/probe-oepnv.sh" || exit 1
cp "$TMP/extensions/dashboard/config.local.sh" "$TMP/real-dashboard/config.local.sh" || exit 1
chmod +x "$TMP/real-dashboard/"*.sh

# Pin every external command to the stubs, regardless of inherited CURL/lipc vars.
CURL="$TMP/bin/curl"
LIPC_GET="$TMP/bin/lipc-get-prop"
LIPC_SET="$TMP/bin/lipc-set-prop"
export CURL LIPC_GET LIPC_SET

expect() {
    grep -qF -- "$2" "$1" || { echo "missing in $1: $2"; exit 1; }
}
reset_logs() {
    : > "$TMP/curl.log"
    : > "$TMP/wifi.log"
    : > "$TMP/wifi-get.log"
    rm -f "$TMP/wifi-count" "$TMP/sync-count"
}
run_probe() {
    TEST_TMP="$TMP" OEPNV_ROOT="$TMP" DASH_DIR="$TMP/extensions/dashboard" \
        PATH="$TMP/bin:$PATH" env "$@" sh extensions/dashboard/probe-oepnv.sh
}
run_runme_shared_with_dir() {
    runme_dash=$1
    shift
    TEST_TMP="$TMP" RUNME_ROOT="$TMP" DASH_DIR="$runme_dash" \
        PROC_ROOT="$TMP/proc" RTC_ROOT="$TMP/rtc" STUB_SLEEP_WAIT_LOOP=1 \
        PATH="$TMP/bin:$PATH" env "$@" sh tools/RUNME.sh
}
run_runme_with_dir() {
    runme_dash=$1
    : > "$runme_dash/launcher.log"
    run_runme_shared_with_dir "$@"
}
run_runme_shared() {
    run_runme_shared_with_dir "$TMP/extensions/dashboard" "$@"
}
run_runme() {
    run_runme_with_dir "$TMP/extensions/dashboard" "$@"
}

# HTTPS success with WiFi initially ON: exact old state is restored.
reset_logs
run_probe STUB_WIFI_OLD=1 || exit 1
expect "$TMP/PROBE-OEPNV.txt" 'http_code=301'
expect "$TMP/PROBE-OEPNV.txt" 'http_code=200 ssl_verify=0'
expect "$TMP/PROBE-OEPNV.txt" 'wifi_old=1'
expect "$TMP/PROBE-OEPNV.txt" 'wifi_restore_exit=0'
expect "$TMP/PROBE-OEPNV.txt" 'result=https_ok'
expect "$TMP/curl.log" 'de-DELFI_de:example:123'
expect "$TMP/curl.log" 'kindle-dashboard-test/0.1'
expect "$TMP/curl.log" 'https://example.invalid/kindle-dashboard'
[ "$(head -1 "$TMP/wifi.log")" = 'com.lab126.cmd wirelessEnable 1' ] || { echo 'WiFi was not enabled'; exit 1; }
[ "$(tail -1 "$TMP/wifi.log")" = 'com.lab126.cmd wirelessEnable 1' ] || { echo 'initial WiFi ON was not restored'; exit 1; }

# Missing stop configuration fails before any WiFi change.
reset_logs
run_probe DASH_DIR="$TMP/no-config-dashboard" STUB_WIFI_OLD=1
rc=$?
[ "$rc" -eq 2 ] || { echo "probe without stop ID returned $rc instead of 2"; exit 1; }
expect "$TMP/PROBE-OEPNV.txt" 'result=config_missing'
[ ! -s "$TMP/wifi.log" ] || { echo 'probe changed WiFi without stop configuration'; exit 1; }
rm -f "$TMP/PROBE-OEPNV.txt"

# HTTPS failure: error code is propagated and WiFi OFF is restored.
reset_logs
run_probe STUB_HTTPS_RC=60
rc=$?
[ "$rc" -eq 60 ] || { echo "HTTPS failure returned $rc instead of 60"; exit 1; }
expect "$TMP/PROBE-OEPNV.txt" 'curl: (60) test TLS failure'
expect "$TMP/PROBE-OEPNV.txt" 'exit=60'
expect "$TMP/PROBE-OEPNV.txt" 'wifi_restore_exit=0'
expect "$TMP/PROBE-OEPNV.txt" 'result=https_failed'
[ "$(tail -1 "$TMP/wifi.log")" = 'com.lab126.cmd wirelessEnable 0' ] || { echo 'WiFi OFF was not restored'; exit 1; }

# Restore failure is visible and never reported as success.
reset_logs
run_probe STUB_WIFI_SET_FAIL_CALL=2
rc=$?
[ "$rc" -ne 0 ] || { echo 'restore failure returned success'; exit 1; }
expect "$TMP/PROBE-OEPNV.txt" 'wifi_restore_exit=1'
expect "$TMP/PROBE-OEPNV.txt" 'result=wifi_restore_failed'

# A sync failure is visible in the result and never reported as success.
reset_logs
run_probe STUB_SYNC_RC=1
rc=$?
[ "$rc" -eq 1 ] || { echo "sync failure returned $rc instead of 1"; exit 1; }
expect "$TMP/PROBE-OEPNV.txt" 'result=sync_failed'
[ "$(tail -1 "$TMP/wifi.log")" = 'com.lab126.cmd wirelessEnable 0' ] || { echo 'WiFi OFF was not restored after sync failure'; exit 1; }

# Unknown WiFi state aborts before any enable call.
reset_logs
run_probe STUB_WIFI_GET_RC=1
rc=$?
[ "$rc" -ne 0 ] || { echo 'unknown WiFi state returned success'; exit 1; }
expect "$TMP/PROBE-OEPNV.txt" 'result=wifi_state_unknown'
[ ! -s "$TMP/wifi.log" ] || { echo 'WiFi was changed despite unknown old state'; exit 1; }

# Unwritable output aborts before any WiFi change.
reset_logs
run_probe OEPNV_ROOT="$TMP/does-not-exist" 2> "$TMP/output-error.log"
rc=$?
[ "$rc" -ne 0 ] || { echo 'unwritable output returned success'; exit 1; }
expect "$TMP/output-error.log" 'probe output not writable'
[ ! -s "$TMP/wifi.log" ] || { echo 'WiFi was changed despite output failure'; exit 1; }

# Unknown WiFi state aborts RUNME before stop.sh or any WiFi change.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env"
: > "$TMP/OEPNV-PROBE"
: > "$TMP/wifi.log"
run_runme STUB_WIFI_GET_RC=1
rc=$?
[ "$rc" -ne 0 ] || { echo 'RUNME accepted unknown WiFi state'; exit 1; }
[ ! -e "$TMP/stop-called" ] || { echo 'stop.sh ran despite unknown WiFi state'; exit 1; }
[ ! -s "$TMP/wifi.log" ] || { echo 'RUNME changed WiFi despite unknown state'; exit 1; }
[ -e "$TMP/OEPNV-PROBE" ] || { echo 'marker was removed despite unknown state'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'WiFi state unknown'

# RUNME captures WiFi before stop.sh and runs exactly one probe with marker.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env"
: > "$TMP/OEPNV-PROBE"
: > "$TMP/wifi-get.log"
: > "$TMP/wifi.log"
run_runme STUB_WIFI_OLD=1 || exit 1
expect "$TMP/probe-env" '1|0'
[ -f "$TMP/probe-ran" ] || { echo 'marker did not run probe'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE" ] || { echo 'marker was not removed'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'marker unexpectedly started dashboard'; exit 1; }
[ -f "$TMP/stop-called" ] || { echo 'RUNME did not stop dashboard first'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE.lock" ] || { echo 'successful probe left its lock behind'; exit 1; }
[ "$(tail -1 "$TMP/wifi.log")" = 'com.lab126.cmd wirelessEnable 1' ] || { echo 'probe did not restore initial WiFi ON'; exit 1; }

# The post-result RUNME sync is checked before any success message.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env"
: > "$TMP/OEPNV-PROBE"
: > "$TMP/wifi.log"
run_runme STUB_SYNC_FAIL_CALL=1 STUB_PROBE_WRITE_OK=1 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -eq 1 ] || { echo "RUNME final sync failure returned $rc instead of 1"; exit 1; }
[ -f "$TMP/probe-ran" ] || { echo 'probe did not run in final sync test'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE" ] || { echo 'executed marker remained after final sync failure'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE.lock" ] || { echo 'lock remained after clean final-sync abort'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'dashboard started after final sync failure'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'final sync failed (rc=1)'
expect "$TMP/PROBE-OEPNV.txt" 'result=https_ok'
expect "$TMP/PROBE-OEPNV.txt" 'result=runme_sync_failed'
[ "$(tail -1 "$TMP/PROBE-OEPNV.txt")" = 'result=runme_sync_failed' ] || { echo 'outer sync failure is not final in stub test'; exit 1; }
expect "$TMP/sync-count" '2'
if grep -qF 'oepnv probe done' "$TMP/extensions/dashboard/launcher.log"; then echo 'false probe done message after sync failure'; exit 1; fi

# If the sync after the outer write also fails, the result is invalidated.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
/bin/rm -rf "$TMP/PROBE-OEPNV.txt"
: > "$TMP/OEPNV-PROBE"
run_runme STUB_SYNC_RC=1 STUB_PROBE_WRITE_OK=1 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -eq 1 ] || { echo "outer final-sync failure returned $rc instead of 1"; exit 1; }
[ ! -e "$TMP/PROBE-OEPNV.txt" ] || { echo 'outer final-sync failure left a result file'; exit 1; }
expect "$TMP/sync-count" '3'
expect "$TMP/extensions/dashboard/launcher.log" 'outer result sync failed (rc=1)'
expect "$TMP/extensions/dashboard/launcher.log" 'probe result invalidate_exit=0'
expect "$TMP/extensions/dashboard/launcher.log" 'probe result invalidate_sync_exit=1'

# An outer append failure is checked and invalidated instead of leaving https_ok.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
/bin/rm -rf "$TMP/PROBE-OEPNV.txt"
: > "$TMP/OEPNV-PROBE"
run_runme STUB_SYNC_FAIL_CALL=1 STUB_PROBE_APPEND_FAILURE=1 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -eq 1 ] || { echo "outer append failure returned $rc instead of 1"; exit 1; }
[ ! -e "$TMP/PROBE-OEPNV.txt" ] || { echo 'outer append failure left a result path'; exit 1; }
expect "$TMP/sync-count" '2'
expect "$TMP/extensions/dashboard/launcher.log" 'outer result append failed'
expect "$TMP/extensions/dashboard/launcher.log" 'probe result invalidate_exit=0'

# Marker removal failure aborts before the probe and preserves the marker.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/probe-env"
: > "$TMP/OEPNV-PROBE"
: > "$TMP/wifi.log"
run_runme STUB_RM_RC=1 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -ne 0 ] || { echo 'marker removal failure returned success'; exit 1; }
[ -e "$TMP/OEPNV-PROBE" ] || { echo 'failed removal unexpectedly removed marker'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'probe ran despite marker removal failure'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'dashboard started despite marker removal failure'; exit 1; }
[ "$(tail -1 "$TMP/wifi.log")" = 'com.lab126.cmd wirelessEnable 1' ] || { echo 'WiFi was not restored after marker removal failure'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'marker could not be removed'

# Probe failure is finalized even after successful WiFi restore and https_ok.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/probe-env" "$TMP/OEPNV-PROBE" "$TMP/PROBE-OEPNV.txt"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/OEPNV-PROBE"
: > "$TMP/wifi.log"
run_runme STUB_PROBE_RC=7 STUB_PROBE_WRITE_OK=1 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -eq 7 ] || { echo "probe failure returned $rc instead of 7"; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE" ] || { echo 'marker remained after executed probe'; exit 1; }
[ -f "$TMP/probe-ran" ] || { echo 'probe did not run in failure test'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'dashboard started after probe failure'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE.lock" ] || { echo 'probe failure left lock after clean cleanup'; exit 1; }
[ "$(tail -1 "$TMP/wifi.log")" = 'com.lab126.cmd wirelessEnable 1' ] || { echo 'RUNME did not retry WiFi restore after probe failure'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'oepnv probe failed (rc=7)'
expect "$TMP/PROBE-OEPNV.txt" 'result=https_ok'
[ "$(tail -1 "$TMP/PROBE-OEPNV.txt")" = 'result=runme_probe_failed' ] || { echo 'probe failure did not replace https_ok as final status'; exit 1; }
expect "$TMP/sync-count" '1'
if grep -qF 'oepnv probe done' "$TMP/extensions/dashboard/launcher.log"; then echo 'false probe done message'; exit 1; fi

# A later lock cleanup failure intentionally overrides an earlier probe failure.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/probe-env" "$TMP/OEPNV-PROBE" "$TMP/PROBE-OEPNV.txt"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/OEPNV-PROBE"
run_runme STUB_PROBE_RC=7 STUB_PROBE_WRITE_OK=1 STUB_RMDIR_RC=1 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -eq 1 ] || { echo "combined probe/lock failure returned $rc instead of lock status 1"; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'combined probe/lock failure did not retain lock'; exit 1; }
[ "$(tail -1 "$TMP/PROBE-OEPNV.txt")" = 'result=runme_lock_cleanup_failed' ] || { echo 'lock failure did not take documented priority'; exit 1; }
expect "$TMP/sync-count" '2'
expect "$TMP/extensions/dashboard/launcher.log" 'oepnv probe failed (rc=7)'
expect "$TMP/extensions/dashboard/launcher.log" 'probe_lock_cleanup_exit=1'
/bin/rmdir "$TMP/OEPNV-PROBE.lock"

# Probe status is preserved when finalizing that failure also hits sync errors.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/probe-env" "$TMP/OEPNV-PROBE" "$TMP/PROBE-OEPNV.txt"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/OEPNV-PROBE"
run_runme STUB_PROBE_RC=7 STUB_PROBE_WRITE_OK=1 STUB_SYNC_RC=1 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -eq 7 ] || { echo "combined probe/sync failure returned $rc instead of 7"; exit 1; }
[ ! -e "$TMP/PROBE-OEPNV.txt" ] || { echo 'combined probe/sync failure left result file'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE.lock" ] || { echo 'combined probe/sync failure left lock after clean cleanup'; exit 1; }
expect "$TMP/sync-count" '2'
expect "$TMP/extensions/dashboard/launcher.log" 'outer result sync failed (rc=1)'

# A normal-start stop.sh failure also aborts before any new loop.sh is spawned.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/loop.pid" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
rm -f "$TMP/stop-calls.log" "$TMP/stop-second-called"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
run_runme STUB_STOP_RC=9
rc=$?
[ "$rc" -eq 9 ] || { echo "normal stop failure returned $rc instead of 9"; exit 1; }
[ -f "$TMP/stop-called" ] || { echo 'normal stop-failure test did not call stop.sh'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'normal stop failure spawned loop.sh'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'normal stop failure ran probe'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'normal stop failure did not retain lock'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'runme aborted: stop.sh failed (rc=9)'
if grep -qF -- '--- done' "$TMP/extensions/dashboard/launcher.log"; then echo 'false normal done message after stop failure'; exit 1; fi
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"

# RUNME without marker: normal start is preserved and no WiFi status query occurs.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env"
: > "$TMP/wifi-get.log"
run_runme || exit 1
i=0
while [ ! -f "$TMP/loop-started" ] && [ "$i" -lt 20 ]; do /bin/sleep 0.1; i=$((i + 1)); done
[ -f "$TMP/loop-started" ] || { echo 'normal dashboard start was not preserved'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'probe ran without marker'; exit 1; }
[ -f "$TMP/stop-called" ] || { echo 'normal start did not call stop.sh'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE.lock" ] || { echo 'normal start left its lock behind'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'loop_cmdline_match=1'
[ ! -s "$TMP/wifi-get.log" ] || { echo 'normal start unexpectedly queried WiFi state'; exit 1; }

# A normal-start sync failure is nonzero and never prints the success line.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/loop.pid" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE" "$TMP/extensions/dashboard/pid"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock" "$TMP/proc"
/bin/mkdir "$TMP/proc"
run_runme STUB_SYNC_RC=1
rc=$?
[ "$rc" -eq 1 ] || { echo "normal sync failure returned $rc instead of 1"; exit 1; }
[ -f "$TMP/loop-started" ] || { echo 'normal sync test did not start the loop'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE.lock" ] || { echo 'normal sync failure changed the cleaned-up lock state'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'loop_cmdline_match=1'
expect "$TMP/extensions/dashboard/launcher.log" 'final sync failed (rc=1)'
expect "$TMP/sync-count" '1'
if grep -qF -- '--- done' "$TMP/extensions/dashboard/launcher.log"; then echo 'false normal done message after sync failure'; exit 1; fi

# The loop's own pid file is authoritative even if the nohup wrapper PID differs.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/loop.pid" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE" "$TMP/extensions/dashboard/pid"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock" "$TMP/proc"
/bin/mkdir "$TMP/proc"
run_runme STUB_LOOP_PID_OFFSET=1000 || exit 1
wrapper_pid=$(cat "$TMP/loop.pid")
expected_loop_pid=$((wrapper_pid + 1000))
expect "$TMP/extensions/dashboard/launcher.log" "loop_pid=$expected_loop_pid"
expect "$TMP/extensions/dashboard/launcher.log" 'loop_cmdline_match=1'
[ ! -e "$TMP/OEPNV-PROBE.lock" ] || { echo 'wrapper/loop PID mismatch left lock behind'; exit 1; }

# A stale but matching pid file must be invalidated before the new launch.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/loop.pid" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE" "$TMP/extensions/dashboard/pid"
rm -f "$TMP/stop-calls.log" "$TMP/stop-second-called" "$TMP/nohup-entered" "$TMP/nohup-release" "$TMP/nohup-timeout"
rm -f "$TMP/sleep-entered" "$TMP/sleep-release" "$TMP/sleep-timeout"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock" "$TMP/proc"
/bin/mkdir -p "$TMP/proc/424242"
printf '%s\0' 'sh' '/mnt/us/extensions/dashboard/loop.sh' > "$TMP/proc/424242/cmdline"
echo 424242 > "$TMP/extensions/dashboard/pid"
: > "$TMP/extensions/dashboard/launcher.log"
: > "$TMP/wifi-get.log"
: > "$TMP/wifi.log"
run_runme_shared STUB_STOP_KEEP_PID=1 STUB_NOHUP_BARRIER=1 STUB_SLEEP_BARRIER=1 STUB_SLEEP_WAIT_LOOP=0 > "$TMP/stale-normal.out" 2>&1 &
normal_pid=$!
i=0
while [ "$i" -lt 200 ]; do
    [ -f "$TMP/nohup-entered" ] && [ -f "$TMP/sleep-entered" ] && break
    /bin/sleep 0.05
    i=$((i + 1))
done
if [ ! -f "$TMP/nohup-entered" ] || [ ! -f "$TMP/sleep-entered" ]; then
    : > "$TMP/nohup-release"
    : > "$TMP/sleep-release"
    wait "$normal_pid"
    echo 'stale-pid test did not reach both barriers'
    exit 1
fi
pidfile_absent=0
[ ! -e "$TMP/extensions/dashboard/pid" ] && pidfile_absent=1
: > "$TMP/sleep-release"
wait "$normal_pid"
normal_rc=$?
: > "$TMP/nohup-release"
i=0
while [ ! -f "$TMP/loop-started" ] && [ "$i" -lt 100 ]; do /bin/sleep 0.05; i=$((i + 1)); done
[ "$pidfile_absent" -eq 1 ] || { echo 'stale matching pid file was not invalidated'; exit 1; }
[ "$normal_rc" -ne 0 ] || { echo 'stale matching pid file was accepted as fresh proof'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'stale-pid abort did not retain lock'; exit 1; }
[ -f "$TMP/loop-started" ] || { echo 'delayed child did not start after barrier release'; exit 1; }
[ "$(cat "$TMP/extensions/dashboard/pid")" != 424242 ] || { echo 'stale pid file was never replaced'; exit 1; }
[ ! -e "$TMP/nohup-timeout" ] || { echo 'stale-pid nohup barrier timed out'; exit 1; }
[ ! -e "$TMP/sleep-timeout" ] || { echo 'stale-pid sleep barrier timed out'; exit 1; }
stop_calls=$(wc -l < "$TMP/stop-calls.log")
[ "$stop_calls" -eq 2 ] || { echo "stale-pid abort expected two stops, got $stop_calls"; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'pid file'
if grep -qF -- '--- done' "$TMP/extensions/dashboard/launcher.log"; then echo 'false done after stale-pid abort'; exit 1; fi
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"

# Failure of that invalidation itself must abort before nohup.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/loop.pid" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE" "$TMP/extensions/dashboard/pid"
rm -f "$TMP/stop-calls.log" "$TMP/stop-second-called"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock" "$TMP/proc"
/bin/mkdir -p "$TMP/proc/424242"
printf '%s\0' 'sh' '/mnt/us/extensions/dashboard/loop.sh' > "$TMP/proc/424242/cmdline"
echo 424242 > "$TMP/extensions/dashboard/pid"
run_runme STUB_STOP_KEEP_PID=1 STUB_RM_PID_RC=1
rc=$?
[ "$rc" -ne 0 ] || { echo 'pid invalidation failure returned success'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'pid invalidation failure launched loop.sh'; exit 1; }
[ -f "$TMP/extensions/dashboard/pid" ] || { echo 'failed invalidation unexpectedly removed stale pid file'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'pid invalidation failure did not retain lock'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'could not be removed'
stop_calls=$(wc -l < "$TMP/stop-calls.log")
[ "$stop_calls" -eq 2 ] || { echo "invalidation failure expected two stops, got $stop_calls"; exit 1; }
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
rm -f "$TMP/extensions/dashboard/pid"

# A stale loop.sh with a different PID aborts and retains the lock for cleanup.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/loop.pid" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
rm -f "$TMP/stop-calls.log" "$TMP/stop-second-called"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
run_runme STUB_CMDLINE_STALE=1
rc=$?
[ "$rc" -ne 0 ] || { echo 'stale loop.sh process returned success'; exit 1; }
[ -f "$TMP/loop-started" ] || { echo 'startup-failure test did not spawn loop.sh'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'startup failure released the uncertain-child lock'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'probe ran in startup-failure test'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'lock retained'
expect "$TMP/extensions/dashboard/launcher.log" 'not confirmed in '
expect "$TMP/extensions/dashboard/launcher.log" 'startup_cleanup_stop_exit=0'
stop_calls=$(wc -l < "$TMP/stop-calls.log")
[ "$stop_calls" -eq 2 ] || { echo "startup failure expected initial and cleanup stop, got $stop_calls"; exit 1; }
if grep -qF -- '--- done' "$TMP/extensions/dashboard/launcher.log"; then echo 'false normal done message after startup failure'; exit 1; fi
/bin/rmdir "$TMP/OEPNV-PROBE.lock"

# A marker appearing only during stop.sh is deferred, never run without baseline.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
: > "$TMP/wifi-get.log"
run_runme STUB_MARKER_DURING_STOP=1 || exit 1
i=0
while [ ! -f "$TMP/loop-started" ] && [ "$i" -lt 20 ]; do /bin/sleep 0.1; i=$((i + 1)); done
[ -f "$TMP/loop-started" ] || { echo 'deferred marker blocked normal start'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'late marker ran without WiFi baseline'; exit 1; }
[ -e "$TMP/OEPNV-PROBE" ] || { echo 'deferred marker was not preserved'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE.lock" ] || { echo 'late-marker normal start left its lock behind'; exit 1; }
[ ! -s "$TMP/wifi-get.log" ] || { echo 'late marker triggered a WiFi query'; exit 1; }
rm -f "$TMP/OEPNV-PROBE"

# A failure of the final result write itself must not exit successfully.
reset_logs
/bin/rm -rf "$TMP/PROBE-OEPNV.txt"
run_probe STUB_WIFI_OLD=1 STUB_SYNC_BREAK_OUTPUT=1 2> "$TMP/final-write-error.log"
rc=$?
[ "$rc" -ne 0 ] || { echo 'final result write failure returned success'; exit 1; }
[ -d "$TMP/PROBE-OEPNV.txt" ] || { echo 'late write failure was not triggered'; exit 1; }
[ "$(tail -1 "$TMP/wifi.log")" = 'com.lab126.cmd wirelessEnable 1' ] || { echo 'WiFi was not restored after final write failure'; exit 1; }
/bin/rm -rf "$TMP/PROBE-OEPNV.txt"

# Failure to remove an old result aborts before WiFi, stop.sh or the probe.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/OEPNV-PROBE"
printf 'result=https_ok\n' > "$TMP/PROBE-OEPNV.txt"
: > "$TMP/wifi-get.log"
: > "$TMP/wifi.log"
run_runme STUB_RM_RESULT_RC=1 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -eq 1 ] || { echo "old result removal failure returned $rc instead of 1"; exit 1; }
[ -f "$TMP/PROBE-OEPNV.txt" ] || { echo 'result reset failure did not leave a finalized status file'; exit 1; }
[ "$(tail -1 "$TMP/PROBE-OEPNV.txt")" = 'result=runme_result_reset_failed' ] || { echo 'result reset failure left https_ok as final status'; exit 1; }
expect "$TMP/sync-count" '1'
[ ! -e "$TMP/stop-called" ] || { echo 'stop.sh ran despite result removal failure'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'probe ran despite result removal failure'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'dashboard started despite result removal failure'; exit 1; }
[ -e "$TMP/OEPNV-PROBE" ] || { echo 'marker was removed despite result removal failure'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE.lock" ] || { echo 'lock remained after result-removal abort'; exit 1; }
[ ! -s "$TMP/wifi-get.log" ] || { echo 'WiFi was queried despite result removal failure'; exit 1; }
[ ! -s "$TMP/wifi.log" ] || { echo 'WiFi was changed despite result removal failure'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'old result could not be removed'
rm -f "$TMP/PROBE-OEPNV.txt"

# Reset failure followed by lock cleanup failure keeps status and exit paired.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE" "$TMP/PROBE-OEPNV.txt"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/OEPNV-PROBE"
printf 'result=https_ok\n' > "$TMP/PROBE-OEPNV.txt"
run_runme STUB_RM_RESULT_RC=1 STUB_RMDIR_RC=1 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -eq 1 ] || { echo "combined reset/lock failure returned $rc instead of 1"; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'combined reset/lock failure did not retain lock'; exit 1; }
[ "$(tail -1 "$TMP/PROBE-OEPNV.txt")" = 'result=runme_lock_cleanup_failed' ] || { echo 'abort lock failure did not take documented priority'; exit 1; }
expect "$TMP/sync-count" '2'
[ ! -e "$TMP/stop-called" ] || { echo 'combined reset/lock failure called stop.sh'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'combined reset/lock failure ran probe'; exit 1; }
/bin/rmdir "$TMP/OEPNV-PROBE.lock"
rm -f "$TMP/OEPNV-PROBE" "$TMP/PROBE-OEPNV.txt"

# Abort-time WiFi restore failure uses the same checked finalizer.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE" "$TMP/PROBE-OEPNV.txt"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/OEPNV-PROBE"
run_runme STUB_STOP_RC=9 STUB_WIFI_SET_FAIL_CALL=2 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -eq 1 ] || { echo "abort WiFi restore failure returned $rc instead of 1"; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'abort WiFi restore failure did not retain lock'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'abort WiFi restore failure ran probe'; exit 1; }
[ "$(tail -1 "$TMP/PROBE-OEPNV.txt")" = 'result=runme_wifi_restore_failed' ] || { echo 'abort WiFi failure has wrong final status'; exit 1; }
expect "$TMP/sync-count" '1'
expect "$TMP/extensions/dashboard/launcher.log" 'lock retained after WiFi restore failure'
/bin/rmdir "$TMP/OEPNV-PROBE.lock"
rm -f "$TMP/OEPNV-PROBE" "$TMP/PROBE-OEPNV.txt"

# A failing stop.sh aborts before marker removal/probe and restores WiFi.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/OEPNV-PROBE"
printf 'result=https_ok\n' > "$TMP/PROBE-OEPNV.txt"
: > "$TMP/wifi.log"
run_runme STUB_STOP_RC=9 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -eq 9 ] || { echo "stop failure returned $rc instead of 9"; exit 1; }
[ -f "$TMP/stop-called" ] || { echo 'stop failure test did not call stop.sh'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'probe ran despite stop.sh failure'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'dashboard started despite stop.sh failure'; exit 1; }
[ -e "$TMP/OEPNV-PROBE" ] || { echo 'marker was removed despite stop.sh failure'; exit 1; }
[ "$(tail -1 "$TMP/PROBE-OEPNV.txt")" = 'result=runme_stop_failed' ] || { echo 'stop failure has wrong final result status'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'stop failure did not retain lock'; exit 1; }
[ "$(tail -1 "$TMP/wifi.log")" = 'com.lab126.cmd wirelessEnable 1' ] || { echo 'WiFi was not restored after stop.sh failure'; exit 1; }
expect "$TMP/sync-count" '1'
expect "$TMP/extensions/dashboard/launcher.log" 'stop.sh failed (rc=9)'
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
rm -f "$TMP/OEPNV-PROBE" "$TMP/PROBE-OEPNV.txt"

# An existing lock blocks startup without deleting a possibly active result.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/OEPNV-PROBE"
printf 'result=https_ok\n' > "$TMP/PROBE-OEPNV.txt"
/bin/mkdir "$TMP/OEPNV-PROBE.lock"
: > "$TMP/wifi-get.log"
: > "$TMP/wifi.log"
run_runme STUB_WIFI_OLD=1
rc=$?
[ "$rc" -ne 0 ] || { echo 'existing lock returned success'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'existing lock was removed by a non-owner'; exit 1; }
[ -e "$TMP/OEPNV-PROBE" ] || { echo 'marker was removed despite existing lock'; exit 1; }
[ -f "$TMP/PROBE-OEPNV.txt" ] || { echo 'lock conflict deleted a possibly active result'; exit 1; }
[ ! -e "$TMP/stop-called" ] || { echo 'stop.sh ran despite existing lock'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'second probe ran despite existing lock'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'dashboard started despite existing lock'; exit 1; }
[ ! -s "$TMP/wifi-get.log" ] || { echo 'WiFi was queried despite existing lock'; exit 1; }
[ ! -s "$TMP/wifi.log" ] || { echo 'WiFi was changed despite existing lock'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'probe lock exists'
/bin/rmdir "$TMP/OEPNV-PROBE.lock"
rm -f "$TMP/OEPNV-PROBE" "$TMP/PROBE-OEPNV.txt"

# A competing atomic mkdir claim lets only one instance proceed.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/OEPNV-PROBE"
: > "$TMP/wifi-get.log"
: > "$TMP/wifi.log"
run_runme STUB_MKDIR_CLAIM_RACE=1 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -ne 0 ] || { echo 'lost atomic lock claim returned success'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'competing lock owner was removed'; exit 1; }
[ -e "$TMP/OEPNV-PROBE" ] || { echo 'marker was removed after lost lock claim'; exit 1; }
[ ! -e "$TMP/stop-called" ] || { echo 'stop.sh ran after lost lock claim'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'second probe ran after lost lock claim'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'dashboard started after lost lock claim'; exit 1; }
[ ! -s "$TMP/wifi-get.log" ] || { echo 'WiFi was queried after lost lock claim'; exit 1; }
[ ! -s "$TMP/wifi.log" ] || { echo 'WiFi was changed after lost lock claim'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'could not claim OEPNV probe lock'
/bin/rmdir "$TMP/OEPNV-PROBE.lock"
rm -f "$TMP/OEPNV-PROBE"

# A normal start without a marker is serialized by the same atomic claim.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/wifi-get.log"
: > "$TMP/wifi.log"
run_runme STUB_MKDIR_CLAIM_RACE=1
rc=$?
[ "$rc" -ne 0 ] || { echo 'normal start returned success after lost lock claim'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'normal start removed the competing lock'; exit 1; }
[ ! -e "$TMP/stop-called" ] || { echo 'normal stop.sh ran after lost lock claim'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'probe ran during normal lock-race test'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'normal loop started after lost lock claim'; exit 1; }
[ ! -s "$TMP/wifi-get.log" ] || { echo 'normal start queried WiFi after lost lock claim'; exit 1; }
[ ! -s "$TMP/wifi.log" ] || { echo 'normal start changed WiFi after lost lock claim'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'could not claim OEPNV probe lock'
/bin/rmdir "$TMP/OEPNV-PROBE.lock"

# Lock cleanup failure is visible and retains the lock for manual inspection.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/OEPNV-PROBE"
: > "$TMP/wifi.log"
run_runme STUB_RMDIR_RC=1 STUB_PROBE_WRITE_OK=1 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -ne 0 ] || { echo 'lock cleanup failure returned success'; exit 1; }
[ -f "$TMP/probe-ran" ] || { echo 'probe did not run in lock cleanup test'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE" ] || { echo 'executed marker remained in lock cleanup test'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'failed lock cleanup did not retain lock'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'dashboard started after lock cleanup failure'; exit 1; }
[ "$(tail -1 "$TMP/wifi.log")" = 'com.lab126.cmd wirelessEnable 1' ] || { echo 'WiFi was not restored in lock cleanup test'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'probe_lock_cleanup_exit=1'
expect "$TMP/PROBE-OEPNV.txt" 'result=runme_lock_cleanup_failed'
[ "$(tail -1 "$TMP/PROBE-OEPNV.txt")" = 'result=runme_lock_cleanup_failed' ] || { echo 'lock cleanup failure is not final result status'; exit 1; }
/bin/rmdir "$TMP/OEPNV-PROBE.lock"

# WiFi restore failure after a success-looking probe write is finalized+synced.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE" "$TMP/PROBE-OEPNV.txt"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/OEPNV-PROBE"
run_runme STUB_PROBE_RC=7 STUB_PROBE_WRITE_OK=1 STUB_WIFI_SET_FAIL_CALL=2 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -eq 1 ] || { echo "WiFi restore failure returned $rc instead of 1"; exit 1; }
[ -f "$TMP/probe-ran" ] || { echo 'probe did not run in WiFi restore-failure test'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'WiFi restore failure did not retain lock'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'WiFi restore failure started dashboard'; exit 1; }
expect "$TMP/PROBE-OEPNV.txt" 'result=https_ok'
[ "$(tail -1 "$TMP/PROBE-OEPNV.txt")" = 'result=runme_wifi_restore_failed' ] || { echo 'WiFi restore failure is not final result status'; exit 1; }
expect "$TMP/sync-count" '1'
expect "$TMP/extensions/dashboard/launcher.log" 'lock retained after WiFi restore failure'
/bin/rmdir "$TMP/OEPNV-PROBE.lock"

# Normal-start lock cleanup failure is visible even though loop.sh was launched.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/wifi-get.log"
run_runme STUB_RMDIR_RC=1
rc=$?
i=0
while [ ! -f "$TMP/loop-started" ] && [ "$i" -lt 20 ]; do /bin/sleep 0.1; i=$((i + 1)); done
[ "$rc" -ne 0 ] || { echo 'normal lock cleanup failure returned success'; exit 1; }
[ -f "$TMP/loop-started" ] || { echo 'normal cleanup test did not launch loop.sh'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'normal cleanup failure did not retain lock'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'probe ran in normal cleanup test'; exit 1; }
[ ! -s "$TMP/wifi-get.log" ] || { echo 'normal cleanup test unexpectedly queried WiFi'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'lock cleanup failed after dashboard start'
/bin/rmdir "$TMP/OEPNV-PROBE.lock"

# Real concurrent host processes: a probe arriving during a normal stop must
# lose the lock before stop.sh, WiFi capture or probe execution.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
rm -f "$TMP/stop-release" "$TMP/stop-barrier-timeout" "$TMP/stop-calls.log"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/extensions/dashboard/launcher.log"
: > "$TMP/wifi-get.log"
: > "$TMP/wifi.log"
run_runme_shared STUB_STOP_BARRIER=1 > "$TMP/concurrent-normal.out" 2>&1 &
normal_pid=$!
i=0
while [ ! -f "$TMP/stop-called" ] && [ "$i" -lt 200 ]; do
    /bin/sleep 0.05
    i=$((i + 1))
done
if [ ! -f "$TMP/stop-called" ]; then
    : > "$TMP/stop-release"
    wait "$normal_pid"
    echo 'normal start did not reach the stop barrier'
    exit 1
fi
: > "$TMP/OEPNV-PROBE"
run_runme_shared STUB_WIFI_OLD=1 > "$TMP/concurrent-probe.out" 2>&1
probe_rc=$?
: > "$TMP/stop-release"
wait "$normal_pid"
normal_rc=$?
i=0
while [ ! -f "$TMP/loop-started" ] && [ "$i" -lt 20 ]; do /bin/sleep 0.1; i=$((i + 1)); done
[ "$probe_rc" -ne 0 ] || { echo 'concurrent probe returned success despite normal lock'; exit 1; }
[ "$normal_rc" -eq 0 ] || { echo "concurrent normal start returned $normal_rc"; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'probe lock exists'
launchers=$(grep -c '^--- launcher$' "$TMP/extensions/dashboard/launcher.log")
[ "$launchers" -eq 2 ] || { echo "expected two preserved launcher blocks, got $launchers"; exit 1; }
[ ! -e "$TMP/stop-barrier-timeout" ] || { echo 'stop barrier timed out'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'concurrent probe executed despite normal lock'; exit 1; }
[ ! -e "$TMP/probe-env" ] || { echo 'concurrent probe captured WiFi despite normal lock'; exit 1; }
[ -f "$TMP/loop-started" ] || { echo 'lock owner did not finish normal startup'; exit 1; }
[ -e "$TMP/OEPNV-PROBE" ] || { echo 'lock conflict removed the probe marker'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE.lock" ] || { echo 'lock owner did not release its lock'; exit 1; }
[ ! -s "$TMP/wifi-get.log" ] || { echo 'concurrent probe queried WiFi despite normal lock'; exit 1; }
stop_calls=$(wc -l < "$TMP/stop-calls.log")
[ "$stop_calls" -eq 1 ] || { echo "expected one stop.sh call, got $stop_calls"; exit 1; }
wifi_calls=$(wc -l < "$TMP/wifi.log")
[ "$wifi_calls" -eq 1 ] || { echo "expected one WiFi call, got $wifi_calls"; exit 1; }
expect "$TMP/wifi.log" 'com.lab126.cmd wirelessEnable 0'
rm -f "$TMP/OEPNV-PROBE"

# A probe arriving after fork/exec but before loop.sh initialization must still
# see the normal start's lock. The parent sleep barrier proves the post-launch
# point, so the old release-before-sleep ordering fails deterministically.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/loop.pid" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
rm -f "$TMP/stop-calls.log" "$TMP/nohup-entered" "$TMP/nohup-release" "$TMP/nohup-timeout"
rm -f "$TMP/sleep-entered" "$TMP/sleep-release" "$TMP/sleep-timeout"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/extensions/dashboard/launcher.log"
: > "$TMP/wifi-get.log"
: > "$TMP/wifi.log"
run_runme_shared STUB_NOHUP_BARRIER=1 STUB_SLEEP_BARRIER=1 > "$TMP/window-normal.out" 2>&1 &
normal_pid=$!
i=0
while [ "$i" -lt 200 ]; do
    [ -f "$TMP/nohup-entered" ] && [ -f "$TMP/sleep-entered" ] && break
    /bin/sleep 0.05
    i=$((i + 1))
done
if [ ! -f "$TMP/nohup-entered" ] || [ ! -f "$TMP/sleep-entered" ]; then
    : > "$TMP/nohup-release"
    : > "$TMP/sleep-release"
    wait "$normal_pid"
    echo 'normal start did not reach both post-spawn barriers'
    exit 1
fi
window_loop_absent=0
[ -f "$TMP/loop-started" ] || window_loop_absent=1
window_lock_held=0
[ -d "$TMP/OEPNV-PROBE.lock" ] && window_lock_held=1
: > "$TMP/OEPNV-PROBE"
run_runme_shared STUB_WIFI_OLD=1 > "$TMP/window-probe.out" 2>&1
probe_rc=$?
: > "$TMP/nohup-release"
i=0
while [ ! -f "$TMP/loop-started" ] && [ "$i" -lt 100 ]; do /bin/sleep 0.05; i=$((i + 1)); done
: > "$TMP/sleep-release"
wait "$normal_pid"
normal_rc=$?
[ "$window_loop_absent" -eq 1 ] || { echo 'post-spawn test did not open the initialization window'; exit 1; }
[ "$window_lock_held" -eq 1 ] || { echo 'normal lock was released before loop.sh initialization'; exit 1; }
[ "$probe_rc" -ne 0 ] || { echo 'probe returned success in the post-spawn window'; exit 1; }
[ "$normal_rc" -eq 0 ] || { echo "post-spawn normal start returned $normal_rc"; exit 1; }
[ ! -e "$TMP/nohup-timeout" ] || { echo 'nohup barrier timed out'; exit 1; }
[ ! -e "$TMP/sleep-timeout" ] || { echo 'initialization sleep timed out'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'probe executed in the post-spawn window'; exit 1; }
[ ! -e "$TMP/probe-env" ] || { echo 'probe captured WiFi in the post-spawn window'; exit 1; }
[ -f "$TMP/loop-started" ] || { echo 'normal loop did not initialize after barrier release'; exit 1; }
[ -e "$TMP/OEPNV-PROBE" ] || { echo 'post-spawn lock conflict removed marker'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE.lock" ] || { echo 'normal lock remained after readiness check'; exit 1; }
[ ! -s "$TMP/wifi-get.log" ] || { echo 'post-spawn probe queried WiFi'; exit 1; }
stop_calls=$(wc -l < "$TMP/stop-calls.log")
[ "$stop_calls" -eq 1 ] || { echo "post-spawn test expected one stop.sh call, got $stop_calls"; exit 1; }
rm -f "$TMP/OEPNV-PROBE"

# Readiness failure with a live but still unrecognizable child: the lock must
# remain held after the parent aborts and while a competing probe arrives.
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/loop.pid" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE"
rm -f "$TMP/stop-calls.log" "$TMP/stop-second-called" "$TMP/nohup-entered" "$TMP/nohup-release" "$TMP/nohup-timeout"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/extensions/dashboard/launcher.log"
: > "$TMP/wifi-get.log"
: > "$TMP/wifi.log"
run_runme_shared STUB_NOHUP_BARRIER=1 STUB_SLEEP_WAIT_LOOP=0 > "$TMP/failed-normal.out" 2>&1 &
normal_pid=$!
i=0
while [ "$i" -lt 200 ]; do
    [ -f "$TMP/nohup-entered" ] && [ -f "$TMP/stop-second-called" ] && break
    /bin/sleep 0.05
    i=$((i + 1))
done
if [ ! -f "$TMP/nohup-entered" ] || [ ! -f "$TMP/stop-second-called" ]; then
    : > "$TMP/nohup-release"
    wait "$normal_pid"
    echo 'readiness-failure test did not reach cleanup stop'
    exit 1
fi
wait "$normal_pid"
normal_rc=$?
[ "$normal_rc" -ne 0 ] || { echo 'readiness failure returned success'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'delayed child initialized before barrier release'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'readiness failure released live-child lock'; exit 1; }
: > "$TMP/OEPNV-PROBE"
run_runme_shared STUB_WIFI_OLD=1 > "$TMP/failed-probe.out" 2>&1
probe_rc=$?
[ "$probe_rc" -ne 0 ] || { echo 'probe acquired retained live-child lock'; exit 1; }
[ ! -e "$TMP/probe-ran" ] || { echo 'probe ran against retained live-child lock'; exit 1; }
[ ! -e "$TMP/probe-env" ] || { echo 'probe captured WiFi against retained lock'; exit 1; }
[ -e "$TMP/OEPNV-PROBE" ] || { echo 'retained-lock conflict removed marker'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'competing probe removed retained lock'; exit 1; }
[ ! -s "$TMP/wifi-get.log" ] || { echo 'competing probe queried WiFi despite retained lock'; exit 1; }
stop_calls=$(wc -l < "$TMP/stop-calls.log")
[ "$stop_calls" -eq 2 ] || { echo "live-child failure expected two cleanup stops, got $stop_calls"; exit 1; }
: > "$TMP/nohup-release"
i=0
while [ ! -f "$TMP/loop-started" ] && [ "$i" -lt 100 ]; do /bin/sleep 0.05; i=$((i + 1)); done
[ -f "$TMP/loop-started" ] || { echo 'delayed child did not exec after release'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'late child exec removed retained lock'; exit 1; }
[ ! -e "$TMP/nohup-timeout" ] || { echo 'live-child nohup barrier timed out'; exit 1; }
expect "$TMP/extensions/dashboard/launcher.log" 'pid file'
expect "$TMP/extensions/dashboard/launcher.log" 'lock retained'
expect "$TMP/extensions/dashboard/launcher.log" 'probe lock exists'
rm -f "$TMP/OEPNV-PROBE"
/bin/rmdir "$TMP/OEPNV-PROBE.lock"

# End-to-end with the real probe and a custom root: RUNME and probe must use
# the same result path, and both sync calls must succeed.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE" "$TMP/PROBE-OEPNV.txt"
rm -f "$TMP/real-dashboard/launcher.log"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/OEPNV-PROBE"
run_runme_shared_with_dir "$TMP/real-dashboard" STUB_WIFI_OLD=1
rc=$?
[ "$rc" -eq 0 ] || { echo "real RUNME/probe integration returned $rc"; exit 1; }
expect "$TMP/PROBE-OEPNV.txt" 'http_code=301'
expect "$TMP/PROBE-OEPNV.txt" 'http_code=200 ssl_verify=0'
expect "$TMP/PROBE-OEPNV.txt" 'result=https_ok'
[ "$(tail -1 "$TMP/PROBE-OEPNV.txt")" = 'result=https_ok' ] || { echo 'successful real result has wrong final status'; exit 1; }
expect "$TMP/sync-count" '2'
expect "$TMP/real-dashboard/launcher.log" 'oepnv probe done'
[ ! -e "$TMP/OEPNV-PROBE" ] || { echo 'real integration left marker behind'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE.lock" ] || { echo 'real integration left lock behind'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'real probe integration started dashboard'; exit 1; }
[ "$(tail -1 "$TMP/wifi.log")" = 'com.lab126.cmd wirelessEnable 1' ] || { echo 'real integration did not restore WiFi'; exit 1; }

# The second sync is RUNME's first sync after the real final result write.
# Keep the earlier success in the append-only log and inspect only the last block.
reset_logs
rm -f "$TMP/probe-ran" "$TMP/loop-started" "$TMP/stop-called" "$TMP/probe-env" "$TMP/OEPNV-PROBE" "$TMP/PROBE-OEPNV.txt"
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"
: > "$TMP/OEPNV-PROBE"
run_runme_shared_with_dir "$TMP/real-dashboard" STUB_SYNC_FAIL_CALL=2 STUB_WIFI_OLD=1
rc=$?
[ "$rc" -eq 1 ] || { echo "real post-result sync failure returned $rc instead of 1"; exit 1; }
expect "$TMP/PROBE-OEPNV.txt" 'result=https_ok'
expect "$TMP/PROBE-OEPNV.txt" 'result=runme_sync_failed'
[ "$(tail -1 "$TMP/PROBE-OEPNV.txt")" = 'result=runme_sync_failed' ] || { echo 'outer sync failure is not the final result status'; exit 1; }
expect "$TMP/sync-count" '3'
awk '/^--- launcher$/{n++} {lines[n]=lines[n] $0 ORS} END{printf "%s", lines[n]}' "$TMP/real-dashboard/launcher.log" > "$TMP/last-launcher.log"
expect "$TMP/last-launcher.log" 'final sync failed (rc=1)'
if grep -qF 'oepnv probe done' "$TMP/last-launcher.log"; then echo 'false real-probe done message after sync failure'; exit 1; fi
launchers=$(grep -c '^--- launcher$' "$TMP/real-dashboard/launcher.log")
[ "$launchers" -eq 2 ] || { echo "expected preserved success and failure blocks, got $launchers"; exit 1; }
expect "$TMP/real-dashboard/launcher.log" 'oepnv probe done'
[ ! -e "$TMP/OEPNV-PROBE" ] || { echo 'real sync-failure run left marker behind'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE.lock" ] || { echo 'real sync-failure run left lock behind'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'real sync-failure run started dashboard'; exit 1; }

# Real stop.sh: persistent old loop fails, late disappearance succeeds.
expect extensions/dashboard/loop.sh 'RTC=${RTC:-${RTC_ROOT:-/sys/class/rtc}}'
rm -rf "$TMP/stop-dashboard" "$TMP/stop-proc" "$TMP/stop-rtc"
mkdir -p "$TMP/stop-dashboard" "$TMP/stop-proc/99999999" "$TMP/stop-rtc/rtc0" || exit 1
echo 123 > "$TMP/stop-dashboard/pid"
printf '%s\0' 'sh' '/mnt/us/extensions/dashboard/loop.sh' > "$TMP/stop-proc/99999999/cmdline"
echo 123 > "$TMP/stop-rtc/rtc0/wakealarm"
: > "$TMP/killall.log"
: > "$TMP/wifi.log"
TEST_TMP="$TMP" DASH_DIR="$TMP/stop-dashboard" PROC_ROOT="$TMP/stop-proc" RTC_ROOT="$TMP/stop-rtc" \
    PATH="$TMP/bin:$PATH" sh extensions/dashboard/stop.sh > "$TMP/stop-output.log" 2> "$TMP/stop-error.log"
rc=$?
[ "$rc" -ne 0 ] || { echo 'real stop.sh accepted a persistent old loop'; exit 1; }
[ ! -e "$TMP/stop-dashboard/pid" ] || { echo 'real stop.sh ignored DASH_DIR'; exit 1; }
[ "$(cat "$TMP/stop-rtc/rtc0/wakealarm")" = 0 ] || { echo 'real stop.sh ignored RTC_ROOT'; exit 1; }
expect "$TMP/killall.log" '-CONT cvm'
expect "$TMP/wifi.log" 'com.lab126.appmgrd start app://com.lab126.booklet.home'
expect "$TMP/stop-error.log" 'kill 99999999 returned'
expect "$TMP/stop-error.log" 'loop processes did not stop'

# The same real stop accepts the old PID only after its proc entry disappears.
echo 123 > "$TMP/stop-dashboard/pid"
mkdir -p "$TMP/stop-proc/99999999"
printf '%s\0' 'sh' '/mnt/us/extensions/dashboard/loop.sh' > "$TMP/stop-proc/99999999/cmdline"
echo 123 > "$TMP/stop-rtc/rtc0/wakealarm"
: > "$TMP/stop-error.log"
TEST_TMP="$TMP" DASH_DIR="$TMP/stop-dashboard" PROC_ROOT="$TMP/stop-proc" RTC_ROOT="$TMP/stop-rtc" \
    STUB_OLD_PROC_EXIT_ON_SLEEP=1 STUB_OLD_PROC_PID=99999999 STUB_OLD_PROC_ROOT="$TMP/stop-proc" \
    PATH="$TMP/bin:$PATH" sh extensions/dashboard/stop.sh > "$TMP/stop-output.log" 2> "$TMP/stop-error.log"
rc=$?
[ "$rc" -eq 0 ] || { echo "real stop.sh rejected a confirmed late exit: $rc"; exit 1; }
[ ! -e "$TMP/stop-dashboard/pid" ] || { echo 'late-exit stop left pid file'; exit 1; }
[ ! -e "$TMP/stop-proc/99999999" ] || { echo 'late-exit stub did not remove old proc entry'; exit 1; }
expect "$TMP/stop-error.log" '99999999'
if grep -qF 'loop processes did not stop' "$TMP/stop-error.log"; then echo 'false persistent-loop error after confirmed exit'; exit 1; fi

# A missing RTC root fails closed, while existing empty roots remain valid.
rm -rf "$TMP/empty-proc" "$TMP/empty-rtc" "$TMP/missing-rtc"
mkdir -p "$TMP/empty-proc" "$TMP/empty-rtc" || exit 1
: > "$TMP/stop-error.log"
TEST_TMP="$TMP" DASH_DIR="$TMP/stop-dashboard" PROC_ROOT="$TMP/empty-proc" RTC_ROOT="$TMP/missing-rtc" \
    PATH="$TMP/bin:$PATH" sh extensions/dashboard/stop.sh > "$TMP/stop-output.log" 2> "$TMP/stop-error.log"
rc=$?
[ "$rc" -ne 0 ] || { echo 'real stop.sh accepted a missing RTC root'; exit 1; }
expect "$TMP/stop-error.log" 'RTC_ROOT unavailable'
if grep -qF 'PROC_ROOT unavailable' "$TMP/stop-error.log"; then echo 'empty PROC_ROOT was rejected'; exit 1; fi

: > "$TMP/stop-error.log"
TEST_TMP="$TMP" DASH_DIR="$TMP/stop-dashboard" PROC_ROOT="$TMP/empty-proc" RTC_ROOT="$TMP/empty-rtc" \
    PATH="$TMP/bin:$PATH" sh extensions/dashboard/stop.sh > "$TMP/stop-output.log" 2> "$TMP/stop-error.log"
rc=$?
[ "$rc" -eq 0 ] || { echo "real stop.sh rejected existing empty roots: $rc"; exit 1; }

# Integrated RUNME with the real stop.sh: a live old loop blocks the new launch.
rm -rf "$TMP/old-stop-dashboard" "$TMP/proc" "$TMP/OEPNV-PROBE.lock"
mkdir -p "$TMP/old-stop-dashboard" "$TMP/proc/99999999" || exit 1
cp extensions/dashboard/stop.sh "$TMP/old-stop-dashboard/stop.sh" || exit 1
printf '%s\0' 'sh' '/mnt/us/extensions/dashboard/loop.sh' > "$TMP/proc/99999999/cmdline"
echo 99999999 > "$TMP/old-stop-dashboard/pid"
rm -f "$TMP/loop-started" "$TMP/loop.pid"
run_runme_with_dir "$TMP/old-stop-dashboard"
rc=$?
[ "$rc" -ne 0 ] || { echo 'RUNME launched despite a persistent old loop'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'persistent old loop allowed a new launch'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'persistent old loop did not retain lock'; exit 1; }
expect "$TMP/old-stop-dashboard/launcher.log" 'stop.sh failed'
expect "$TMP/old-stop-dashboard/launcher.log" 'kill 99999999 returned'
expect "$TMP/old-stop-dashboard/launcher.log" 'loop processes did not stop'
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"

# Integrated missing PROC_ROOT: an unavailable scan blocks launch and retains
# the lock instead of being treated as proof that no old loop exists.
rm -rf "$TMP/proc"
rm -f "$TMP/loop-started" "$TMP/loop.pid"
run_runme_with_dir "$TMP/old-stop-dashboard"
rc=$?
[ "$rc" -ne 0 ] || { echo 'RUNME accepted a missing PROC_ROOT'; exit 1; }
[ ! -e "$TMP/loop-started" ] || { echo 'missing PROC_ROOT allowed a new launch'; exit 1; }
[ -d "$TMP/OEPNV-PROBE.lock" ] || { echo 'missing PROC_ROOT did not retain lock'; exit 1; }
expect "$TMP/old-stop-dashboard/launcher.log" 'PROC_ROOT unavailable'
expect "$TMP/old-stop-dashboard/launcher.log" 'stop.sh failed'
/bin/rm -rf "$TMP/OEPNV-PROBE.lock"

# Integrated late exit: only the confirmed disappearance permits the new launch.
mkdir -p "$TMP/proc/99999999"
printf '%s\0' 'sh' '/mnt/us/extensions/dashboard/loop.sh' > "$TMP/proc/99999999/cmdline"
echo 99999999 > "$TMP/old-stop-dashboard/pid"
rm -f "$TMP/loop-started" "$TMP/loop.pid" "$TMP/old-proc-present-at-nohup" "$TMP/old-proc-gone-at-nohup"
run_runme_with_dir "$TMP/old-stop-dashboard" STUB_OLD_PROC_EXIT_ON_SLEEP=1 STUB_OLD_PROC_PID=99999999 STUB_OLD_PROC_ROOT="$TMP/proc"
rc=$?
[ "$rc" -eq 0 ] || { echo "RUNME rejected confirmed late exit: $rc"; exit 1; }
[ -f "$TMP/loop-started" ] || { echo 'confirmed late exit did not allow new launch'; exit 1; }
[ -f "$TMP/old-proc-gone-at-nohup" ] || { echo 'old proc entry was not gone before nohup'; exit 1; }
[ ! -e "$TMP/old-proc-present-at-nohup" ] || { echo 'old proc entry survived until nohup'; exit 1; }
[ ! -e "$TMP/OEPNV-PROBE.lock" ] || { echo 'confirmed late exit left lock behind'; exit 1; }
expect "$TMP/old-stop-dashboard/launcher.log" 'loop_cmdline_match=1'
expect "$TMP/old-stop-dashboard/launcher.log" '--- done'

echo ok
