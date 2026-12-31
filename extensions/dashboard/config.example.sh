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
