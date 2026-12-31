#!/bin/sh
# Host-only tests for the ÖPNV fetch assembly in loop.sh (fetch_oepnv_stop /
# fetch_oepnv): marker format, all-or-nothing replace, stale flag, skip logic.
# No network and no device: fetch() is stubbed, the function region is
# extracted from loop.sh after proving the extraction boundary.
cd "$(dirname "$0")" || exit 1
fail=0

expect() { printf '%s\n' "$1" | grep -qF -- "$2" || { echo "missing: $2"; fail=1; }; }
absent() { if printf '%s\n' "$1" | grep -qF -- "$2"; then echo "unexpected: $2"; fail=1; fi; }

TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' 0 1 2 3 15

# Extract the two functions and prove the boundary against loop.sh before
# executing any extracted code (same pattern as check-config.sh).
start=$(grep -n '^fetch_oepnv_stop() {' loop.sh | cut -d: -f1)
end=$(awk -v s="$start" 'NR > s && /^fetch_oepnv\(\) \{/{f=1} f && /^\}$/{print NR; exit}' loop.sh)
boundary=1
[ -n "$start" ] && [ -n "$end" ] || boundary=0
if [ "$boundary" = 1 ]; then
    sed -n "${start},${end}p" loop.sh > "$TMP/region.sh"
    head -1 "$TMP/region.sh" | grep -q '^fetch_oepnv_stop() {$' || boundary=0
    [ "$(grep -c '^}$' "$TMP/region.sh")" = 2 ] || boundary=0
    grep -q '^fetch_oepnv() {$' "$TMP/region.sh" || boundary=0
    # nothing beyond the two functions may leak into the region
    grep -q '^fetch() {\|^refresh() {' "$TMP/region.sh" && boundary=0
fi
if [ "$boundary" != 1 ]; then
    echo 'unsafe oepnv test extraction boundary; nothing executed'
    exit 1
fi

# Harness: stub fetch() (fails when the URL contains "fail"), then the
# extracted region, then the variables and the scenario invocation.
# $T is the scenario temp dir, passed via env.
cat > "$TMP/harness.sh" <<'EOF'
fetch() {
    case "$2" in *fail*) return 1 ;; esac
    printf '%s' "$STUB_JSON" > "$1"
    return 0
}
EOF
cat "$TMP/region.sh" >> "$TMP/harness.sh"
cat >> "$TMP/harness.sh" <<'EOF'
OEPNV_FILE="$T/oepnv.txt"
OEPNV_BASE_URL="https://example.invalid/stoptimes"
OEPNV_USER_AGENT="test-agent"
OEPNV_LABEL_TRAM="Tram Label"
OEPNV_LABEL_BUS="Bus Label"
STUB_JSON='{"stopTimes":[{"place":{"departure":"2026-11-04T19:55:00Z"}}]}'
fetch_oepnv
echo "rc=$? stale=$oepnv_stale"
echo "--- file:"
cat "$OEPNV_FILE" 2>/dev/null
exit 0
EOF

run_case() {  # $1 = scenario name, rest = env assignments for the harness
    name=$1; shift
    rm -f "$TMP/oepnv.txt.new" "$TMP/oepnv.txt.json"
    out=$(env -i PATH="$PATH" T="$TMP" "$@" /bin/sh "$TMP/harness.sh" 2>&1)
    rc=$?
    [ "$rc" -eq 0 ] || { echo "$name: harness returned $rc"; printf '%s\n' "$out"; fail=1; }
    CASE_OUT=$out
}

# 1) Both stops configured, both fetches succeed: stand marker + one stop
# marker per configured stop + raw JSON, stale cleared, no temps left.
rm -f "$TMP/oepnv.txt"
run_case ok OEPNV_STOP_ID_TRAM=id-tram OEPNV_STOP_ID_BUS=id-bus oepnv_on=1 oepnv_stale=1
expect "$CASE_OUT" 'rc=0 stale=0'
expect "$CASE_OUT" 'stop,TRAM,Tram Label'
expect "$CASE_OUT" 'stop,BUS,Bus Label'
expect "$CASE_OUT" '"stopTimes"'
printf '%s\n' "$CASE_OUT" | grep -qE '^stand,[0-9]{4}$' || { echo 'ok: stand marker missing/malformed'; fail=1; }
[ -f "$TMP/oepnv.txt" ] || { echo 'ok: oepnv.txt not written'; fail=1; }
[ ! -e "$TMP/oepnv.txt.new" ] && [ ! -e "$TMP/oepnv.txt.json" ] || { echo 'ok: temp files left behind'; fail=1; }

# 2) One stop fails: all-or-nothing — the previous file stays untouched, the
# stale flag is set, and no .new temp remains.
printf 'OLD\n' > "$TMP/oepnv.txt"
run_case partial OEPNV_STOP_ID_TRAM=id-tram OEPNV_STOP_ID_BUS=fail oepnv_on=1 oepnv_stale=0
expect "$CASE_OUT" 'stale=1'
[ "$(cat "$TMP/oepnv.txt")" = OLD ] || { echo 'partial: previous file was replaced on failure'; fail=1; }
[ ! -e "$TMP/oepnv.txt.new" ] || { echo 'partial: .new temp left behind'; fail=1; }

# 3) Disabled (oepnv_on=0): no file written, stale flag untouched.
rm -f "$TMP/oepnv.txt"
run_case disabled OEPNV_STOP_ID_TRAM=id-tram OEPNV_STOP_ID_BUS=id-bus oepnv_on=0 oepnv_stale=0
[ ! -e "$TMP/oepnv.txt" ] || { echo 'disabled: file written although disabled'; fail=1; }
expect "$CASE_OUT" 'stale=0'

# 4) One stop ID empty: only the configured stop gets a marker.
rm -f "$TMP/oepnv.txt"
run_case onestop OEPNV_STOP_ID_TRAM=id-tram OEPNV_STOP_ID_BUS= oepnv_on=1 oepnv_stale=0
expect "$CASE_OUT" 'stop,TRAM,Tram Label'
absent "$CASE_OUT" 'stop,BUS'

# Static pins: confirmed User-Agent and the n=5 request shape.
pin() { grep -qF -- "$2" "$1" || { echo "missing in $1: $2"; fail=1; }; }
pin loop.sh 'fetch "$OEPNV_FILE.json" "$OEPNV_BASE_URL?stopId=$id&n=5" "$OEPNV_USER_AGENT"'
pin loop.sh 'OEPNV_USER_AGENT="kindle-dashboard/0.2 (+https://github.com/TheYeshir13/kindle-dashboard)"'

[ "$fail" -eq 0 ] && echo 'oepnv fetch ok' || exit 1
