#!/bin/sh
# Fetches the weather over Wi-Fi and draws the dashboard with FBInk, forever.
# Pauses the Kindle's own UI (cvm) so nothing draws over it; tapping the Home
# configured place name at the top left runs stop.sh, which resumes the UI and goes to the home screen.
# To save battery, between refreshes Wi-Fi is off and the Kindle is suspended (the e-ink
# keeps showing the dashboard); an RTC alarm wakes it for the next refresh. Taps don't
# work while it sleeps: the power button wakes it for IDLE seconds of tabs/Home.
# Battery savers: hourly refreshes, none at NIGHT, and no redraw when the screen
# would come out the same.
#
# Views: "home" (start overview: weather tile, date tile with holiday line and
# compact countdown tile) is the default and the only view that suspends; below
# the waste row an optional third row holds the config-gated air-quality tile
# (AIR_QUALITY=1) and NAS status tile (NAS_URL), both without tap zones. Tapping
# the weather tile opens "today" (navigation row with a "‹ Übersicht" back link
# and the Heute/10 Tage tabs, one full-width weather tile with all details inside,
# two hourly rows); "10d" is the 10-day detail view; tapping the waste tile opens
# "muell" (waste calendar as month pages, all appointments of muell.ics, no
# weather needed). Tapping the left/right half of the countdown
# tile switches the shown countdown; a horizontal swipe starting inside the
# tile does the same (left = next, right = previous). On "muell", taps on the
# left/right screen half and horizontal swipes page the months. Idle returns to "home".

# Tuning knobs
PLACE="Beispielstadt"      # synthetic default; override in config.local.sh
LAT=49.0
LON=10.0
TIMEZONE="Europe%2FBerlin"
INTERVAL=3600               # seconds between weather refreshes (forecasts update about hourly)
NIGHT="1 7"                 # local hours with no refreshes: from 01:00 it sleeps until 07:00
                            # (empty = refresh all night)
IDLE=60                     # seconds after the last touch (or a power-button wake) before going
                            # back to the home overview and to sleep
WIFI_WAIT=60                # longest wait for Wi-Fi to bring data after turning it on; the fetch
                            # happens as soon as it works
SLEEP=1                     # 1 = suspend between refreshes, 0 = stay awake (Wi-Fi still goes off)
TOUCH=${TOUCH:-/dev/input/event2}  # touchscreen device; overridable for host tests
SWIPE_MIN=40                # horizontal px distance for a swipe vs. a tap (observed tap
                            # jitter stays below ~15 px, deliberate wipes start around 40)
HOME_ZONE="393 94"          # touching the place name (left of x=393, above y=94) goes Home
NAV_TOP=94                  # detail views: navigation band from y=NAV_TOP (must equal
NAV_BOTTOM=177              # HOME_ZONE's y) to here: x < NAV_BACK_X -> "‹ Übersicht",
NAV_BACK_X=300              # then the tabs "Heute"/"10 Tage" (weather views only;
NAV_MID_X=668               # tab boundary, must match NBX/NMX in render.awk).
                            # The "oepnv" and "muell" views have no tabs: in their
                            # nav band only the back link is active.
WEATHER_TILE="36 110 490 510"  # home: weather tile as x y w h; a tap inside opens "today".
                            # (must match TX1/TY/TW/TH in render.awk)
COUNTDOWN_TILE="36 640 490 320"  # home: compact countdown tile as x y w h; a tap on the
                            # left/right half shows the previous/next countdown
                            # (must match CX/CY/CW/CH in render.awk)
WASTE_TILE="546 640 490 320"    # home: waste tile as x y w h; a tap inside opens the
                            # month-page waste detail view "muell"
                            # (must match MX/MY/MW/MH in render.awk)
AIR_QUALITY=0               # 1 = optional air-quality tile on home (third row left):
                            # Open-Meteo air-quality API, plain http, fetched once
                            # per UTC day inside the Wi-Fi refresh window
NAS_URL=""                  # optional NAS status tile on home (third row right):
                            # plain-http LAN endpoint returning plain text (first
                            # line = short state word, then detail lines), fetched
                            # every refresh. Empty = no tile.
NAS_LABEL="NAS"             # title of the NAS tile
# Optional ÖPNV departures card (home tile + own "oepnv" detail view, opened
# from the tile like the muell view — no tab in the weather navigation).
# Real stop IDs stay in the private config.local.sh; empty = no ÖPNV at all.
# Fetched every refresh inside the Wi-Fi window (2 requests, n=5), never at
# NIGHT. https by default: the Kindle's old TLS stack is the known risk — the
# OEPNV-PROBE exists to verify it on the device before productive use.
OEPNV_STOP_ID_TRAM=""       # e.g. tram stop ID (DELFI/Transitous, with platform)
OEPNV_STOP_ID_BUS=""        # e.g. bus stop ID; either may stay empty
OEPNV_LABEL_TRAM="Tram"     # section title on card/view (private config sets real names)
OEPNV_LABEL_BUS="Bus"
OEPNV_FILTER_TRAM=""        # home tile only: show departures whose headsign contains
OEPNV_FILTER_BUS=""         # this word (case-insensitive). Empty = next departure
                            # regardless of direction. Detail view always unfiltered.
OEPNV_BASE_URL="https://api.transitous.org/api/v6/stoptimes"
OEPNV_USER_AGENT="kindle-dashboard/0.2 (+https://github.com/TheYeshir13/kindle-dashboard)"
OEPNV_TILE="36 980 490 380"  # home: ÖPNV tile as x y w h; a tap inside opens "oepnv".
                            # ÖPNV has the highest slot priority, so it always
                            # occupies the LEFT third-row slot when enabled
                            # (must match the slot geometry in render.awk)
# ÖPNV runs on its own clock, decoupled from the hourly weather refresh:
# OEPNV_FETCH_INTERVAL  = seconds between API fetches (own small Wi-Fi cycle
#                         between weather refreshes; ride-along when a weather
#                         refresh happens to be due). 0 = only ride-along.
# OEPNV_RENDER_INTERVAL = seconds between WLAN-free redraws, which drop past
#                         departures so the tile keeps showing the real next
#                         one (screen.key still skips unchanged frames). 0 = off.
# Both respect NIGHT. Defaults: fetch every 30 min, redraw every 10 min.
OEPNV_FETCH_INTERVAL=1800
OEPNV_RENDER_INTERVAL=600
FONT=""                     # leave empty to pick a Kindle system font automatically
FONT_BOLD=""
GREY=BLACK                  # colour of secondary text: BLACK, or a grey from GRAY1 (darkest) to GRAYE

DIR=${DASH_DIR:-/mnt/us/extensions/dashboard}  # overridable for a Mac rehearsal
POWER_STATE=${POWER_STATE:-/sys/power/state}
RTC=${RTC:-${RTC_ROOT:-/sys/class/rtc}}
# Optional local overrides. The public repo ships config.example.sh only;
# config.local.sh is private and ignored by git. DASH_CONFIG is a host-test override.
LOCAL_DIR=${LOCAL_DIR:-$DIR/local}
CONFIG=${DASH_CONFIG:-$DIR/config.local.sh}
if [ -f "$CONFIG" ]; then
    . "$CONFIG"
fi
DATES_FILE=${DATES_FILE:-$LOCAL_DIR/dates.txt}
MUELL_FILE=${MUELL_FILE:-$LOCAL_DIR/muell.ics}
AIR_FILE=${AIR_FILE:-$DIR/air.csv}
AIR_DAY=${AIR_DAY:-$DIR/air.day}
NAS_FILE=${NAS_FILE:-$DIR/nas.txt}
OEPNV_FILE=${OEPNV_FILE:-$DIR/oepnv.txt}
FBINK="$DIR/bin/fbink"
# Plain http on purpose: the Kindle's old TLS stack may not manage modern https.
# config.local.sh may supply the complete URL; otherwise build it from the location.
if [ -z "${OPEN_METEO_URL:-}" ]; then
    OPEN_METEO_URL="http://api.open-meteo.com/v1/forecast?latitude=$LAT&longitude=$LON&timezone=$TIMEZONE&forecast_days=10&format=csv&current=temperature_2m,weather_code,relative_humidity_2m,is_day,apparent_temperature,wind_speed_10m&hourly=temperature_2m,weather_code,precipitation_probability,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum,sunrise,sunset,uv_index_max,sunshine_duration"
fi
URL=$OPEN_METEO_URL

# Optional air-quality fetch (config AIR_QUALITY=1): same API family as the
# weather, plain http, CSV. Built from the location unless AIR_URL is given.
air_on=0
if [ "$AIR_QUALITY" = 1 ]; then
    air_on=1
    if [ -z "${AIR_URL:-}" ]; then
        AIR_URL="http://air-quality-api.open-meteo.com/v1/air-quality?latitude=$LAT&longitude=$LON&timezone=$TIMEZONE&format=csv&current=european_aqi,pm2_5&hourly=birch_pollen,grass_pollen,alder_pollen&forecast_days=2"
    fi
fi
# Optional NAS status fetch (config NAS_URL): tiny plain-text LAN reply.
nas_on=0
if [ -n "$NAS_URL" ]; then nas_on=1; fi

# Optional ÖPNV fetch (config OEPNV_STOP_ID_TRAM/BUS): at least one stop ID
# enables card and the own "oepnv" detail view (opened from the home tile).
oepnv_on=0
if [ -n "$OEPNV_STOP_ID_TRAM" ] || [ -n "$OEPNV_STOP_ID_BUS" ]; then oepnv_on=1; fi

# Create an optional input without ever truncating an existing path. Only
# readable regular files and the explicit /dev/null fallback are accepted.
prepare_input() {
    input_path=$1
    if [ "$input_path" = /dev/null ] && [ -r "$input_path" ]; then
        return 0
    fi
    if [ -L "$input_path" ]; then
        echo "refusing symlink input; using empty input: $input_path" >&2
        return 1
    fi
    if [ -e "$input_path" ]; then
        if [ -f "$input_path" ] && [ -r "$input_path" ]; then
            return 0
        fi
        echo "existing input is not a readable regular file; using empty input: $input_path" >&2
        return 1
    fi
    case $input_path in
        */*) input_parent=${input_path%/*}; [ -n "$input_parent" ] || input_parent=/ ;;
        *) input_parent=. ;;
    esac
    if [ -d "$input_parent" ] || mkdir -p "$input_parent" 2>/dev/null; then
        # noclobber also protects a path that appears during initialization.
        if ( set -C; : > "$input_path" ) 2>/dev/null &&
            [ -f "$input_path" ] && [ -r "$input_path" ] && [ ! -L "$input_path" ]; then
            return 0
        fi
    fi
    echo "can't initialize $input_path; using empty input" >&2
    return 1
}

# $1 = output file, $2 = URL (default: the weather URL $URL),
# $3 = optional User-Agent (required by the Transitous policy for ÖPNV)
fetch() {
    if [ -n "${3:-}" ]; then
        curl -s -f -m 15 -A "$3" -o "$1" "${2:-$URL}" 2>/dev/null || wget -q -T 15 -U "$3" -O "$1" "${2:-$URL}"
    else
        curl -s -f -m 15 -o "$1" "${2:-$URL}" 2>/dev/null || wget -q -T 15 -O "$1" "${2:-$URL}"
    fi
}

# Air quality: once per UTC day, called from refresh() inside the Wi-Fi window.
# The marker file holds the UTC day of the last successful fetch; a failed
# fetch keeps the previous data (the tile shows its day) and retries tomorrow.
fetch_air() {
    airday=$(date -u +%Y-%m-%d)
    [ "$(cat "$AIR_DAY" 2>/dev/null)" = "$airday" ] && return 0
    if fetch "$AIR_FILE.new" "$AIR_URL" \
        && grep -q '^time,european_aqi' "$AIR_FILE.new" \
        && grep -q '^[0-9][0-9][0-9][0-9]-' "$AIR_FILE.new"; then
        mv "$AIR_FILE.new" "$AIR_FILE"
        echo "$airday" > "$AIR_DAY"
        echo "$(date) air quality refreshed"
    else
        rm -f "$AIR_FILE.new"
        echo "$(date) air quality fetch failed"
    fi
}

# NAS status: every refresh (tiny LAN reply). A "stand,HHMM" marker (UTC of the
# fetch) is prepended so the tile can show the data's age; on failure the
# previous file stays and nas_stale marks it offline.
fetch_nas() {
    if fetch "$NAS_FILE.new" "$NAS_URL" && [ -s "$NAS_FILE.new" ]; then
        { echo "stand,$(date -u +%H%M)"; cat "$NAS_FILE.new"; } > "$NAS_FILE"
        nas_stale=0
        echo "$(date) NAS status refreshed"
    else
        rm -f "$NAS_FILE.new"
        nas_stale=1
        echo "$(date) NAS status fetch failed"
    fi
}

# One ÖPNV stop: appends "stop,MODE,LABEL" + the raw JSON reply to stdout.
# Returns 1 on fetch/validation failure, 0 on success or when no ID is set.
# The JSON stays raw on purpose: render.awk parses it (busybox-safe), so the
# normalized format cannot drift between fetcher and renderer.
fetch_oepnv_stop() {
    mode=$1; id=$2; label=$3
    [ -n "$id" ] || return 0
    if fetch "$OEPNV_FILE.json" "$OEPNV_BASE_URL?stopId=$id&n=5" "$OEPNV_USER_AGENT" \
        && grep -q '"stopTimes"' "$OEPNV_FILE.json"; then
        echo "stop,$mode,$label"
        cat "$OEPNV_FILE.json"
        echo
        rm -f "$OEPNV_FILE.json"
        return 0
    fi
    rm -f "$OEPNV_FILE.json"
    echo "$(date) oepnv fetch failed for $mode" >&2
    return 1
}

# ÖPNV departures: every refresh (2 requests, n=5 each — the confirmed limit),
# all-or-nothing: on any failure the previous file stays and oepnv_stale marks
# it offline. A "stand,HHMM" marker (UTC) goes first for the data-age display.
fetch_oepnv() {
    [ "$oepnv_on" = 1 ] || return 0
    out="$OEPNV_FILE.new"
    echo "stand,$(date -u +%H%M)" > "$out"
    ok=1
    fetch_oepnv_stop TRAM "$OEPNV_STOP_ID_TRAM" "$OEPNV_LABEL_TRAM" >> "$out" || ok=0
    fetch_oepnv_stop BUS "$OEPNV_STOP_ID_BUS" "$OEPNV_LABEL_BUS" >> "$out" || ok=0
    if [ "$ok" = 1 ]; then
        mv "$out" "$OEPNV_FILE"
        oepnv_stale=0
        echo "$(date) oepnv refreshed"
    else
        rm -f "$out"
        oepnv_stale=1
    fi
}

pick_font() {  # first /usr/java/lib/fonts TTF matching one of the patterns, in order
    for want in "$@"; do
        f=$(ls /usr/java/lib/fonts 2>/dev/null | grep -i '\.ttf$' | grep -vi italic | grep -i -e "$want" | head -1)
        [ -n "$f" ] && { echo "/usr/java/lib/fonts/$f"; return; }
    done
}

# Runs render.awk's commands (see the top of render.awk) through FBInk.
# Every text argument goes after "--" so a leading "-" (like -4°) isn't read as an option.
draw_fbink() {
    "$FBINK" -q -b -k
    while IFS='|' read -r kind a b c d e f text; do
        case "$kind" in
        R)  case "$e" in B) bg=BLACK ;; W) bg=WHITE ;; *) bg=$e ;; esac
            "$FBINK" -q -b -B "$bg" -k "top=$b,left=$a,width=$c,height=$d" ;;
        # This FBInk build has no image support, so icons go through the Kindle's own eips.
        I)  eips -g "$DIR/icons/$a.png" -x "$b" -y "$c" >/dev/null ;;
        T)  font=$FONT; [ "$a" = B ] && font=$FONT_BOLD
            set -- -q -b -O
            case "$f" in *c*) set -- "$@" -m ;; esac
            case "$f" in *i*) set -- "$@" -h ;; esac
            case "$f" in *g*) set -- "$@" -C "$GREY" ;; esac
            "$FBINK" "$@" -t "regular=$font,px=$b,top=$e,left=$c,right=$d" -- "$text" ;;
        esac
    done
    # Full flashing refresh, and wait (-w) until the panel has finished it: suspending
    # mid-update would leave a half-drawn screen until the next refresh.
    "$FBINK" -q -f -s -w
}

draw_eips() {  # fallback when FBInk can't run: plain text
    eips -c
    eips 1 2 "FBInk failed to start" >/dev/null
    eips 1 4 "$(sed -n 5p "$DIR/weather.csv" 2>/dev/null | cut -d, -f1,2)" >/dev/null
    eips 1 23 "Tap the top-left corner for the Kindle Home" >/dev/null
}

# Reads raw touch events (16 bytes each on this 32-bit Kindle). Fields after od:
# sec sec usec usec type code value value. Collects one gesture per finger cycle
# (ABS_MT_TRACKING_ID down/up, which the goodix-ts sends reliably): a horizontal
# move of at least SWIPE_MIN px that dominates the vertical one is reported as
# "swipe sx sy dx dy" (start point and delta), anything else as "tap x y". Both
# go to $DIR/tap, and the main loop maps them to an action for the current view
# (it owns the view state, so the watcher never acts on a stale one and never
# interprets view zones itself). The global Home zone (place name) runs stop.sh
# here on a tap. The device stays open on fd 3: evdev only queues events for an
# open reader.
# Each finger cycle produces exactly one action, so no time-based dedupe is
# needed: the old 400 ms dedupe swallowed fast consecutive taps (and compared
# seconds sloppily at second boundaries). If contact bounce ever shows up on
# the device, a correct dedupe can be added here.
watch_touch() {
    down=0; gotx=0; goty=0; sx=0; sy=0; ex=0; ey=0
    set -- $HOME_ZONE; hzx=$1; hzy=$2
    while :; do
        set -- $(dd bs=16 count=1 2>/dev/null <&3 | od -An -t d2)
        [ $# -ge 7 ] || { sleep 1; continue; }
        typ=$5; code=$6; val=$7  # the sec/usec words are not needed per gesture
        [ "$typ" = 3 ] || continue  # only EV_ABS; SYN_REPORTs need no action here
        case "$code" in
        57)  # ABS_MT_TRACKING_ID: finger down (>= 0) or up (-1)
            if [ "$val" -ge 0 ]; then
                down=1; gotx=0; goty=0
            elif [ "$down" = 1 ]; then
                down=0
                if [ "$gotx" = 1 ] && [ "$goty" = 1 ]; then
                    dx=$((ex - sx)); dy=$((ey - sy))
                    adx=${dx#-}; ady=${dy#-}
                    if [ "$adx" -ge "$SWIPE_MIN" ] && [ "$adx" -gt "$ady" ]; then
                        echo "swipe $sx $sy $dx $dy" > "$DIR/tap"
                        continue
                    fi
                    if [ "$ex" -lt "$hzx" ] && [ "$ey" -lt "$hzy" ]; then
                        echo "$(date) home tapped (x=$ex y=$ey)"
                        sh "$DIR/stop.sh"
                        exit 0
                    fi
                    echo "tap $ex $ey" > "$DIR/tap"
                fi
            fi
            ;;
        53|0)  # ABS_MT_POSITION_X / ABS_X
            if [ "$down" = 1 ]; then
                ex=$val
                [ "$gotx" = 0 ] && { sx=$val; gotx=1; }
            fi ;;
        54|1)  # ABS_MT_POSITION_Y / ABS_Y
            if [ "$down" = 1 ]; then
                ey=$val
                [ "$goty" = 0 ] && { sy=$val; goty=1; }
            fi ;;
        esac
    done
}

echo $$ > "$DIR/pid"
echo "$(date) starting"
[ -n "$FONT" ] || FONT=$(pick_font 'ember.*regular' 'helvetica.*55' 'helvetica.*roman' 'futura.*book' 'futura.*medium' 'caecilia.*55' 'caecilia.*roman' '.')
[ -n "$FONT_BOLD" ] || FONT_BOLD=$(pick_font 'ember.*bold' 'helvetica.*75' 'helvetica.*bold' 'futura.*bold' 'caecilia.*75' 'caecilia.*bold')
[ -n "$FONT_BOLD" ] || FONT_BOLD=$FONT
echo "fonts: $FONT / $FONT_BOLD"
if "$FBINK" -e > /dev/null 2>&1 && [ -n "$FONT" ]; then draw=draw_fbink; else draw=draw_eips; echo "fbink or fonts unavailable, using eips"; fi

# Let KUAL close cleanly before the UI is paused.
sleep 5
# Only pause the Kindle UI when the Home button can work; otherwise there'd be no way back.
# (A failed "exec 3<" would end this shell, so check the device first.)
if [ -c "$TOUCH" ] && [ -r "$TOUCH" ] && exec 3< "$TOUCH"; then
    killall -STOP cvm 2>/dev/null
    watch_touch &
    echo $! > "$DIR/touch.pid"
else
    echo "$(date) can't open $TOUCH: Kindle UI left running, no Home button"
fi

wifi() { lipc-set-prop com.lab126.cmd wirelessEnable "$1" 2>/dev/null; }

# Wi-Fi on, fetch as soon as it works (or give up after WIFI_WAIT), Wi-Fi off.
refresh() {
    wifi 1
    t0=$(date +%s); stale=1
    while :; do
        if fetch "$DIR/weather.new" && grep -q '^time' "$DIR/weather.new"; then
            mv "$DIR/weather.new" "$DIR/weather.csv"
            stale=0; good_utc=$(date -u +%H%M)
            break
        fi
        [ $(($(date +%s) - t0)) -ge "$WIFI_WAIT" ] && { echo "$(date) fetch failed for $WIFI_WAIT s"; break; }
        sleep 5
    done
    # Optional fetches ride along in the same Wi-Fi window (battery rule).
    [ "$air_on" = 1 ] && fetch_air
    [ "$nas_on" = 1 ] && fetch_nas
    [ "$oepnv_on" = 1 ] && fetch_oepnv
    wifi 0
    [ -f "$DIR/weather.csv" ] || : > "$DIR/weather.csv"
    batt=$(lipc-get-prop com.lab126.powerd battLevel 2>/dev/null)
    echo "$(date) refreshed in $(($(date +%s) - t0)) s, battery $batt%"
}

utc_offset() { o=$(sed -n 2p "$DIR/weather.csv" 2>/dev/null | cut -d, -f4); echo "${o:-0}"; }

# Epoch of the next timer after epoch $1 with interval $2 seconds, shifted to
# the end of NIGHT if it falls inside it. Local time = UTC (the Kindle's clock)
# + the forecast's offset. next_refresh keeps the weather meaning.
next_after() {
    set -- "$1" "$2" $NIGHT
    awk -v n=$(($1 + $2)) -v off="$(utc_offset)" -v a="$3" -v b="$4" 'BEGIN {
        l = n + off; h = int((l % 86400) / 3600)
        if (a != "" && (a > b ? h >= a || h < b : h >= a && h < b)) {
            t = l - l % 86400 + b * 3600; if (t <= l) t += 86400; n = t - off
        }
        printf "%d\n", n }'
}
next_refresh() {
    next_after "$1" "$INTERVAL"
}

# A WLAN-free wake just after local midnight keeps holidays and countdowns current
# even when the normal refresh is suppressed by NIGHT.
next_midnight() {
    awk -v n="$1" -v off="$(utc_offset)" 'BEGIN {
        l = n + off; t = l - l % 86400 + 86400
        printf "%d\n", t - off + 5 }'
}

# Suspends until epoch $1 (RTC alarm) or the power button, whichever comes first.
# After 3 suspends in a row that fail or return at once, stays awake for good (SLEEP=0).
suspend_until() {
    left=$(($1 - $(date +%s)))
    [ "$left" -gt 10 ] || { sleep 1; return; }  # too close to bother: don't spin the loop
    for a in "$RTC"/rtc*/wakealarm; do [ -e "$a" ] || continue; echo 0 > "$a" && echo "+$left" > "$a"; done
    sync
    t0=$(date +%s)
    if echo mem > "$POWER_STATE" && [ $(($(date +%s) - t0)) -ge 3 ]; then
        fails=0
        now=$(date +%s)
        echo "$(date) slept $((now - t0)) of $left s, powerd $(lipc-get-prop com.lab126.powerd state 2>/dev/null)"
        # Woken well before the alarm: the power button. Give the user IDLE seconds.
        [ "$now" -lt $(($1 - 10)) ] && touched=$now
    else
        fails=$((fails + 1))
        echo "$(date) suspend failed ($fails)"
        [ "$fails" -ge 3 ] && { SLEEP=0; echo "$(date) can't suspend: staying awake between refreshes"; }
    fi
}

# One loop does all the drawing, so the touch watcher never draws over it.
# Awake, it checks for taps every second; once idle on home it sleeps until the
# next refresh. The watcher only reports raw tap positions; this loop maps them
# to actions for the current view.
view=home; cd=0; mw=0; touched=$(date +%s); due=0; midnight=0; stale=0; good_utc=""; fails=0; nas_stale=0; oepnv_stale=0
oepnv_fetch_due=0; oepnv_render_due=0   # 0 = due immediately on the first loop pass
# Optional inputs get a deliberate empty fallback instead of an unchecked error.
if ! prepare_input "$DATES_FILE"; then DATES_FILE=/dev/null; fi
if ! prepare_input "$MUELL_FILE"; then MUELL_FILE=/dev/null; fi
# Fetched inputs must exist before the first render (awk needs its inputs).
[ -f "$AIR_FILE" ] || : > "$AIR_FILE"
[ -f "$NAS_FILE" ] || : > "$NAS_FILE"
[ -f "$OEPNV_FILE" ] || : > "$OEPNV_FILE"
rm -f "$DIR/tap" "$DIR/screen.key"  # no screen.key: the first draw always happens
# Keep powerd from blanking the screen or suspending on its own timer while we are awake.
lipc-set-prop com.lab126.powerd preventScreenSaver 1
while :; do
    now=$(date +%s); redraw=""
    if [ "$now" -ge "$midnight" ]; then
        midnight=$(next_midnight "$now")
        redraw=1  # every view shows date-dependent content (date tile, rows, card)
    fi
    if mv -f "$DIR/tap" "$DIR/tap.read" 2>/dev/null; then
        touched=$now
        read action a b c d < "$DIR/tap.read"
        newview=$view
        case "$action" in
        tap)
            tx=$a; ty=$b
            case "$tx" in *[!0-9]*|"") tx= ;; esac  # ignore malformed reports
            case "$ty" in *[!0-9]*|"") ty= ;; esac
            if [ -n "$tx" ] && [ -n "$ty" ]; then
                if [ "$view" = home ]; then
                    set -- $WEATHER_TILE  # x y w h, matches render.awk's tile geometry
                    if [ "$tx" -ge "$1" ] && [ "$ty" -ge "$2" ] && [ "$tx" -lt $(($1 + $3)) ] && [ "$ty" -lt $(($2 + $4)) ]; then
                        newview=today
                    else
                        set -- $COUNTDOWN_TILE  # x y w h, matches render.awk's countdown tile
                        if [ "$tx" -ge "$1" ] && [ "$ty" -ge "$2" ] && [ "$tx" -lt $(($1 + $3)) ] && [ "$ty" -lt $(($2 + $4)) ]; then
                            # left half: previous countdown, right half: next;
                            # render.awk wraps the index modulo the countdown count
                            if [ "$tx" -lt $(($1 + $3 / 2)) ]; then cd=$((cd - 1)); else cd=$((cd + 1)); fi
                            redraw=1
                            echo "$(date) countdown index -> $cd"
                        else
                            set -- $WASTE_TILE  # x y w h, matches render.awk's waste tile
                            if [ "$tx" -ge "$1" ] && [ "$ty" -ge "$2" ] && [ "$tx" -lt $(($1 + $3)) ] && [ "$ty" -lt $(($2 + $4)) ]; then
                                newview=muell; mw=0  # month pages start at the current month
                            else
                                # ÖPNV tile: highest slot priority, always the left
                                # third-row slot when enabled (OEPNV_TILE knob)
                                if [ "$oepnv_on" = 1 ]; then
                                    set -- $OEPNV_TILE
                                    if [ "$tx" -ge "$1" ] && [ "$ty" -ge "$2" ] && [ "$tx" -lt $(($1 + $3)) ] && [ "$ty" -lt $(($2 + $4)) ]; then
                                        newview=oepnv
                                    fi
                                fi
                            fi
                        fi
                    fi
                elif [ "$view" = muell ]; then
                    if [ "$ty" -ge "$NAV_TOP" ] && [ "$ty" -lt "$NAV_BOTTOM" ]; then
                        # nav band: only the back link is active on this view
                        [ "$tx" -lt "$NAV_BACK_X" ] && newview=home
                    elif [ "$ty" -ge "$NAV_BOTTOM" ]; then
                        # body: left half = previous month, right half = next;
                        # render.awk wraps the offset modulo the month count
                        if [ "$tx" -lt 536 ]; then mw=$((mw - 1)); else mw=$((mw + 1)); fi
                        redraw=1
                        echo "$(date) waste month offset -> $mw"
                    fi
                elif [ "$view" = oepnv ]; then
                    # own detail view (opened from the home tile): nav band has
                    # only the back link, the body has no tap zones
                    if [ "$ty" -ge "$NAV_TOP" ] && [ "$ty" -lt "$NAV_BOTTOM" ]; then
                        [ "$tx" -lt "$NAV_BACK_X" ] && newview=home
                    fi
                elif [ "$ty" -ge "$NAV_TOP" ] && [ "$ty" -lt "$NAV_BOTTOM" ]; then
                    # weather detail views: back link, then the Heute/10 Tage
                    # tabs (boundaries mirror render.awk's NBX/NMX)
                    if [ "$tx" -lt "$NAV_BACK_X" ]; then newview=home
                    elif [ "$tx" -lt "$NAV_MID_X" ]; then newview=today
                    else newview=10d; fi
                fi
                echo "$(date) tap (x=$tx y=$ty) on $view -> $newview"
            fi
            ;;
        swipe)
            # Horizontal swipe starting inside the countdown tile: left = next
            # countdown, right = previous (the content follows the finger).
            # On the "muell" view a horizontal swipe in the body pages the
            # months with the same direction convention. Other zones and
            # vertical swipes are ignored for now.
            sx=$a; sy=$b; sdx=$c; sdy=$d
            case "$sx$sy$sdx$sdy" in *[!0-9-]*|"") sx= ;; esac  # ignore malformed reports
            if [ -n "$sx" ] && [ "$view" = home ]; then
                set -- $COUNTDOWN_TILE
                if [ "$sx" -ge "$1" ] && [ "$sy" -ge "$2" ] && [ "$sx" -lt $(($1 + $3)) ] && [ "$sy" -lt $(($2 + $4)) ]; then
                    adx=${sdx#-}; ady=${sdy#-}
                    if [ "$adx" -ge "$SWIPE_MIN" ] && [ "$adx" -gt "$ady" ]; then
                        if [ "$sdx" -lt 0 ]; then cd=$((cd + 1)); else cd=$((cd - 1)); fi
                        redraw=1
                        echo "$(date) swipe (dx=$sdx dy=$sdy) on countdown -> cd $cd"
                    fi
                fi
            elif [ -n "$sx" ] && [ "$view" = muell ] && [ "$sy" -ge "$NAV_BOTTOM" ]; then
                adx=${sdx#-}; ady=${sdy#-}
                if [ "$adx" -ge "$SWIPE_MIN" ] && [ "$adx" -gt "$ady" ]; then
                    if [ "$sdx" -lt 0 ]; then mw=$((mw + 1)); else mw=$((mw - 1)); fi
                    redraw=1
                    echo "$(date) swipe (dx=$sdx dy=$sdy) on waste view -> mw $mw"
                fi
            fi
            ;;
        esac
        if [ "$newview" != "$view" ]; then view=$newview; redraw=1; fi
    fi
    if [ "$view" != home ] && [ $((now - touched)) -ge "$IDLE" ]; then view=home; redraw=1; fi
    oepnv_fetched=0
    if [ "$now" -ge "$due" ]; then
        refresh
        due=$(next_refresh "$(date +%s)")
        midnight=$(next_midnight "$(date +%s)")
        echo "$(date) next refresh in $(((due - $(date +%s)) / 60)) min"
        redraw=1
        [ "$oepnv_on" = 1 ] && oepnv_fetched=1   # refresh() rides ÖPNV along
    elif [ "$oepnv_on" = 1 ] && [ "$OEPNV_FETCH_INTERVAL" -gt 0 ] && [ "$now" -ge "$oepnv_fetch_due" ]; then
        # own small Wi-Fi cycle just for ÖPNV (no weather refresh due)
        wifi 1
        fetch_oepnv
        wifi 0
        redraw=1
        oepnv_fetched=1
        echo "$(date) oepnv-only refresh"
    fi
    if [ "$oepnv_fetched" = 1 ] && [ "$OEPNV_FETCH_INTERVAL" -gt 0 ]; then
        oepnv_fetch_due=$(next_after "$(date +%s)" "$OEPNV_FETCH_INTERVAL")
    fi
    # WLAN-free ÖPNV redraw: past departures are dropped in render.awk so the
    # tile keeps showing the real next one; screen.key still skips the frame
    # when nothing changed (no extra e-ink flash).
    if [ "$oepnv_on" = 1 ] && [ "$OEPNV_RENDER_INTERVAL" -gt 0 ] && [ "$now" -ge "$oepnv_render_due" ]; then
        oepnv_render_due=$(next_after "$(date +%s)" "$OEPNV_RENDER_INTERVAL")
        redraw=1
    fi
    if [ -n "$redraw" ]; then
        t0=$(date +%s)
        awk -v place="$PLACE" -v stale="$stale" -v utc="$good_utc" -v view="$view" -v cd="$cd" -v mw="$mw" -v batt="$batt" \
            -v epoch="$(date +%s)" -v dates_file="$DATES_FILE" -v muell_file="$MUELL_FILE" \
            -v air_file="$AIR_FILE" -v air_on="$air_on" \
            -v nas_file="$NAS_FILE" -v nas_on="$nas_on" -v nas_stale="$nas_stale" -v nas_label="$NAS_LABEL" \
            -v oepnv_file="$OEPNV_FILE" -v oepnv_on="$oepnv_on" -v oepnv_stale="$oepnv_stale" \
            -v oepnv_filter_tram="$OEPNV_FILTER_TRAM" -v oepnv_filter_bus="$OEPNV_FILTER_BUS" \
            -f "$DIR/render.awk" "$DIR/weather.csv" "$DATES_FILE" "$MUELL_FILE" "$AIR_FILE" "$NAS_FILE" "$OEPNV_FILE" > "$DIR/screen.new"
        # A full e-ink redraw costs battery: skip it when the screen would come out the
        # same (the "Aktualisiert" time alone doesn't count; the view always does).
        key="$view
$(grep -v '|Aktualisiert ' "$DIR/screen.new")"
        if [ -f "$DIR/screen.key" ] && [ "$key" = "$(cat "$DIR/screen.key")" ]; then
            echo "$(date) $view unchanged, not redrawn"
        else
            $draw < "$DIR/screen.new"
            printf '%s\n' "$key" > "$DIR/screen.key"
            echo "$(date) drew $view in $(($(date +%s) - t0)) s"
        fi
    fi
    if [ "$SLEEP" = 1 ] && [ "$view" = home ] && [ $(($(date +%s) - touched)) -ge "$IDLE" ]; then
        wake=$due
        [ "$midnight" -lt "$wake" ] && wake=$midnight
        if [ "$oepnv_on" = 1 ]; then
            [ "$OEPNV_FETCH_INTERVAL" -gt 0 ] && [ "$oepnv_fetch_due" -lt "$wake" ] && wake=$oepnv_fetch_due
            [ "$OEPNV_RENDER_INTERVAL" -gt 0 ] && [ "$oepnv_render_due" -lt "$wake" ] && wake=$oepnv_render_due
        fi
        suspend_until "$wake"
    else
        sleep 1
    fi
done
