#!/bin/sh
# Creates the preview input preview-weather.csv at the repo root, using the same
# fixed forecast as check.sh. Untracked preview helper.
cd "$(dirname "$0")" || exit 1
printf 'latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation\r\n49.0,10.0,181.0,3600,Europe/Berlin,GMT+1\r\n\r\n' > preview-weather.csv
printf 'time,temperature_2m (C),weather_code (wmo code),relative_humidity_2m (%%),is_day (),apparent_temperature (C),wind_speed_10m (km/h)\n2026-11-04T20:45,7.6,61,80,0,4.6,12.4\n\n' >> preview-weather.csv
printf 'time,temperature_2m (C),weather_code (wmo code),precipitation_probability (%%),is_day ()\n' >> preview-weather.csv
awk 'BEGIN { for (h = 0; h < 96; h++) printf "2026-11-%02dT%02d:00,-3.6,999,,%d\n", 4 + int(h / 24), h % 24, (h % 24 >= 7 && h % 24 < 17) }' >> preview-weather.csv
printf '\ntime,weather_code (wmo code),temperature_2m_max (C),temperature_2m_min (C),precipitation_probability_max (%%),precipitation_sum (mm),sunrise (iso8601),sunset (iso8601),uv_index_max (),sunshine_duration (s)\n' >> preview-weather.csv
printf '2026-11-04,3,9.0,2.0,40,0.3,2026-11-04T06:45,2026-11-04T16:31,2.4,28800\n2026-11-05,0,11.0,3.0,0,0.0,,,0.8,15000\n' >> preview-weather.csv
awk 'BEGIN { for (d = 6; d <= 13; d++) printf "2026-11-%02d,63,12.0,5.0,37,16.2,,,1.5,20000\n", d }' >> preview-weather.csv
# Synthetic air-quality CSV (Open-Meteo air-quality API shape: meta, current,
# hourly pollen) and NAS status file (loop.sh "stand," marker + endpoint
# text) for the optional third-row home tiles.
cat > preview-air.csv <<'EOF'
latitude,longitude,elevation,utc_offset_seconds,timezone,timezone_abbreviation
49.0,10.0,181.0,3600,Europe/Berlin,GMT+1

time,european_aqi (EAQI),pm2_5 (μg/m³)
2026-11-04T20:00,20,3.7

time,birch_pollen (grains/m³),grass_pollen (grains/m³),alder_pollen (grains/m³)
2026-11-04T00:00,0.0,0.0,0.0
2026-11-04T12:00,12.4,7.7,3.2
2026-11-04T13:00,8.1,2.0,1.0
EOF
cat > preview-nas.txt <<'EOF'
stand,1800
ok
temp=41
uptime=14d
EOF
# Synthetic ÖPNV departures (raw Transitous JSON behind "stop," markers,
# modeled on the live API format) for the optional ÖPNV card and view.
cat > preview-oepnv.txt <<'EOF'
stand,1800
stop,TRAM,Beispielhaltestelle · Tram
{"stopTimes":[{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:1","departure":"2026-11-04T19:55:00Z","scheduledDeparture":"2026-11-04T19:55:00Z","cancelled":false},"mode":"TRAM","realTime":true,"headsign":"Stadtmitte über Hauptbahnhof","routeShortName":"1","displayName":"1","cancelled":false,"tripCancelled":false},{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:1","departure":"2026-11-04T20:05:00Z","scheduledDeparture":"2026-11-04T20:04:00Z","cancelled":false},"mode":"TRAM","realTime":true,"headsign":"Nordstadt","routeShortName":"1","displayName":"1","cancelled":false,"tripCancelled":false},{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:1","departure":"2026-11-04T20:20:00Z","scheduledDeparture":"2026-11-04T20:20:00Z","cancelled":false},"mode":"TRAM","realTime":false,"headsign":"Hauptbahnhof","routeShortName":"2","displayName":"2","cancelled":false,"tripCancelled":false}]}
stop,BUS,Beispielhaltestelle · Bus
{"stopTimes":[{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:2","departure":"2026-11-04T20:12:00Z","scheduledDeparture":"2026-11-04T20:12:00Z","cancelled":false},"mode":"BUS","realTime":false,"headsign":"Hauptbahnhof ZOB","routeShortName":"7","displayName":"7","cancelled":false,"tripCancelled":false},{"place":{"name":"Beispielhaltestelle","stopId":"de-DELFI_de:example:2","departure":"2026-11-04T20:44:00Z","scheduledDeparture":"2026-11-04T20:41:00Z","cancelled":false},"mode":"BUS","realTime":true,"headsign":"Südviertel","routeShortName":"7","displayName":"7","cancelled":false,"tripCancelled":false}]}
EOF
echo "fixtures written: preview-weather.csv $(wc -l < preview-weather.csv) lines, preview-air.csv, preview-nas.txt, preview-oepnv.txt"
