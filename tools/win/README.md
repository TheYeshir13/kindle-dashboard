# Kindle-Dashboard unter Windows bereitstellen (`tools/win`)

`kindle-install.ps1` ist ein generischer Deploy-Watcher für Windows
(PowerShell 5.1 oder neuer). Er wartet auf ein Laufwerk mit der Markierungsdatei
`extensions/dashboard/loop.sh` und kopiert dann Dateien aus diesem Repository
auf das Laufwerk. Private Config, Termine und Kalender bleiben außerhalb dieses
Repositorys und werden nur über ausdrückliche Overlays übergeben.

## Voraussetzungen

- Windows mit PowerShell 5.1+.
- Dieses Repository lokal ausgecheckt (Standard: `C:\kindle-dashboard-work\kindle-dashboard`,
  änderbar über `-Work` bzw. `-Repo`).
- Auf dem Gerät muss **FBInk extern installiert** sein. FBInk ist nicht Teil
  dieses Repositorys und wird vom Skript nicht mitinstalliert.
- Das Ziellaufwerk muss den Marker `extensions/dashboard/loop.sh` bereits
  enthalten, beispielsweise aus einer früheren Installation oder einer
  einmaligen manuellen Erstkopie.

## Ablauf: erst Watcher, dann USB

1. **Dashboard auf dem Gerät beenden**, bevor das USB-Kabel angeschlossen wird.
2. Watcher starten, zum Beispiel:
   ```powershell
   powershell.exe -ExecutionPolicy Bypass -File tools\win\kindle-install.ps1
   ```
3. **Erst danach** das Gerät per USB anschließen. Mehrere passende Laufwerke
   oder Fehler bei der Laufwerksprüfung führen vor dem ersten Kopiervorgang
   zum Abbruch (fail closed).
4. Nach `Deploy complete` das Laufwerk über **„Hardware sicher entfernen“**
   auswerfen. Das Skript wirft nicht automatisch aus.
5. Start auf dem Gerät durch Eingabe von `;log runme` in der Kindle-Suche.

## Parameter

| Parameter | Standard | Bedeutung |
| --- | --- | --- |
| `-Minutes` | `30` | Maximale Wartezeit in Minuten; `0` = einmalig prüfen. |
| `-Work` | `C:\kindle-dashboard-work` | Basisverzeichnis; daraus ergibt sich `<Work>\kindle-dashboard`. |
| `-Repo` | `''` | Expliziter Pfad zum öffentlichen Code-Repo. |
| `-Config` | `''` | Einzelne Config-Datei, die als `extensions/dashboard/config.local.sh` kopiert wird. |
| `-ConfigRepo` | `''` | Privates Config-Repo. Die Config kommt aus `<ConfigRepo>\extensions\dashboard\config.local.sh`; `-Dates` und `-Muell` lesen ihre Quellen ebenfalls von dort. |
| `-Dates` | aus | Opt-in: `extensions/dashboard/dates.txt` nach `extensions/dashboard/local/dates.txt` kopieren. |
| `-Muell` | aus | Opt-in: `extensions/dashboard/muell.ics` nach `extensions/dashboard/local/muell.ics` kopieren. |
| `-OepnvProbe` | aus | Statt des Normal-Deploys nur `RUNME.sh`, `probe-oepnv.sh` und den One-shot-Marker `OEPNV-PROBE` kopieren. Config-Overlays bleiben möglich. |

Beispiele:

```powershell
# Öffentlichen Code ohne private Overlays deployen
powershell.exe -ExecutionPolicy Bypass -File tools\win\kindle-install.ps1 -Minutes 60

# Code plus Config aus einem separaten privaten Config-Repo;
# Termine und Kalender bleiben zusätzliche ausdrückliche Opt-ins
powershell.exe -ExecutionPolicy Bypass -File tools\win\kindle-install.ps1 -Minutes 0 `
    -Repo C:\kindle-dashboard-work\kindle-dashboard `
    -ConfigRepo C:\kindle-config -Dates -Muell

# Nur den einmaligen ÖPNV-Connectivity-Probe vorbereiten
powershell.exe -ExecutionPolicy Bypass -File tools\win\kindle-install.ps1 -Minutes 0 `
    -Repo C:\kindle-dashboard-work\kindle-dashboard `
    -ConfigRepo C:\kindle-config -OepnvProbe
```

`-Config` hat Vorrang vor der Config aus `-ConfigRepo`. Wer `DATES_FILE` oder
`MUELL_FILE` auf eigene Pfade setzt, muss diese Overlays manuell an die
abweichenden Ziele kopieren; der Watcher kennt nur die Standardpfade unter
`extensions/dashboard/local/`.

## Was kopiert wird

Normal-Deploy (Positivliste):

- `extensions/dashboard/loop.sh`, `render.awk`, `stop.sh`, `probe-oepnv.sh`,
  `config.example.sh`, `dates.example.txt`, `muell.example.ics`
- `tools/RUNME.sh` → `RUNME.sh` im Wurzelverzeichnis des Laufwerks
- `extensions/dashboard/icons/*.png` (binär, unverändert)

Probe-Deploy (`-OepnvProbe`):

- `tools/RUNME.sh` → `RUNME.sh`
- `extensions/dashboard/probe-oepnv.sh`
- `tools/OEPNV-PROBE` → `OEPNV-PROBE` im Wurzelverzeichnis

Textdateien werden nach **LF** konvertiert und **ohne BOM** geschrieben; PNGs
werden binär kopiert. Jede Datei wird zunächst als `<datei>.install-tmp` neben
der Zieldatei geschrieben, per SHA-256 verifiziert und anschließend aufgeräumt.
Overlay-Ziele erhalten vor dem Überschreiben eine Sicherungskopie `<datei>.bak`;
identische Dateien werden übersprungen.

Nach dem Probe-Deploy sicher auswerfen und `;log runme` ausführen. `RUNME.sh`
entfernt den Marker vor dem Probe-Lauf. Das Ergebnis steht anschließend in
`PROBE-OEPNV.txt` im Kindle-Wurzelverzeichnis. Ohne konfigurierte
`OEPNV_STOP_ID` endet der Probe mit `result=config_missing`, bevor WLAN
geändert wird.

## Was nicht enthalten ist

`config.local.sh`, echte `dates.txt`, echte `muell.ics`, `weather.csv`, Logs,
Haltestellen-IDs und FBInk sind nicht Teil des öffentlichen Codes. Sie werden
niemals allein durch einen normalen Deploy aus diesem Repository kopiert.

## Exit-Codes

| Code | Bedeutung |
| --- | --- |
| `0` | Alle Dateien kopiert und verifiziert (identische Overlays übersprungen). |
| `1` | Parameter-/Nutzungsfehler oder unerwarteter Fehler. |
| `2` | Quelldatei(en) fehlen – es wurde nichts deployiert. |
| `3` | Kein Laufwerk mit Marker innerhalb von `-Minutes` gefunden. |
| `4` | Kopier-/Verify-Fehler oder ausstehende Dateien nach Deploy-Beginn. |
| `5` | Laufwerk-Scanfehler oder mehrere passende Laufwerke – Abbruch vor dem ersten Kopiervorgang. |
