#!/bin/sh
# Host-side check of render.awk against fixed synthetic fixtures.
# Usage: sh extensions/dashboard/check.sh
cd "$(dirname "$0")" || exit 1
fixture() {
    printf 'latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation\r\n49.0,10.0,181.0,3600,Europe/Berlin,GMT+1\r\n\r\n'
    printf 'time,temperature_2m (C),weather_code (wmo code),relative_humidity_2m (%%),is_day (),apparent_temperature (C),wind_speed_10m (km/h)\n2026-11-04T20:45,7.6,61,80,0,4.6,12.4\n\n'
    printf 'time,temperature_2m (C),weather_code (wmo code),precipitation_probability (%%),is_day ()\n'
    awk 'BEGIN { for (h = 0; h < 96; h++) printf "2026-11-%02dT%02d:00,-3.6,999,,%d\n", 4 + int(h / 24), h % 24, (h % 24 >= 7 && h % 24 < 17) }'
    printf '\ntime,weather_code (wmo code),temperature_2m_max (C),temperature_2m_min (C),precipitation_probability_max (%%),precipitation_sum (mm),sunrise (iso8601),sunset (iso8601),uv_index_max (),sunshine_duration (s)\n'
    printf '2026-11-04,3,9.0,2.0,40,0.3,2026-11-04T06:45,2026-11-04T16:31,2.4,28800\n2026-11-05,0,11.0,3.0,0,0.0,,,0.8,15000\n'
    awk 'BEGIN { for (d = 6; d <= 13; d++) printf "2026-11-%02d,63,12.0,5.0,37,16.2,,,1.5,20000\n", d }'
}
render() { awk -v place=Beispielstadt -v batt=87 "$@" -f render.awk; }
home=$(fixture | render -v stale=0 -v utc=1952 -v view=home)
today=$(fixture | render -v stale=0 -v utc=1952 -v view=today)
cold=$(fixture | sed "s/T20:45,7.6/T20:45,-12.3/" | render -v utc=1952 -v view=home)
offline=$(fixture | render -v stale=1 -v utc=1952 -v view=home)
lowbatt=$(fixture | render -v utc=1952 -v batt=15 -v view=home)
fail=0
# The device's busybox awk aborts on joining a variable and a parenthesised
# expression as `name (expr)`, and no host awk catches it: GNU and Mac awk
# accept the join, and modern busybox-w32 does too. So lint render.awk for the
# pattern outside comments: calls and keywords there are written without the space.
bad=$(sed 's/#.*//' render.awk | awk '
    { while (match($0, /[A-Za-z_][A-Za-z0-9_]* \(/)) {
        w = substr($0, RSTART, RLENGTH - 2)
        if (w != "if" && w != "for" && w != "while" && w != "in" && w != "return" && \
            w != "function" && w != "print" && w != "printf" && w != "getline" && w != "delete")
            print "busybox would read \"" w " (\" as a function call"
        $0 = substr($0, RSTART + RLENGTH)
    } }')
[ -z "$bad" ] || { printf '%s\n' "$bad"; fail=1; }
expect() { printf '%s\n' "$1" | grep -qF -- "$2" || { echo "missing: $2"; fail=1; }; }
absent() { if printf '%s\n' "$1" | grep -qF -- "$2"; then echo "unexpected: $2"; fail=1; fi; }
# Header, shared by all views.
expect "$home" "T|B|40|36|536|29||Beispielstadt"
expect "$home" "||87%"
expect "$home" "R|881|43|37|16|B"            # 87% of the 43 px battery bar
expect "$home" "R|36|87|1000|2|B"           # rule below the place/update row
expect "$home" "|g|Aktualisiert 20:52"      # device UTC 19:52 + 3600 s
# Home: weather tile (left) and date tile (right), two framed 490 px tiles at y=110.
expect "$home" "R|36|110|490|510|B"         # weather tile frame
expect "$home" "R|40|114|482|502|W"
expect "$home" "R|546|110|490|510|B"        # date tile frame
expect "$home" "R|550|114|482|502|W"
expect "$home" "T|B|150|327|566|176||8°"    # 7.6 rounds up; icon + temp centred in the weather tile
expect "$home" "I|rain-216|91|136"          # current code 61
expect "$home" "T|R|38|56|566|362|c|Regen"
expect "$home" "|cg|Gefühlt 5° · Luftfeuchte 80%"
expect "$home" "Heute 9° / 2°"
expect "$home" "|cg|40% Regen · 12 km/h"
expect "$home" "Morgen 11° / 3° · 0% Regen" # tomorrow uses tomorrow's values
expect "$cold" "T|B|113|293|566|193||-12°"  # shrinks to fit beside the icon
expect "$offline" "T|B|32|590|214|34||Offline · 20:52"
expect "$lowbatt" "T|B|32|943|36|34||15%"   # low battery in bold
# Date tile: weekday on top, then the big day number, month/year, sunrise/sunset
# and the next holiday (reads as "Mittwoch, 4. November").
expect "$home" "T|R|46|566|56|136|c|Mittwoch"  # weekday above the day number
expect "$home" "T|B|200|566|56|196|c|4"
expect "$home" "T|B|48|566|56|446|c|November 2026"
expect "$home" "|cg|Aufgang 06:45 · Untergang 16:31"
expect "$home" "T|R|28|566|56|558|cg|Weihnachten · in 51 Tagen"  # next holiday integrated
# Compact countdown tile (left cell of the second row): frame + empty state
# without dates.txt. No title — big day count and "Tage bis <event>" only.
expect "$home" "R|36|640|490|320|B"
expect "$home" "R|40|644|482|312|W"
expect "$home" "T|R|30|56|566|760|cg|Keine Termine eingetragen"
# Home has no navigation row and no hourly rows.
absent "$home" "‹ Übersicht"
absent "$home" "R|36|720|1000|2|B"
absent "$home" "R|36|1268|1000|2|B"
absent "$home" "|cg|21:00"
# Today detail view: navigation row, then ONE full-width weather tile (y=190)
# with every detail inside — icon and temperature in the left half, one line per
# information in the right half — then two hourly rows of 7 slots (14 h ahead, 1-h steps).
# No date tile and no separate detail lines: each information appears once.
expect "$today" "T|B|38|36|772|109||‹ Übersicht"  # back link, left zone of the nav band
expect "$today" "T|B|40|300|404|109|c|Heute"       # active tab is bold
expect "$today" "T|R|40|668|36|109|cg|10 Tage"     # inactive tab is grey
expect "$today" "R|359|163|250|7|B"                # underline under the active tab
expect "$today" "R|36|170|1000|2|B"                # rule below the navigation row
expect "$today" "R|36|190|1000|510|B"              # full-width weather tile frame
expect "$today" "R|40|194|992|502|W"
expect "$today" "I|rain-216|91|337"                # icon vertically centred in the left half
expect "$today" "T|B|150|327|566|377||8°"          # temperature beside it
expect "$today" "T|R|38|546|56|270||Regen"         # right half: condition
expect "$today" "T|R|28|546|56|335|g|Gefühlt 5° · Luftfeuchte 80%"
expect "$today" "T|R|28|546|56|395|g|Wind 12 km/h · Regen 40%"
expect "$today" "T|B|34|546|56|455||Heute 9° / 2°"
expect "$today" "T|R|28|546|56|515|g|Aufgang 06:45 · Untergang 16:31"
expect "$today" "T|R|28|546|56|575|g|Morgen 11° / 3° · 0% Regen"
absent "$today" "R|546|190|490|510|B"              # no date tile on today
absent "$today" "Mittwoch"                         # no weekday either
absent "$today" "T|B|200|"                         # no big day number
# Hourly row 1 (rule y=720): 1-h steps, first slot after 20:45.
expect "$today" "R|36|720|1000|2|B"
expect "$today" "T|R|32|36|893|740|cg|21:00"
expect "$today" "T|R|32|322|607|740|cg|23:00"      # col 2: last hour before midnight
expect "$today" "T|R|32|465|464|740|cg|00:00"      # col 3: day change inside the row
expect "$today" "I|storm-86|65|784"                # unknown codes >= 95 count as storms
expect "$today" "T|B|43|36|893|878|c|-4°"          # negative temperatures round away from zero
expect "$today" "|cg|-"                            # missing rain chance
# Hourly row 2 (rule y=994): continues at 04:00, last slot 10:00 (14 h ahead).
expect "$today" "R|36|994|1000|2|B"
expect "$today" "T|R|32|36|893|1014|cg|04:00"
expect "$today" "T|R|32|894|35|1014|cg|10:00"      # last slot (s=13) on 5 Nov 10:00
[ "$(printf '%s\n' "$today" | grep -c '^I|storm-86')" = 14 ] || { echo "today should have 14 hourly slots"; fail=1; }
# Reserved lower area on today: three small info tiles with dynamic icons
# (UV index, sunshine hours, moon phase). 2026-11-04 = abnehmender Halbmond
# (moonphase-6); UV 2.4 rounds to 2 -> level uv-0; 28800 s -> Sonne 8,0 h.
expect "$today" "R|36|1260|320|176|B"               # UV tile frame
expect "$today" "R|39|1263|314|170|W"
expect "$today" "I|uv-0-86|153|1274"
expect "$today" "T|R|30|48|728|1372|c|UV-Index 2"
expect "$today" "R|376|1260|320|176|B"              # sunshine tile frame
expect "$today" "I|sunshine-86|493|1274"
expect "$today" "T|R|30|388|388|1372|c|Sonne 8,0 h"
expect "$today" "R|716|1260|320|176|B"              # moon tile frame
expect "$today" "I|moonphase-6-86|833|1274"
expect "$today" "T|R|24|728|48|1372|c|abnehmender Halbmond"
absent "$today" "R|36|640|490|320|B"               # no countdown tile on today
absent "$today" "Keine Termine"
week=$(fixture | render -v stale=0 -v utc=1952 -v view=10d)
expect "$week" "T|B|38|36|772|109||‹ Übersicht"
expect "$week" "T|R|40|300|404|109|cg|Heute"
expect "$week" "T|B|40|668|36|109|c|10 Tage"
expect "$week" "R|727|163|250|7|B"
expect "$week" "|Heute"
expect "$week" "|g|Do"                    # 5 November
expect "$week" "|g|Fr"
expect "$week" "I|dots-2|"                 # 40% and 37% -> two dots
expect "$week" "I|dots-0|"                 # 0%
expect "$week" "|g|<1 mm"
expect "$week" "|g|trocken"
expect "$week" "|g|16 mm"
expect "$week" "R|775|237|143|11|GRAYD"      # range track on the first row
expect "$week" "R|775|237|100|11|B"          # today 2-9 within the 10 days' 2-12
[ "$(printf '%s\n' "$week" | grep -c '^I|dots-')" = 10 ] || { echo "10d view should have 10 rows"; fail=1; }
case "$week" in *Morgen*) echo "10d view drew the today content"; fail=1 ;; esac
# Empty states: the weather tile carries the message on home, the detail views
# keep the navigation row so the way back stays visible.
empty_home=$(printf '' | render -v view=home -v epoch=1793821500)
expect "$empty_home" "||Beispielstadt"             # the place name is the way Home
expect "$empty_home" "R|36|110|490|510|B"
expect "$empty_home" "T|B|36|56|566|310|c|Noch keine Wetterdaten"
expect "$empty_home" "Erscheinen nach der ersten"
expect "$empty_home" "Aktualisierung über WLAN."
expect "$empty_home" "T|B|200|566|56|196|c|4"   # the date still works from the clock
expect "$empty_home" "T|R|46|566|56|136|c|Mittwoch"
expect "$empty_home" "November 2026"
expect "$empty_home" "T|R|28|566|56|558|cg|Weihnachten · in 51 Tagen"  # holidays need no weather
expect "$empty_home" "R|36|640|490|320|B"
expect "$empty_home" "T|R|30|56|566|760|cg|Keine Termine eingetragen"
absent "$empty_home" "Aktualisiert"
absent "$empty_home" "Aufgang"
empty_today=$(printf '' | render -v view=today -v epoch=1793821500)
expect "$empty_today" "T|B|38|36|772|109||‹ Übersicht"
expect "$empty_today" "T|B|50|36|36|220||Noch keine Wetterdaten"
expect "$empty_today" "Erscheinen nach der ersten Aktualisierung über WLAN."
absent "$empty_today" "R|36|720|1000|2|B"
absent "$empty_today" "R|36|190|1000|510|B"
empty_noepoch=$(printf '' | render -v view=home)
expect "$empty_noepoch" "R|36|110|490|510|B"
expect "$empty_noepoch" "R|36|640|490|320|B"
absent "$empty_noepoch" "T|B|200|"          # no derivable date: tiles stay empty frames
absent "$empty_noepoch" "Keine Termine"

# Local holidays and optional date entries. Every fixture below is synthetic;
# no local dates, calendar, config or weather file is read.
DATE_DIR=$(mktemp -d)
fixture > "$DATE_DIR/weather.csv"
cat > "$DATE_DIR/dates.txt" <<'EOF'
# comment and invalid rows are ignored
2027-10-02,Beispieltermin
11-04,Jahrestag
2026-11-03,Vergangen
02-29,Schalttag
2027-02-30,Ungültig
EOF
date_render() {
    awk -v place=Beispielstadt -v batt=87 -v dates_file="$DATE_DIR/dates.txt" "$@" \
        -f render.awk "$DATE_DIR/weather.csv" "$DATE_DIR/dates.txt"
}
# Countdown tile shows ONE countdown at a time; cd wraps modulo the count (3 valid
# events here: Jahrestag heute, Beispieltermin in 332, Schalttag in 482 Tagen).
dates=$(date_render -v view=home -v epoch=1793821500)  # 2026-11-04, UTC+1, cd=0
expect "$dates" "T|R|28|566|56|558|cg|Weihnachten · in 51 Tagen"
expect "$dates" "T|B|110|56|566|692|c|Heute"          # day count 0 -> big "Heute"
expect "$dates" "T|R|34|56|566|862|cg|Jahrestag"      # below: the event name
expect "$dates" "R|255|924|12|12|B"                   # pager dots: 3, first active
expect "$dates" "R|275|924|12|12|GRAYA"
expect "$dates" "R|295|924|12|12|GRAYA"
absent "$dates" "Beispieltermin"                      # only one countdown visible
cd1=$(date_render -v view=home -v epoch=1793821500 -v cd=1)
expect "$cd1" "T|B|150|56|566|668|c|332"              # big day count
expect "$cd1" "T|R|34|56|566|862|cg|Tage bis Beispieltermin"  # long text shrinks to fit
expect "$cd1" "R|275|924|12|12|B"                     # second dot active
cd2=$(date_render -v view=home -v epoch=1793821500 -v cd=2)
expect "$cd2" "T|B|150|56|566|668|c|482"
expect "$cd2" "T|R|34|56|566|862|cg|Tage bis Schalttag"
expect "$cd2" "R|295|924|12|12|B"                     # third dot active
cdwrap=$(date_render -v view=home -v epoch=1793821500 -v cd=-1)
expect "$cdwrap" "T|B|150|56|566|668|c|482"           # negative index wraps to the last
cdmod=$(date_render -v view=home -v epoch=1793821500 -v cd=5)
expect "$cdmod" "T|B|150|56|566|668|c|482"            # 5 mod 3 = 2 -> last countdown
# Umlaut event names: the subtitle uses a FIXED 34 px, because length() counts
# UTF-8 characters on some host awks but bytes on the Kindle's busybox and a
# length()-based size would differ between device and host (umlaut rule).
cat > "$DATE_DIR/dates_umlaut.txt" <<'EOF'
2027-10-02,Geburtstag Müller
EOF
umlaut=$(awk -v place=Beispielstadt -v batt=87 -v dates_file="$DATE_DIR/dates_umlaut.txt" \
    -v view=home -v epoch=1793821500 \
    -f render.awk "$DATE_DIR/weather.csv" "$DATE_DIR/dates_umlaut.txt")
expect "$umlaut" "T|R|34|56|566|862|cg|Tage bis Geburtstag Müller"
case "$dates$cd1$cd2" in *Vergangen*|*Ungültig*) echo "past or invalid date was rendered"; fail=1 ;; esac
easter=$(date_render -v view=home -v epoch=1775214000)  # 2026-04-03, UTC+1
expect "$easter" "T|B|28|566|56|558|c|Heute: Karfreitag"
christmas=$(date_render -v view=home -v epoch=1798196400)  # 2026-12-25, UTC+1
expect "$christmas" "T|B|28|566|56|558|c|Heute: Weihnachten"
: > "$DATE_DIR/empty.csv"
empty_with_dates=$(awk -v dates_file="$DATE_DIR/dates.txt" -v epoch=1793821500 -v view=home \
    -f render.awk "$DATE_DIR/empty.csv" "$DATE_DIR/dates.txt")
expect "$empty_with_dates" "Noch keine Wetterdaten"
expect "$empty_with_dates" "T|B|110|56|566|692|c|Heute"        # countdowns need no weather
expect "$empty_with_dates" "T|R|34|56|566|862|cg|Jahrestag"
expect "$empty_with_dates" "Weihnachten · in 51 Tagen"

# Waste calendar tile (home, right cell of the second row): third input via
# FILENAME, local dates via the Europe/Berlin offset (winter AND summer time),
# same-day fractions grouped, past appointments hidden. The tile shows up to
# FOUR lines at 34 px, one line per fraction with the date repeated on every
# line; times are not printed.
# 20261015T230000Z -> 16.10.2026 (past), 20261105T230000Z -> 06.11.2026,
# 20261119T230000Z -> 20.11.2026, 20270115 (all-day) -> 15.01.2027
# (Christbaumabfuhr: tests the fixed short-title mapping to "Christbaum"),
# 20270325T073000Z -> 25.03.2027 08:30 local (MEZ, real time),
# 20270330T220000Z -> 31.03.2027 (MESZ, all-day).
cat > "$DATE_DIR/muell.ics" <<'EOF'
BEGIN:VCALENDAR
BEGIN:VEVENT
DTSTART:20261015T230000Z
SUMMARY:Gelber Sack
END:VEVENT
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
muell=$(awk -v place=Beispielstadt -v batt=87 -v view=home -v epoch=1793821500 \
    -v dates_file="$DATE_DIR/dates.txt" -v muell_file="$DATE_DIR/muell.ics" \
    -f render.awk "$DATE_DIR/weather.csv" "$DATE_DIR/dates.txt" "$DATE_DIR/muell.ics")
expect "$muell" "R|546|640|490|320|B"
expect "$muell" "R|550|644|482|312|W"
expect "$muell" "I|wastebin-48|566|652"       # bin icon left of the title
expect "$muell" "T|B|44|626|44|654||Abfall"   # title 44 px (stood out too little at 34)
expect "$muell" "R|562|708|458|3|B"           # rule under the title row
expect "$muell" "I|wrest-40|562|717"               # line symbol (40 px, vertically centered)
expect "$muell" "T|R|34|608|44|720||06.11. Restmüll"   # one line per fraction, text right of icon
expect "$muell" "I|wbio-40|562|763"
expect "$muell" "T|R|34|608|44|766||06.11. Bioabfall"  # date repeated on every line
expect "$muell" "I|wpap-40|562|809"
expect "$muell" "T|R|34|608|44|812||20.11. Papier"
expect "$muell" "I|wbaum-40|562|855"
expect "$muell" "T|R|34|608|44|858||15.01.2027 Christbaum"  # fixed short title (parser mapping)
absent "$muell" "Christbaumabfuhr"                        # long form is never rendered
expect "$muell" "T|R|26|562|44|912|g|Daten bis 31.03.2027"  # footer 26 px
absent "$muell" "16.10. Gelber Sack"        # past appointment stays hidden
absent "$muell" "Wertstoffmobil"             # beyond the 4-line cap
absent "$muell" "31.03.2027 Restmüll"       # beyond the 4-line cap either
: > "$DATE_DIR/muell_empty.ics"
muell_empty=$(awk -v place=Beispielstadt -v view=home -v epoch=1793821500 \
    -v dates_file="$DATE_DIR/dates.txt" -v muell_file="$DATE_DIR/muell_empty.ics" \
    -f render.awk "$DATE_DIR/weather.csv" "$DATE_DIR/dates.txt" "$DATE_DIR/muell_empty.ics")
expect "$muell_empty" "Update nötig"
expect "$muell_empty" "muell.ics fehlt oder ist leer"
muell_old=$(awk -v place=Beispielstadt -v view=home -v epoch=1843473600 \
    -v dates_file="$DATE_DIR/dates.txt" -v muell_file="$DATE_DIR/muell.ics" \
    -f render.awk "$DATE_DIR/weather.csv" "$DATE_DIR/dates.txt" "$DATE_DIR/muell.ics")
expect "$muell_old" "Update nötig"          # 01.06.2028: all appointments past
expect "$muell_old" "Keine künftigen Termine"
expect "$muell_old" "Daten bis 31.03.2027"
# Timed events: the time is no longer printed on the tile (fixed rule, keeps
# long lines inside the frame at 36 px); grouping still uses date+time.
# 20261110T073000Z -> 10.11.2026 08:30 local (MEZ).
cat > "$DATE_DIR/muell_time.ics" <<'EOF'
BEGIN:VCALENDAR
BEGIN:VEVENT
DTSTART:20261110T073000Z
SUMMARY:Wertstoffmobil
END:VEVENT
END:VCALENDAR
EOF
muell_time=$(awk -v place=Beispielstadt -v batt=87 -v view=home -v epoch=1793821500 \
    -v dates_file="$DATE_DIR/dates.txt" -v muell_file="$DATE_DIR/muell_time.ics" \
    -f render.awk "$DATE_DIR/weather.csv" "$DATE_DIR/dates.txt" "$DATE_DIR/muell_time.ics")
expect "$muell_time" "I|wwert-40|562|717"               # symbol on home lines too
expect "$muell_time" "T|R|34|608|44|720||10.11. Wertstoffmobil"  # date + title, no time
absent "$muell_time" "08:30"
expect "$muell_time" "Daten bis 10.11.2026"
# Waste detail view (muell): wall-calendar MONTH GRID,
# weekday columns Mo..So, day cells with day number + up to 3 fraction
# SYMBOL+TEXT rows (32 px icon + 24 px label from tools/make_icons.py, text
# fallback for unknown titles), icon legend below. ALL events of the file
# (incl. past, rendered grey), mw = month offset relative to the current month, wraps modulo the month
# count. Needs no weather data. Fixture months: 2026-10 (1 past event),
# 2026-11 (3), 2027-01 (1), 2027-03 (2) -> n = 4, today 2026-11-04 (Wed)
# -> current month index 2. Grid geometry: cols x = 36 + 142*c, rows
# y = 250 + 160*r; November 2026 starts on a Sunday (w1=6) -> 6 rows.
muellview() {
    awk -v place=Beispielstadt -v batt=87 -v view=muell -v epoch=1793821500 -v mw="$1" \
        -v dates_file="$DATE_DIR/dates.txt" -v muell_file="$2" \
        -f render.awk "$3" "$DATE_DIR/dates.txt" "$2"
}
mv0=$(muellview 0 "$DATE_DIR/muell.ics" "$DATE_DIR/weather.csv")
expect "$mv0" "T|B|38|36|772|109||‹ Übersicht"   # back link, same zone as other views
expect "$mv0" "R|36|170|1000|2|B"                # rule below the nav row
expect "$mv0" "|November 2026"                   # current month on entry (mw=0)
expect "$mv0" "|2 / 4"                           # page indicator
expect "$mv0" "T|B|30|36|894|200|c|Mo"           # weekday header, first column
expect "$mv0" "T|B|30|746|184|200|cg|Sa"         # weekend columns grey
expect "$mv0" "T|B|30|888|42|200|cg|So"
expect "$mv0" "R|36|244|994|2|B"                 # rule under the weekday header
expect "$mv0" "R|178|250|2|960|GRAYA"            # grid lines (6 rows -> 960 px)
expect "$mv0" "R|888|250|2|960|GRAYA"
expect "$mv0" "R|36|410|994|2|GRAYA"
expect "$mv0" "R|36|1050|994|2|GRAYA"
expect "$mv0" "T|R|34|896|50|256|g|1"            # Nov 1: Sunday cell, past -> grey
expect "$mv0" "T|B|34|328|618|416||4"            # Nov 4 = today: bold ...
expect "$mv0" "R|328|450|40|4|B"                 # ... with a bar under the number
expect "$mv0" "T|B|34|612|334|416||6"            # Nov 6 (Fri): future -> bold
expect "$mv0" "I|wrest-32|612|462"               # fraction rows: 32 px symbol ...
expect "$mv0" "T|R|24|649|334|466||Rest"         # ... plus short text label
expect "$mv0" "I|wbio-32|612|496"
expect "$mv0" "T|R|24|649|334|500||Bio"
expect "$mv0" "T|B|34|612|334|736||20"           # Nov 20 (Fri, row 4)
expect "$mv0" "I|wpap-32|612|782"
expect "$mv0" "T|R|24|649|334|786||Pap"
expect "$mv0" "I|wrest-40|56|1240"               # legend: icon + name pairs
expect "$mv0" "T|R|26|104|56|1248|g|Restmüll"
expect "$mv0" "I|wgelb-40|56|1292"
expect "$mv0" "T|R|26|104|56|1300|g|Gelber Sack"
absent "$mv0" "|Oktober 2026"                    # other month titles stay hidden
absent "$mv0" "|Januar 2027"
mv1=$(muellview 1 "$DATE_DIR/muell.ics" "$DATE_DIR/weather.csv")
expect "$mv1" "|Januar 2027"                     # Jan 2027 starts on a Friday -> 5 rows
expect "$mv1" "|3 / 4"
expect "$mv1" "R|178|250|2|800|GRAYA"            # 5 rows -> 800 px
expect "$mv1" "T|B|34|612|334|576||15"           # Jan 15 (Fri, row 3)
expect "$mv1" "I|wbaum-32|612|622"               # symbol + label mapping applies here too
expect "$mv1" "T|R|24|649|334|626||Baum"
expect "$mv1" "I|wrest-40|56|1080"               # legend moves up with fewer rows
mvm1=$(muellview -1 "$DATE_DIR/muell.ics" "$DATE_DIR/weather.csv")
expect "$mvm1" "|Oktober 2026"                   # past months are shown too
expect "$mvm1" "|1 / 4"
expect "$mvm1" "T|R|34|612|334|576|g|16"         # Oct 16: past -> grey day ...
expect "$mvm1" "I|wgelb-32|612|622"              # ... symbol (icons stay black)
expect "$mvm1" "T|R|24|649|334|626|g|Gelb"       # ... and grey label
mvwrap=$(muellview 4 "$DATE_DIR/muell.ics" "$DATE_DIR/weather.csv")
expect "$mvwrap" "|November 2026"                # offset 4 mod 4 wraps back to current
mvback=$(muellview -2 "$DATE_DIR/muell.ics" "$DATE_DIR/weather.csv")
expect "$mvback" "|März 2027"                    # negative offset wraps to the last month
expect "$mvback" "|4 / 4"
expect "$mvback" "T|B|34|470|476|736||25"        # Mar 25 (Thu, row 4)
expect "$mvback" "I|wwert-32|470|782"
expect "$mvback" "T|R|24|507|476|786||Wert"
expect "$mvback" "T|B|34|328|618|896||31"        # Mar 31 (Tue, row 5)
expect "$mvback" "I|wrest-32|328|942"
expect "$mvback" "T|R|24|365|618|946||Rest"
# The view needs no weather data: an empty weather.csv still shows the grid.
mv_nw=$(muellview 0 "$DATE_DIR/muell.ics" "$DATE_DIR/empty.csv")
expect "$mv_nw" "I|wrest-32|612|462"
# Empty waste file: nav row stays (way back), update hint instead of a grid.
mv_none=$(muellview 0 "$DATE_DIR/muell_empty.ics" "$DATE_DIR/weather.csv")
expect "$mv_none" "T|B|38|36|772|109||‹ Übersicht"
expect "$mv_none" "Update nötig"
expect "$mv_none" "muell.ics fehlt oder ist leer"
# Stress: a month with 14 appointments (the real monthly maximum) must fit.
{
    echo "BEGIN:VCALENDAR"
    d=1
    while [ "$d" -le 14 ]; do
        printf 'BEGIN:VEVENT\nDTSTART;VALUE=DATE:202703%02d\nSUMMARY:Restmüll\nEND:VEVENT\n' "$d"
        d=$((d + 1))
    done
    echo "END:VCALENDAR"
} > "$DATE_DIR/muell_stress.ics"
mv_stress=$(muellview 0 "$DATE_DIR/muell_stress.ics" "$DATE_DIR/weather.csv")
expect "$mv_stress" "|März 2027"
expect "$mv_stress" "|1 / 1"
expect "$mv_stress" "T|B|34|896|50|416||14"       # Mar 14 (Sat, row 2)
expect "$mv_stress" "I|wrest-32|896|462"
expect "$mv_stress" "T|R|24|933|50|466||Rest"

# Optional third row on home: air-quality tile (left) and NAS status tile
# (right), both config-gated (air_on/nas_on) and without tap zones. Synthetic
# fixtures: air.csv mirrors the Open-Meteo air-quality CSV shape (meta,
# current, hourly pollen), nas.txt the loop.sh "stand," marker + endpoint text.
# epoch 1793821500 = 2026-11-04 20:45 local (UTC+1 from the weather meta).
cat > "$DATE_DIR/air.csv" <<'EOF'
latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation
49.0,10.0,181.0,3600,Europe/Berlin,GMT+1

time,european_aqi (EAQI),pm2_5 (μg/m³)
2026-11-04T20:00,20,3.7

time,birch_pollen (grains/m³),grass_pollen (grains/m³),alder_pollen (grains/m³)
2026-11-04T00:00,0.0,0.0,0.0
2026-11-04T12:00,12.4,7.7,3.2
2026-11-04T13:00,8.1,2.0,1.0
2026-11-05T00:00,30.0,5.0,0.0
EOF
air_render() {
    awk -v place=Beispielstadt -v batt=87 -v view=home -v epoch=1793821500 \
        -v air_file="$1" -v air_on="${2:-1}" \
        -f render.awk "$DATE_DIR/weather.csv" "$1"
}
airhome=$(air_render "$DATE_DIR/air.csv")
expect "$airhome" "R|36|980|490|380|B"           # air tile frame (third row left)
expect "$airhome" "R|40|984|482|372|W"
expect "$airhome" "T|B|44|56|566|994||Luftqualität"
expect "$airhome" "R|52|1048|458|3|B"            # rule under the title row
expect "$airhome" "T|B|100|56|566|1060|c|20"     # big EAQI number
expect "$airhome" "T|R|34|56|566|1186|cg|gut"    # band word (0-20)
expect "$airhome" "T|R|28|56|566|1236|cg|PM2,5 3,7 µg/m³"
# Pollen: today's maxima only (the 2026-11-05 row is ignored); of the three
# types above 0 the smallest (Erle 3) is dropped so the line stays in frame.
expect "$airhome" "T|R|26|56|566|1274|cg|Pollen: Birke 12 · Gräser 8"
expect "$airhome" "T|R|26|56|566|1310|g|Daten von heute"
absent "$airhome" "R|546|980|490|380|B"          # no NAS tile without nas_on
# Band words at the EEA edges (0-20 gut, 20-40 mäßig, 40-60 erhöht,
# 60-80 schlecht, 80-100 sehr schlecht, above extrem schlecht).
for band in 40:mäßig 45:erhöht 80:schlecht 95:sehr\ schlecht 150:extrem\ schlecht; do
    v=${band%%:*}; w=${band#*:}
    sed "s/T20:00,20,3.7/T20:00,$v,3.7/" "$DATE_DIR/air.csv" > "$DATE_DIR/air_band.csv"
    expect "$(air_render "$DATE_DIR/air_band.csv")" "T|R|34|56|566|1186|cg|$w"
done
# Pollen drop paths: with three types above 0 the smallest is dropped —
# first, middle or last position.
mkpollen() {  # $1..$3 = birch/grass/alder maxima on 2026-11-04
    sed -e "s/^2026-11-04T12:00,.*/2026-11-04T12:00,$1,$2,$3/" \
        -e "s/^2026-11-04T13:00,.*/2026-11-04T13:00,0.0,0.0,0.0/" \
        -e "s/^2026-11-05T00:00,.*/2026-11-05T00:00,0.0,0.0,0.0/" "$DATE_DIR/air.csv"
}
mkpollen 2.0 15.0 9.0 > "$DATE_DIR/air_dropfirst.csv"
expect "$(air_render "$DATE_DIR/air_dropfirst.csv")" "T|R|26|56|566|1274|cg|Pollen: Gräser 15 · Erle 9"
mkpollen 15.0 2.0 9.0 > "$DATE_DIR/air_dropmiddle.csv"
expect "$(air_render "$DATE_DIR/air_dropmiddle.csv")" "T|R|26|56|566|1274|cg|Pollen: Birke 15 · Erle 9"
mkpollen 0.0 0.0 0.0 > "$DATE_DIR/air_nopollen.csv"
airnp=$(air_render "$DATE_DIR/air_nopollen.csv")
absent "$airnp" "Pollen:"                        # all zero: no pollen line
expect "$airnp" "Daten von heute"
# Stale fetch (all rows from yesterday): footer names the data day, and no
# pollen line because no hourly row matches today.
sed -e 's/2026-11-04T20:00,20,3.7/2026-11-03T20:00,20,3.7/' \
    -e 's/^2026-11-04T/2026-11-03T/' \
    -e 's/^2026-11-05T00:00,30.0,5.0,0.0/2026-11-03T23:00,0.0,0.0,0.0/' \
    "$DATE_DIR/air.csv" > "$DATE_DIR/air_stale.csv"
airstale=$(air_render "$DATE_DIR/air_stale.csv")
expect "$airstale" "T|R|26|56|566|1310|g|Daten vom 03.11.2026"
absent "$airstale" "Pollen:"
# Empty file: frame + empty state; disabled (air_on=0): no tile at all.
: > "$DATE_DIR/air_empty.csv"
airempty=$(air_render "$DATE_DIR/air_empty.csv")
expect "$airempty" "R|36|980|490|380|B"
expect "$airempty" "T|R|32|56|566|1072|g|Noch keine Daten"
expect "$airempty" "Erscheinen nach der ersten"
airoff=$(air_render "$DATE_DIR/air.csv" 0)
absent "$airoff" "R|36|980|490|380|B"
absent "$airoff" "Luftqualität"
# NAS status tile (third row right): big state word, up to two detail lines,
# footer with the local time of the last fetch (stand marker + weather offset).
printf 'stand,1952\nok\ntemp=41\nuptime=14d\n' > "$DATE_DIR/nas.txt"
nas_render() {
    awk -v place=Beispielstadt -v batt=87 -v view=home -v epoch=1793821500 \
        -v nas_file="$1" -v nas_on="${2:-1}" -v nas_label=NAS -v nas_stale="${3:-0}" \
        -f render.awk "$DATE_DIR/weather.csv" "$1"
}
nashome=$(nas_render "$DATE_DIR/nas.txt")
expect "$nashome" "R|36|980|490|380|B"           # NAS tile frame (only optional tile -> left slot)
expect "$nashome" "R|40|984|482|372|W"
expect "$nashome" "T|B|44|56|566|994||NAS"
expect "$nashome" "R|52|1048|458|3|B"
expect "$nashome" "T|B|100|56|566|1060|c|ok"     # big state word
expect "$nashome" "T|R|28|56|566|1186|cg|temp=41"   # detail lines
expect "$nashome" "T|R|28|56|566|1236|cg|uptime=14d"
expect "$nashome" "T|R|26|56|566|1310|cg|Stand 20:52"  # 19:52 UTC + 3600 s
absent "$nashome" "Luftqualität"                  # no air tile without air_on
nasoff=$(nas_render "$DATE_DIR/nas.txt" 1 1)
expect "$nasoff" "T|B|26|56|566|1310|c|Offline · Stand 20:52"  # last fetch failed
: > "$DATE_DIR/nas_empty.txt"
nasempty=$(nas_render "$DATE_DIR/nas_empty.txt")
expect "$nasempty" "R|36|980|490|380|B"
expect "$nasempty" "Noch keine Daten"
nasdisabled=$(nas_render "$DATE_DIR/nas.txt" 0)
absent "$nasdisabled" "R|36|980|490|380|B"
# More than two detail lines: only the first two are drawn.
printf 'stand,1952\nok\nzeile2\nzeile3\nzeile4\n' > "$DATE_DIR/nas_many.txt"
nasmany=$(nas_render "$DATE_DIR/nas_many.txt")
expect "$nasmany" "|cg|zeile2"
expect "$nasmany" "|cg|zeile3"
absent "$nasmany" "zeile4"
# Both tiles together (the layout the device draws when both are enabled).
bothhome=$(awk -v place=Beispielstadt -v batt=87 -v view=home -v epoch=1793821500 \
    -v air_file="$DATE_DIR/air.csv" -v air_on=1 \
    -v nas_file="$DATE_DIR/nas.txt" -v nas_on=1 -v nas_label=NAS -v nas_stale=0 \
    -f render.awk "$DATE_DIR/weather.csv" "$DATE_DIR/air.csv" "$DATE_DIR/nas.txt")
expect "$bothhome" "R|36|980|490|380|B"
expect "$bothhome" "R|546|980|490|380|B"

# ÖPNV departures (sixth input oepnv.txt): raw Transitous JSON per stop behind
# "stop,MODE,LABEL" markers, "stand,HHMM" first. Synthetic fixture modeled on
# the live API format (compact single-line JSON, stable field order): stop 1
# has a realtime on-time departure, a realtime +1, a plan-time one and a
# place.cancelled one (filtered); stop 2 has a plan-time one, a realtime +3
# and a tripCancelled one (filtered). epoch 1793821500 = 2026-11-04 20:45
# local (UTC+1 from the weather meta), so 19:55 UTC -> 20:55 local.
cat > "$DATE_DIR/oepnv.txt" <<'EOF'
stand,1952
stop,TRAM,Beispielhaltestelle · Tram
{"stopTimes":[{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:1","arrival":"2026-11-04T19:55:00Z","departure":"2026-11-04T19:55:00Z","scheduledArrival":"2026-11-04T19:55:00Z","scheduledDeparture":"2026-11-04T19:55:00Z","cancelled":false},"mode":"TRAM","realTime":true,"headsign":"Stadtmitte über Hauptbahnhof","tripFrom":{"name":"A","cancelled":false},"tripTo":{"name":"B","cancelled":false},"routeShortName":"1","displayName":"1","cancelled":false,"tripCancelled":false},{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:1","departure":"2026-11-04T20:05:00Z","scheduledDeparture":"2026-11-04T20:04:00Z","cancelled":false},"mode":"TRAM","realTime":true,"headsign":"Nordstadt","routeShortName":"1","displayName":"1","cancelled":false,"tripCancelled":false},{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:1","departure":"2026-11-04T20:20:00Z","scheduledDeparture":"2026-11-04T20:20:00Z","cancelled":false},"mode":"TRAM","realTime":false,"headsign":"Hauptbahnhof","routeShortName":"2","displayName":"2","cancelled":false,"tripCancelled":false},{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:1","departure":"2026-11-04T20:30:00Z","scheduledDeparture":"2026-11-04T20:30:00Z","cancelled":true},"mode":"TRAM","realTime":false,"headsign":"Ausgefallen","routeShortName":"2","displayName":"2","cancelled":false,"tripCancelled":false}],"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:1"}}
stop,BUS,Beispielhaltestelle · Bus
{"stopTimes":[{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:2","departure":"2026-11-04T20:12:00Z","scheduledDeparture":"2026-11-04T20:12:00Z","cancelled":false},"mode":"BUS","realTime":false,"headsign":"Hauptbahnhof ZOB","routeShortName":"7","displayName":"7","cancelled":false,"tripCancelled":false},{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:2","departure":"2026-11-04T20:44:00Z","scheduledDeparture":"2026-11-04T20:41:00Z","cancelled":false},"mode":"BUS","realTime":true,"headsign":"Südviertel","routeShortName":"7","displayName":"7","cancelled":false,"tripCancelled":false},{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:2","departure":"2026-11-04T21:03:00Z","scheduledDeparture":"2026-11-04T21:03:00Z","cancelled":false},"mode":"BUS","realTime":false,"headsign":"Gestrichen","routeShortName":"9","displayName":"9","cancelled":false,"tripCancelled":true}]}
EOF
oepnv_render() {  # $1 = view, $2 = oepnv file, $3 = oepnv_on, $4 = oepnv_stale, $5/$6 = direction filters
    awk -v place=Beispielstadt -v batt=87 -v view="$1" -v epoch=1793821500 \
        -v oepnv_file="$2" -v oepnv_on="${3:-1}" -v oepnv_stale="${4:-0}" \
        -v oepnv_filter_tram="${5:-}" -v oepnv_filter_bus="${6:-}" \
        -f render.awk "$DATE_DIR/weather.csv" "$2"
}
oeview=$(oepnv_render oepnv "$DATE_DIR/oepnv.txt")
# Own nav row (like the muell view): only the back link + rule, no weather tabs.
expect "$oeview" "T|B|38|36|772|109||‹ Übersicht"
expect "$oeview" "R|36|170|1000|2|B"
absent "$oeview" "T|R|40|300|527|109|cg|Heute"
absent "$oeview" "10 Tage"
absent "$oeview" "T|B|40|790|36|109|c|ÖPNV"
expect "$oeview" "T|B|44|36|700|200||Abfahrten"
expect "$oeview" "T|R|28|700|36|212|g|Stand 20:52"   # 19:52 UTC + 3600 s
# Stop 1 section: mode icon + title, rule, three rows (place.cancelled filtered)
expect "$oeview" "I|tram-48|36|256"
expect "$oeview" "T|B|36|96|36|262||Beispielhaltestelle · Tram"
expect "$oeview" "R|36|312|1000|2|B"
expect "$oeview" "T|B|44|56|900|336||1"               # line bold left
expect "$oeview" "T|R|34|140|262|344||Stadtmitte über Hauptbahnhof"
expect "$oeview" "R|826|352|14|14|B"                  # realtime dot
expect "$oeview" "T|B|44|852|90|336||20:55"           # 19:55 UTC -> 20:55 local, bold
expect "$oeview" "T|B|44|852|90|424||21:05"           # realtime +1 (row pitch 88)
expect "$oeview" "T|R|24|990|36|436|g|+1"             # delay = departure - scheduled
expect "$oeview" "T|R|44|852|90|512|g|21:20"          # plan time: grey, no dot
absent "$oeview" "R|826|528|14|14|B"                  # no dot on the plan row
absent "$oeview" "Ausgefallen"                        # place.cancelled filtered
# Stop 2 section at the fixed second position (ty=680)
expect "$oeview" "I|bus-48|36|674"
expect "$oeview" "T|B|36|96|36|680||Beispielhaltestelle · Bus"
expect "$oeview" "R|36|730|1000|2|B"
expect "$oeview" "T|R|44|852|90|754|g|21:12"          # plan time grey
expect "$oeview" "T|B|44|852|90|842||21:44"           # realtime +3 bold
expect "$oeview" "T|R|24|990|36|854|g|+3"
absent "$oeview" "Gestrichen"                         # tripCancelled filtered
# Footer: Transitous source line (policy) + fetch-window note
expect "$oeview" "R|36|1330|1000|2|B"
expect "$oeview" "T|R|24|36|36|1348|cg|Daten: transitous.org · Quellen und Bedingungen: transitous.org/sources"
expect "$oeview" "T|R|24|36|36|1384|cg|Abfrage im WLAN-Fenster · Zeiten in Europe/Berlin"
# Stale fetch: bold "Offline ·" prefix on the stand stamp
oestale=$(oepnv_render oepnv "$DATE_DIR/oepnv.txt" 1 1)
expect "$oestale" "T|B|28|700|36|212||Offline · Stand 20:52"
# Empty file: empty state, nav row keeps the way back
: > "$DATE_DIR/oepnv_empty.txt"
oeempty=$(oepnv_render oepnv "$DATE_DIR/oepnv_empty.txt")
expect "$oeempty" "T|B|38|36|772|109||‹ Übersicht"
expect "$oeempty" "Noch keine Daten"
# Disabled (oepnv_on=0): no tile on home; the weather nav keeps its two tabs
oeoff=$(oepnv_render today "$DATE_DIR/oepnv.txt" 0)
expect "$oeoff" "T|R|40|668|36|109|cg|10 Tage"        # two-tab layout unchanged
absent "$oeoff" "ÖPNV"
oeoffhome=$(oepnv_render home "$DATE_DIR/oepnv.txt" 0)
absent "$oeoffhome" "R|36|980|490|380|B"
absent "$oeoffhome" "ÖPNV"
# Home tile (left slot — ÖPNV has the highest slot priority). Per stop a mode
# icon (48 px) with the label, then the NEXT departure as ONE row: line bold
# 48 px + short direction (cut at " über ") + time 38 px + delay.
# Row math: ry starts at AY+80=1060; per stop +52 (icon/label), +60 (row).
oetile=$(oepnv_render home "$DATE_DIR/oepnv.txt")
expect "$oetile" "R|36|980|490|380|B"
expect "$oetile" "R|40|984|482|372|W"
expect "$oetile" "T|B|44|56|566|994||ÖPNV"
expect "$oetile" "T|R|22|286|566|1004|g|Stand 20:52"
expect "$oetile" "R|52|1048|458|3|B"
expect "$oetile" "I|tram-48|56|1060"
expect "$oetile" "T|R|24|114|566|1072|g|Beispielhaltestelle · Tram"
expect "$oetile" "T|B|48|56|566|1112||1"
expect "$oetile" "T|R|22|146|724|1126|g|Stadtmitte"     # cut at " über "
expect "$oetile" "T|B|38|356|622|1118||20:55"
expect "$oetile" "I|bus-48|56|1172"
expect "$oetile" "T|R|24|114|566|1184|g|Beispielhaltestelle · Bus"
expect "$oetile" "T|B|48|56|566|1224||7"
expect "$oetile" "T|R|22|146|724|1238|g|Hauptbahnhof ZOB"  # no " über ": full
expect "$oetile" "T|R|38|356|622|1230|g|21:12"
expect "$oetile" "T|R|20|56|566|1314|g|Daten: transitous.org/sources"
absent "$oetile" "Nordstadt"
absent "$oetile" "über Hauptbahnhof"                  # full headsign: detail view only
oetileoff=$(oepnv_render home "$DATE_DIR/oepnv.txt" 1 1)
expect "$oetileoff" "T|B|22|286|566|1004||Offline"
# Tile delay path: first bus departure realtime +2 (sed variant of the fixture)
sed -e 's/"departure":"2026-11-04T20:12:00Z","scheduledDeparture":"2026-11-04T20:12:00Z"/"departure":"2026-11-04T20:14:00Z","scheduledDeparture":"2026-11-04T20:12:00Z"/' \
    -e 's/"mode":"BUS","realTime":false,"headsign":"Hauptbahnhof ZOB"/"mode":"BUS","realTime":true,"headsign":"Hauptbahnhof ZOB"/' \
    "$DATE_DIR/oepnv.txt" > "$DATE_DIR/oepnv_delay.txt"
oedelay=$(oepnv_render home "$DATE_DIR/oepnv_delay.txt")
expect "$oedelay" "T|B|38|356|622|1230||21:14"
expect "$oedelay" "T|R|20|464|566|1236|g|+2"
# Direction filter (home tile only): the tram filter "nordstadt" (lowercase —
# case-insensitive ASCII match) picks the SECOND departure, the bus filter
# selects its matching one. Positions are unchanged; only the values differ.
oeft=$(oepnv_render home "$DATE_DIR/oepnv.txt" 1 0 "nordstadt" "Südviertel")
expect "$oeft" "T|B|48|56|566|1112||1"
expect "$oeft" "T|R|22|146|724|1126|g|Nordstadt"
expect "$oeft" "T|B|38|356|622|1118||21:05"           # Nordstadt: realtime +1
expect "$oeft" "T|R|20|464|566|1124|g|+1"
absent "$oeft" "Stadtmitte"                           # unfiltered next departure hidden
expect "$oeft" "T|B|48|56|566|1224||7"
expect "$oeft" "T|R|22|146|724|1238|g|Südviertel"
expect "$oeft" "T|B|38|356|622|1230||21:44"           # Südviertel: realtime +3
expect "$oeft" "T|R|20|464|566|1236|g|+3"
absent "$oeft" "Hauptbahnhof ZOB"
# Filter matching nothing: a hint instead of a departure row
oefnone=$(oepnv_render home "$DATE_DIR/oepnv.txt" 1 0 "Gibtsnicht" "")
expect "$oefnone" "T|R|22|56|566|1112|g|Keine Abfahrt nach Gibtsnicht"
# The detail view ignores the filter: all directions stay listed
oevf=$(oepnv_render oepnv "$DATE_DIR/oepnv.txt" 1 0 "nordstadt" "")
expect "$oevf" "Stadtmitte über Hauptbahnhof"
expect "$oevf" "Nordstadt"
# Past departures are dropped on the WLAN-free redraws: at 20:00 UTC the 19:55
# tram is gone and the tile shows the next one (Nordstadt) without a new fetch.
oepast=$(awk -v place=Beispielstadt -v batt=87 -v view=home -v epoch=1793822400 \
    -v oepnv_file="$DATE_DIR/oepnv.txt" -v oepnv_on=1 -v oepnv_stale=0 \
    -f render.awk "$DATE_DIR/weather.csv" "$DATE_DIR/oepnv.txt")
expect "$oepast" "T|R|22|146|724|1126|g|Nordstadt"
absent "$oepast" "Stadtmitte"
# Slot priority: with all three optional tiles enabled, ÖPNV takes the left
# slot, Luftqualität the right one, and NAS is NOT drawn on home (max two).
oeall3=$(awk -v place=Beispielstadt -v batt=87 -v view=home -v epoch=1793821500 \
    -v oepnv_file="$DATE_DIR/oepnv.txt" -v oepnv_on=1 -v oepnv_stale=0 \
    -v air_file="$DATE_DIR/air.csv" -v air_on=1 \
    -v nas_file="$DATE_DIR/nas.txt" -v nas_on=1 -v nas_label=NAS -v nas_stale=0 \
    -f render.awk "$DATE_DIR/weather.csv" "$DATE_DIR/oepnv.txt" "$DATE_DIR/air.csv" "$DATE_DIR/nas.txt")
expect "$oeall3" "T|B|44|56|566|994||ÖPNV"             # left slot
expect "$oeall3" "T|B|44|566|56|994||Luftqualität"     # right slot
absent "$oeall3" "T|B|44|566|56|994||NAS"              # NAS dropped (max two)
rm -rf "$DATE_DIR"
# Box rules: on home only the three pinned tile frames may be boxed, on today only
# the wide weather tile frame at y=190 (rules h<=8 and small gauge parts like the
# battery w<=60 are excepted); 10d keeps the original rule — no full-width boxes
# (w >= 900) taller than a rule, the small range bars (w=143) are by design.
printf '%s\n' "$home" "$cold" "$offline" "$lowbatt" "$dates" "$cd1" "$cd2" "$easter" "$christmas" "$empty_home" "$empty_with_dates" "$empty_noepoch" "$airhome" "$airempty" "$nashome" "$nasempty" "$bothhome" "$oetile" "$oetileoff" "$oeall3" | awk -F'|' '
    $1 == "R" && $5 > 8 && $4 > 60 {
        tile = (($2 == 36 || $2 == 546) && $3 == 110 && $4 == 490 && $5 == 510) || \
               (($2 == 40 || $2 == 550) && $3 == 114 && $4 == 482 && $5 == 502) || \
               ($2 == 36 && $3 == 640 && $4 == 490 && $5 == 320) || \
               ($2 == 40 && $3 == 644 && $4 == 482 && $5 == 312) || \
               (($2 == 36 || $2 == 546) && $3 == 980 && $4 == 490 && $5 == 380) || \
               (($2 == 40 || $2 == 550) && $3 == 984 && $4 == 482 && $5 == 372)
        if (!tile) { print "unexpected box on home (only the tiles may be framed): " $0; bad = 1 }
    }
    END { exit bad }' || fail=1
printf '%s\n%s\n' "$today" "$empty_today" | awk -F'|' '
    $1 == "R" && $5 > 8 && $4 > 60 {
        tile = ($2 == 36 && $3 == 190 && $4 == 1000 && $5 == 510) || \
               ($2 == 40 && $3 == 194 && $4 == 992 && $5 == 502) || \
               (($2 == 36 || $2 == 376 || $2 == 716) && $3 == 1260 && $4 == 320 && $5 == 176) || \
               (($2 == 39 || $2 == 379 || $2 == 719) && $3 == 1263 && $4 == 314 && $5 == 170)
        if (!tile) { print "unexpected box on today (only the weather tile and the three info tiles may be framed): " $0; bad = 1 }
    }
    END { exit bad }' || fail=1
printf '%s\n' "$week" | awk -F'|' '$1 == "R" && $4 >= 900 && $5 > 8 { print "unexpected wide box on 10d: " $0; bad = 1 } END { exit bad }' || fail=1

# Battery scheduling from loop.sh: hourly refreshes, none at night, plus a local-midnight wake.
# next_after is the generalized timer (interval as $2) behind next_refresh and the ÖPNV timers.
eval "$(sed -n '/^utc_offset()/p;/^next_after()/,/^}/p;/^next_refresh()/,/^}/p;/^next_midnight()/,/^}/p' loop.sh)"
DIR=$(mktemp -d); fixture > "$DIR/weather.csv"  # UTC+1
INTERVAL=3600; NIGHT="23 6"
same() { [ "$1" = "$2" ] || { echo "$3: got $1, want $2"; fail=1; }; }
same "$(next_refresh 1793821500)" 1793825100 "20:45 local -> 21:45"
same "$(next_refresh 1793827800)" 1793854800 "22:30 local -> 06:00 next morning"
same "$(next_refresh 1793754000)" 1793768400 "02:00 local -> 06:00 same morning"
same "$(next_after 1793821500 3600)" "$(next_refresh 1793821500)" "next_after matches next_refresh at 3600"
same "$(next_after 1793829600 600)" 1793854800 "23:00 local + 10 min lands in NIGHT -> 06:00"
NIGHT=""; same "$(next_refresh 1793827800)" 1793831400 "no night window -> 23:30"
same "$(next_midnight 1793821500)" 1793833205 "20:45 local -> 00:00:05 next day"
rm -rf "$DIR"

# Tap zones in loop.sh must match the geometry render.awk draws (the two files
# cross-reference each other): weather tile and countdown tile on home,
# navigation band on the detail views.
pin() { grep -qF -- "$2" "$1" || { echo "missing in $1: $2"; fail=1; }; }
pin loop.sh 'IDLE=60'
pin loop.sh 'SWIPE_MIN=40'
pin loop.sh 'echo "swipe $sx $sy $dx $dy" > "$DIR/tap"'
pin loop.sh 'echo "tap $ex $ey" > "$DIR/tap"'
pin loop.sh 'WEATHER_TILE="36 110 490 510"'
pin loop.sh 'COUNTDOWN_TILE="36 640 490 320"'
pin loop.sh 'WASTE_TILE="546 640 490 320"'
pin loop.sh 'NAV_TOP=94'
pin loop.sh 'NAV_BOTTOM=177'
pin loop.sh 'NAV_BACK_X=300'
pin loop.sh 'NAV_MID_X=668'
pin render.awk 'TX1 = 36; TX2 = 546; TY = 110; TY2 = 190; TW = 490; TH = 510'
pin render.awk 'CX = 36; CY = 640; CW = 490; CH = 320'
pin render.awk 'MX = 546; MY = 640; MW = 490; MH = 320'
pin render.awk 'AY = 980; AW = 490; AH = 380'
pin render.awk 'NBX = 300; NMX = 668'
pin loop.sh 'OEPNV_TILE="36 980 490 380"'
pin loop.sh 'OEPNV_STOP_ID_TRAM=""'
pin loop.sh 'OEPNV_STOP_ID_BUS=""'
pin loop.sh 'OEPNV_FILTER_TRAM=""'
pin loop.sh 'OEPNV_FILTER_BUS=""'
pin loop.sh 'OEPNV_FETCH_INTERVAL=1800'
pin loop.sh 'OEPNV_RENDER_INTERVAL=600'
pin loop.sh 'OEPNV_FILE=${OEPNV_FILE:-$DIR/oepnv.txt}'

# Every referenced icon must exist as a PNG, or the device would show nothing.
missing_icons=$(printf '%s\n' "$home" "$today" "$week" "$muell" "$muell_empty" "$mv0" "$mv1" "$mvm1" "$mvback" "$mv_nw" "$mv_stress" "$oetile" "$oeft" \
    | awk -F'|' '$1 == "I" { print $2 }' | sort -u | while read -r name; do
        [ -f "icons/$name.png" ] || echo "$name"
      done)
[ -z "$missing_icons" ] || { echo "missing icon PNGs: $missing_icons"; fail=1; }

# Everything must fit on the 1072x1448 screen (the waste tile renders are
# included since the 36 px font sits close to the tile's bottom edge).
printf '%s\n' "$home" "$today" "$week" "$dates" "$cd1" "$cd2" "$easter" "$christmas" "$empty_home" "$empty_today" "$empty_noepoch" "$empty_with_dates" "$muell" "$muell_empty" "$muell_old" "$muell_time" "$mv0" "$mv1" "$mvm1" "$mvwrap" "$mvback" "$mv_nw" "$mv_none" "$mv_stress" "$airhome" "$airnp" "$airstale" "$airempty" "$nashome" "$nasoff" "$nasempty" "$nasmany" "$bothhome" "$oeview" "$oestale" "$oeempty" "$oeoff" "$oetile" "$oetileoff" "$oedelay" "$oeft" "$oefnone" "$oevf" "$oepast" "$oeall3" | awk -F'|' '
    $1 == "R" { x = $2; y = $3; r = $2 + $4; b = $3 + $5 }
    $1 == "I" { n = split($2, p, "-"); w = h = p[n] + 0; if ($2 ~ /^dots/) { w = 197; h = 25 }
                x = $3; y = $4; r = $3 + w; b = $4 + h }
    $1 == "T" { x = $4; y = $6; r = 1072 - $5; b = $6 + $3 * 1.2 }
    x < 0 || y < 0 || r > 1072 || b > 1448 { print "off screen: " $0; bad = 1 }
    END { exit bad }' || fail=1

# Optional local configuration and input fallback: isolated host test.
sh ./check-config.sh || fail=1

# ÖPNV fetch assembly (markers, all-or-nothing, stale flag): stubbed host test.
sh ./check-oepnv.sh || fail=1

# Normal launcher and optional OEPNV probe: stubbed host tests, no network/device.
sh ../../tools/test_runme.sh || fail=1
[ $fail = 0 ] && echo ok || { printf '%s\n' "$home" "$today" "$week"; exit 1; }
