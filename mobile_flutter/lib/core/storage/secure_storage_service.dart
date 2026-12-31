import 'dart:math';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';
import '../localization/app_strings.dart';

final secureStorageServiceProvider = Provider<SecureStorageService>((ref) {
  return SecureStorageService();
});

class SecureStorageService {
  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  static const String _keyDeviceId = 'device_id';
  static const String _keyJwtToken = 'jwt_token';
  static const String _keyDeviceToken = 'device_token';
  static const String _keyUserId = 'user_id';
  static const String _keyDisplayPseudo = 'display_pseudo';
  static const String _keyGuestPseudo = 'guest_pseudo';
  static const String _keyLastBleRemoteId = 'last_ble_remote_id';
  static const String _keyLastBleDeviceName = 'last_ble_device_name';
  static const String _keyLastHrBleRemoteId = 'last_hr_ble_remote_id';
  static const String _keyLastHrBleDeviceName = 'last_hr_ble_device_name';
  static const String _keyCustomApiUrl = 'custom_api_url';
  static const String _keyLanguage = 'user_language';
  static const String _keyCockpitMetrics = 'cockpit_metrics';
  static const String _keyFtmsBroadcastEnabled = 'ftms_broadcast_enabled';
  static const String _keyGarminWatchPaired = 'garmin_watch_paired';
  static const String _keyGarminWatchDeviceId = 'garmin_watch_device_id';
  static const String _keyCompletedRacesCount = 'completed_races_count';
  static const String _keyGuestConversionShown = 'guest_conversion_prompt_shown';
  static const String _keyFreemiumConversionShown = 'freemium_conversion_prompt_shown';
  static const String _keyNotificationsEnabled = 'notifications_enabled';
  static const String _keyLastFcmToken = 'last_fcm_token';

  /// Récupère ou génère un UUID matériel unique pour l'appareil mobile
  Future<String> getOrCreateDeviceId() async {
    String? devId = await _storage.read(key: _keyDeviceId);
    if (devId == null || devId.trim().isEmpty) {
      devId = 'flutter_${const Uuid().v4()}';
      await _storage.write(key: _keyDeviceId, value: devId);
    }
    return devId;
  }

  Future<String?> getJwtToken() => _storage.read(key: _keyJwtToken);
  Future<void> saveJwtToken(String token) => _storage.write(key: _keyJwtToken, value: token);
  Future<void> clearJwtToken() => _storage.delete(key: _keyJwtToken);

  Future<String?> getDeviceToken() => _storage.read(key: _keyDeviceToken);
  Future<void> saveDeviceToken(String token) => _storage.write(key: _keyDeviceToken, value: token);
  Future<void> clearDeviceToken() => _storage.delete(key: _keyDeviceToken);

  Future<String?> getUserId() => _storage.read(key: _keyUserId);
  Future<void> saveUserId(String userId) => _storage.write(key: _keyUserId, value: userId);

  Future<String?> getDisplayPseudo() => _storage.read(key: _keyDisplayPseudo);
  Future<void> saveDisplayPseudo(String pseudo) => _storage.write(key: _keyDisplayPseudo, value: pseudo);

  Future<String?> getGuestPseudo() => _storage.read(key: _keyGuestPseudo);
  Future<void> saveGuestPseudo(String pseudo) => _storage.write(key: _keyGuestPseudo, value: pseudo);

  /// Retourne un pseudo invité unique et persistant (ex. `Invité-4829`).
  /// Réutilise le pseudo personnalisé ou généré déjà stocké s'il est valide.
  Future<String> getOrCreateGuestPseudo() async {
    const legacyGenericNames = {
      '',
      'rameur_mobile',
      'rameur',
      'anonymous',
      'invité',
      'invite',
      'guest',
      'gast',
      'invitado',
      'ospite',
      'convidado',
    };
    final existingGuest = (await _storage.read(key: _keyGuestPseudo))?.trim() ?? '';
    if (existingGuest.isNotEmpty && !legacyGenericNames.contains(existingGuest.toLowerCase())) {
      return existingGuest;
    }

    final savedUserId = (await _storage.read(key: _keyUserId))?.trim() ?? '';
    final savedDisplay = (await _storage.read(key: _keyDisplayPseudo))?.trim() ?? '';
    if (savedUserId.startsWith('guest_') &&
        savedDisplay.isNotEmpty &&
        !legacyGenericNames.contains(savedDisplay.toLowerCase())) {
      await _storage.write(key: _keyGuestPseudo, value: savedDisplay);
      return savedDisplay;
    }

    final savedLang = (await _storage.read(key: _keyLanguage))?.trim().toLowerCase();
    final effectiveLang =
        (savedLang != null && savedLang.isNotEmpty && savedLang != 'auto')
            ? savedLang
            : PlatformDispatcher.instance.locale.languageCode.toLowerCase();
    final prefix = AppStrings.get('guest_pseudo_prefix', effectiveLang);
    final suffix = 1000 + Random.secure().nextInt(9000);
    final generated = '$prefix-$suffix';
    await _storage.write(key: _keyGuestPseudo, value: generated);
    return generated;
  }

  Future<String?> getLastBleRemoteId() => _storage.read(key: _keyLastBleRemoteId);
  Future<String?> getLastBleDeviceName() => _storage.read(key: _keyLastBleDeviceName);
  Future<void> saveLastBleDevice(String remoteId, String deviceName) async {
    await _storage.write(key: _keyLastBleRemoteId, value: remoteId);
    await _storage.write(key: _keyLastBleDeviceName, value: deviceName);
  }
  Future<void> clearLastBleDevice() async {
    await _storage.delete(key: _keyLastBleRemoteId);
    await _storage.delete(key: _keyLastBleDeviceName);
  }

  Future<String?> getLastHrBleRemoteId() => _storage.read(key: _keyLastHrBleRemoteId);
  Future<String?> getLastHrBleDeviceName() => _storage.read(key: _keyLastHrBleDeviceName);
  Future<void> saveLastHrBleDevice(String remoteId, String deviceName) async {
    await _storage.write(key: _keyLastHrBleRemoteId, value: remoteId);
    await _storage.write(key: _keyLastHrBleDeviceName, value: deviceName);
  }
  Future<void> clearLastHrBleDevice() async {
    await _storage.delete(key: _keyLastHrBleRemoteId);
    await _storage.delete(key: _keyLastHrBleDeviceName);
  }

  Future<String?> getCustomApiUrl() => _storage.read(key: _keyCustomApiUrl);
  Future<void> saveCustomApiUrl(String url) => _storage.write(key: _keyCustomApiUrl, value: url);

  Future<String?> getLanguage() => _storage.read(key: _keyLanguage);
  Future<void> saveLanguage(String lang) {
    final normalized = lang.trim().toLowerCase();
    if (normalized.isEmpty || normalized == 'auto') {
      return _storage.delete(key: _keyLanguage);
    }
    return _storage.write(key: _keyLanguage, value: normalized);
  }

  Future<String?> getCockpitMetrics() => _storage.read(key: _keyCockpitMetrics);
  Future<void> saveCockpitMetrics(String jsonStr) =>
      _storage.write(key: _keyCockpitMetrics, value: jsonStr);

  Future<bool?> getFtmsBroadcastPreference() async {
    final val = await _storage.read(key: _keyFtmsBroadcastEnabled);
    if (val == null) return null;
    return val == 'true';
  }

  Future<bool> getFtmsBroadcastEnabled() async {
    final pref = await getFtmsBroadcastPreference();
    // Actif automatiquement par défaut dès qu'un rameur physique est connecté, sauf désactivation explicite
    return pref ?? true;
  }

  Future<void> saveFtmsBroadcastEnabled(bool enabled) =>
      _storage.write(key: _keyFtmsBroadcastEnabled, value: enabled ? 'true' : 'false');

  Future<bool> getGarminWatchPaired() async {
    final val = await _storage.read(key: _keyGarminWatchPaired);
    return val == 'true';
  }

  Future<void> saveGarminWatchPaired(bool paired) =>
      _storage.write(key: _keyGarminWatchPaired, value: paired ? 'true' : 'false');

  Future<String?> getGarminWatchDeviceId() => _storage.read(key: _keyGarminWatchDeviceId);

  Future<void> saveGarminWatchDeviceId(String deviceId) =>
      _storage.write(key: _keyGarminWatchDeviceId, value: deviceId);

  Future<void> clearGarminWatchPairing() async {
    await _storage.delete(key: _keyGarminWatchPaired);
    await _storage.delete(key: _keyGarminWatchDeviceId);
  }

  Future<String?> readString(String key) => _storage.read(key: key);
  Future<void> writeString(String key, String value) => _storage.write(key: key, value: value);

  Future<int> getCompletedRacesCount() async {
    final raw = await _storage.read(key: _keyCompletedRacesCount);
    return int.tryParse(raw ?? '') ?? 0;
  }

  Future<int> incrementCompletedRacesCount() async {
    final next = (await getCompletedRacesCount()) + 1;
    await _storage.write(key: _keyCompletedRacesCount, value: next.toString());
    return next;
  }

  Future<bool> hasSeenGuestConversionPrompt() async {
    return (await _storage.read(key: _keyGuestConversionShown)) == 'true';
  }

  Future<void> markGuestConversionPromptShown() =>
      _storage.write(key: _keyGuestConversionShown, value: 'true');

  Future<bool> hasSeenFreemiumConversionPrompt() async {
    return (await _storage.read(key: _keyFreemiumConversionShown)) == 'true';
  }

  Future<void> markFreemiumConversionPromptShown() =>
      _storage.write(key: _keyFreemiumConversionShown, value: 'true');

  /// Préférence locale d'activation des notifications (défaut: true)
  Future<bool> getNotificationsEnabled() async {
    final raw = await _storage.read(key: _keyNotificationsEnabled);
    if (raw == null || raw.isEmpty) return true;
    return raw == 'true';
  }

  Future<void> setNotificationsEnabled(bool enabled) =>
      _storage.write(key: _keyNotificationsEnabled, value: enabled ? 'true' : 'false');

  Future<String?> getLastFcmToken() => _storage.read(key: _keyLastFcmToken);

  Future<void> setLastFcmToken(String? token) async {
    if (token == null || token.trim().isEmpty) {
      await _storage.delete(key: _keyLastFcmToken);
    } else {
      await _storage.write(key: _keyLastFcmToken, value: token.trim());
    }
  }

  /// Lecture/écriture générique de paires clé-valeur non sensibles (états UI persistants)
  Future<String?> readValue(String key) => _storage.read(key: key);

  Future<void> writeValue(String key, String value) =>
      _storage.write(key: key, value: value);

  /// Efface la session joueur (déconnexion)
  Future<void> clearUserSession() async {
    await _storage.delete(key: _keyJwtToken);
    await _storage.delete(key: _keyDeviceToken);
    await _storage.delete(key: _keyUserId);
    await _storage.delete(key: _keyDisplayPseudo);
    await _storage.delete(key: _keyFreemiumConversionShown);
    await clearGarminWatchPairing();
  }
}
