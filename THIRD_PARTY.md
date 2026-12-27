# Drittkomponenten und Datenquellen

Das Projekt bündelt keine der folgenden ausführbaren Programme, Geräte-
Komponenten oder Schriftdateien. Die MIT-Lizenz des eigenen Codes ändert deren
jeweilige Lizenz nicht.

## Ursprüngliches Projekt: re-kindle

- Projekt und Autor: **re-kindle** von **Abdennour Kharouri**,
  <https://github.com/abdenourgnx/re-kindle>.
- Herkunft: Der private Entwicklungsverlauf beginnt mit demselben
  Initial-Commit `d1cd993` wie das Original-Repo; dieser öffentliche Export
  wurde mit frischer Historie gestartet. Er enthält eine stark weiterentwickelte
  Paperwhite-4-Ableitung statt einer unveränderten Kopie.
- Lizenzstatus: Das Original-Repo enthält keine formale Lizenz. Nach Angabe
  des Projektbetreuers hat der Originalautor die weitere Nutzung und
  Veränderung über Reddit implizit erlaubt. Die MIT-Lizenz dieses Exports
  bezieht sich auf die eigenständige Weiterentwicklung und die öffentlichen
  API-Integrationen; sie wird nicht als nachträgliche formale Lizenz des
  Originalprojekts dargestellt.

## FBInk

- Projekt: **NiLuJe/FBInk**, <https://github.com/NiLuJe/FBInk>
- Lizenz: **GNU GPLv3 oder später**, siehe Projekt-README und
  <https://www.gnu.org/licenses/gpl-3.0.html>.
- `extensions/dashboard/bin/fbink` ist **nicht enthalten**. Nutzer installieren
  das Binary separat aus der offiziellen Quelle und beachten deren Lizenz- und
  Build-Hinweise. Das Dashboard ruft es nur lokal auf.

## BusyBox und busybox-w32

- BusyBox: <https://busybox.net/>, Lizenz **GPLv2**, siehe
  <https://busybox.net/license.html>.
- busybox-w32: <https://www.frippery.org/busybox/>; zusätzlich gelten die dort
  veröffentlichten Port- und Download-Hinweise.
- Die Programme werden nur für Geräte-Laufzeit bzw. den optionalen
  Host-Gegencheck benötigt und sind nicht enthalten. Beim manuellen Download
  die vom Anbieter veröffentlichte SHA-256-Datei prüfen.

## Open-Meteo

- API und Wetterdaten: <https://open-meteo.com/>
- Datenlizenz: **Creative Commons Attribution 4.0 International (CC BY 4.0)**,
  <https://open-meteo.com/en/licence>; Nutzungsbedingungen:
  <https://open-meteo.com/en/terms>.
- Attribution: **Weather data by Open-Meteo.com**. Die tatsächlichen
  Koordinaten und weiteren Query-Werte bleiben in der lokalen Konfiguration.

## Transitous (derzeit nicht aktiv)

- Projekt: <https://transitous.org/>
- Quellen und deren jeweilige Bedingungen: <https://transitous.org/sources/>
- Es werden derzeit keine Transitous-Daten abgefragt und keine GTFS-/Realtime-
  Dateien mitgeliefert. Vor einer späteren Aktivierung sind User-Agent/Kontakt,
  sichtbare Attribution, Quellenbedingungen und Request-Limits gesondert zu
  prüfen und umzusetzen.

## Kindle-Systemkomponenten

`eips`, `lipc`, `cvm`, RTC/Power-Schnittstellen und die Amazon-Systemfonts sind
Bestandteile des jeweiligen Kindle-Systems. Sie werden nicht kopiert oder
unter einer eigenen Lizenz verbreitet. Das Projekt enthält keine Font-Dateien.

## Host-Werkzeuge

Python und seine Standardbibliothek, PowerShell und Microsoft Edge werden nur
als externe Laufzeit-/Preview-Werkzeuge verwendet und nicht mitgeliefert.
`tools/make_icons.py` verwendet ausschließlich die Python-Standardbibliothek.

## Projekt-Icons

Die 62 mitgelieferten PNGs werden von `tools/make_icons.py` ohne importierte
Bildbibliotheken oder externe Bilddateien erzeugt. Vor diesem Export wurde der
Generator erneut ausgeführt; alle 62 SHA-256-Hashes stimmten mit den
mitgelieferten PNGs überein.
