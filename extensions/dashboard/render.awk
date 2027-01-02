# Turns an Open-Meteo CSV (sections: meta, current, hourly, daily) into drawing
# commands for a 1072x1448 portrait screen (Kindle Paperwhite 4, 300 ppi), run by
# loop.sh through FBInk:
#   T|style|px|left|right|top|flags|text   style R/B; flags: c = centred between margins, i = white text, g = grey text
#   R|x|y|w|h|color                        filled box: B (black), W (white) or an FBInk grey like GRAYA
#   I|name|x|y                             icons/<name>.png
# Plain POSIX awk so busybox on the Kindle runs it. Never write `name (...)` to join a
# variable and a bracketed expression: busybox reads it as a call to a function "name".
# Vars: place, stale (1 = last fetch failed), utc (HHMM UTC of the last good fetch),
#       view ("home", "today", "10d" or "muell"), batt (battery %, empty to hide), epoch
#       (current UTC seconds), dates_file (optional local dates file),
#       cd (countdown index, wraps modulo the number of valid countdowns),
#       mw (waste month offset relative to the current month, wraps modulo the
#       month count of muell.ics),
#       air_file/air_on (optional air-quality CSV input and its home-tile switch),
#       nas_file/nas_on/nas_stale/nas_label (optional NAS status input, home-tile
#       switch, offline flag of the last fetch and tile title),
#       oepnv_file/oepnv_on/oepnv_stale (optional ÖPNV departures input, card/
#       view switch and offline flag of the last fetch),
#       oepnv_filter_tram/oepnv_filter_bus (optional direction filters for the
#       home tile, case-insensitive headsign substring; detail view unfiltered).
# Input: weather.csv (see loop.sh's fetch), optionally dates.txt. Dates are either
#       YYYY-MM-DD,Text for a one-time event or MM-DD,Text for an annual event.
# Regional profile currently implemented: Bavarian holidays and Europe/Berlin DST
# for ICS timestamps; adapt these functions before using another region.
# Views: "home" is the start overview with the weather tile, the date tile (with
#       the next holiday integrated) and the compact countdown tile, plus the
#       waste tile when muell_file is supplied; an optional third row holds the
#       config-gated ÖPNV, air-quality and NAS tiles (slot priority ÖPNV > Luft > NAS,
#       max two drawn); "oepnv" is the ÖPNV detail view (own view opened from
#       the home tile, only when oepnv_on=1) with one section per configured
#       stop, listing all directions; "today" shows
#       one full-width weather tile with all details inside plus two hourly rows;
#       "10d" is the 10-day detail view; "muell" shows the waste calendar as
#       month pages (all appointments of muell.ics, one month per page, no
#       weather data needed). The weather detail views carry a navigation row
#       with a "‹ Übersicht" back link plus the Heute/10 Tage tabs; "oepnv" and
#       "muell" have their own nav row with just the back link.
#       loop.sh owns the view state, the countdown index, the waste month
#       offset and the tap zones.
# The layout is the original 600x800 design scaled to the Paperwhite's panel:
# x by 1072/600, y by 1448/800, font sizes by about 1.8, icons regenerated at
# 288/216/86 px (tools/make_icons.py), so everything keeps its physical size.

function cond(c) {
    c = int(c)
    if (c == 0) return "Klar"
    if (c == 1) return "Überwiegend klar"
    if (c == 2) return "Teilweise bewölkt"
    if (c == 3) return "Bewölkt"
    if (c == 45 || c == 48) return "Nebel"
    if (c >= 51 && c <= 57) return "Nieselregen"
    if (c >= 61 && c <= 67) return "Regen"
    if (c >= 71 && c <= 77) return "Schnee"
    if (c >= 80 && c <= 82) return "Schauer"
    if (c == 85 || c == 86) return "Schneeschauer"
    if (c >= 95) return "Gewitter"
    return "-"
}

function icon(c, day) {
    c = int(c)
    if (c <= 1) return day == "0" ? "moon" : "sun"
    if (c == 2) return day == "0" ? "partly-night" : "partly"
    if (c == 3) return "cloud"
    if (c == 45 || c == 48) return "fog"
    if (c >= 51 && c <= 57) return "drizzle"
    if ((c >= 61 && c <= 67) || (c >= 80 && c <= 82)) return "rain"
    if ((c >= 71 && c <= 77) || c == 85 || c == 86) return "snow"
    if (c >= 95) return "storm"
    return "cloud"
}

function deg(x) { return x == "" ? "-" : sprintf("%d", x < 0 ? x - 0.5 : x + 0.5) "°" }
function pct(x) { return x == "" ? "-" : x "%" }

function weekday(y, m, d,   t) {  # 0 = Monday
    split("0 3 2 5 0 3 5 1 4 6 2 4", t, " ")
    if (m < 3) y--
    return (y + int(y / 4) - int(y / 100) + int(y / 400) + t[m] + d + 6) % 7
}

# Civil-calendar helpers use integer arithmetic only: busybox awk has no mktime()
# or strftime() on the Kindle. civil_from_days() returns through civil_y/m/d.
function leap_year(y) {
    return y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)
}
function month_days(y, m) {
    if (m == 2) return 28 + leap_year(y)
    if (m == 4 || m == 6 || m == 9 || m == 11) return 30
    return 31
}
function valid_ymd(y, m, d) {
    return y > 0 && m >= 1 && m <= 12 && d >= 1 && d <= month_days(y, m)
}
function days_from_civil(y, m, d,   era, yoe, mp, doy, doe) {
    if (m <= 2) y--
    era = int(y / 400)
    yoe = y - era * 400
    mp = m + (m > 2 ? -3 : 9)
    doy = int((153 * mp + 2) / 5) + d - 1
    doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy
    return era * 146097 + doe - 719468
}
function civil_from_days(z,   era, doe, yoe, y, doy, mp, d, m) {
    z += 719468
    era = int(z / 146097)
    doe = z - era * 146097
    yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
    y = yoe + era * 400
    doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
    mp = int((5 * doy + 2) / 153)
    d = doy - int((153 * mp + 2) / 5) + 1
    m = mp + (mp < 10 ? 3 : -9)
    if (m <= 2) y++
    civil_y = y; civil_m = m; civil_d = d
}
function date_add(y, m, d, delta,   z) {
    z = days_from_civil(y, m, d) + delta
    civil_from_days(z)
    return sprintf("%04d-%02d-%02d", civil_y, civil_m, civil_d)
}
function easter_date(y,   a, b, c, d, e, f, g, h, i, k, l, m, month, day) {
    a = y % 19; b = int(y / 100); c = y % 100
    d = int(b / 4); e = b % 4; f = int((b + 8) / 25)
    g = int((b - f + 1) / 3); h = (19 * a + b - d - g + 15) % 30
    i = int(c / 4); k = c % 4; l = (32 + 2 * e + 2 * i - h - k) % 7
    m = int((a + 11 * h + 22 * l) / 451)
    month = int((h + l - 7 * m + 114) / 31)
    day = ((h + l - 7 * m + 114) % 31) + 1
    return sprintf("%04d-%02d-%02d", y, month, day)
}
function add_holiday(date, name) {
    nholidays++
    holiday_date[nholidays] = date
    holiday_name[nholidays] = name
}
function add_holidays(y,   e, ey, em, ed) {
    add_holiday(sprintf("%04d-01-01", y), "Neujahr")
    add_holiday(sprintf("%04d-01-06", y), "Heilige Drei Könige")
    add_holiday(sprintf("%04d-05-01", y), "Tag der Arbeit")
    add_holiday(sprintf("%04d-08-15", y), "Mariä Himmelfahrt")
    add_holiday(sprintf("%04d-10-03", y), "Tag der Deutschen Einheit")
    add_holiday(sprintf("%04d-11-01", y), "Allerheiligen")
    add_holiday(sprintf("%04d-12-25", y), "Weihnachten")
    add_holiday(sprintf("%04d-12-26", y), "Zweiter Weihnachtsfeiertag")
    e = easter_date(y)
    ey = substr(e, 1, 4) + 0; em = substr(e, 6, 2) + 0; ed = substr(e, 9, 2) + 0
    add_holiday(date_add(ey, em, ed, -2), "Karfreitag")
    add_holiday(date_add(ey, em, ed, 1), "Ostermontag")
    add_holiday(date_add(ey, em, ed, 39), "Christi Himmelfahrt")
    add_holiday(date_add(ey, em, ed, 50), "Pfingstmontag")
    add_holiday(date_add(ey, em, ed, 60), "Fronleichnam")
}
function short_date(date) {
    return substr(date, 9, 2) "." substr(date, 6, 2) "." substr(date, 1, 4)
}
function countdown_text(days) {
    if (days == 0) return "heute"
    if (days == 1) return "in 1 Tag"
    return "in " days " Tagen"
}

function text(style, px, left, right, top, flags, s) { print "T|" style "|" px "|" left "|" right "|" top "|" flags "|" s }
function box(x, y, w, h, color) { print "R|" x "|" y "|" w "|" h "|" color }
function frame(x, y, w, h, t) { box(x, y, w, h, "B"); box(x + t, y + t, w - 2 * t, h - 2 * t, "W") }
function img(name, x, y) { print "I|" name "|" x "|" y }
function hm(t) { return substr(t, 12, 5) }  # "2026-11-07T06:58" -> "06:58"

# Header, shared by all views: place name (doubles as the Home button, so draw it
# first), update time and battery, then the separating rule.
function header(   mins, stamp) {
    text("B", 40, 36, 536, 29, "", place)
    if (utc != "") {
        # The Kindle clock is UTC; the forecast supplies the local UTC offset.
        mins = (int(utc / 100) * 60 + utc % 100 + int(offset / 60) + 1440) % 1440
        stamp = sprintf("%02d:%02d", int(mins / 60), mins % 60)
    } else if (now != "") {
        stamp = substr(now, 12, 5)
    } else {
        stamp = ""
    }
    if (stamp != "") {
        if (stale) text("B", 32, 590, 214, 34, "", "Offline · " stamp)
        else text("R", 32, 590, 214, 34, "g", "Aktualisiert " stamp)
    }
    if (batt != "") {  # battery outline with a level bar, then the percentage (bold when low)
        frame(875, 38, 54, 27, 4); box(929, 45, 5, 13, "B")
        box(881, 43, int(43 * (batt > 100 ? 100 : batt) / 100), 16, "B")
        text(batt <= 20 ? "B" : "R", 32, 943, 36, 34, "", batt "%")
    }
    box(36, 87, 1000, 2, "B")
}

# Navigation row of the weather detail views: "‹ Übersicht" back link on the
# left, then the Heute/10 Tage tabs. The ÖPNV and muell detail views have their
# own nav row with just the back link (no tabs) and are opened from their home
# tiles. loop.sh maps taps in the band y=NAV_TOP..NAV_BOTTOM to x < NAV_BACK_X
# -> home and then the tab zones; the boundaries must equal NBX/NMX (BEGIN),
# which mirror loop.sh's NAV_BACK_X/NAV_MID_X. The active tab is bold with an
# underline centred in its zone.
function nav(   act) {
    text("B", 38, 36, 772, 109, "", "‹ Übersicht")
    if (view == "today") act = 1
    else if (view == "10d") act = 2
    else act = 0
    if (act == 1) text("B", 40, NBX, 1072 - NMX, 109, "c", "Heute")
    else text("R", 40, NBX, 1072 - NMX, 109, "cg", "Heute")
    if (act == 2) text("B", 40, NMX, 36, 109, "c", "10 Tage")
    else text("R", 40, NMX, 36, 109, "cg", "10 Tage")
    if (act == 1) box(int((NBX + NMX) / 2) - 125, 163, 250, 7, "B")
    else if (act == 2) box(int((NMX + 1036) / 2) - 125, 163, 250, 7, "B")
    box(36, 170, 1000, 2, "B")
}

# Weather tile: icon and temperature centred as a group, then the data lines.
# Drawn at row y=ty (TY on home, TY2 on today). FBInk can't measure text, so
# estimate the temperature's width from Amazon Ember Bold's rough advances
# (digits ~0.56 em, "-" ~0.36, "°" ~0.40). Count digits and "-" only: awk counts
# the UTF-8 "°" as 2 bytes, so add it once. Shrink the number when it wouldn't
# fit beside the 216 px icon (like -12°) instead of overflowing. On home the
# whole tile is the tap surface that opens "today" (loop.sh).
function weather_tile(ty,   L1, R1, t, n, tw, px, gw, gx, s, w) {
    frame(TX1, ty, TW, TH, TT)
    # Centred text inside a tile spans its inner width (frame + 16 px padding per side).
    L1 = TX1 + 20; R1 = 1072 - (TX1 + TW - 20)
    if (now == "") {
        text("B", 36, L1, R1, ty + 200, "c", "Noch keine Wetterdaten")
        text("R", 28, L1, R1, ty + 262, "cg", "Erscheinen nach der ersten")
        text("R", 28, L1, R1, ty + 298, "cg", "Aktualisierung über WLAN.")
        return
    }
    t = deg(temp); n = t; tw = 0.40
    tw += 0.56 * gsub(/[0-9]/, "", n) + 0.36 * gsub(/-/, "", n)
    px = 150; if (tw * px > 214) px = int(214 / tw)
    gw = 216 + 20 + int(tw * px + 0.5)
    gx = L1 + int((TW - 40 - gw) / 2)
    img(icon(code, isday) "-216", gx, ty + 26)
    text("B", px, gx + 236, R1, ty + 26 + int((216 - px * 0.9) / 2), "", t)
    text("R", 38, L1, R1, ty + 252, "c", cond(code))
    s = feel == "" ? "" : "Gefühlt " deg(feel)
    if (hum != "") s = (s == "" ? "" : s " · ") "Luftfeuchte " pct(hum)
    text("R", 32, L1, R1, ty + 306, "cg", s)
    if (ti < 0) {
        text("R", 36, L1, R1, ty + 352, "cg", "Keine Vorhersage für heute")
    } else {
        text("B", 40, L1, R1, ty + 352, "c", "Heute " deg(dmax[ti]) " / " deg(dmin[ti]))
        w = wind == "" ? "" : " · " sprintf("%.0f", wind) " km/h"
        text("R", 30, L1, R1, ty + 408, "cg", pct(drain[ti]) " Regen" w)
        if (ti + 1 < nd)
            text("R", 28, L1, R1, ty + 452, "cg", "Morgen " deg(dmax[ti + 1]) " / " deg(dmin[ti + 1]) " · " pct(drain[ti + 1]) " Regen")
    }
}

# Full-width weather tile (today, row y=ty): icon and temperature centred in the
# left half, every detail line in the right half — each piece of weather
# information appears exactly once on this view (no date tile, no separate detail
# lines below). Fixed font sizes on purpose: host and busybox awk count UTF-8
# bytes differently, so no length()-based shrinking here. Same temperature width
# heuristic as weather_tile. Only called with data present — the empty state of
# the detail views is handled in END (which keeps the navigation row visible).
function weather_tile_full(ty,   L1, R1, L2, R2, t, n, tw, px, gw, gx, iy, s) {
    frame(TX1, ty, 1000, TH, TT)
    L1 = TX1 + 20; R1 = 1072 - (TX1 + 490 - 20)  # left half span 56..506
    L2 = 546; R2 = 56                            # right half span 546..1016
    # Left half: icon and temperature as a centred group, vertically centred.
    t = deg(temp); n = t; tw = 0.40
    tw += 0.56 * gsub(/[0-9]/, "", n) + 0.36 * gsub(/-/, "", n)
    px = 150; if (tw * px > 214) px = int(214 / tw)
    gw = 216 + 20 + int(tw * px + 0.5)
    gx = L1 + int((490 - 40 - gw) / 2)
    iy = ty + int((TH - 216) / 2)
    img(icon(code, isday) "-216", gx, iy)
    text("B", px, gx + 236, R1, iy + int((216 - px * 0.9) / 2), "", t)
    # Right half: one fixed-size line per information, left-aligned, skipped when
    # its data is missing.
    text("R", 38, L2, R2, ty + 80, "", cond(code))
    s = feel == "" ? "" : "Gefühlt " deg(feel)
    if (hum != "") s = (s == "" ? "" : s " · ") "Luftfeuchte " pct(hum)
    if (s != "") text("R", 28, L2, R2, ty + 145, "g", s)
    s = ""
    if (wind != "") s = "Wind " sprintf("%.0f", wind) " km/h"
    if (ti >= 0 && drain[ti] != "") s = (s == "" ? "" : s " · ") "Regen " pct(drain[ti])
    if (s != "") text("R", 28, L2, R2, ty + 205, "g", s)
    if (ti < 0) {
        text("R", 34, L2, R2, ty + 265, "g", "Keine Vorhersage für heute")
    } else {
        text("B", 34, L2, R2, ty + 265, "", "Heute " deg(dmax[ti]) " / " deg(dmin[ti]))
        if (drise[ti] != "")
            text("R", 28, L2, R2, ty + 325, "g", "Aufgang " hm(drise[ti]) " · Untergang " hm(dset[ti]))
        if (ti + 1 < nd)
            text("R", 28, L2, R2, ty + 385, "g", "Morgen " deg(dmax[ti + 1]) " / " deg(dmin[ti + 1]) " · " pct(drain[ti + 1]) " Regen")
    }
}

# Date tile: weekday on top, the big day number below it, then month and year
# (reads as "Mittwoch, 23. Dezember"), sunrise/sunset and the next Bavarian
# holiday integrated as the last line (locally computed via the Easter formula,
# no fetch). Drawn at row y=ty. Not linked. Without a derivable date (no clock,
# no data) only the frame shows.
function date_tile(ty,   L2, R2, today_days, i, hd, holiday_today, next_holiday) {
    frame(TX2, ty, TW, TH, TT)
    L2 = TX2 + 20; R2 = 1072 - (TX2 + TW - 20)
    if (today == "") return
    text("R", 46, L2, R2, ty + 26, "c", dayname[weekday(y, m, d) + 1])
    text("B", 200, L2, R2, ty + 86, "c", d)
    text("B", 48, L2, R2, ty + 336, "c", monname[m] " " y)
    if (ti >= 0 && drise[ti] != "")
        text("R", 28, L2, R2, ty + 404, "cg", "Aufgang " hm(drise[ti]) " · Untergang " hm(dset[ti]))
    today_days = days_from_civil(y, m, d)
    add_holidays(y); add_holidays(y + 1)
    holiday_today = ""; next_holiday = -1
    for (i = 1; i <= nholidays; i++) {
        hd = days_from_civil(substr(holiday_date[i], 1, 4) + 0, substr(holiday_date[i], 6, 2) + 0, substr(holiday_date[i], 9, 2) + 0) - today_days
        holiday_days[i] = hd
        if (hd == 0 && holiday_today == "") holiday_today = holiday_name[i]
        if (hd > 0) {
            if (next_holiday < 0) next_holiday = i
            else if (hd < holiday_days[next_holiday]) next_holiday = i
        }
    }
    if (holiday_today != "")
        text("B", 28, L2, R2, ty + 448, "c", "Heute: " holiday_today)
    else if (next_holiday > 0)
        text("R", 28, L2, R2, ty + 448, "cg", holiday_name[next_holiday] " · " countdown_text(holiday_days[next_holiday]))
    else
        text("R", 28, L2, R2, ty + 448, "cg", "Keine Feiertage gefunden")
}

# Compact countdown tile (home, left cell of the second row): NO title — the big
# day count (or "Heute") with "Tage bis <event>" below, and pager dots when more
# than one countdown exists. Shows one countdown at a time; loop.sh switches the
# index cd by tapping the left/right tile half or by a horizontal swipe starting
# inside the tile (left = next, right = previous). cd wraps modulo the number of valid
# countdowns, so the loop never needs to know the count.
function countdown_tile(   L, R, today_days, i, key, ey, em, ed, n, idx, j, best, numstr, t2, s, px, tw, x0, x, days) {
    frame(CX, CY, CW, CH, CT)
    if (today == "") return
    L = CX + 20; R = 1072 - (CX + CW - 20)
    # Resolve date entries against today. Past one-time events disappear;
    # annual events roll into the next year (including 29 February).
    today_days = days_from_civil(y, m, d)
    for (i = 1; i <= ndates; i++) {
        event_days[i] = -1
        key = date_key[i]
        if (date_once[i]) {
            ey = substr(key, 1, 4) + 0; em = substr(key, 6, 2) + 0; ed = substr(key, 9, 2) + 0
            if (valid_ymd(ey, em, ed)) {
                event_days[i] = days_from_civil(ey, em, ed) - today_days
                if (event_days[i] < 0) event_days[i] = -1
                else event_date[i] = key
            }
        } else {
            em = substr(key, 1, 2) + 0; ed = substr(key, 4, 2) + 0; ey = y
            while (ey <= y + 8 && !valid_ymd(ey, em, ed)) ey++
            if (ey <= y + 8) {
                event_days[i] = days_from_civil(ey, em, ed) - today_days
                if (event_days[i] < 0) {
                    ey++
                    while (ey <= y + 8 && !valid_ymd(ey, em, ed)) ey++
                    if (ey <= y + 8) event_days[i] = days_from_civil(ey, em, ed) - today_days
                    else event_days[i] = -1
                }
                if (event_days[i] >= 0) event_date[i] = sprintf("%04d-%02d-%02d", ey, em, ed)
            }
        }
    }
    # Sort the valid events by days ascending into ord[1..n] (insertion sort;
    # ndates is small).
    n = 0
    for (i = 1; i <= ndates; i++) {
        if (event_days[i] >= 0) {
            n++
            j = n
            while (j > 1 && event_days[ord[j - 1]] > event_days[i]) { ord[j] = ord[j - 1]; j-- }
            ord[j] = i
        }
    }
    if (n == 0) {
        text("R", 30, L, R, CY + 120, "cg", "Keine Termine eingetragen")
        return
    }
    idx = ((cd % n) + n) % n + 1
    best = ord[idx]
    days = event_days[best]
    if (days == 0) {
        text("B", 110, L, R, CY + 52, "c", "Heute")
        s = date_text[best]
    } else {
        numstr = days ""; t2 = numstr
        tw = 0.56 * gsub(/[0-9]/, "", t2)
        px = 150; if (tw * px > 400) px = int(400 / tw)
        text("B", px, L, R, CY + 28 + int((150 - px) / 2), "c", numstr)
        s = (days == 1 ? "Tag bis " : "Tage bis ") date_text[best]
    }
    # Fixed 34 px on purpose: s contains the user's event text, and length()
    # counts UTF-8 characters on some host awks but bytes on the Kindle's
    # busybox — any length()-based shrinking would pick a different font size
    # on the device than on such a host (CONTRIBUTING's umlaut rule). Long
    # names overflow the frame visibly; shorten them in dates.txt.
    text("R", 34, L, R, CY + 222, "cg", s)
    # Pager dots: one small square per countdown, the active one black.
    if (n > 1) {
        x0 = CX + int((CW - (n * 20 - 8)) / 2)
        for (i = 1; i <= n; i++) {
            x = x0 + (i - 1) * 20
            if (i == idx) box(x, CY + 284, 12, 12, "B")
            else box(x, CY + 284, 12, 12, "GRAYA")
        }
    }
}

# --- Waste calendar tile (home, right cell of the second row) ----------------
# Last Sunday of a month (weekday(): 0 = Monday ... 6 = Sunday).
function last_sunday(y, m,   md, w) {
    md = month_days(y, m)
    w = weekday(y, m, md)
    return md - ((w + 1) % 7)
}
# UTC offset for Europe/Berlin at the given UTC moment: MESZ (7200 s) from the
# last Sunday of March 01:00 UTC until the last Sunday of October 01:00 UTC,
# otherwise MEZ (3600 s). Integer arithmetic only, no mktime/strftime.
function berlin_offset(y, m, d, secs,   t, a, b) {
    a = days_from_civil(y, 3, last_sunday(y, 3)) * 86400 + 3600
    b = days_from_civil(y, 10, last_sunday(y, 10)) * 86400 + 3600
    t = days_from_civil(y, m, d) * 86400 + secs
    return (t >= a && t < b) ? 7200 : 3600
}
# Date label for the waste tile: short "TT.MM. " in the current year, otherwise
# the full "TT.MM.JJJJ ".
function muell_datum(date,   yy) {
    yy = substr(date, 1, 4) + 0
    if (yy == y) return substr(date, 9, 2) "." substr(date, 6, 2) ". "
    return short_date(date) " "
}
# Waste tile: next appointments from the optional local ICS (third input).
# Appointments are grouped by local date+time in chronological order. The tile
# shows up to FOUR lines at 34 px fixed size (umlaut rule: no length()
# shrinking), one line per fraction with the date prefix repeated and a 40 px
# fraction symbol. Fixed parser mappings shorten long titles. Times are not
# printed. Footer "Daten bis ..." at 26 px shows the latest date in the file.
function waste_tile(   L, R, i, k, j, ng, ln, key, prefix, line, last) {
    frame(MX, MY, MW, MH, TT)
    L = MX + 16; R = 44
    img("wastebin-48", MX + 20, MY + 12)
    text("B", 44, MX + 80, R, MY + 14, "", "Abfall")
    # Rule under the title row, matching the detail navigation rows.
    box(MX + 16, MY + 68, MW - 32, 3, "B")
    if (muell_n == 0) {
        text("R", 32, L, R, MY + 92, "g", "Update nötig")
        text("R", 26, L, R, MY + 140, "g", "muell.ics fehlt oder ist leer")
        return
    }
    last = ""
    for (i = 1; i <= muell_n; i++) if (muell_date[i] > last) last = muell_date[i]
    # Group the upcoming appointments (file is chronological) by date+time.
    ng = 0
    for (i = 1; i <= muell_n; i++) {
        if (muell_date[i] < today) continue
        key = muell_date[i] " " muell_time[i]
        if (ng > 0 && gkey[ng] == key) {
            gcount[ng]++
            gtitle[ng, gcount[ng]] = muell_title[i]
        } else {
            ng++
            gkey[ng] = key
            gdate[ng] = muell_date[i]
            gtime[ng] = muell_time[i]
            gcount[ng] = 1
            gtitle[ng, 1] = muell_title[i]
        }
    }
    if (ng == 0) {
        text("R", 32, L, R, MY + 92, "g", "Update nötig")
        text("R", 26, L, R, MY + 140, "g", "Keine künftigen Termine")
    } else {
        ln = 0
        for (k = 1; k <= ng && ln < 4; k++) {
            prefix = muell_datum(gdate[k])
            for (j = 1; j <= gcount[k] && ln < 4; j++) {
                ln++
                lines[ln] = prefix gtitle[k, j]
                lineicon[ln] = waste_icon(gtitle[k, j])
            }
        }
        # Each line carries its 40 px fraction symbol left of the text. Text
        # starts 46 px further right; long lines can overflow the frame by a
        # few px. Unknown titles fall back to text only at the full width.
        for (i = 1; i <= ln; i++) {
            if (lineicon[i] != "") {
                img(lineicon[i] "-40", L, MY + 77 + (i - 1) * 46)
                text("R", 34, L + 46, R, MY + 80 + (i - 1) * 46, "", lines[i])
            } else {
                text("R", 34, L, R, MY + 80 + (i - 1) * 46, "", lines[i])
            }
        }
    }
    text("R", 26, L, R, MY + 272, "g", "Daten bis " short_date(last))
}

# Short cell labels for the waste month grid; only the
# FALLBACK for titles without an icon (see waste_icon below) — known
# fractions render as 40 px symbols instead. Unknown future titles fall back
# to the full title so the overflow stays visible and a mapping can be added.
function abbr(t) {
    if (t == "Restmüll") return "Rest"
    if (t == "Bioabfall") return "Bio"
    if (t == "Papier") return "Pap"
    if (t == "Gelber Sack") return "Gelb"
    if (t == "Wertstoffmobil") return "Wert"
    if (t == "Christbaum") return "Baum"
    return t
}

# Icon base name for a fraction title (icons/<name>-40.png, generated by
# tools/make_icons.py waste_symbols()); "" = unknown title -> text fallback.
function waste_icon(t) {
    if (t == "Restmüll") return "wrest"
    if (t == "Bioabfall") return "wbio"
    if (t == "Papier") return "wpap"
    if (t == "Gelber Sack") return "wgelb"
    if (t == "Wertstoffmobil") return "wwert"
    if (t == "Christbaum") return "wbaum"
    return ""
}

# Waste detail view "muell" (opened by tapping the waste tile on home): a
# wall-calendar MONTH GRID — weekday columns Mo..So, one cell per day with
# the day number and up to three fraction rows (32 px symbol + short label,
# text fallback for unknown titles), plus an icon legend below the grid.
# ALL appointments of the optional local ICS are shown (including past ones;
# past days render grey, today gets a small bar under the day number).
# loop.sh pages with taps on the left/right screen half or horizontal
# swipes; mw is the month offset relative to the current month (0 on entry)
# and wraps modulo the month count here. Works without weather data. Own nav
# row: "< Übersicht" back link (loop.sh maps nav-band taps with
# x < NAV_BACK_X to home), centered month title, page indicator right.
function muell_view(   n, i, k, key, months, found, cur, tkey, idx, mkey, yy, mm, mdays, w1, rows, wd, c, r, d, pos, colx, rowy, dstr, dstyle, dflags, j, ly, iname) {
    # Distinct year-months of all events, sorted chronologically (string sort
    # of "YYYY-MM" is chronological; insertion sort, n is small).
    n = 0
    for (i = 1; i <= muell_n; i++) {
        key = substr(muell_date[i], 1, 7)
        found = 0
        for (k = 1; k <= n; k++) if (months[k] == key) found = 1
        if (!found) {
            n++; k = n
            while (k > 1 && months[k - 1] > key) { months[k] = months[k - 1]; k-- }
            months[k] = key
        }
    }
    # Nav row (own layout: no Heute/10-Tage tabs on this view).
    text("B", 38, 36, 772, 109, "", "‹ Übersicht")
    box(36, 170, 1000, 2, "B")
    if (n == 0) {
        text("R", 36, 56, 56, 230, "g", "Update nötig")
        text("R", 30, 56, 56, 290, "g", "muell.ics fehlt oder ist leer")
        return
    }
    # Current month = first month >= today's month, else the last one.
    tkey = substr(today, 1, 7)
    cur = n
    for (k = 1; k <= n; k++) if (months[k] >= tkey) { cur = k; break }
    # mw is a relative offset from cur and wraps modulo n.
    idx = ((cur - 1 + mw) % n + n) % n + 1
    mkey = months[idx]
    yy = substr(mkey, 1, 4) + 0; mm = substr(mkey, 6, 2) + 0
    text("B", 40, 336, 336, 109, "c", monname[mm] " " yy)
    text("R", 32, 836, 36, 112, "g", idx " / " n)
    # Month grid: 7 weekday columns (Mo..So), as many week rows as needed.
    mdays = month_days(yy, mm)
    w1 = weekday(yy, mm, 1)                  # 0 = Monday .. 6 = Sunday
    rows = int((w1 + mdays + 6) / 7)
    split("Mo Di Mi Do Fr Sa So", wd, " ")
    for (c = 0; c < 7; c++) {
        colx = 36 + 142 * c
        text("B", 30, colx, 1072 - colx - 142, 200, (c >= 5 ? "cg" : "c"), wd[c + 1])
    }
    box(36, 244, 994, 2, "B")                 # rule under the weekday header
    for (c = 1; c < 7; c++) box(36 + 142 * c, 250, 2, rows * 160, "GRAYA")
    for (r = 1; r < rows; r++) box(36, 250 + 160 * r, 994, 2, "GRAYA")
    # Day cells: day number (past grey, today bold with a bar, future bold)
    # and up to three fraction rows below it, each a 32 px symbol plus its
    # short text label (maximum: 3 fractions/day).
    for (d = 1; d <= mdays; d++) {
        pos = w1 + d - 1
        r = int(pos / 7); c = pos % 7
        colx = 36 + 142 * c; rowy = 250 + 160 * r
        dstr = sprintf("%04d-%02d-%02d", yy, mm, d)
        if (dstr < today) { dstyle = "R"; dflags = "g" }
        else { dstyle = "B"; dflags = "" }
        text(dstyle, 34, colx + 8, 1072 - colx - 134, rowy + 6, dflags, d "")
        if (dstr == today) box(colx + 8, rowy + 40, 40, 4, "B")
        j = 0
        for (i = 1; i <= muell_n; i++) {
            if (muell_date[i] != dstr) continue
            j++
            if (j > 3) break
            iname = waste_icon(muell_title[i])
            if (iname != "") {
                img(iname "-32", colx + 8, rowy + 52 + (j - 1) * 34)
                text("R", 24, colx + 45, 1072 - colx - 134, rowy + 56 + (j - 1) * 34, dflags, abbr(muell_title[i]))
            } else {
                text("R", 24, colx + 8, 1072 - colx - 134, rowy + 56 + (j - 1) * 34, dflags, abbr(muell_title[i]))
            }
        }
    }
    # Legend: icon + full name pairs, two rows of three, below the grid.
    ly = 250 + rows * 160 + 30
    img("wrest-40", 56, ly);       text("R", 26, 104, 56, ly + 8, "g", "Restmüll")
    img("wbio-40", 360, ly);       text("R", 26, 408, 56, ly + 8, "g", "Bioabfall")
    img("wpap-40", 640, ly);       text("R", 26, 688, 56, ly + 8, "g", "Papier")
    img("wgelb-40", 56, ly + 52);  text("R", 26, 104, 56, ly + 60, "g", "Gelber Sack")
    img("wwert-40", 360, ly + 52); text("R", 26, 408, 56, ly + 60, "g", "Wertstoffmobil")
    img("wbaum-40", 640, ly + 52); text("R", 26, 688, 56, ly + 60, "g", "Christbaum")
}

# European AQI band as a German word (EEA bands: 0-20 good, 20-40 fair,
# 40-60 moderate, 60-80 poor, 80-100 very poor, above extremely poor).
function aqi_text(v,   x) {
    x = v + 0
    if (x <= 20) return "gut"
    if (x <= 40) return "mäßig"
    if (x <= 60) return "erhöht"
    if (x <= 80) return "schlecht"
    if (x <= 100) return "sehr schlecht"
    return "extrem schlecht"
}

# Optional air-quality tile (home, third row left; only when air_on = 1).
# Big EAQI number with its band word, the PM2,5 line, today's pollen maxima
# (up to the two highest types, only above 0) and a footer with the data day.
# All font sizes fixed (umlaut rule: no length()-based shrinking). Geometry
# AY/AW/AH lives in BEGIN; x is the slot position assigned by home_view.
function air_tile(x,   L, R, i, d, birch, grass, alder, n, pn, pv, s) {
    frame(x, AY, AW, AH, TT)
    L = x + 20; R = 1072 - (x + AW - 20)
    text("B", 44, L, R, AY + 14, "", "Luftqualität")
    box(x + 16, AY + 68, AW - 32, 3, "B")     # rule under the title row
    if (air_aqi == "") {
        text("R", 32, L, R, AY + 92, "g", "Noch keine Daten")
        text("R", 26, L, R, AY + 140, "g", "Erscheinen nach der ersten")
        text("R", 26, L, R, AY + 176, "g", "Aktualisierung über WLAN.")
        return
    }
    text("B", 100, L, R, AY + 80, "c", sprintf("%d", air_aqi + 0.5))
    text("R", 34, L, R, AY + 206, "cg", aqi_text(air_aqi))
    if (air_pm != "") {
        s = sprintf("%.1f", air_pm); gsub(/\./, ",", s)
        text("R", 28, L, R, AY + 256, "cg", "PM2,5 " s " µg/m³")
    }
    # Today's pollen maxima per type (hourly rows of the fetch day); show up to
    # the two highest types above 0 so the line stays inside the frame.
    birch = 0; grass = 0; alder = 0
    for (i = 1; i <= nair; i++) {
        if (substr(airht[i], 1, 10) != today) continue
        if (airbirch[i] + 0 > birch) birch = airbirch[i] + 0
        if (airgrass[i] + 0 > grass) grass = airgrass[i] + 0
        if (airalder[i] + 0 > alder) alder = airalder[i] + 0
    }
    n = 0
    if (birch > 0) { n++; pn[n] = "Birke"; pv[n] = birch }
    if (grass > 0) { n++; pn[n] = "Gräser"; pv[n] = grass }
    if (alder > 0) { n++; pn[n] = "Erle"; pv[n] = alder }
    if (n > 2) {  # drop the smallest of the three (ties drop the later type)
        if (pv[1] <= pv[2] && pv[1] <= pv[3]) { pn[1] = pn[2]; pv[1] = pv[2]; pn[2] = pn[3]; pv[2] = pv[3] }
        else if (pv[2] <= pv[3]) { pn[2] = pn[3]; pv[2] = pv[3] }
        n = 2
    }
    if (n > 0) {
        s = "Pollen: " pn[1] " " sprintf("%d", pv[1] + 0.5)
        if (n > 1) s = s " · " pn[2] " " sprintf("%d", pv[2] + 0.5)
        text("R", 26, L, R, AY + 294, "cg", s)
    }
    if (air_time != "") {
        d = substr(air_time, 1, 10)
        s = (d == today ? "Daten von heute" : "Daten vom " short_date(d))
        text("R", 26, L, R, AY + 330, "g", s)
    }
}

# Optional NAS status tile (home, third row right; only when nas_on = 1).
# Big state word (keep it short — fixed 100 px), up to two detail lines and a
# footer with the local time of the last fetch; "Offline ·" when the last fetch
# failed (nas_stale = 1). Geometry AY/AW/AH lives in BEGIN; x is the slot
# position assigned by home_view.
function nas_tile(x,   L, R, i, mins, stamp) {
    frame(x, AY, AW, AH, TT)
    L = x + 20; R = 1072 - (x + AW - 20)
    text("B", 44, L, R, AY + 14, "", nas_label)
    box(x + 16, AY + 68, AW - 32, 3, "B")     # rule under the title row
    if (nnas == 0) {
        text("R", 32, L, R, AY + 92, "g", "Noch keine Daten")
        text("R", 26, L, R, AY + 140, "g", "Erscheinen nach der ersten")
        text("R", 26, L, R, AY + 176, "g", "Aktualisierung über WLAN.")
        return
    }
    text("B", 100, L, R, AY + 80, "c", nasline[1])
    for (i = 2; i <= nnas && i <= 3; i++)
        text("R", 28, L, R, AY + 206 + (i - 2) * 50, "cg", nasline[i])
    if (nas_stand != "") {
        # Same UTC -> local conversion as the header's update stamp.
        mins = (int(nas_stand / 100) * 60 + nas_stand % 100 + int(offset / 60) + 1440) % 1440
        stamp = sprintf("%02d:%02d", int(mins / 60), mins % 60)
        if (nas_stale) text("B", 26, L, R, AY + 330, "c", "Offline · Stand " stamp)
        else text("R", 26, L, R, AY + 330, "cg", "Stand " stamp)
    }
}

# --- ÖPNV departures (Transitous stoptimes JSON) -----------------------------
# busybox awk has no capture groups in match(), so all extraction uses
# index/substr on fixed key patterns. The field order inside one stopTime
# object is stable in the MOTIS API (verified against live responses):
#   {"place":{...,"departure":"...","scheduledDeparture":"...","cancelled":false,...},
#    "mode":"TRAM","realTime":true,"headsign":"...",...,"displayName":"4",...,
#    "cancelled":false,"tripCancelled":false,...}
# The first match after a record's start always belongs to that record.

# First "key":"value" string in s ("" when absent).
function json_str(s, key,   m, i, j) {
    m = "\"" key "\":\""
    i = index(s, m)
    if (i == 0) return ""
    s = substr(s, i + length(m))
    j = index(s, "\"")
    return (j == 0 ? "" : substr(s, 1, j - 1))
}
# First "key":true|false in s -> 1/0 ("" when absent).
function json_bool(s, key,   m, i) {
    m = "\"" key "\":"
    i = index(s, m)
    if (i == 0) return ""
    s = substr(s, i + length(m))
    if (substr(s, 1, 4) == "true") return 1
    if (substr(s, 1, 5) == "false") return 0
    return ""
}
# "YYYY-MM-DDTHH:MM:SSZ" -> seconds since the civil epoch (UTC).
function iso_secs(iso,   yy, mo, dd, h, mi, se) {
    yy = substr(iso, 1, 4) + 0; mo = substr(iso, 6, 2) + 0; dd = substr(iso, 9, 2) + 0
    h = substr(iso, 12, 2) + 0; mi = substr(iso, 15, 2) + 0; se = substr(iso, 18, 2) + 0
    return days_from_civil(yy, mo, dd) * 86400 + h * 3600 + mi * 60 + se
}
# UTC seconds -> local "HH:MM" via the Europe/Berlin offset at that moment.
function local_hm(secs,   z, yy, mo, dd, sod, loc) {
    z = int(secs / 86400)
    civil_from_days(z)
    yy = civil_y; mo = civil_m; dd = civil_d
    sod = secs - z * 86400
    loc = secs + berlin_offset(yy, mo, dd, sod)
    z = int(loc / 86400)
    sod = loc - z * 86400
    return sprintf("%02d:%02d", int(sod / 3600), int((sod % 3600) / 60))
}

# Parse stop s's raw JSON into dep_* arrays (dep_n[s] rows): line, headsign,
# local time, realtime flag, delay minutes. Cancelled departures are skipped
# (place.cancelled, the top-level cancelled/tripCancelled pair). Records are
# isolated at the next {"place": marker; the trailing stop-level "place"
# object after the stopTimes array does not match that marker.
function oepnv_parse(s,   json, rest, i, rec, body, j, p, placepart, n, dep, sched, rt, hs, line, pc, pair, cancelled, tripcancelled, dsecs, ssecs) {
    json = oepnv_json[s]
    rest = json
    n = 0
    while ((i = index(rest, "{\"place\":")) > 0) {
        rec = substr(rest, i)
        body = substr(rec, 10)                       # after the 9-char marker
        j = index(body, "{\"place\":")
        if (j > 0) rec = substr(rec, 1, 9 + j - 1)   # isolate this record
        rest = substr(rest, i + 9)
        dep = json_str(rec, "departure")
        sched = json_str(rec, "scheduledDeparture")
        if (dep == "" || sched == "") continue
        # place.cancelled: only inside the place object (before top-level "mode")
        p = index(rec, ",\"mode\":\"")
        placepart = (p > 0 ? substr(rec, 1, p - 1) : rec)
        pc = json_bool(placepart, "cancelled")
        if (pc == "") pc = 0
        # top-level pair: "cancelled":…,"tripCancelled":… (unique adjacency)
        cancelled = 0; tripcancelled = 0
        if (match(rec, /"cancelled":(true|false),"tripCancelled":(true|false)/)) {
            pair = substr(rec, RSTART, RLENGTH)
            cancelled = json_bool(pair, "cancelled")
            tripcancelled = json_bool(pair, "tripCancelled")
        }
        if (pc || cancelled || tripcancelled) continue
        dsecs = iso_secs(dep); ssecs = iso_secs(sched)
        # Drop past departures (1 min grace): the WLAN-free redraws every
        # OEPNV_RENDER_INTERVAL re-parse the same file, so tile and view keep
        # showing the real next departures without a new fetch. With no epoch
        # (host renders without a clock) nothing is dropped.
        if (epoch != "" && dsecs + 60 < epoch) continue
        n++
        dep_line[s, n] = json_str(rec, "displayName")
        if (dep_line[s, n] == "") dep_line[s, n] = json_str(rec, "routeShortName")
        dep_head[s, n] = json_str(rec, "headsign")
        dep_rt[s, n] = json_bool(rec, "realTime")
        dep_time[s, n] = local_hm(dsecs)
        dep_delay[s, n] = int((dsecs - ssecs) / 60 + (dsecs >= ssecs ? 0.5 : -0.5))
    }
    dep_n[s] = n
}

# ÖPNV detail view (own view, opened from the home tile like the muell view):
# one section per configured stop with up to four departures — line bold left,
# headsign, realtime dot, time (bold with dot when realtime, grey for plan
# time) and "+N" delay. Shows ALL directions (no filter — the home tile filters).
# Works without weather data. Footer carries the Transitous source line (policy
# requirement). Nav row is own layout: only the back link, no weather tabs.
function oepnv_view(   s, i, n, ty, ry, mins, stamp, iname) {
    text("B", 38, 36, 772, 109, "", "‹ Übersicht")
    box(36, 170, 1000, 2, "B")
    text("B", 44, 36, 700, 200, "", "Abfahrten")
    if (oepnv_stand != "") {
        mins = (int(oepnv_stand / 100) * 60 + oepnv_stand % 100 + int(offset / 60) + 1440) % 1440
        stamp = sprintf("%02d:%02d", int(mins / 60), mins % 60)
        if (oepnv_stale) text("B", 28, 700, 36, 212, "", "Offline · Stand " stamp)
        else text("R", 28, 700, 36, 212, "g", "Stand " stamp)
    }
    if (nstops == 0) {
        text("R", 32, 36, 536, 262, "g", "Noch keine Daten")
        text("R", 26, 36, 536, 310, "g", "Erscheinen nach der ersten")
        text("R", 26, 36, 536, 346, "g", "Aktualisierung über WLAN.")
    }
    for (s = 1; s <= nstops && s <= 2; s++) {
        ty = (s == 1 ? 262 : 680)
        # mode icon before the section label; the label gets the full width
        # right of it (long stop names must not run into the screen edge)
        if (stop_mode[s] == "TRAM") iname = "tram-48"
        else iname = "bus-48"
        img(iname, 36, ty - 6)
        text("B", 36, 96, 36, ty, "", stop_label[s])
        box(36, ty + 50, 1000, 2, "B")
        n = dep_n[s]; if (n > 4) n = 4
        if (n == 0) {
            text("R", 30, 36, 536, ty + 74, "g", "Keine Abfahrten")
            continue
        }
        for (i = 1; i <= n; i++) {
            ry = ty + 74 + (i - 1) * 88
            text("B", 44, 56, 900, ry, "", dep_line[s, i])
            text("R", 34, 140, 262, ry + 8, "", dep_head[s, i])
            if (dep_rt[s, i]) box(826, ry + 16, 14, 14, "B")
            if (dep_rt[s, i]) text("B", 44, 852, 90, ry, "", dep_time[s, i])
            else text("R", 44, 852, 90, ry, "g", dep_time[s, i])
            if (dep_delay[s, i] >= 1)
                text("R", 24, 990, 36, ry + 12, "g", "+" dep_delay[s, i])
        }
    }
    box(36, 1330, 1000, 2, "B")
    text("R", 24, 36, 36, 1348, "cg", "Daten: transitous.org · Quellen und Bedingungen: transitous.org/sources")
    text("R", 24, 36, 36, 1384, "cg", "Abfrage im WLAN-Fenster · Zeiten in Europe/Berlin")
}

# ÖPNV home tile (third row, 490x380 at y=AY): title + stand stamp, then per
# configured stop a mode icon (tram-48/bus-48) with the label, and the NEXT
# MATCHING departure as ONE row (line bold 48 px + short direction + time 38 px
# + delay). Directions are filtered by stop_filter[s]
# (case-insensitive substring on the headsign, from config via loop.sh -v);
# empty filter shows the next departure regardless of direction. The detail
# view lists all directions unfiltered. Footer with the source line. x is the
# slot position from home_view; when enabled ÖPNV always takes the LEFT slot
# (loop.sh's OEPNV_TILE tap zone relies on that).
function oepnv_tile(x,   L, R, s, ry, mins, stamp, ts, tf, i, idx, iname, hs, p) {
    frame(x, AY, AW, AH, TT)
    L = x + 20; R = 1072 - (x + AW - 20)
    text("B", 44, L, R, AY + 14, "", "ÖPNV")
    if (oepnv_stand != "") {
        mins = (int(oepnv_stand / 100) * 60 + oepnv_stand % 100 + int(offset / 60) + 1440) % 1440
        stamp = sprintf("%02d:%02d", int(mins / 60), mins % 60)
        if (oepnv_stale) text("B", 22, x + 250, R, AY + 24, "", "Offline")
        else text("R", 22, x + 250, R, AY + 24, "g", "Stand " stamp)
    }
    box(x + 16, AY + 68, AW - 32, 3, "B")
    if (nstops == 0) {
        text("R", 30, L, R, AY + 92, "g", "Noch keine Daten")
        text("R", 24, L, R, AY + 134, "g", "Erscheinen nach der ersten")
        text("R", 24, L, R, AY + 164, "g", "Aktualisierung über WLAN.")
        return
    }
    ry = AY + 80
    for (s = 1; s <= nstops && s <= 2; s++) {
        # mode icon + label row (icon 48 px, label vertically centred beside it)
        if (stop_mode[s] == "TRAM") iname = "tram-48"
        else iname = "bus-48"
        img(iname, x + 20, ry)
        text("R", 24, x + 78, R, ry + 12, "g", stop_label[s])
        ry += 52
        # first departure matching the direction filter (empty filter = next)
        idx = 0
        for (i = 1; i <= dep_n[s]; i++) {
            if (idx == 0 && (stop_filter[s] == "" || \
                index(tolower(dep_head[s, i]), tolower(stop_filter[s])) > 0))
                idx = i
        }
        if (idx == 0) {
            if (dep_n[s] == 0) text("R", 24, L, R, ry, "g", "Keine Abfahrten")
            else text("R", 22, L, R, ry, "g", "Keine Abfahrt nach " stop_filter[s])
            ry += 60
            continue
        }
        # ONE row: line (bold 48 px) + short direction + time (38 px) + delay.
        # The direction is cut at " über " so long headsigns cannot run into
        # the time column — byte-safe via index/substr (no length(), host and
        # busybox agree). The full headsign stays on the detail view.
        text("B", 48, L, R, ry, "", dep_line[s, idx])
        hs = dep_head[s, idx]
        p = index(hs, " über ")
        if (p > 0) hs = substr(hs, 1, p - 1)
        text("R", 22, x + 110, 724, ry + 14, "g", hs)
        ts = (dep_rt[s, idx] ? "B" : "R"); tf = (dep_rt[s, idx] ? "" : "g")
        text(ts, 38, x + 320, 622, ry + 6, tf, dep_time[s, idx])
        if (dep_delay[s, idx] >= 1)
            text("R", 20, x + 428, R, ry + 12, "g", "+" dep_delay[s, idx])
        ry += 60
    }
    text("R", 20, L, R, AY + 334, "g", "Daten: transitous.org/sources")
}

function home_view(   slot) {
    # Start overview: weather tile (left, tap opens "today"), date tile with the
    # next holiday (right), the compact countdown tile below left and the waste
    # calendar tile below right (only when muell_file is supplied). Geometry
    # lives in BEGIN and must match loop.sh's WEATHER_TILE/COUNTDOWN_TILE knobs.
    # Optional third row (y=AY): at most TWO of the three optional tiles fit
    # (two half-width slots). Priority: ÖPNV > Luftqualität > NAS — a third
    # enabled tile is NOT drawn on home (documented in README). The ÖPNV tile
    # always takes the left slot when enabled (loop.sh's OEPNV_TILE tap zone
    # relies on that); air/NAS have no tap zones.
    weather_tile(TY)
    date_tile(TY)
    countdown_tile()
    if (muell_file != "") waste_tile()
    slot = 0
    if (oepnv_on && slot < 2) { slot++; oepnv_tile(slot == 1 ? 36 : 546) }
    if (air_on && slot < 2) { slot++; air_tile(slot == 1 ? 36 : 546) }
    if (nas_on && slot < 2) { slot++; nas_tile(slot == 1 ? 36 : 546) }
}

# Next hours, every 1 h, in two full-width rows of 7 slots below the tiles
# (today view): 14 slots = 14 hours ahead. Each row draws its own rule.
function hourly_strip(   start, i, s, row, col, x, r, R) {
    start = nh
    for (i = nh - 1; i >= 0; i--) if (ht[i] > now) start = i
    for (s = 0; s < 14 && start + s < nh; s++) {
        i = start + s; row = int(s / 7); col = s % 7
        x = 36 + 143 * col; r = 1072 - x - 143; R = 720 + 274 * row
        if (col == 0) box(36, R, 1000, 2, "B")
        text("R", 32, x, r, R + 20, "cg", hm(ht[i]))
        img(icon(hcode[i], hday[i]) "-86", x + 29, R + 64)
        text("B", 43, x, r, R + 158, "c", deg(htemp[i]))
        text("R", 32, x, r, R + 216, "cg", pct(hrain[i]))
    }
}

# Sunshine duration (Open-Meteo seconds) as German decimal hours: "8,0 h".
function hours_min(sec,   s) {
    s = sprintf("%.1f", sec / 3600)
    gsub(/\./, ",", s)
    return s " h"
}

# UV index rounded to the four icon levels: 0-2 low, 3-5 moderate, 6-7 high,
# 8+ very high (matching the uv-0..uv-3 icons from tools/make_icons.py).
function uv_icon(v,   u) {
    u = v + 0.5
    if (u < 3) return "uv-0"
    if (u < 6) return "uv-1"
    if (u < 8) return "uv-2"
    return "uv-3"
}

# Moon phase from the civil date alone (no fetch): age against the reference
# new moon 2000-01-06 18:14 UTC (~0.76 d), synodic month 29.530588853 d, eight
# segments centred on the principal phases. Day precision is enough for a text
# line. Verified against 2024-04-08 (new moon) and 2025-03-14 (full moon).
function moon_idx(y, m, d,   days, age) {
    days = days_from_civil(y, m, d) - days_from_civil(2000, 1, 6) - 0.76
    age = days - int(days / 29.530588853) * 29.530588853
    if (age < 0) age += 29.530588853
    return int((age + 1.84566180) / 3.69132361) % 8
}
function moon_name(y, m, d,   n, name) {
    split("Neumond zunehmende_Sichel zunehmender_Halbmond zunehmender_Mond Vollmond abnehmender_Mond abnehmender_Halbmond abnehmende_Sichel", n, " ")
    name = n[moon_idx(y, m, d) + 1]
    gsub(/_/, " ", name)
    return name
}

# One small info tile: frame, a dynamic 86 px icon centred on top and one
# centred text line below (icons from tools/make_icons.py, tile_icons()).
function info_tile(x, y, w, h, iname, line, px) {
    frame(x, y, w, h, 3)
    img(iname "-86", x + int((w - 86) / 2), y + 14)
    text("R", px, x + 12, 1072 - (x + w - 12), y + 112, "c", line)
}

# The three info tiles on today (UV index, sunshine hours, moon phase) in the
# reserved lower area. UV and sunshine need the trailing daily fields; without
# them (old CSVs) their tiles show a dash until the first fetch with the new
# URL has succeeded. The moon phase is computed locally and always shows.
function info_tiles(   uvt, s) {
    uvt = "-"
    if (ti >= 0 && duv[ti] != "") uvt = sprintf("%d", duv[ti] + 0.5)
    info_tile(36, 1260, 320, 176, (ti >= 0 && duv[ti] != "" ? uv_icon(duv[ti]) : "uv-0"), "UV-Index " uvt, 30)
    s = "-"
    if (ti >= 0 && dsun[ti] != "") s = hours_min(dsun[ti])
    info_tile(376, 1260, 320, 176, "sunshine", "Sonne " s, 30)
    info_tile(716, 1260, 320, 176, "moonphase-" moon_idx(y, m, d), moon_name(y, m, d), 24)
}

function today_view() {
    nav()
    weather_tile_full(TY2)
    hourly_strip()
    # Reserved lower area: three small tiles with dynamic icons.
    if (today != "") info_tiles()
}

# 10-day detail view: one row per day with label, icon, rain-chance dots, rain
# amount, then min, a bar placing the day's range within the 10 days'
# coldest-to-warmest, and max.
function week_view(   lo, hi, k, i, r, dd, dots, rain, span, x1, x2) {
    nav()
    lo = 999; hi = -999
    for (k = 0; k < 10 && ti >= 0 && ti + k < nd; k++) {
        i = ti + k
        if (dmin[i] != "" && dmin[i] + 0 < lo) lo = dmin[i] + 0
        if (dmax[i] != "" && dmax[i] + 0 > hi) hi = dmax[i] + 0
    }
    for (k = 0; k < 10 && ti >= 0 && ti + k < nd; k++) {
        i = ti + k; r = 181 + 123 * k
        if (k == 0) text("B", 43, 36, 840, r + 36, "", "Heute")
        else {
            dd = substr(dt[i], 9, 2) + 0
            text("R", 40, 36, 893, r + 40, "g", substr(dayname[weekday(substr(dt[i], 1, 4) + 0, substr(dt[i], 6, 2) + 0, dd) + 1], 1, 2))
            text("B", 43, 129, 858, r + 36, "", dd)
        }
        img(icon(dcode[i], 1) "-86", 222, r + 18)
        dots = int((drain[i] + 10) / 20); if (dots > 5) dots = 5
        img("dots-" dots, 329, r + 49)
        if (dsum[i] == "" || dsum[i] < 0.05) rain = dots ? "0 mm" : "trocken"  # "trocken" beside filled dots reads as a contradiction
        else rain = (dsum[i] < 0.5 ? "<1" : sprintf("%.0f", dsum[i])) " mm"
        text("R", 32, 543, 407, r + 43, "g", rain)
        text("R", 47, 650, 307, r + 38, "c", deg(dmin[i]))
        text("R", 47, 929, 36, r + 38, "c", deg(dmax[i]))
        box(775, r + 56, 143, 11, "GRAYD")
        if (dmin[i] != "" && dmax[i] != "") {
            span = hi > lo ? hi - lo : 1
            x1 = 775 + int((dmin[i] - lo) * 143 / span + 0.5); x2 = 775 + int((dmax[i] - lo) * 143 / span + 0.5)
            if (x2 - x1 < 11) { x1 = x2 - 11 < 775 ? 775 : x2 - 11; x2 = x1 + 11 }
            box(x1, r + 56, x2 - x1, 11, "B")
        }
        if (k < 9) box(36, r + 121, 1000, 2, "GRAYA")
    }
    if (ti < 0) text("R", 40, 36, 36, 235, "", "Keine Vorhersage für heute")
}

BEGIN {
    FS = ","; sec = 0; nh = 0; nd = 0; ndates = 0; nholidays = 0; offset = 0; muell_n = 0  # counters must start numeric: an unset one indexes as ""
    nair = 0; nnas = 0; airsec = 0; nstops = 0
    today = ""; ti = -1
    if (view == "") view = "home"
    if (cd == "") cd = 0
    if (mw == "") mw = 0
    # Home tile row and today tile row: loop.sh's WEATHER_TILE tap knob must
    # match TX1/TY/TW/TH (home row only; the today row has no tap zone).
    TX1 = 36; TX2 = 546; TY = 110; TY2 = 190; TW = 490; TH = 510; TT = 4
    # Compact countdown tile (home, left cell of the second row): loop.sh's
    # COUNTDOWN_TILE tap knob must match CX/CY/CW/CH.
    CX = 36; CY = 640; CW = 490; CH = 320; CT = 4
    # Waste calendar tile (home, right cell of the second row, no tap zone).
    MX = 546; MY = 640; MW = 490; MH = 320
    # Optional third row on home (y=AY, two half-width slots at x=36/546):
    # ÖPNV, air quality and NAS tiles share this geometry; home_view assigns
    # the slots by priority (ÖPNV > Luft > NAS, max two drawn).
    AY = 980; AW = 490; AH = 380
    # Detail navigation row: loop.sh's NAV_BACK_X/NAV_MID_X must match NBX/NMX.
    # Two tabs only (Heute/10 Tage); the ÖPNV detail view has its own nav row
    # with just the back link (like the muell view), opened via its home tile.
    NBX = 300; NMX = 668
    split("Montag Dienstag Mittwoch Donnerstag Freitag Samstag Sonntag", dayname, " ")
    split("Januar Februar März April Mai Juni Juli August September Oktober November Dezember", monname, " ")
}
{ sub(/\r$/, "") }
# Waste calendar (muell.ics): identified by its explicit name like dates_file,
# and every line ends in next so ICS content never reaches the weather rules
# below (which would misread it as forecast data and corrupt the section
# counter). Not fetched: the file is updated yearly from the PC (see README).
muell_file != "" && FILENAME == muell_file {
    line = $0
    if (line ~ /^DTSTART;VALUE=DATE:/) {
        v = substr(line, 20)
        muell_n++
        muell_date[muell_n] = substr(v, 1, 4) "-" substr(v, 5, 2) "-" substr(v, 7, 2)
        muell_time[muell_n] = ""
        next
    }
    if (line ~ /^DTSTART:/) {
        # DTSTART:YYYYMMDDTHHMMSSZ -> local civil date via the Europe/Berlin
        # offset at that moment (all-day events are coded as UTC the day before).
        v = substr(line, 9)
        yy = substr(v, 1, 4) + 0; mm = substr(v, 5, 2) + 0; dd = substr(v, 7, 2) + 0
        secs = substr(v, 10, 2) * 3600 + substr(v, 12, 2) * 60 + substr(v, 14, 2)
        total = days_from_civil(yy, mm, dd) * 86400 + secs + berlin_offset(yy, mm, dd, secs)
        z = int(total / 86400)
        civil_from_days(z)
        muell_n++
        muell_date[muell_n] = sprintf("%04d-%02d-%02d", civil_y, civil_m, civil_d)
        rest = total - z * 86400
        muell_time[muell_n] = (rest > 0 ? sprintf("%02d:%02d", int(rest / 3600), int((rest % 3600) / 60)) : "")
        next
    }
    if (line ~ /^SUMMARY:/ && muell_n > 0) {
        sm = substr(line, 9)
        if (sm == "Mobile Problemmüll- und Wertstoffsammlung") sm = "Wertstoffmobil"
        # Fixed short titles keep waste-tile lines within the frame.
        if (sm == "Christbaumabfuhr") sm = "Christbaum"
        muell_title[muell_n] = sm
        next
    }
    next
}
# Air quality (air.csv, fourth input): the same CSV section shape as the weather
# file (meta, current, hourly), identified by its explicit name like the other
# optional inputs; every line ends in next so it never reaches the weather rules
# below. Fetched once per UTC day by loop.sh (plain http, Open-Meteo air-quality
# API); pollen arrives hourly, the tile uses today's maximum per type.
FILENAME == air_file {
    if ($0 == "") { airsec++; next }
    if (airsec == 0) next                      # meta header and values
    if ($1 == "time") next                     # section header rows
    if (airsec == 1) { air_time = $1; air_aqi = $2; air_pm = $3; next }
    if (airsec == 2) {
        nair++
        airht[nair] = $1; airbirch[nair] = $2; airgrass[nair] = $3; airalder[nair] = $4
        next
    }
    next
}
# NAS status (nas.txt, fifth input): loop.sh prepends "stand,HHMM" (UTC of the
# fetch); the remaining lines are the endpoint's plain text — line 1 the short
# state word, the following ones details. Every line ends in next (weather rules!).
FILENAME == nas_file {
    if ($0 == "") next
    if ($0 ~ /^stand,/) { nas_stand = substr($0, 7); next }
    nnas++
    nasline[nnas] = $0
    next
}
# ÖPNV departures (oepnv.txt, sixth input): loop.sh writes "stand,HHMM" (UTC of
# the fetch), then per configured stop "stop,MODE,LABEL" followed by the raw
# Transitous JSON reply (compact single line). Every line ends in next so it
# never reaches the weather rules below. The JSON is parsed in oepnv_parse()
# (busybox-safe: index/substr only, no capture groups).
# oepnv_filter_tram/oepnv_filter_bus (from loop.sh -v, config values) select
# which directions the HOME TILE shows: a departure matches when its headsign
# contains the filter word (case-insensitive substring). Empty filter = show
# the next departure regardless of direction. The detail view never filters.
FILENAME == oepnv_file {
    if ($0 ~ /^stand,/) { oepnv_stand = substr($0, 7); next }
    if ($0 ~ /^stop,/) {
        nstops++
        oepnv_rest = substr($0, 6)          # "MODE,LABEL" (label may contain commas)
        oepnv_c = index(oepnv_rest, ",")
        stop_mode[nstops] = substr(oepnv_rest, 1, oepnv_c - 1)
        stop_label[nstops] = substr(oepnv_rest, oepnv_c + 1)
        if (stop_mode[nstops] == "TRAM") stop_filter[nstops] = oepnv_filter_tram
        else stop_filter[nstops] = oepnv_filter_bus
        next
    }
    if (nstops > 0) oepnv_json[nstops] = oepnv_json[nstops] " " $0
    next
}
# Identify the optional second input by its explicit name, not NR != FNR: the
# weather file may be empty, and a third input would make that idiom ambiguous.
dates_file != "" && FILENAME == dates_file {
    line = $0
    if (line ~ /^[ \t]*(#|$)/) next
    p = index(line, ",")
    if (p == 0) next
    key = substr(line, 1, p - 1); value = substr(line, p + 1)
    sub(/^[ \t]+/, "", key); sub(/[ \t]+$/, "", key)
    sub(/^[ \t]+/, "", value); sub(/[ \t]+$/, "", value)
    gsub(/\|/, "/", value)
    if (value == "") next
    if (key ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) {
        ndates++; date_key[ndates] = key; date_text[ndates] = value; date_once[ndates] = 1
    } else if (key ~ /^[0-9][0-9]-[0-9][0-9]$/) {
        ndates++; date_key[ndates] = key; date_text[ndates] = value; date_once[ndates] = 0
    }
    next
}
/^$/ { sec++; next }
$1 == "time" || $1 == "latitude" { next }
sec == 0 { offset = $4 }
sec == 1 { now = $1; temp = $2; code = $3; hum = $4; isday = $5; feel = $6; wind = $7 }
sec == 2 { ht[nh] = $1; htemp[nh] = $2; hcode[nh] = $3; hrain[nh] = $4; hday[nh] = $5; nh++ }
sec == 3 { dt[nd] = $1; dcode[nd] = $2; dmax[nd] = $3; dmin[nd] = $4; drain[nd] = $5; dsum[nd] = $6; drise[nd] = $7; dset[nd] = $8; duv[nd] = $9; dsun[nd] = $10; nd++ }

END {
    # Local civil date: the Kindle clock is UTC, the forecast supplies the offset.
    if (epoch != "") {
        civil_from_days(int((epoch + offset) / 86400))
        y = civil_y; m = civil_m; d = civil_d
        today = sprintf("%04d-%02d-%02d", y, m, d)
    } else if (now != "") {
        # Keep the old stdin/preview behaviour when no device epoch is supplied.
        y = substr(now, 1, 4) + 0; m = substr(now, 6, 2) + 0; d = substr(now, 9, 2) + 0
        today = substr(now, 1, 10)
    }
    if (today != "")
        for (i = 0; i < nd; i++) if (dt[i] == today) ti = i
    # ÖPNV departures are parsed only when enabled (view/tile unreachable otherwise)
    if (oepnv_on)
        for (i = 1; i <= nstops; i++) oepnv_parse(i)

    header()
    if (view == "home") {
        home_view()
    } else if (view == "muell") {
        muell_view()  # needs no weather data: month pages come from muell.ics alone
    } else if (view == "oepnv") {
        oepnv_view()  # needs no weather data either: departures come from oepnv.txt
    } else if (now == "") {
        # Detail views without any weather data: keep the way back visible.
        nav()
        text("B", 50, 36, 36, 220, "", "Noch keine Wetterdaten")
        text("R", 36, 36, 36, 300, "g", "Erscheinen nach der ersten Aktualisierung über WLAN.")
    } else if (view == "10d") {
        week_view()
    } else {
        today_view()
    }
}
