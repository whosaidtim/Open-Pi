<p align="center">
  <img src="assets/logo.png" width="140" alt="Open Pi Logo">
</p>

<h1 align="center">Open Pi</h1>

<p align="center">Raspberry Pi per SSH steuern – auf Android und Windows.</p>

Open Pi verbindet sich direkt per SSH mit deinem Raspberry Pi. Es braucht keine Cloud und keine zusätzliche Software auf dem Pi – nur einen laufenden SSH-Server. Die Oberfläche folgt Material You (Material 3) und passt sich an Handy, Tablet und Desktop an.

## Screenshots

<table align="center">
  <tr>
    <td align="center"><img src="docs/screenshots/01-verbinden.png" width="230" alt="Verbindungsbildschirm mit Netzwerksuche und manueller Anmeldung"><br><sub><b>Verbinden</b></sub></td>
    <td align="center"><img src="docs/screenshots/02-geraet.png" width="230" alt="Geräteübersicht mit Live-Telemetrie"><br><sub><b>Gerät</b></sub></td>
    <td align="center"><img src="docs/screenshots/03-dateien.png" width="230" alt="Dateibrowser mit Ordnern und Dateien auf dem Pi"><br><sub><b>Dateien</b></sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/04-mehr.png" width="230" alt="Übersicht weiterer Funktionen"><br><sub><b>Mehr</b></sub></td>
    <td align="center"><img src="docs/screenshots/05-einstellungen.png" width="230" alt="Einstellungen für Design, Verbindung und Kamera"><br><sub><b>Einstellungen</b></sub></td>
    <td align="center"><img src="docs/screenshots/06-alarme.png" width="230" alt="Alarmmeldung bei gedrosselter Leistung"><br><sub><b>Alarme</b></sub></td>
  </tr>
</table>

## Was die App kann

**Verbinden**
- Sucht den Pi im eigenen Netz: per mDNS, über bekannte `.local`-Namen und mit einem SSH-Port-Scan der /24-Subnetze (von beiden Enden gleichzeitig). Treffer erscheinen als `IP:Port` mit Hostname, SSH-Version oder – wenn das Gerät schon bekannt ist – mit dem Pi-Modell.
- Manuell per Adresse, Benutzername und Passwort oder privatem Schlüssel (PEM). Neue Host-Keys werden angezeigt und können gespeichert werden.
- Zugangsdaten werden nur auf Wunsch gespeichert (Checkbox im Login-Screen), und dann verschlüsselt im Gerätespeicher (Android-Keystore bzw. Windows DPAPI).

**Überwachen**
- Live: CPU-Last, Takt, Temperatur, RAM, Systempartition und Netzwerkdurchsatz, alle drei Sekunden frisch vom Pi.
- Verlauf mit Detailgraphen. Dazu kommen lokal gespeicherte ältere Sitzungen und – falls auf dem Pi `sysstat` läuft – die `sar`-Werte der letzten sieben Tage.
- Drosselung: aktueller und vergangener Status laut `vcgencmd get_throttled` (Unterspannung, Temperatur, Frequenz) plus passende `journalctl`-Einträge seit Systemstart.
- Alarme bei überschrittenen Grenzwerten (CPU, RAM, Temperatur), auf Wunsch als Android-Benachrichtigung.
- Aktivitätsprotokoll mit Tagesvergleich und CSV-Export in die Zwischenablage.

**Steuern und Verwalten**
- systemd-Dienste starten, stoppen, neu starten und Protokolle lesen.
- Docker-Container anzeigen, starten/stoppen/neu starten, Logs lesen, die Weboberfläche öffnen (direkt oder per SSH-Tunnel), Container und Images löschen.
- Terminal mit mehreren Sitzungen, Befehlsverlauf und Favoriten.
- Dateien per SFTP: durchsuchen, bearbeiten, kopieren, verschieben, hoch- und herunterladen.
- GPIO-Pins über `pinctrl` schalten; der aktuelle Zustand wird vom Pi gelesen.
- Cron-Aufgaben des Benutzers bearbeiten, aktivieren/deaktivieren und sofort ausführen; System-Cron wird nur gelesen.
- Prozessliste nach CPU oder RAM sortiert, Prozesse per Signal beenden.
- Kamera: Vorschau von CSI-Modul (`rpicam-vid`) oder USB-Webcam (`ffmpeg`). Der Stream läuft auf dem Pi nur auf `127.0.0.1` und kommt über einen SSH-Tunnel.

## Installation

Fertige Builds liegen unter [Releases](https://github.com/whosaidtim/Open-Pi/releases).

- **Windows:** ZIP entpacken und `open_pi.exe` starten.
- **Android:** APK installieren (Installation aus unbekannten Quellen erlauben). Die APK ist mit dem Open-Pi-Release-Schlüssel signiert; das AAB liegt für den Play Store bereit.

## Auf dem Pi

- SSH-Server muss laufen, z. B. `sudo systemctl enable --now ssh`.
- Für Dienste, GPIO und Docker sind meist sudo-Rechte nötig (Docker alternativ über die Gruppe `docker`).
- Kamera: `rpicam-vid` für CSI-Module oder `ffmpeg` für USB-Webcams.
- Für den 7-Tage-Verlauf: `sysstat` installieren und aktivieren.

## Selbst bauen

Voraussetzungen: Flutter SDK, für Android zusätzlich das Android SDK.

```bash
flutter pub get
flutter run -d windows
flutter run            # Android-Gerät auswählen
```

Release-Builds:

```bash
flutter build apk --release
flutter build appbundle --release
flutter build windows --release
```

Für die Release-Signierung der Android-Builds wird eine lokale `android/app/key.properties` mit dem Keystore erwartet (nicht im Repo). Ohne diese Datei fällt Gradle auf den Debug-Schlüssel zurück.

## Wo welche Daten liegen

Verbindungsprofile, bekannte Host-Key-Fingerprints und – nur bei gesetzter Checkbox – die verschlüsselten Zugangsdaten bleiben auf dem jeweiligen Gerät. Die Tageshistorie für den Verlauf wird lokal unter `openpi_history/` im App-Dokumentenordner gespeichert. Auf den Pi werden keine Daten hochgeladen; die App führt dort nur die Befehle aus, die du auslöst.
