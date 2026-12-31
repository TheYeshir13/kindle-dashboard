# Beitragen

Kleine, einzeln prüfbare Änderungen sind willkommen. Bitte keine persönlichen
Termine, realen Kalender, lokalen Koordinaten, Haltestellen-IDs, Logs oder
sonstigen privaten Daten committen.

## Prüfung

Die komplette Host-Suite läuft in einem Kommando:

```sh
sh tools/check-all.sh
```

Die einzelnen Schritte (wie check-all.sh sie ausführt):

```sh
sh extensions/dashboard/check.sh
sh extensions/dashboard/check-busybox.sh
sh -n extensions/dashboard/loop.sh
sh -n extensions/dashboard/stop.sh
sh -n extensions/dashboard/probe-oepnv.sh
sh -n tools/RUNME.sh
sh tools/test_runme.sh
sh preview-fixtures.sh
sh preview-views.sh
```

Bei Änderungen am Overlay-Deploy zusätzlich:

```powershell
pwsh -NoProfile -File tools/win/test-kindle-overlay-install.ps1
pwsh -NoProfile -File tools/win/test-kindle-overlay-entrypoint.ps1
```

`check-busybox.sh` beendet sich mit Exit 2, wenn kein BusyBox vorhanden ist.
Für Screenshot-Previews zusätzlich `EDGE=/pfad/zu/msedge.exe sh preview-shots.sh`
verwenden und die 1072x1448-PNGs sichtprüfen.

Bei Pushes und Pull Requests läuft die Suite zusätzlich als GitHub Actions
(`.github/workflows/check.yml`), inklusive BusyBox-Gegencheck und einem
gawk/UTF-8-Cross-Check, der Schriftgrößen-Logik fängt, die auf dem Gerät
anders zählen würde als auf UTF-8-Host-awks.

## Verbindliche technische Regeln

- Shell-Dateien als UTF-8 ohne BOM und mit LF speichern.
- `render.awk` muss mit dem BusyBox-awk des Kindles laufen: niemals `name (expr)`
  als Join schreiben; Kalender nur mit Integer-Arithmetik.
- UTF-8-Zeichen können in `length()` anders zählen als erwartet. Für Zeilen mit
  Umlauten feste Schriftgrößen statt `length()`-basiertem Shrinking verwenden.
- Bei Open-Meteo neue Felder nur ans Ende bestehender Feldlisten anhängen.
- `loop.sh` und `render.awk` immer gemeinsam deployen.
- `config.local.sh`, `dates.txt`, `muell.ics`, `local/`, Wetterdaten und Logs
  bleiben lokal und ignoriert. Tests und Previews verwenden ausschließlich
  synthetische Fixtures.
- Ein Deploy auf ein Gerät erfolgt nur nach ausdrücklicher Freigabe durch den
  jeweiligen Besitzer.

Die regionale Implementierung ist derzeit auf bayerische Feiertage und die
Europe/Berlin-Sommerzeit für ICS-Zeitstempel ausgelegt. Andere Profile müssen
zusammen mit Tests ausdrücklich ergänzt werden.
