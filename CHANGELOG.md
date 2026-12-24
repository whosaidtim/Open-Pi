# Änderungsprotokoll

Alle nennenswerten Änderungen an Open Pi werden in dieser Datei auf Deutsch dokumentiert.

## [1.0.0] – 24.12.2026

Erste offizielle Version von Open Pi für Android und Windows.

### Hinzugefügt

- Echte SSH-Verbindung mit Netzwerkscan (mDNS, `.local`-Namen, Subnetz) und manueller Eingabe, inklusive Host-Key-Prüfung und gespeicherten Verbindungsprofilen.
- Material-You-Oberfläche mit automatischer Anpassung an kleine und große Bildschirme (NavigationBar bzw. NavigationRail), einstellbarer Akzentfarbe und Hell/Dunkel/System-Design.
- Live-Dashboard mit CPU-Last, Temperatur, Arbeitsspeicher, Datenträgern, Netzwerk und Laufzeit.
- Drosselungs-Erkennung über `vcgencmd get_throttled` inklusive historischer Ereignisse seit Systemstart, mit Anzeige von Grund, Takt, Maximaltakt und Kernspannung.
- Kamera-Vorschau für CSI-Module (`rpicam-vid`) und USB-Webcams (`ffmpeg`) über einen SSH-Tunnel.
- Systemdienste starten, stoppen und neu starten sowie systemd-Protokolle ansehen.
- Docker-Container-Verwaltung mit Detailansicht, Logs, Browser-Öffnung über SSH-Tunnel sowie Löschen von Containern und Images.
- SSH-Terminal mit mehreren Sitzungen, Befehlsverlauf und Favoriten.
- Dateizugriff per SFTP mit Editor, Kopieren, Verschieben, Hoch- und Herunterladen.
- Alarme bei Grenzwertüberschreitung mit lokaler Android-Benachrichtigung.
- Aktivitätsprotokoll mit Sitzungsverlauf, Tagesvergleich aus der lokal gespeicherten Historie, Systemereignissen aus `journalctl` und CSV-Export.
- GPIO-Steuerung über `pinctrl`.
- Geplante Aufgaben (Cron) ansehen, bearbeiten, deaktivieren und manuell auslösen.
- Aktive Prozesse nach CPU- und RAM-Verbrauch sortieren und beenden.
- App-Symbol aus `assets/logo.png` für alle Plattformen, inklusive Android-Themed-Icons.

### Behoben

- Falsche CPU-Frequenzanzeige (z. B. „1200.0 GHz“) durch robuste Normierung der Einheiten Hz/kHz/MHz.
- Absturz bei System-Cron-Jobs mit Wochentag 7 (Sonntag) behoben.
- SSH-Terminal-Fehler „Failed to set environment variable: TERM“ behoben.
