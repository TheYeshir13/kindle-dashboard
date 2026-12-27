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
echo "fixtures written: preview-weather.csv $(wc -l < preview-weather.csv) lines"
