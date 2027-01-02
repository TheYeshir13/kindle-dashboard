#!/bin/sh
# Second opinion from the device's awk flavour: renders the same fixture as
# check.sh through busybox awk and through the host awk (GNU awk in Git Bash,
# Mac awk on macOS) and diffs the outputs. check.sh alone can accept code that
# busybox on the Kindle rejects, because GNU/Mac awk are more permissive.
# One such trap is NOT covered here: the Kindle's older busybox aborts on the
# join `name (expr)` (variable + space + parenthesised expression), but modern
# busybox-w32 parses it fine, so both awks agree on it. That pattern is linted
# in check.sh instead, which also covers machines without busybox.
#
# Usage: sh extensions/dashboard/check-busybox.sh
# busybox is looked up as: $BUSYBOX, busybox.exe/busybox in the repo root
# (git-ignored; on Windows use the busybox-w32 project's busybox.exe, see the
# note in .gitignore for where it comes from), then "busybox" in PATH.
# Prints "ok" when every view renders identically, a diff when they don't,
# and exits 2 with a notice when no busybox is found.
cd "$(dirname "$0")" || exit 1

BB=${BUSYBOX:-}
if [ -z "$BB" ]; then
    for c in ../../busybox.exe ../../busybox; do
        [ -x "$c" ] && BB="$c" && break
    done
fi
[ -z "$BB" ] && command -v busybox >/dev/null 2>&1 && BB=busybox
if [ -z "$BB" ]; then
    echo "no busybox found: put busybox-w32's busybox.exe in the repo root,"
    echo "set BUSYBOX, or install busybox in PATH (exit 2, nothing checked)"
    exit 2
fi

fixture() {
    printf 'latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation\r\n49.0,10.0,181.0,3600,Europe/Berlin,GMT+1\r\n\r\n'
    printf 'time,temperature_2m (C),weather_code (wmo code),relative_humidity_2m (%%),is_day (),apparent_temperature (C),wind_speed_10m (km/h)\n2026-11-04T20:45,7.6,61,80,0,4.6,12.4\n\n'
    printf 'time,temperature_2m (C),weather_code (wmo code),precipitation_probability (%%),is_day ()\n'
    awk 'BEGIN { for (h = 0; h < 96; h++) printf "2026-11-%02dT%02d:00,-3.6,999,,%d\n", 4 + int(h / 24), h % 24, (h % 24 >= 7 && h % 24 < 17) }'
    printf '\ntime,weather_code (wmo code),temperature_2m_max (C),temperature_2m_min (C),precipitation_probability_max (%%),precipitation_sum (mm),sunrise (iso8601),sunset (iso8601),uv_index_max (),sunshine_duration (s)\n'
    printf '2026-11-04,3,9.0,2.0,40,0.3,2026-11-04T06:45,2026-11-04T16:31,2.4,28800\n2026-11-05,0,11.0,3.0,0,0.0,,,0.8,15000\n'
    awk 'BEGIN { for (d = 6; d <= 13; d++) printf "2026-11-%02d,63,12.0,5.0,37,16.2,,,1.5,20000\n", d }'
}
CSV=$(mktemp); fixture > "$CSV"
DATES=$(mktemp)
cat > "$DATES" <<'EOF'
2027-10-02,Beispieltermin
11-04,Jahrestag
2026-11-03,Vergangen
02-29,Schalttag
2027-02-30,Ungültig
EOF
: > "$CSV.empty"

fail=0
# Renders the input through both awks with the given extra args and diffs.
# $1 = label, $2 = weather input (file or /dev/null), rest = awk args.
same() {
    label=$1; input=$2; shift 2
    a=$(awk -v place=Beispielstadt -v batt=87 "$@" -f render.awk "$input")
    b=$("$BB" awk -v place=Beispielstadt -v batt=87 "$@" -f render.awk "$input")
    if [ "$a" != "$b" ]; then
        echo "$label: busybox awk and the host awk disagree:"
        printf '%s\n' "$a" > "$CSV.host"
        printf '%s\n' "$b" > "$CSV.busybox"
        diff "$CSV.host" "$CSV.busybox" | sed 's/^/    /'
        rm -f "$CSV.host" "$CSV.busybox"
        fail=1
    fi
}
# Render the optional second input through both awk flavours as well.
same_dates() {
    label=$1; input=$2; shift 2
    a=$(awk -v place=Beispielstadt -v batt=87 -v dates_file="$DATES" "$@" -f render.awk "$input" "$DATES")
    b=$("$BB" awk -v place=Beispielstadt -v batt=87 -v dates_file="$DATES" "$@" -f render.awk "$input" "$DATES")
    if [ "$a" != "$b" ]; then
        echo "$label: busybox awk and the host awk disagree:"
        printf '%s\n' "$a" > "$CSV.host"
        printf '%s\n' "$b" > "$CSV.busybox"
        diff "$CSV.host" "$CSV.busybox" | sed 's/^/    /'
        rm -f "$CSV.host" "$CSV.busybox"
        fail=1
    fi
}
same "home"           "$CSV" -v stale=0 -v utc=1952 -v view=home
same "today"          "$CSV" -v stale=0 -v utc=1952 -v view=today
same "10 days"        "$CSV" -v stale=0 -v utc=1952 -v view=10d
same "stale"          "$CSV" -v stale=1 -v utc=1952 -v view=home
fixture | sed 's/T20:45,7.6/T20:45,-12.3/' > "$CSV.cold"
same "shrunken"       "$CSV.cold" -v stale=0 -v utc=1952 -v view=home
same "no data home"   /dev/null -v view=home -v epoch=1793821500
same "no data today"  /dev/null -v view=today -v epoch=1793821500
same_dates "dates"    "$CSV" -v view=home -v epoch=1793821500
same_dates "countdown cd=1" "$CSV" -v view=home -v epoch=1793821500 -v cd=1
same_dates "countdown cd=-1" "$CSV" -v view=home -v epoch=1793821500 -v cd=-1
same_dates "easter"   "$CSV" -v view=home -v epoch=1775214000
same_dates "empty weather with dates" "$CSV.empty" -v view=home -v epoch=1793821500
# Umlaut event text: the countdown subtitle uses a FIXED font size, so host
# and busybox awk must agree even though their length() counts differ
# (UTF-8 characters on some host awks, bytes on the Kindle's busybox).
DATES_UMLAUT=$(mktemp)
printf '2027-10-02,Geburtstag Müller\n' > "$DATES_UMLAUT"
same_umlaut() {
    label=$1; input=$2; shift 2
    a=$(awk -v place=Beispielstadt -v batt=87 -v dates_file="$DATES_UMLAUT" "$@" -f render.awk "$input" "$DATES_UMLAUT")
    b=$("$BB" awk -v place=Beispielstadt -v batt=87 -v dates_file="$DATES_UMLAUT" "$@" -f render.awk "$input" "$DATES_UMLAUT")
    if [ "$a" != "$b" ]; then
        echo "$label: busybox awk and the host awk disagree:"
        printf '%s\n' "$a" > "$CSV.host"
        printf '%s\n' "$b" > "$CSV.busybox"
        diff "$CSV.host" "$CSV.busybox" | sed 's/^/    /'
        rm -f "$CSV.host" "$CSV.busybox"
        fail=1
    fi
}
same_umlaut "countdown umlaut" "$CSV" -v view=home -v epoch=1793821500
# Third input (waste calendar ICS): local dates via the Europe/Berlin offset,
# grouping and text mapping must be identical on host and busybox awk.
MUELL=$(mktemp)
cat > "$MUELL" <<'EOF'
BEGIN:VCALENDAR
BEGIN:VEVENT
DTSTART:20261105T230000Z
SUMMARY:Restmüll
END:VEVENT
BEGIN:VEVENT
DTSTART:20261105T230000Z
SUMMARY:Bioabfall
END:VEVENT
BEGIN:VEVENT
DTSTART:20270325T073000Z
SUMMARY:Mobile Problemmüll- und Wertstoffsammlung
END:VEVENT
BEGIN:VEVENT
DTSTART:20270330T220000Z
SUMMARY:Restmüll
END:VEVENT
END:VCALENDAR
EOF
same_muell() {
    label=$1; input=$2; shift 2
    a=$(awk -v place=Beispielstadt -v batt=87 -v dates_file="$DATES" -v muell_file="$MUELL" "$@" \
        -f render.awk "$input" "$DATES" "$MUELL")
    b=$("$BB" awk -v place=Beispielstadt -v batt=87 -v dates_file="$DATES" -v muell_file="$MUELL" "$@" \
        -f render.awk "$input" "$DATES" "$MUELL")
    if [ "$a" != "$b" ]; then
        echo "$label: busybox awk and the host awk disagree:"
        printf '%s\n' "$a" > "$CSV.host"
        printf '%s\n' "$b" > "$CSV.busybox"
        diff "$CSV.host" "$CSV.busybox" | sed 's/^/    /'
        rm -f "$CSV.host" "$CSV.busybox"
        fail=1
    fi
}
same_muell "waste calendar" "$CSV" -v view=home -v epoch=1793821500
same_muell "waste calendar, all past" "$CSV" -v view=home -v epoch=1843473600
# Waste detail view (month pages): month sorting, the current-month lookup and
# the mw offset wrap (including NEGATIVE modulo) must be identical on both awks.
same_muell "waste month view" "$CSV" -v view=muell -v epoch=1793821500 -v mw=0
same_muell "waste month view, next month" "$CSV" -v view=muell -v epoch=1793821500 -v mw=1
same_muell "waste month view, negative wrap" "$CSV" -v view=muell -v epoch=1793821500 -v mw=-2
same_muell "waste month view, no weather" "$CSV.empty" -v view=muell -v epoch=1793821500 -v mw=0
# Optional third row on home: the air-quality CSV (fourth input) and the NAS
# status file (fifth input) must render identically on host and busybox awk —
# including the umlaut lines (Luftqualität, Gräser, µg/m³), which use fixed
# font sizes so no length() count can diverge between the awks.
AIR=$(mktemp)
cat > "$AIR" <<'EOF'
latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation
49.0,10.0,181.0,3600,Europe/Berlin,GMT+1

time,european_aqi (EAQI),pm2_5 (μg/m³)
2026-11-04T20:00,20,3.7

time,birch_pollen (grains/m³),grass_pollen (grains/m³),alder_pollen (grains/m³)
2026-11-04T00:00,0.0,0.0,0.0
2026-11-04T12:00,12.4,7.7,3.2
2026-11-05T00:00,30.0,5.0,0.0
EOF
NAS=$(mktemp)
printf 'stand,1952\nok\ntemp=41\nuptime=14d\n' > "$NAS"
same_air() {
    label=$1; input=$2; shift 2
    a=$(awk -v place=Beispielstadt -v batt=87 -v air_file="$AIR" -v air_on=1 "$@" \
        -f render.awk "$input" "$AIR")
    b=$("$BB" awk -v place=Beispielstadt -v batt=87 -v air_file="$AIR" -v air_on=1 "$@" \
        -f render.awk "$input" "$AIR")
    if [ "$a" != "$b" ]; then
        echo "$label: busybox awk and the host awk disagree:"
        printf '%s\n' "$a" > "$CSV.host"
        printf '%s\n' "$b" > "$CSV.busybox"
        diff "$CSV.host" "$CSV.busybox" | sed 's/^/    /'
        rm -f "$CSV.host" "$CSV.busybox"
        fail=1
    fi
}
same_nas() {
    label=$1; input=$2; shift 2
    a=$(awk -v place=Beispielstadt -v batt=87 -v nas_file="$NAS" -v nas_on=1 -v nas_label=NAS "$@" \
        -f render.awk "$input" "$NAS")
    b=$("$BB" awk -v place=Beispielstadt -v batt=87 -v nas_file="$NAS" -v nas_on=1 -v nas_label=NAS "$@" \
        -f render.awk "$input" "$NAS")
    if [ "$a" != "$b" ]; then
        echo "$label: busybox awk and the host awk disagree:"
        printf '%s\n' "$a" > "$CSV.host"
        printf '%s\n' "$b" > "$CSV.busybox"
        diff "$CSV.host" "$CSV.busybox" | sed 's/^/    /'
        rm -f "$CSV.host" "$CSV.busybox"
        fail=1
    fi
}
same_air "air quality" "$CSV" -v view=home -v epoch=1793821500
same_air "air quality, no weather" "$CSV.empty" -v view=home -v epoch=1793821500
same_nas "nas status" "$CSV" -v view=home -v epoch=1793821500
same_nas "nas offline" "$CSV" -v view=home -v epoch=1793821500 -v nas_stale=1
# ÖPNV departures (sixth input): raw Transitous JSON behind "stop," markers;
# the parsing (index/substr extraction, ISO->local time via berlin_offset,
# cancelled filter) must be identical on host and busybox awk — including
# umlaut headsigns and labels.
OEPNV=$(mktemp)
cat > "$OEPNV" <<'EOF'
stand,1952
stop,TRAM,Beispielhaltestelle · Tram
{"stopTimes":[{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:1","departure":"2026-11-04T19:55:00Z","scheduledDeparture":"2026-11-04T19:55:00Z","cancelled":false},"mode":"TRAM","realTime":true,"headsign":"Stadtmitte über Hauptbahnhof","routeShortName":"1","displayName":"1","cancelled":false,"tripCancelled":false},{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:1","departure":"2026-11-04T20:05:00Z","scheduledDeparture":"2026-11-04T20:04:00Z","cancelled":false},"mode":"TRAM","realTime":true,"headsign":"Nordstadt","routeShortName":"1","displayName":"1","cancelled":false,"tripCancelled":false},{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:1","departure":"2026-11-04T20:30:00Z","scheduledDeparture":"2026-11-04T20:30:00Z","cancelled":true},"mode":"TRAM","realTime":false,"headsign":"Ausgefallen","routeShortName":"2","displayName":"2","cancelled":false,"tripCancelled":false}]}
EOF
same_oepnv() {
    label=$1; input=$2; shift 2
    a=$(awk -v place=Beispielstadt -v batt=87 -v oepnv_file="$OEPNV" -v oepnv_on=1 "$@" \
        -f render.awk "$input" "$OEPNV")
    b=$("$BB" awk -v place=Beispielstadt -v batt=87 -v oepnv_file="$OEPNV" -v oepnv_on=1 "$@" \
        -f render.awk "$input" "$OEPNV")
    if [ "$a" != "$b" ]; then
        echo "$label: busybox awk and the host awk disagree:"
        printf '%s\n' "$a" > "$CSV.host"
        printf '%s\n' "$b" > "$CSV.busybox"
        diff "$CSV.host" "$CSV.busybox" | sed 's/^/    /'
        rm -f "$CSV.host" "$CSV.busybox"
        fail=1
    fi
}
same_oepnv "oepnv view" "$CSV" -v view=oepnv -v epoch=1793821500
same_oepnv "oepnv tile" "$CSV" -v view=home -v epoch=1793821500
same_oepnv "oepnv stale" "$CSV" -v view=oepnv -v epoch=1793821500 -v oepnv_stale=1
same_oepnv "oepnv no weather" "$CSV.empty" -v view=oepnv -v epoch=1793821500
# Direction filters on the home tile: ASCII and umlaut headsign substrings must
# match identically on host and busybox awk (tolower is byte-wise on busybox).
same_oepnv "oepnv tile filter ascii" "$CSV" -v view=home -v epoch=1793821500 -v oepnv_filter_tram="nordstadt"
same_oepnv "oepnv tile filter umlaut" "$CSV" -v view=home -v epoch=1793821500 -v oepnv_filter_tram="über"
same_oepnv "oepnv tile filter none" "$CSV" -v view=home -v epoch=1793821500 -v oepnv_filter_tram="Gibtsnicht"
rm -f "$CSV" "$CSV.cold" "$CSV.empty" "$DATES" "$DATES_UMLAUT" "$MUELL" "$AIR" "$NAS" "$OEPNV"
[ $fail = 0 ] && echo ok || exit 1
