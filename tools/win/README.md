# Kindle-Dashboard unter Windows bereitstellen (`tools/win`)

`kindle-install.ps1` ist ein generischer Deploy-Watcher für Windows
(PowerShell 5.1 oder neuer). Er wartet auf ein Laufwerk (z. B. einen per USB
angeschlossenen Kindle), das die Markierungsdatei `extensions/dashboard/loop.sh`
enthält, und kopiert dann die öffentlichen Dashboard-Dateien aus diesem
Repository auf das Laufwerk. `menu.json` wird bewusst **nicht** als Marker
verwendet, da es nicht zum öffentlichen Export gehört.

## Voraussetzungen

- Windows mit PowerShell 5.1+.
- Dieses Repository lokal ausgecheckt (Standard: `C:\kindle-dashboard-work\kindle-dashboard`,
  änderbar über `-Work` bzw. `-Repo`).
- Auf dem Gerät muss **FBInk extern installiert** sein. FBInk ist nicht Teil des
  öffentlichen Exports und wird vom Skript nicht mitinstalliert.
- Das Ziellaufwerk muss den Marker `extensions/dashboard/loop.sh` bereits
  enthalten (z. B. aus einer früheren Installation oder einer einmaligen
  manuellen Erstkopie des öffentlichen Exports).

## Ablauf: erst Watcher, dann USB

1. **Dashboard auf dem Gerät beenden** (z. B. über `stop.sh` bzw. das Menü),
   bevor das USB-Kabel angeschlossen wird.
2. Watcher starten:
   ```powershell
   powershell.exe -ExecutionPolicy Bypass -File tools\win\kindle-install.ps1
   ```
3. **Erst danach** das Gerät per USB anschließen. Der Watcher prüft alle
   bereiten Laufwerke auf den Marker und deployiert, sobald er gefunden wird.
   Findet er **mehrere** passende Laufwerke oder meldet der Laufwerk-Scan
   **Fehler** (Enumeration oder Inspektion eines Datenträgers), bricht er
   vor dem ersten Kopiervorgang mit Exit-Code 5 ab (fail closed); die
   Scanfehler werden einzeln protokolliert.
4. Nach `Deploy complete` das Laufwerk über **„Hardware sicher entfernen“**
   auswerfen. Das Skript wirft nicht automatisch aus.
5. Start auf dem Gerät z. B. durch Eingabe von `;log runme` in der Suchleiste
   (Debug-Kommando der jeweiligen Kindle-Hack-Umgebung). `RUNME.sh` liegt
   dafür im Wurzelverzeichnis des Laufwerks.

Nach dem Deploy (oder bei Timeout) beendet sich der Watcher mit dem
entsprechenden Exit-Code; für ein weiteres Gerät einfach erneut starten.

## Parameter

| Parameter | Standard | Bedeutung |
| --- | --- | --- |
| `-Minutes` | `30` | Maximale Wartezeit in Minuten auf das Laufwerk; `0` = einmalig prüfen ohne Warten. |
| `-Work` | `C:\kindle-dashboard-work` | Basisverzeichnis; daraus ergibt sich das Standard-Repo `<Work>\kindle-dashboard`. |
| `-Repo` | `''` | Expliziter Repo-Pfad (überschreibt den Standard aus `-Work`). |
| `-Config` | `''` | Optionales Overlay: eine explizit angegebene Datei wird als `extensions/dashboard/config.local.sh` auf das Laufwerk kopiert. |
| `-Dates` | aus | Opt-in: die lokale, ignorierte `extensions/dashboard/dates.txt` aus dem Repo nach `extensions/dashboard/local/dates.txt` auf das Laufwerk kopieren (Standardpfad von `DATES_FILE`). |
| `-Muell` | aus | Opt-in: die lokale, ignorierte `extensions/dashboard/muell.ics` aus dem Repo nach `extensions/dashboard/local/muell.ics` auf das Laufwerk kopieren (Standardpfad von `MUELL_FILE`). |

Beispiele:

```powershell
# Bis zu 60 Minuten auf das Laufwerk warten
powershell.exe -ExecutionPolicy Bypass -File tools\win\kindle-install.ps1 -Minutes 60

# Einmalig prüfen und private Overlays explizit mitgeben
powershell.exe -ExecutionPolicy Bypass -File tools\win\kindle-install.ps1 -Minutes 0 `
    -Config C:\pfad\zu\meiner\config.local.sh -Dates -Muell
```

**Abweichende Pfade:** Wer `DATES_FILE` bzw. `MUELL_FILE` in der eigenen
`config.local.sh` auf benutzerdefinierte Pfade setzt, muss die betroffenen
Overlay-Dateien **manuell** an diese Pfade kopieren. Der Watcher kennt nur die
Standardpfade `extensions/dashboard/local/dates.txt` und
`extensions/dashboard/local/muell.ics` (und legt die `.bak`-Sicherungen dort
an).

## Was kopiert wird (Positivliste)

- `extensions/dashboard/loop.sh`, `render.awk`, `stop.sh`, `config.example.sh`,
  `dates.example.txt`, `muell.example.ics`
- `tools/RUNME.sh` → `RUNME.sh` im Wurzelverzeichnis des Laufwerks
- `extensions/dashboard/icons/*.png` (binär, unverändert)

Textdateien werden nach **LF** konvertiert (CRLF/CR → LF) und **ohne BOM**
geschrieben; PNGs werden binär 1:1 kopiert. Jede Datei wird zunächst als
`<datei>.install-tmp` **neben der Zieldatei auf dem Laufwerk** geschrieben, mit
`Copy-Item` über die Zieldatei kopiert, per SHA-256 verifiziert (Temp gegen
Ziel) und anschließend wieder gelöscht.

## Was nicht enthalten ist

Private und zur Laufzeit generierte Dateien sind **nicht** Teil des
öffentlichen Exports und werden niemals automatisch kopiert, z. B.
`config.local.sh`, `dates.txt`, `muell.ics`, `weather.csv`, Logs und
`menu.json`. Auch **FBInk** ist eine externe Voraussetzung (siehe oben).

Die optionalen Overlays (`-Config`, `-Dates`, `-Muell`) sind ausdrückliche
Opt-ins. `-Config` zielt auf `extensions/dashboard/config.local.sh`, `-Dates`
und `-Muell` auf `extensions/dashboard/local/dates.txt` bzw.
`extensions/dashboard/local/muell.ics`. Vor dem Überschreiben einer
Overlay-Zieldatei legt das Skript eine Sicherungskopie `<datei>.bak` neben der
Zieldatei auf dem Laufwerk an (bei `-Dates`/`-Muell` also im Ordner `local/`);
bei identischem Inhalt wird die Datei übersprungen (kein `.bak`, keine Kopie).

## Exit-Codes

| Code | Bedeutung |
| --- | --- |
| `0` | Alle Dateien kopiert und verifiziert (identische Overlays übersprungen). |
| `1` | Parameter-/Nutzungsfehler oder unerwarteter Fehler. |
| `2` | Quelldatei(en) fehlen – es wurde nichts deployiert. |
| `3` | Kein Laufwerk mit Marker innerhalb von `-Minutes` gefunden (keine Scanfehler; Dateien ausstehend). |
| `4` | Kopier-/Verify-Fehler oder ausstehende Dateien nach Deploy-Beginn. |
| `5` | Laufwerk-Scanfehler (Enumeration/Inspektion, werden einzeln protokolliert) **oder** mehrere Laufwerke mit Marker – Abbruch **vor dem ersten Kopiervorgang** (fail closed; alle Dateien ausstehend). |
