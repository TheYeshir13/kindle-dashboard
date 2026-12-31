# Kindle-Dashboard unter Windows bereitstellen (`tools/win`)

`kindle-overlay-install.ps1` ist der aktive Deploy-Watcher für Windows
(PowerShell 5.1 oder neuer). Er kombiniert öffentlichen Code mit einem
separaten privaten Config-Root. Die frühere einfache `kindle-install.ps1`
wurde in diese Implementierung konsolidiert und ist nicht mehr vorhanden.

## Voraussetzungen

- Windows mit PowerShell 5.1+.
- Öffentliches Code-Repo und privates Config-Repo lokal ausgecheckt.
- Auf dem Gerät muss **FBInk extern installiert** sein; das Skript installiert
  keine Binärdateien von Drittanbietern.
- Das Ziellaufwerk braucht einen Marker. Standard ist
  `extensions/dashboard/menu.json`; mit `-MarkerRelative
  extensions/dashboard/loop.sh` wird der öffentliche Marker verwendet.

**Erst Dashboard beenden und Watcher starten, dann USB anschließen.** Nach
`Deploy complete` sicher auswerfen und mit `;log runme` starten.

## Standard-Deploy

```powershell
powershell.exe -ExecutionPolicy Bypass -File tools\win\kindle-overlay-install.ps1 `
    -PublicRepo C:\kindle-dashboard-work\kindle-dashboard `
    -Repo C:\kindle-config -Config -Dates `
    -MarkerRelative extensions/dashboard/loop.sh
```

`-PublicRepo`, `-Repo` und `-Config` sind im Standard-Modus Pflicht. `-Dates`
ist ein separates Opt-in.

Öffentliche Quellen:

- `extensions/dashboard/loop.sh`, `render.awk`, `stop.sh`, `probe-oepnv.sh`
- `tools/RUNME.sh` → `RUNME.sh`
- `extensions/dashboard/icons/*.png`

Private Quellen und Ziele:

- `config.local.sh` → `extensions/dashboard/config.local.sh` (Pflicht, Backup)
- `muell.ics` → `extensions/dashboard/muell.ics`
- `dates.txt` → `extensions/dashboard/dates.txt` (nur mit `-Dates`, Backup)

Die private Config muss zu diesen Legacy-Zielen passen:

```sh
DATES_FILE="$DIR/dates.txt"
MUELL_FILE="$DIR/muell.ics"
```

Öffentliche Standardinstallationen ohne dieses Overlay verwenden weiterhin die
in `config.example.sh` dokumentierten `local/`-Pfade.

## Isolierter ÖPNV-Probe

```powershell
powershell.exe -ExecutionPolicy Bypass -File tools\win\kindle-overlay-install.ps1 `
    -PublicRepo C:\kindle-dashboard-work\kindle-dashboard -OepnvProbe `
    -MarkerRelative extensions/dashboard/loop.sh
```

Im Probe-Modus wird **nur `-PublicRepo` gelesen**. `-Repo` wird nicht aufgelöst.
Kopiert werden exakt drei öffentliche Dateien:

- `tools/RUNME.sh` → `RUNME.sh`
- `extensions/dashboard/probe-oepnv.sh`
- `tools/OEPNV-PROBE` → `OEPNV-PROBE`

Private Config, Termine, Kalender und Icons bleiben unangetastet. Eine auf dem
Gerät vorhandene Config wird weiterverwendet. Ohne `OEPNV_STOP_ID` endet der
Probe mit `result=config_missing`, bevor WLAN geändert wird. Das Ergebnis steht
anschließend in `PROBE-OEPNV.txt` im Kindle-Wurzelverzeichnis.

## Sicherheit und Fehlerverhalten

- Textdateien werden zu LF ohne BOM normalisiert; PNGs bleiben binär identisch.
- Identische normalisierte Zieldateien werden übersprungen.
- Backups heißen `<ziel>.bak-<SHA256>` und werden vor und nach dem Schreiben
  verifiziert. Klassische `.bak`-Dateien bleiben unangetastet.
- Backup- und Rollback-Fehler sind fatal und werden nicht wiederholt.
- Offene Kopien werden bis zum `-Minutes`-Timeout erneut versucht;
  `-Minutes 0` prüft genau einmal.
- Scanfehler und mehrere passende Laufwerke brechen vor dem ersten Kopieren ab.

## Host-Tests

```powershell
pwsh -NoProfile -File tools\win\test-kindle-overlay-install.ps1
pwsh -NoProfile -File tools\win\test-kindle-overlay-entrypoint.ps1
```

Unter Windows PowerShell 5.1 `powershell.exe` statt `pwsh` verwenden. Die Tests
nutzen ausschließlich synthetische temporäre Roots und Laufwerke. Aktueller
Nachweis: **199 Installer-Assertions und 97 Entry-Point-Assertions** unter
PowerShell 7.7.1. Physische `DriveInfo`-Enumeration, FAT/USB und Gerätetiming
bleiben separate Gerätevalidierung; durch diese Tests wird nichts deployt.

## Exit-Codes

| Code | Bedeutung |
| --- | --- |
| `0` | Kopiert und verifiziert; identische Dateien übersprungen. |
| `1` | Parameterfehler oder unerwarteter Fehler. |
| `2` | Root, Config oder Quelldatei fehlt – nichts deployt. |
| `3` | Kein passendes Laufwerk innerhalb von `-Minutes`. |
| `4` | Kopier-/Verify-Fehler, Rollback-Fehler oder ausstehende Dateien. |
| `5` | Scanfehler oder mehrere passende Laufwerke – Abbruch vor dem Kopieren. |
