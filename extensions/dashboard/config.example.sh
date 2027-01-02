# Synthetic example configuration for the Kindle dashboard.
# Copy this file to config.local.sh and adjust the values for your location.
# config.local.sh is optional, private and ignored by git.
# Round synthetic coordinates in the currently supported regional profile.
PLACE="Beispielstadt"
LAT=49.0
LON=10.0
TIMEZONE="Europe%2FBerlin"
# Regional profile currently implemented in render.awk: Bavarian holidays and
# Europe/Berlin DST for ICS timestamps. TIMEZONE above controls Open-Meteo only;
# adapt those render.awk profiles before using another region.
# Optional runtime directory and input paths (defaults shown):
# LOCAL_DIR="$DIR/local"
# DATES_FILE="$LOCAL_DIR/dates.txt"
# MUELL_FILE="$LOCAL_DIR/muell.ics"
# If an optional input cannot be initialized, loop.sh uses /dev/null for that file.
# Double quotes intentionally expand LAT/LON/TIMEZONE when this file is sourced.
OPEN_METEO_URL="http://api.open-meteo.com/v1/forecast?latitude=$LAT&longitude=$LON&timezone=$TIMEZONE&forecast_days=10&format=csv&current=temperature_2m,weather_code,relative_humidity_2m,is_day,apparent_temperature,wind_speed_10m&hourly=temperature_2m,weather_code,precipitation_probability,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum,sunrise,sunset,uv_index_max,sunshine_duration"
# Optional one-shot OEPNV connectivity probe; real IDs stay in private config:
# OEPNV_STOP_ID="de-DELFI_de:example:123"
# OEPNV_USER_AGENT="kindle-dashboard/0.1 (+https://github.com/TheYeshir13/kindle-dashboard)"
# Optional ÖPNV departures card (home tile + "oepnv" view + third nav tab).
# Real stop IDs stay in private config; either may stay empty (at least one
# enables the card). Fetched every refresh inside the Wi-Fi window (2 requests,
# n=5 each), never at NIGHT. https by default — the Kindle's old TLS stack is
# the known risk; verify with the OEPNV-PROBE on the device before productive
# use. Override OEPNV_BASE_URL for a different endpoint.
# OEPNV_STOP_ID_TRAM="de-DELFI_de:example:tram"
# OEPNV_STOP_ID_BUS="de-DELFI_de:example:bus"
# OEPNV_LABEL_TRAM="Beispielhaltestelle · Tram"
# OEPNV_LABEL_BUS="Beispielhaltestelle · Bus"
# Direction filter for the HOME TILE only (the detail view always lists all
# directions): a departure is shown when its headsign contains the word
# (case-insensitive substring). Empty = next departure regardless of direction.
# OEPNV_FILTER_TRAM="Stadtmitte"
# OEPNV_FILTER_BUS="Hauptbahnhof"
# OEPNV_USER_AGENT="kindle-dashboard/0.2 (+https://github.com/TheYeshir13/kindle-dashboard)"
# ÖPNV runs on its own clock, decoupled from the hourly weather refresh:
# fetch the API every 30 min (own small Wi-Fi cycle between weather refreshes)
# and redraw every 10 min WITHOUT Wi-Fi, dropping past departures so the tile
# keeps showing the real next one. Both respect NIGHT; 0 disables each timer.
# OEPNV_FETCH_INTERVAL=1800
# OEPNV_RENDER_INTERVAL=600
# Runtime file (gitignored): oepnv.txt (+ .new/.json temps) — override with
# OEPNV_FILE if needed. Third-row slot priority on home: ÖPNV > Luft > NAS
# (max two tiles drawn; see README).
# Optional air-quality tile on home (third row left, no tap zone): set to 1 to
# fetch the Open-Meteo air-quality API once per UTC day inside the Wi-Fi
# refresh window (plain http, CSV) and show EAQI, PM2,5 and today's pollen
# maxima (Birke/Gräser/Erle). Default 0 = no tile, no fetch.
# AIR_QUALITY=0
# Complete URL override; built from LAT/LON/TIMEZONE when unset:
# AIR_URL="http://air-quality-api.open-meteo.com/v1/air-quality?latitude=$LAT&longitude=$LON&timezone=$TIMEZONE&format=csv&current=european_aqi,pm2_5&hourly=birch_pollen,grass_pollen,alder_pollen&forecast_days=2"
# Optional NAS status tile on home (third row right, no tap zone): plain-http
# LAN endpoint returning plain text — first line a short state word (shown
# big), then up to two detail lines. Fetched every refresh; a failed fetch
# shows "Offline · Stand HH:MM" with the last good time. Empty = no tile.
# NAS_URL="http://192.168.x.y:PORT/health"
# NAS_LABEL="NAS"
# Runtime files of both tiles (gitignored): air.csv, air.day, air.new,
# nas.txt, nas.new — override paths with AIR_FILE/AIR_DAY/NAS_FILE if needed.
