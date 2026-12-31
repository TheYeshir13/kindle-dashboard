# ÖPNV-Karte — Design-Entwurf (Dokumentation)

Design-Entwurf für die gemeinsame Abfahrtskarte (Projekt-Idee 1, siehe
`IDEAS.md` im privaten Projekt-Repo). **Historisches Dokument:**
`card-preview.html` ist der statische Entwurf mit **synthetischen Daten**,
mit dem Jonathan am 31.12.2026 die Layout-Varianten verglichen hat. Die
daraus entstandene Implementierung ist seit PR #5 auf `main` (Fetch, Parser,
View `oepnv`, Home-Kachel) — Details in der README („Optionale ÖPNV-Karte“).
Dieser Entwurf bleibt als Design-Referenz erhalten.

Zum Ansehen: `card-preview.html` im Browser öffnen (1072×1448 pro Panel,
E-Ink-Optik wie das Dashboard).

## Datenbasis (rechercheverifiziert 27.12.2026, Details in IDEAS.md)

- Quelle: **Transitous** (community-beting MOTIS-2-Dienst auf DELFI-Open-Data),
  `https://api.transitous.org/api/v6/stoptimes?stopId=…&n=5`.
- Feldmapping: Linie aus `displayName`/`routeShortName`, Richtung aus
  `headsign`, Planzeit aus `place.scheduledDeparture`, Ist-Zeit aus
  `place.departure` bei `realTime: true`; **Verspätung = Differenz**
  `departure − scheduledDeparture` (kein eigenes Feld). `mode` unterscheidet
  TRAM/BUS; `cancelled`, `tripCancelled` und `place.cancelled` werden
  herausgefiltert. Zeiten sind ISO-UTC und werden nach Europe/Berlin
  umgerechnet (dafür existiert in `render.awk` bereits `berlin_offset`).
- Zwei feste Haltestellen (IDs bleiben in der privaten Config):
  Hartmannstraße (Tram) und Hexenbruchweg (Bus) — je Steig-ID, die
  Stamm-ID ohne Steig wird mit HTTP 404 abgelehnt.
- **TLS-Vorbehalt:** `http://api.transitous.org` antwortet mit 301 auf
  https; ob der alte Kindle-Stack (curl 7.61.0/OpenSSL 1.0.2q) das
  zuverlässig aufbaut, ist genau der Prüfgegenstand des vorhandenen
  `OEPNV-PROBE` (mit dem privaten Prototyp auf dem Gerät verifiziert).

## Design-Entscheidungen im Entwurf

- **Eine gemeinsame Karte** mit zwei Abschnitten (Jonathans Layoutwunsch),
  je Haltestelle die nächsten **3** Abfahrten (abgefragt wird `n=5`, damit
  nach Filterung genug übrig bleibt).
- **Echtzeit** erkennen: fette Zeit + schwarzer Punkt; **Verspätung** als
  „+N“ in Grau (ab 1 Minute); nur Planzeit: graue Zeit.
- **„Stand HH:MM“** oben rechts — Datenalter laut Architekturregel
  (Fetches nur im WLAN-Refresh-Fenster, Anzeige nie „live“).
- **Quellenzeile** im Footer gemäß Transitous-Nutzungsbedingungen
  (sichtbare Quellenangabe mit Link auf transitous.org/sources).
- **Variante A:** eigene View „ÖPNV“ mit drittem Tab in der Nav-Zeile
  (Nav-Zonen in `loop.sh` müssten dafür erweitert werden).
- **Variante B:** kompakte Kachel auf `home` in der dritten Reihe
  (490×380, neben den optionalen Luftqualität-/NAS-Kacheln), Tap öffnet
  Variante A. Belegung der dritten Reihe ist bei der Entscheidung
  mitzudenken.

## Entscheidungen (31.12.2026, Jonathan)

1. **Option:** Transitous produktiv (freigegeben). Der statische
   GTFS-Fallback bleibt pausiert.
2. **Layout:** Beide — Home-Kachel (linker Slot der dritten Reihe, Tap
   öffnet die View) **und** Detail-View mit drittem Nav-Tab. Abweichung vom
   Entwurf: Die Kachel zeigt die **nächste Abfahrt je Haltestelle**
   zweizeilig (Richtung volle Breite darunter) statt zwei Einzelzeilen —
   lange Headsigns liefen sonst in die Zeitspalte.
3. **Attribution/User-Agent/Request-Limits:** Wie vorgeschlagen bestätigt —
   UA `kindle-dashboard/0.2 (+https://github.com/TheYeshir13/kindle-dashboard)`,
   Quellenzeile auf View und Kachel, 2 Abrufe (`n=5`) pro stündlichem
   WLAN-Fenster, nachts keine.
4. **Config-Format:** `OEPNV_STOP_ID_TRAM`/`OEPNV_STOP_ID_BUS` plus
   `OEPNV_LABEL_TRAM`/`OEPNV_LABEL_BUS` (reale Werte in der privaten
   Config). Der Probe nutzt weiter `OEPNV_STOP_ID`.

## Umsetzung (erledigt, PR #5)

1. Fetch in `loop.sh` im Refresh-Fenster (2 Requests), rohe JSON hinter
   `stop,MODE,LABEL`-Markern in `oepnv.txt` (sechste awk-Eingabe per
   `FILENAME`).
2. `render.awk`: busybox-sicherer JSON-Parser, View `oepnv`, Home-Kachel,
   dritter Nav-Tab; Tests in `check.sh`/`check-busybox.sh`/`check-config.sh`
   und neuer `check-oepnv.sh` (gestubbter Fetch).
3. `loop.sh`: Nav-Zonen für den dritten Tab, Tap-Zone `OEPNV_TILE`;
   Geometrie-Pins in `check.sh` gespiegelt.
4. README-Doku inkl. Attribution; Slot-Priorität dritte Reihe
   (ÖPNV > Luft > NAS, max. zwei Kacheln) dokumentiert.

Offen vor dem Deploy (siehe privates Repo, SESSION-START.md): HTTPS-Probe
auf dem Gerät, Richtungs-Check der Tram-Abfrage, Deploy-Freigabe.
