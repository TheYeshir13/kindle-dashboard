#!/bin/sh
# Generates dashboard preview HTML at the repo root from synthetic fixtures.
# No local config, dates, calendar or weather file is read.
# Usage: sh preview-fixtures.sh && sh preview-views.sh
cd "$(dirname "$0")" || exit 1
R=extensions/dashboard/render.awk
DATES=$(mktemp)
MUELL=$(mktemp)
trap 'rm -f "$DATES" "$MUELL"' 0
cat > "$DATES" <<'EOF'
2027-10-02,Beispieltermin
03-13,Jahrestag
EOF
# Synthetic waste calendar; these are example entries, not a real schedule.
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
DTSTART:20261119T230000Z
SUMMARY:Papier
END:VEVENT
BEGIN:VEVENT
DTSTART;VALUE=DATE:20270115
SUMMARY:Christbaumabfuhr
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
# python3 everywhere except Windows Git Bash, where python3 may be a Store stub
for PY in python3 python py; do "$PY" -c "" >/dev/null 2>&1 && break; done
awk -v place=Beispielstadt -v batt=87 -v utc=1800 -v epoch=1793821500 -v view=home -v dates_file="$DATES" -v muell_file="$MUELL" \
    -f "$R" preview-weather.csv "$DATES" "$MUELL" \
    | "$PY" tools/preview.py > preview-home.html
# Same home view with both optional third-row tiles enabled (synthetic
# preview-air.csv / preview-nas.txt from preview-fixtures.sh).
awk -v place=Beispielstadt -v batt=87 -v utc=1800 -v epoch=1793821500 -v view=home -v dates_file="$DATES" -v muell_file="$MUELL" \
    -v air_file=preview-air.csv -v air_on=1 \
    -v nas_file=preview-nas.txt -v nas_on=1 -v nas_label=NAS -v nas_stale=0 \
    -f "$R" preview-weather.csv "$DATES" "$MUELL" preview-air.csv preview-nas.txt \
    | "$PY" tools/preview.py > preview-home-air.html
# ÖPNV detail view (own view, opened from the home tile) and home with the
# ÖPNV tile in the left third-row slot (slot priority ÖPNV > Luft > NAS).
# The home preview sets direction filters so the tile shows the SECOND
# departure per stop (Nordstadt / Südviertel) — the detail view stays unfiltered.
awk -v place=Beispielstadt -v batt=87 -v utc=1800 -v epoch=1793821500 -v view=oepnv \
    -v oepnv_file=preview-oepnv.txt -v oepnv_on=1 -v oepnv_stale=0 \
    -f "$R" preview-weather.csv preview-oepnv.txt \
    | "$PY" tools/preview.py > preview-oepnv.html
awk -v place=Beispielstadt -v batt=87 -v utc=1800 -v epoch=1793821500 -v view=home -v dates_file="$DATES" -v muell_file="$MUELL" \
    -v oepnv_file=preview-oepnv.txt -v oepnv_on=1 -v oepnv_stale=0 \
    -v oepnv_filter_tram="Nordstadt" -v oepnv_filter_bus="Südviertel" \
    -v air_file=preview-air.csv -v air_on=1 \
    -v nas_file=preview-nas.txt -v nas_on=1 -v nas_label=NAS -v nas_stale=0 \
    -f "$R" preview-weather.csv "$DATES" "$MUELL" preview-oepnv.txt preview-air.csv preview-nas.txt \
    | "$PY" tools/preview.py > preview-home-oepnv.html
awk -v place=Beispielstadt -v batt=87 -v utc=1800 -v epoch=1793821500 -v view=muell -v mw=0 -v dates_file="$DATES" -v muell_file="$MUELL" \
    -f "$R" preview-weather.csv "$DATES" "$MUELL" \
    | "$PY" tools/preview.py > preview-muell.html
awk -v place=Beispielstadt -v batt=87 -v utc=1800 -v epoch=1793821500 -v view=today -v dates_file="$DATES" \
    -f "$R" preview-weather.csv "$DATES" \
    | "$PY" tools/preview.py > preview-today.html
awk -v place=Beispielstadt -v batt=87 -v utc=1800 -v epoch=1793821500 -v view=10d -v dates_file="$DATES" \
    -f "$R" preview-weather.csv "$DATES" \
    | "$PY" tools/preview.py > preview-10d.html
printf '' | awk -v place=Beispielstadt -v batt=87 -v epoch=1793821500 -v view=home -v dates_file="$DATES" \
    -f "$R" - "$DATES" \
    | "$PY" tools/preview.py > preview-empty.html
echo "wrote preview-home.html preview-home-air.html preview-home-oepnv.html preview-oepnv.html preview-muell.html preview-today.html preview-10d.html preview-empty.html"
