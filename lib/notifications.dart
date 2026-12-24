import 'dart:io';

import 'package:flutter/services.dart';

import 'models.dart';

/// Lokale Benachrichtigungen für Schwellenwert-Alarme.
/// Die App überwacht den verbundenen Pi aktiv; sobald CPU, Speicher oder
/// Temperatur einen Grenzwert überschreiten, erscheint unter Android eine
/// echte Benachrichtigung (nativer Kanal aus MainActivity). Auf Windows
/// erscheinen Alarme in der App selbst.
class AlertNotifications {
  static const _channel = MethodChannel('de.whosaidtim.openpi/notifications');
  bool _ready = false;

  Future<void> initialize() async {
    if (!Platform.isAndroid) {
      _ready = false;
      return;
    }
    try {
      await _channel.invokeMethod<bool>('requestPermission');
      _ready = true;
    } catch (_) {
      _ready = false;
    }
  }

  Future<void> showAlert(AlertItem alert) async {
    if (!_ready || !Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('show', {
        'id': alert.time.millisecondsSinceEpoch % 2000000000,
        'title': alert.title,
        'body': alert.body,
      });
    } catch (_) {}
  }
}
