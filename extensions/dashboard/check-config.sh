#!/bin/sh
# Host-only tests for optional configuration and input fallback.
# No network or device access: extraction boundaries, temp paths, stubs, watchdog.
cd "$(dirname "$0")" || exit 1
fail=0

expect() {
    printf '%s\n' "$1" | grep -qF -- "$2" || { echo "missing: $2"; fail=1; }
}
pin() {
    grep -qF -- "$2" "$1" || { echo "missing in $1: $2"; fail=1; }
}

pin loop.sh 'LOCAL_DIR=${LOCAL_DIR:-$DIR/local}'
pin loop.sh 'CONFIG=${DASH_CONFIG:-$DIR/config.local.sh}'
pin loop.sh '. "$CONFIG"'
pin loop.sh 'PLACE="Beispielstadt"'
pin loop.sh 'DATES_FILE=${DATES_FILE:-$LOCAL_DIR/dates.txt}'
pin loop.sh 'MUELL_FILE=${MUELL_FILE:-$LOCAL_DIR/muell.ics}'
pin loop.sh 'URL=$OPEN_METEO_URL'
pin loop.sh 'TOUCH=${TOUCH:-/dev/input/event2}'
pin loop.sh 'if ! prepare_input "$DATES_FILE"; then DATES_FILE=/dev/null; fi'
pin loop.sh 'if ! prepare_input "$MUELL_FILE"; then MUELL_FILE=/dev/null; fi'
pin loop.sh 'AIR_QUALITY=0'
pin loop.sh 'NAS_URL=""'
pin loop.sh 'AIR_FILE=${AIR_FILE:-$DIR/air.csv}'
pin loop.sh 'NAS_FILE=${NAS_FILE:-$DIR/nas.txt}'
pin loop.sh 'OEPNV_STOP_ID_TRAM=""'
pin loop.sh 'OEPNV_STOP_ID_BUS=""'
pin loop.sh 'OEPNV_FILTER_TRAM=""'
pin loop.sh 'OEPNV_FILTER_BUS=""'
pin loop.sh 'OEPNV_FILE=${OEPNV_FILE:-$DIR/oepnv.txt}'
pin config.example.sh 'PLACE="Beispielstadt"'
pin config.example.sh 'OPEN_METEO_URL='
pin config.example.sh '# DATES_FILE="$LOCAL_DIR/dates.txt"'
pin config.example.sh '# MUELL_FILE="$LOCAL_DIR/muell.ics"'
pin config.example.sh '# AIR_QUALITY=0'
pin config.example.sh '# NAS_URL="http://192.168.x.y:PORT/health"'
pin config.example.sh '# OEPNV_STOP_ID_TRAM="de-DELFI_de:example:tram"'
pin config.example.sh '# OEPNV_STOP_ID="de-DELFI_de:example:123"'
pin probe-oepnv.sh 'CONFIG=${DASH_CONFIG:-$DIR/config.local.sh}'
pin probe-oepnv.sh 'STOP_ID=${OEPNV_STOP_ID:-}'
pin probe-oepnv.sh 'log "result=config_missing"'

TMP=$(mktemp -d) || exit 1
trap 'rm -rf "$TMP"' 0 1 2 3 15
awk 'index($0, "fetch() {") == 1 { exit } { print }' loop.sh > "$TMP/prefix.sh"

# Prove the exact extraction boundary before appending any test code.
boundary=1
fetch_line=$(grep -n '^fetch() {' loop.sh | cut -d: -f1)
[ -n "$fetch_line" ] || boundary=0
if [ -n "$fetch_line" ]; then
    prefix_lines=$(wc -l < "$TMP/prefix.sh")
    [ "$prefix_lines" -eq $((fetch_line - 1)) ] || boundary=0
fi
grep -q '^prepare_input() {' "$TMP/prefix.sh" || boundary=0
if grep -q '^view=home;' "$TMP/prefix.sh" || grep -q '^echo \$\$ >' "$TMP/prefix.sh"; then
    boundary=0
fi
if [ "$boundary" -ne 1 ]; then
    echo 'unsafe config test extraction boundary; prefix not executed'
    exit 1
fi

cat >> "$TMP/prefix.sh" <<'EOF'
printf '%s\n' "$PLACE" "$LAT" "$LON" "$TIMEZONE" "$URL" "$DATES_FILE" "$MUELL_FILE"
printf 'AIR_QUALITY=%s NAS_URL=%s\nAIR_FILE=%s\nNAS_FILE=%s\n' "$AIR_QUALITY" "$NAS_URL" "$AIR_FILE" "$NAS_FILE"
printf 'OEPNV_ON=%s TRAM=%s BUS=%s FILTER=%s,%s FILE=%s\n' \
    "$oepnv_on" "$OEPNV_STOP_ID_TRAM" "$OEPNV_STOP_ID_BUS" "$OEPNV_FILTER_TRAM" "$OEPNV_FILTER_BUS" "$OEPNV_FILE"
if [ "${CONFIG_TEST_INPUTS:-0}" = 1 ]; then
    prepare_input "$CONFIG_TEST_ROOT/success/nested/dates.txt"
    input_success_rc=$?
    prepare_input "$CONFIG_TEST_ROOT/notdir/dates.txt"
    input_failure_rc=$?
    printf 'sentinel\n' > "$CONFIG_TEST_ROOT/existing.txt"
    prepare_input "$CONFIG_TEST_ROOT/existing.txt"
    input_existing_rc=$?
    mkdir "$CONFIG_TEST_ROOT/existing.dir"
    prepare_input "$CONFIG_TEST_ROOT/existing.dir"
    input_directory_rc=$?
    prepare_input /dev/null
    input_null_rc=$?
    input_zero_rc=skip
    if [ -e /dev/zero ]; then
        prepare_input /dev/zero
        input_zero_rc=$?
    fi
    input_fifo_rc=skip
    if command -v mkfifo >/dev/null 2>&1 && mkfifo "$CONFIG_TEST_ROOT/input.fifo" 2>/dev/null; then
        prepare_input "$CONFIG_TEST_ROOT/input.fifo"
        input_fifo_rc=$?
    fi
    input_symlink_rc=skip
    if command -v ln >/dev/null 2>&1 && ln -s "$CONFIG_TEST_ROOT/existing.txt" "$CONFIG_TEST_ROOT/input.link" 2>/dev/null; then
        prepare_input "$CONFIG_TEST_ROOT/input.link"
        input_symlink_rc=$?
    fi
    printf 'input_rc=%s,%s existing=%s directory=%s null=%s zero=%s fifo=%s symlink=%s\n' \
        "$input_success_rc" "$input_failure_rc" "$input_existing_rc" "$input_directory_rc" \
        "$input_null_rc" "$input_zero_rc" "$input_fifo_rc" "$input_symlink_rc"
fi
EOF

mkdir -p "$TMP/empty/bin" "$TMP/bin" "$TMP/input"
: > "$TMP/input/notdir"
cat > "$TMP/config.local.sh" <<'EOF'
PLACE="Config Test"
LAT=1.25
LON=2.5
TIMEZONE="Test%2FZone"
OPEN_METEO_URL="http://example.invalid/custom"
DATES_FILE="$LOCAL_DIR/dates.txt"
MUELL_FILE="$LOCAL_DIR/muell.ics"
AIR_QUALITY=1
NAS_URL="http://nas.example.lan:8080/health"
OEPNV_STOP_ID_TRAM="de-DELFI_de:example:tram"
OEPNV_STOP_ID_BUS="de-DELFI_de:example:bus"
OEPNV_FILTER_TRAM="Stadtmitte"
OEPNV_FILTER_BUS="Hauptbahnhof"
EOF
cat > "$TMP/config-absolute.sh" <<EOF
PLACE="Absolute Test"
LAT=3.5
LON=4.5
TIMEZONE="Absolute%2FZone"
OPEN_METEO_URL="http://example.invalid/absolute"
DATES_FILE="$TMP/absolute-dates"
MUELL_FILE="$TMP/absolute-muell"
AIR_FILE="$TMP/absolute-air"
NAS_FILE="$TMP/absolute-nas"
OEPNV_FILE="$TMP/absolute-oepnv"
EOF

# Network, touch, lipc, cvm and stop.sh calls all fail closed and are logged.
for cmd in curl wget eips lipc-set-prop lipc-get-prop killall dd od sh; do
    cat > "$TMP/bin/$cmd" <<'EOF'
#!/bin/sh
echo "unexpected command: $0" >> "$CONFIG_TEST_STUB_LOG"
exit 99
EOF
    chmod +x "$TMP/bin/$cmd"
done
cp "$TMP/bin/curl" "$TMP/empty/bin/fbink"
PATH="$TMP/bin:$PATH"
CONFIG_TEST_STUB_LOG="$TMP/stub.log"
export PATH CONFIG_TEST_STUB_LOG

# Run a prefix with a five-second watchdog; output goes to a temp file.
run_prefix() {
    prefix_out=$1
    shift
    "$@" > "$prefix_out" 2>&1 &
    prefix_pid=$!
    prefix_ticks=0
    while [ "$prefix_ticks" -lt 50 ]; do
        if ! kill -0 "$prefix_pid" 2>/dev/null; then
            wait "$prefix_pid"
            return $?
        fi
        /bin/sleep 0.1
        prefix_ticks=$((prefix_ticks + 1))
    done
    kill -9 "$prefix_pid" 2>/dev/null
    wait "$prefix_pid" 2>/dev/null
    echo 'prefix test timed out' >> "$CONFIG_TEST_STUB_LOG"
    return 124
}

run_prefix "$TMP/default.out" env -i \
    PATH="$PATH" CONFIG_TEST_STUB_LOG="$CONFIG_TEST_STUB_LOG" \
    CONFIG_TEST_INPUTS=0 CONFIG_TEST_ROOT="$TMP/input" \
    DASH_DIR="$TMP/empty" DASH_CONFIG="$TMP/empty/missing.conf" \
    POWER_STATE="$TMP/power-state" RTC_ROOT="$TMP/rtc" TOUCH="$TMP/touch" \
    /bin/sh "$TMP/prefix.sh"
default_rc=$?
default_config=$(cat "$TMP/default.out")
[ "$default_rc" -eq 0 ] || { echo "default config prefix returned $default_rc"; fail=1; }
expect "$default_config" 'Beispielstadt'
expect "$default_config" '49.0'
expect "$default_config" '10.0'
expect "$default_config" 'latitude=49.0&longitude=10.0&timezone=Europe%2FBerlin'
expect "$default_config" "$TMP/empty/local/dates.txt"
expect "$default_config" "$TMP/empty/local/muell.ics"
expect "$default_config" 'AIR_QUALITY=0 NAS_URL='
expect "$default_config" "AIR_FILE=$TMP/empty/air.csv"
expect "$default_config" "NAS_FILE=$TMP/empty/nas.txt"
expect "$default_config" "OEPNV_ON=0 TRAM= BUS= FILTER=, FILE=$TMP/empty/oepnv.txt"

# Documented relative assignments must see LOCAL_DIR initialized by loop.sh.
run_prefix "$TMP/relative.out" env -i \
    PATH="$PATH" CONFIG_TEST_STUB_LOG="$CONFIG_TEST_STUB_LOG" \
    CONFIG_TEST_INPUTS=0 CONFIG_TEST_ROOT="$TMP/input" \
    DASH_DIR="$TMP/empty" DASH_CONFIG="$TMP/config.local.sh" \
    POWER_STATE="$TMP/power-state" RTC_ROOT="$TMP/rtc" TOUCH="$TMP/touch" \
    /bin/sh "$TMP/prefix.sh"
relative_rc=$?
relative_config=$(cat "$TMP/relative.out")
[ "$relative_rc" -eq 0 ] || { echo "relative config prefix returned $relative_rc"; fail=1; }
expected_relative="Config Test
1.25
2.5
Test%2FZone
http://example.invalid/custom
$TMP/empty/local/dates.txt
$TMP/empty/local/muell.ics
AIR_QUALITY=1 NAS_URL=http://nas.example.lan:8080/health
AIR_FILE=$TMP/empty/air.csv
NAS_FILE=$TMP/empty/nas.txt
OEPNV_ON=1 TRAM=de-DELFI_de:example:tram BUS=de-DELFI_de:example:bus FILTER=Stadtmitte,Hauptbahnhof FILE=$TMP/empty/oepnv.txt"
[ "$relative_config" = "$expected_relative" ] || {
    echo 'relative config did not override defaults, URL and input paths correctly'
    printf '%s\n' "$relative_config"
    fail=1
}

# Absolute overrides prove that custom input paths are honored as well.
run_prefix "$TMP/absolute.out" env -i \
    PATH="$PATH" CONFIG_TEST_STUB_LOG="$CONFIG_TEST_STUB_LOG" \
    CONFIG_TEST_INPUTS=0 CONFIG_TEST_ROOT="$TMP/input" \
    DASH_DIR="$TMP/empty" DASH_CONFIG="$TMP/config-absolute.sh" \
    POWER_STATE="$TMP/power-state" RTC_ROOT="$TMP/rtc" TOUCH="$TMP/touch" \
    /bin/sh "$TMP/prefix.sh"
absolute_rc=$?
absolute_config=$(cat "$TMP/absolute.out")
[ "$absolute_rc" -eq 0 ] || { echo "absolute config prefix returned $absolute_rc"; fail=1; }
expected_absolute="Absolute Test
3.5
4.5
Absolute%2FZone
http://example.invalid/absolute
$TMP/absolute-dates
$TMP/absolute-muell
AIR_QUALITY=0 NAS_URL=
AIR_FILE=$TMP/absolute-air
NAS_FILE=$TMP/absolute-nas
OEPNV_ON=0 TRAM= BUS= FILTER=, FILE=$TMP/absolute-oepnv"
[ "$absolute_config" = "$expected_absolute" ] || {
    echo 'absolute config did not override defaults, URL and input paths correctly'
    printf '%s\n' "$absolute_config"
    fail=1
}

# prepare_input creates parents on success and reports failure on an invalid parent.
run_prefix "$TMP/input.out" env -i \
    PATH="$PATH" CONFIG_TEST_STUB_LOG="$CONFIG_TEST_STUB_LOG" \
    CONFIG_TEST_INPUTS=1 CONFIG_TEST_ROOT="$TMP/input" \
    DASH_DIR="$TMP/empty" DASH_CONFIG="$TMP/empty/missing.conf" \
    POWER_STATE="$TMP/power-state" RTC_ROOT="$TMP/rtc" TOUCH="$TMP/touch" \
    /bin/sh "$TMP/prefix.sh"
input_rc=$?
input_output=$(cat "$TMP/input.out")
[ "$input_rc" -eq 0 ] || { echo "input helper prefix returned $input_rc"; fail=1; }
expect "$input_output" 'input_rc=0,1'
expect "$input_output" 'existing=0'
expect "$input_output" 'directory=1'
expect "$input_output" 'null=0'
[ -f "$TMP/input/success/nested/dates.txt" ] || { echo 'input helper did not create its parent/file'; fail=1; }
[ ! -e "$TMP/input/notdir/dates.txt" ] || { echo 'input helper wrote through an invalid parent'; fail=1; }
[ "$(cat "$TMP/input/existing.txt")" = sentinel ] || { echo 'existing input content was changed'; fail=1; }
[ -d "$TMP/input/existing.dir" ] || { echo 'existing directory was changed'; fail=1; }
if [ -e /dev/zero ]; then expect "$input_output" 'zero=1'; fi
if [ -p "$TMP/input/input.fifo" ]; then expect "$input_output" 'fifo=1'; fi
if [ -L "$TMP/input/input.link" ]; then
    expect "$input_output" 'symlink=1'
    [ "$(cat "$TMP/input/existing.txt")" = sentinel ] || { echo 'symlink target content was changed'; fail=1; }
fi

if [ -e "$CONFIG_TEST_STUB_LOG" ]; then
    echo 'config test reached a stubbed network/device command or watchdog'
    cat "$CONFIG_TEST_STUB_LOG"
    fail=1
fi

[ "$fail" -eq 0 ] && echo 'config ok' || exit 1
