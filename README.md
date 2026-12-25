# Open Pi

Steuerung für deinen Raspberry Pi per SSH – für Android und Windows, im Material-You-Design.

## Funktionen

- **Verbindung:** Automatische Suche im lokalen Netz (mDNS, `.local`-Namen, Subnetz-Scan) oder manuelle SSH-Verbindung mit Passwort oder privatem Schlüssel, inklusive Host-Key-Prüfung.
- **Live-Dashboard:** CPU-Last, Temperatur, Arbeitsspeicher, Datenträger und Netzwerk in Echtzeit, mit Detailansichten und Verlauf.
- **Kamera:** Live-Vorschau von CSI-Kameramodul oder USB-Webcam über einen SSH-Tunnel.
- **Dienste:** systemd-Dienste starten, stoppen und neu starten, Protokolle (journalctl) ansehen.
- **Docker:** Container anzeigen, starten/stoppen/neu starten, Logs und Details ansehen, Weboberflächen über veröffentlichten Port oder SSH-Tunnel öffnen, Container und Images löschen.
- **Terminal:** Echte SSH-Shell mit Befehlsverlauf und Favoriten.
- **Dateien:** Durchsuchen, bearbeiten, kopieren, verschieben, hoch- und herunterladen.
- **Alarme:** Benachrichtigung bei Überschreitung von Grenzwerten (CPU, Speicher, Temperatur).
- **Aktivitätsprotokoll:** Messwerte über Tage hinweg vergleichen und exportieren.
- **GPIO:** Pins des 26-poligen Headers schalten und überwachen.
- **Geplante Aufgaben:** Cron-Jobs ansehen, bearbeiten, deaktivieren und manuell auslösen.
- **Aktive Prozesse:** CPU- und RAM-Verbrauch erkennen und Prozesse beenden.

## Voraussetzungen

- Ein Raspberry Pi mit aktiviertem SSH-Server (z. B. über `sudo systemctl enable --now ssh`).
- Für einige Aktionen (Dienste steuern, GPIO, Docker ohne Gruppe) sind sudo-Rechte bzw. die Docker-Gruppe nötig.
- Für die Kamera wird auf dem Pi `rpicam-vid` (CSI) oder `ffmpeg` (USB) benötigt.

## Starten

```bash
flutter pub get
flutter run -d windows   # Windows
flutter run              # Android (Gerät/Emulator wählen)
```

Passwörter und private Schlüssel werden nur gespeichert, wenn du die Checkbox im Login-Screen aktivierst – dann verschlüsselt im Gerätespeicher (Android-Keystore bzw. Windows-Anmeldeinformationsverwaltung). Gespeichert werden außerdem Verbindungsprofile und vertraute Host-Key-Fingerprints auf dem jeweiligen Gerät.

Die Auslastungshistorie umfasst neben der aktuellen Sitzung auch frühere, lokal gespeicherte Sitzungen sowie – falls auf dem Pi vorhanden – die letzten 7 Tage aus den sysstat-Daten (`sar`) des Raspberry Pi.
