import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pi_session.dart';

/// Verschlüsselte Ablage der Zugangsdaten pro Verbindungsprofil.
///
/// Die eigentlichen Geheimnisse werden nativ verschlüsselt:
/// - Android: AES-256-GCM mit Schlüssel im Android-Keystore (Kotlin, MainActivity)
/// - Windows: DPAPI (CryptProtectData) im nativen Runner (C++)
///
/// In den SharedPreferences liegt nur der Ciphertext (Base64). Gespeichert
/// wird nur, wenn der Nutzer die Checkbox im Login-Screen aktiviert.
class SecureCredentialStore {
  SecureCredentialStore([MethodChannel? channel])
    : _crypto = channel ?? const MethodChannel(_channelName);

  static const _channelName = 'de.whosaidtim.openpi/crypto';

  final MethodChannel _crypto;

  String _keyFor(String profileId) => 'secretblob:$profileId';

  bool get _supported => Platform.isAndroid || Platform.isWindows;

  Future<void> save(String profileId, PiSecret secret) async {
    if (!_supported) return;
    final plain = jsonEncode({
      'type': secret.type.name,
      'password': secret.password,
      'privateKeyPem': secret.privateKeyPem,
      'keyPassphrase': secret.keyPassphrase,
    });
    final blob = await _crypto.invokeMethod<String>('encrypt', {'text': plain});
    if (blob == null || blob.isEmpty) {
      throw PlatformException(
        code: 'encrypt_failed',
        message: 'Verschlüsselung der Zugangsdaten fehlgeschlagen.',
      );
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyFor(profileId), blob);
  }

  Future<PiSecret?> load(String profileId) async {
    if (!_supported) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final blob = prefs.getString(_keyFor(profileId));
      if (blob == null || blob.isEmpty) return null;
      final plain = await _crypto.invokeMethod<String>('decrypt', {
        'blob': blob,
      });
      if (plain == null || plain.isEmpty) return null;
      final j = jsonDecode(plain) as Map<String, dynamic>;
      if (j['type'] == 'privateKey') {
        return PiSecret.privateKey(
          j['privateKeyPem'] as String? ?? '',
          keyPassphrase: j['keyPassphrase'] as String?,
        );
      }
      final password = j['password'] as String?;
      if (password == null || password.isEmpty) return null;
      return PiSecret.password(password);
    } catch (_) {
      return null;
    }
  }

  Future<bool> exists(String profileId) async {
    if (!_supported) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_keyFor(profileId)) != null;
    } catch (_) {
      return false;
    }
  }

  Future<void> delete(String profileId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_keyFor(profileId));
    } catch (_) {}
  }
}
