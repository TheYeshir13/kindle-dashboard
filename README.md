# Kindle Dashboard

Deutsches E-Ink-Dashboard für einen jailbreakten Kindle Paperwhite 4
(1072x1448 bei 300 ppi). Es zeigt Wetter, Datum/Feiertage, optionale Termine
und einen optionalen Abfallkalender. Zwischen den Aktualisierungen sind WLAN
aus und das Gerät suspendiert; ein RTC-Alarm weckt es wieder.

Dieses Repository enthält den aktiven, generischen Code. Private Konfiguration,
Termine, Kalender und Haltestellen-IDs werden nicht hier versioniert.

## Views

- `home`: Wetter-, Datums-, Countdown- und Abfall-Kachel. Mit aktivierter
  Config kommt eine optionale dritte Kachelreihe hinzu (Luftqualität links,
  NAS-Status rechts, siehe unten).
- `today`: aktuelle Details, 14 Stunden in 1-h-Schritten sowie UV-, Sonnen-
  und Mond-Kacheln.
- `10d`: Zehn-Tage-Übersicht.
- `muell`: Monatsgitter des optionalen lokalen Abfallkalenders.

Touch-Bedienung und Swipes werden von `loop.sh` verarbeitet. Ein Tap auf den
Ortsnamen oben links beendet das Dashboard über `stop.sh` und kehrt zur
Kindle-Startseite zurück.

## Regionales Profil — wichtig

Derzeit sind **bayerische Feiertage** und die **Europe/Berlin-Sommerzeit für
ICS-Zeitstempel** fest in `render.awk` implementiert. `TIMEZONE` in der Config
steuert nur die Open-Meteo-Abfrage. Für andere Regionen müssen diese Profil-
funktionen zusammen mit Tests angepasst werden; die Beispielkonfiguration
wechselt sie nicht automatisch.

## Voraussetzungen

- Kindle Paperwhite 4 mit Jailbreak und LanguageBreak; der dokumentierte Start
  erfolgt über `;log runme`, nicht über KUAL.
- BusyBox `awk`, `curl` oder `wget`, `eips` und die Kindle-`lipc`/Power-
  Management-Schnittstellen.
- **FBInk extern:** Das Binary ist nicht enthalten. FBInk stammt aus
  <https://github.com/NiLuJe/FBInk> und steht unter **GPLv3+**. Installation
  und Lizenzhinweise siehe `THIRD_PARTY.md`.
- Für die optionalen Host-Checks BusyBox beziehungsweise busybox-w32, für
  Previews Python 3 und optional Microsoft Edge. Auch diese Programme werden
  nicht mitgeliefert.

## Konfiguration

1. `extensions/dashboard/config.example.sh` nach
   `extensions/dashboard/config.local.sh` kopieren.
2. `PLACE`, `LAT`, `LON`, `TIMEZONE` und bei Bedarf `OPEN_METEO_URL` anpassen.
   Ohne lokale Config gelten die synthetischen Werte `Beispielstadt`.
3. Für den optionalen ÖPNV-Connectivity-Probe `OEPNV_STOP_ID` und bei Bedarf
   `OEPNV_USER_AGENT` nur in der privaten `config.local.sh` setzen.
4. Optionale Termine und Kalender als synthetische Beispiele ansehen:
   `dates.example.txt` und `muell.example.ics`.
5. Optionale Zusatz-Kacheln (standardmäßig aus): `AIR_QUALITY=1` für die
   Luftqualitäts-Kachel und `NAS_URL` für die NAS-Status-Kachel — Details im
   Abschnitt „Optionale Kacheln" unten.

Standardmäßig legt das Dashboard lokale Eingaben unter
`extensions/dashboard/local/` an. Dort können `dates.txt` und `muell.ics`
abgelegt werden; `LOCAL_DIR`, `DATES_FILE` und `MUELL_FILE` sind in der Config
überschreibbar. Kann eine optionale Eingabe nicht gelesen oder angelegt werden,
nutzt das Dashboard für diese Datei `/dev/null` als leeren Fallback. Alle
lokalen Config-, Termin-, Kalender-, Wetter- und Log-dateien sind per
`.gitignore` ausgeschlossen und gehören nicht ins Repo.

## Optionaler ÖPNV-Connectivity-Probe

`extensions/dashboard/probe-oepnv.sh` prüft einmalig HTTP/HTTPS gegen
Transitous und stellt den vorherigen WLAN-Zustand wieder her. Er wird über den
Marker `OEPNV-PROBE` und `;log runme` gestartet, nicht aus `loop.sh` heraus.
Ohne `OEPNV_STOP_ID` endet er mit `result=config_missing`, bevor WLAN geändert
wird. Eine produktive Abfahrtsanzeige ist noch nicht enthalten; für eine
spätere Nutzung bleiben Attribution, Request-Limits und die Bedingungen unter
<https://transitous.org/sources/> zu prüfen. Der Windows-Deploy für den Probe
ist in `tools/win/README.md` beschrieben.

## Optionale Kacheln: Luftqualität und NAS-Status

Beide Kacheln sind standardmäßig **aus** (kein Fetch, kein Layout-Effekt),
haben **keine Tap-Zone** und liegen auf `home` in einer dritten Reihe unter der
Abfall-Reihe (y=980, je 490x380 px). Wie alle Fetches laufen sie **nur im
WLAN-Refresh-Fenster** — nie nachts (`NIGHT`), nie zusätzlich.

**Luftqualität (`AIR_QUALITY=1`)** — Fetch einmal pro UTC-Tag von der
Open-Meteo-Air-Quality-API (`air-quality-api.open-meteo.com`, plain http, CSV;
URL aus `LAT`/`LON`/`TIMEZONE` gebaut oder komplett über `AIR_URL` überschrieben).
Geholt werden `current=european_aqi,pm2_5` und stündlich
`birch_pollen,grass_pollen,alder_pollen`. Die Kachel zeigt die EAQI-Zahl groß
mit Bandwort (0–20 „gut", 20–40 „mäßig", 40–60 „erhöht", 60–80 „schlecht",
80–100 „sehr schlecht", darüber „extrem schlecht"), die PM2,5-Zeile, die
**Tagesmaxima der Pollen** (nur Typen über 0, maximal die zwei höchsten, damit
die Zeile in den Rahmen passt) und unten den Datentag („Daten von heute" /
„Daten vom TT.MM.JJJJ"). Schlägt der Fetch fehl, bleiben die alten Daten mit
ihrem Tag stehen und es wird am nächsten Tag erneut versucht. Laufzeitdateien:
`air.csv`, `air.day` (UTC-Tag des letzten Erfolgs), `air.new`.

**NAS-Status (`NAS_URL`)** — Fetch bei **jedem** Refresh von einem plain-http
Endpunkt im Heimnetz (z. B. ein kleiner Wrapper auf der NAS). Protokoll:
plain text, **erste Zeile = kurzes Statuswort** (wird groß gezeigt, also kurz
halten), danach Detailzeilen (angezeigt werden max. zwei). `loop.sh` stellt
eine `stand,HHMM`-Markierung (UTC des Fetchs) voran; die Fußzeile zeigt die
lokale Zeit („Stand HH:MM"), nach einem fehlgeschlagenen Fetch
**„Offline · Stand HH:MM"** mit dem letzten guten Stand. Titel über
`NAS_LABEL` (Default „NAS"). Laufzeitdateien: `nas.txt`, `nas.new`.
Erreichbarkeit nur im Heim-WLAN; außer Haus zeigt die Kachel „Offline".

Beide Eingabedateien werden wie `dates.txt`/`muell.ics` per `FILENAME` an
`render.awk` gebunden (vierte und fünfte Eingabe); jede Zeile endet in `next`,
damit sie nie in die Wetter-Regeln fällt. Pfade bei Bedarf über `AIR_FILE`,
`AIR_DAY`, `NAS_FILE` überschreibbar. Eine visuelle Vorschau erzeugt
`sh preview-fixtures.sh && sh preview-views.sh` (`preview-home-air.html`).

## Installation und Start

1. FBInk gemäß `THIRD_PARTY.md` extern installieren, sodass das Binary unter
   `extensions/dashboard/bin/fbink` liegt.
2. Das Dashboard-Verzeichnis nach `/mnt/us/extensions/dashboard` und
   `tools/RUNME.sh` nach `/mnt/us/RUNME.sh` kopieren. Shell-Dateien benötigen
   LF und kein BOM.
3. Vor USB das Dashboard sauber über den Ortsnamen beenden oder den Kindle neu
   starten. Danach sicher auswerfen und in der Kindle-Suche eingeben:

   ```text
   ;log runme
   ```

Unter Windows kann stattdessen `tools/win/kindle-overlay-install.ps1` verwendet
werden. Er kombiniert `-PublicRepo` mit einem privaten `-Repo`; Details zu
Pflicht-Config, Legacy-Pfaden, Backups und Probe-Modus stehen in
`tools/win/README.md`. **Erst Watcher starten, dann USB anschließen.**

Bei einem absichtlich retained `OEPNV-PROBE.lock` zuerst sicherstellen, dass
kein Launcher, Probe oder `loop.sh` mehr läuft (im Zweifel neu starten), erst
danach den verwaisten Lock manuell entfernen. Normalstart und Probe verwenden
denselben Lock, damit sie sich nicht überschneiden.

## Entwicklung

```sh
sh tools/check-all.sh          # komplette Host-Suite in einem Kommando
sh extensions/dashboard/check.sh
sh extensions/dashboard/check-busybox.sh
sh -n extensions/dashboard/probe-oepnv.sh
sh tools/test_runme.sh
sh preview-fixtures.sh
sh preview-views.sh
EDGE=/pfad/zu/msedge.exe sh preview-shots.sh
```

Für Deploy-Änderungen zusätzlich:

```powershell
pwsh -NoProfile -File tools/win/test-kindle-overlay-install.ps1
pwsh -NoProfile -File tools/win/test-kindle-overlay-entrypoint.ps1
```

Alle Test- und Preview-Daten sind synthetisch. `preview-fixtures.sh` schreibt
ausschließlich `preview-weather.csv`; echte oder runtime-artige `weather.csv`
wird nicht überschrieben. Erzeugte HTML-/PNG-Dateien und Fixtures sind ignoriert.
Weitere Regeln stehen in `CONTRIBUTING.md`.

## Herkunft

Dieses Projekt begann mit dem KT2-Dashboard **re-kindle** von **Abdennour
Kharouri**, <https://github.com/abdenourgnx/re-kindle>. Die ursprüngliche
600x800-Version wurde für den Paperwhite 4 portiert und anschließend um
eigene Views, Kacheln und Werkzeuge erweitert. Dem Originalautor gilt unser
ausdrücklicher Dank.

## Daten und Attribution

- Wetterdaten: **Open-Meteo**, <https://open-meteo.com/>, Daten nach
  **CC BY 4.0**, <https://open-meteo.com/en/licence>. Attribution:
  „Weather data by Open-Meteo.com“.
- Luftqualität (optionale Kachel): **Open-Meteo Air Quality API**,
  <https://open-meteo.com/>, Daten nach **CC BY 4.0**. Attribution:
  „Air quality data by Open-Meteo.com“.
- ÖPNV: Der optionale Connectivity-Probe verwendet Transitous; eine
  produktive Abfahrtsanzeige ist noch nicht aktiv. Quellen und Bedingungen:
  <https://transitous.org/sources/>. User-Agent und Haltestellen-ID kommen aus
  der privaten Config; vor einer produktiven Nutzung werden Attribution und
  Request-Limits gesondert geprüft.

## Lizenz

Eigener Code und die generierten Projekt-Icons stehen unter der MIT-Lizenz,
siehe `LICENSE`. Diese Lizenz bezeichnet die eigenständige Weiterentwicklung
und die öffentlichen API-Integrationen; sie wird nicht als nachträgliche
formale Lizenz des Originalprojekts **re-kindle** dargestellt. Herkunft,
Lizenzstatus, Drittkomponenten und Datenquellen sind in `THIRD_PARTY.md`
dokumentiert. Die MIT-Lizenz ändert insbesondere nicht die GPL-Bedingungen
von FBInk oder BusyBox.
