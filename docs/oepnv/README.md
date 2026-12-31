# ÖPNV-Karte — Design-Entwurf (Preview-Stufe)

Design-Entwurf für die gemeinsame Abfahrtskarte (Projekt-Idee 1, siehe
`IDEAS.md` im privaten Projekt-Repo). **Nur Preview:** `card-preview.html`
ist ein statischer Entwurf mit **synthetischen Daten** — es ist noch **kein**
Fetch und **kein** Parser implementiert. Das ist der dokumentiert
sanktionierte Schritt vor der Abstimmung zu Attribution, User-Agent und
Request-Limits; Fetch/Parser-Code folgt erst nach Jonathans Freigabe.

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

## Offene Entscheidungen (vor Fetch/Parser-Code)

1. **Option:** Transitous produktiv nutzen (empfohlen, verifiziert) oder
   weiter pausieren? Der statische GTFS-Fallback bleibt pausiert.
2. **Layout:** Variante A, Variante B oder beide (Kachel + Detail-View)?
3. **Attribution/User-Agent/Request-Limits:** Vorschlag —
   User-Agent `kindle-dashboard/0.2 (+https://github.com/TheYeshir13/kindle-dashboard)`,
   Quellenzeile wie im Entwurf, 2 Abrufe (`n=5`) pro stündlichem
   Refresh-Fenster, nachts keine (`NIGHT`).
4. **Config-Format für zwei Haltestellen:** aktuell kennt die private
   Config nur `OEPNV_STOP_ID` (ein Wert, für den Probe); für die Karte
   wären zwei IDs nötig (z. B. `OEPNV_STOP_ID_TRAM` / `OEPNV_STOP_ID_BUS`).

## Nächste Schritte nach den Entscheidungen

1. Fetch in `loop.sh` nur im Refresh-Fenster (2 Requests), normalisierte
   Textdatei als **sechste** awk-Eingabe per `FILENAME` (Muster wie
   `air.csv`/`nas.txt` aus PR #2).
2. `render.awk`: View `oepnv` (und optional Home-Kachel) mit Tests in
   `check.sh`/`check-busybox.sh`, Preview in `preview-views.sh`.
3. `loop.sh`: Nav-Zonen für den dritten Tab bzw. Tap-Zone der Home-Kachel;
   Geometrie-Pins in `check.sh` spiegeln.
4. README-Doku inkl. Attribution; Deploy nur nach gesonderter Freigabe.
