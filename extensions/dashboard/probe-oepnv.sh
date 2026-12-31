#!/bin/sh
# One-shot connectivity probe for optional OEPNV use.
# Run via tools/RUNME.sh with the OEPNV-PROBE marker; never from loop.sh.
# Records only connection metadata, not departure content. RUNME.sh captures
# the WiFi state before stop.sh and passes it to this script.
ROOT=${OEPNV_ROOT:-/mnt/us}
DIR=${DASH_DIR:-$ROOT/extensions/dashboard}
OUT="$ROOT/PROBE-OEPNV.txt"
CONFIG=${DASH_CONFIG:-$DIR/config.local.sh}
if [ -f "$CONFIG" ]; then
    . "$CONFIG"
fi
STOP_ID=${OEPNV_STOP_ID:-}
USER_AGENT=${OEPNV_USER_AGENT:-kindle-dashboard-oepnv-probe/0.1 (+https://github.com/TheYeshir13/kindle-dashboard)}
BASE="api.transitous.org/api/v6/stoptimes?stopId=$STOP_ID&n=1"
CURL=${CURL:-curl}
LIPC_GET=${LIPC_GET:-lipc-get-prop}
LIPC_SET=${LIPC_SET:-lipc-set-prop}

if [ "${OEPNV_WIFI_STATUS_RC+x}" = x ]; then
    old_wifi=$OEPNV_OLD_WIFI
    old_wifi_rc=$OEPNV_WIFI_STATUS_RC
else
    old_wifi=$("$LIPC_GET" com.lab126.cmd wirelessEnable 2>/dev/null)
    old_wifi_rc=$?
fi

out_rc=0
log() { echo "$@" >> "$OUT" || out_rc=1; }

# The first write is checked before any WiFi change.
{
    echo "--- time"
    date
    date -u
    echo "--- curl"
    "$CURL" --version 2>&1 | head -3
    echo "--- target"
    echo "$BASE"
    echo "user_agent=$USER_AGENT"
} > "$OUT"
initial_rc=$?
if [ "$initial_rc" -ne 0 ]; then
    echo "probe output not writable: $OUT" >&2
    exit "$initial_rc"
fi
if [ -z "$STOP_ID" ]; then
    log "result=config_missing"
    exit 2
fi
if [ "$old_wifi_rc" -ne 0 ]; then
    log "wifi_state_exit=$old_wifi_rc"
    log "result=wifi_state_unknown"
    exit "$old_wifi_rc"
fi
case "$old_wifi" in
    0|1) ;;
    *)
        log "wifi_state=$old_wifi"
        log "result=wifi_state_unknown"
        exit 2
        ;;
esac
log "wifi_old=$old_wifi"

wifi_dirty=0
wifi() { "$LIPC_SET" com.lab126.cmd wirelessEnable "$1" 2>/dev/null; }
restore_wifi() {
    [ "$wifi_dirty" = 1 ] || return 0
    wifi "$old_wifi"
    rc=$?
    wifi_dirty=0
    log "wifi_restore_exit=$rc"
    return "$rc"
}
trap restore_wifi 0
trap 'exit 1' 1 2 3 15

wifi_dirty=1
wifi 1
enable_rc=$?
log "wifi_enable_exit=$enable_rc"
if [ "$enable_rc" -ne 0 ]; then
    restore_wifi
    restore_rc=$?
    trap - 0 1 2 3 15
    log "result=wifi_enable_failed"
    [ "$out_rc" -ne 0 ] && exit "$out_rc"
    [ "$restore_rc" -ne 0 ] && exit "$restore_rc"
    exit "$enable_rc"
fi

t0=$(date +%s)
http_rc=1
while :; do
    http_out=$("$CURL" -sS -m 10 -A "$USER_AGENT" -o /dev/null \
        -w 'http_code=%{http_code} redirect=%{redirect_url}' "http://$BASE" 2>&1)
    http_rc=$?
    [ "$http_rc" -eq 0 ] && break
    [ $(($(date +%s) - t0)) -ge 60 ] && break
    sleep 5
done

https_out=$("$CURL" -sS -m 30 -A "$USER_AGENT" -o /dev/null \
    -w 'http_code=%{http_code} ssl_verify=%{ssl_verify_result}' "https://$BASE" 2>&1)
https_rc=$?
log "--- http"
log "$http_out"
log "exit=$http_rc"
log "--- https"
log "$https_out"
log "exit=$https_rc"

restore_wifi
restore_rc=$?
sync
sync_rc=$?
trap - 0 1 2 3 15
if [ "$out_rc" -ne 0 ]; then
    result=output_failed
elif [ "$sync_rc" -ne 0 ]; then
    result=sync_failed
elif [ "$restore_rc" -ne 0 ]; then
    result=wifi_restore_failed
elif [ "$https_rc" -eq 0 ]; then
    result=https_ok
else
    result=https_failed
fi
log "result=$result"
# Check only after the final write: even a failure of this last log line must
# never be reported as a successful probe.
if [ "$out_rc" -ne 0 ]; then exit "$out_rc"; fi
if [ "$sync_rc" -ne 0 ]; then exit "$sync_rc"; fi
if [ "$restore_rc" -ne 0 ]; then exit "$restore_rc"; fi
exit "$https_rc"
