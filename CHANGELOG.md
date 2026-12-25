# Änderungsprotokoll

Alle nennenswerten Änderungen an Open Pi werden in dieser Datei auf Deutsch dokumentiert.

## [1.1] – 26.12.2026

### Hinzugefügt

- Zugangsdaten lassen sich im Login-Screen per Checkbox optional speichern – verschlüsselt im Gerätespeicher (Android-Keystore bzw. Windows-DPAPI) und erst nach erfolgreicher Verbindung.
- Verlauf vor der aktuellen Verbindung: lokal gespeicherte frühere Sitzungen und, falls vorhanden, die `sar`-Daten der letzten sieben Tage vom Pi werden in Detailgraphen, Tagesvergleich und Aktivitätsprotokoll einbezogen.
- Treffer der Netzwerksuche zeigen `IP:Port` und darunter Hostname, gespeichertes Pi-Modell oder SSH-Software; mDNS-Antworten liefern dafür die Zuordnung IP → Hostname.
- Info-Icons mit Dialogen für Suchweise, SSH-Hinweise und Speicherung der Zugangsdaten.

### Geändert

- Netzwerksuche deutlich beschleunigt: TCP-Scan in zwei Richtungen gleichzeitig (von unten hoch und von oben runter), je 20 Verbindungen, mit gemeinsamem Fortschritt – im Test mehr als doppelt so schnell.
- Login-Screen aufgeräumt: großes Logo entfernt, App-Icon klein inline neben „Open Pi“, kürzere Texte, Trefferzeilen zweizeilig.
- README mit Logo, Screenshots und überarbeiteter Featureübersicht.

### Behoben

- Netzwerksuche auf Android: ANR durch Arbeit auf dem UI-Thread beseitigt (Scan läuft im Hintergrund-Isolat), Isolat-Absturz durch fehlerhaften Broadcast-Versand behoben (kein Broadcast mehr, Fehlerbehandlung für Sockets und Isolat), korrekte WLAN-/Ethernet-Adresse über den Verbindungsmanager.
- Kein automatischer Fokus mehr auf Textfelder (auch nicht beim Übernehmen von Treffern/Geräten oder in Datei-Dialogen).

## [1.0] – 24.12.2026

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
