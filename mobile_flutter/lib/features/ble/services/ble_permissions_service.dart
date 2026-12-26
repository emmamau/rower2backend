import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Résultat de la vérification des permissions BLE / Localisation sur Android.
class BlePermissionCheckResult {
  final bool granted;
  final bool locationServiceRequired;
  final bool permanentlyDenied;
  final int androidSdkInt;
  final List<String> missingPermissions;

  const BlePermissionCheckResult({
    required this.granted,
    this.locationServiceRequired = false,
    this.permanentlyDenied = false,
    this.androidSdkInt = 0,
    this.missingPermissions = const [],
  });

  static const BlePermissionCheckResult ok = BlePermissionCheckResult(granted: true);
}

/// Service léger communiquant avec [MainActivity] sur Android pour vérifier et demander
/// les permissions BLE adaptées à la version d'OS :
/// - Android 12+ (API 31+) : BLUETOOTH_SCAN et BLUETOOTH_CONNECT
/// - Android <= 11 (API <= 30) : ACCESS_FINE_LOCATION + vérification du service de localisation
class BlePermissionsService {
  static const MethodChannel _channel =
      MethodChannel('com.rowerrace.appmobile/ble_permissions');

  /// Vérifie et demande si besoin les permissions Bluetooth sur Android.
  /// Sur iOS / Web / tests unitaires (MissingPluginException), retourne [BlePermissionCheckResult.ok].
  static Future<BlePermissionCheckResult> ensurePermissions({
    bool requestIfMissing = true,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return BlePermissionCheckResult.ok;
    }
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        requestIfMissing ? 'requestBlePermissions' : 'checkBlePermissions',
      );
      if (res == null) return BlePermissionCheckResult.ok;
      final missingRaw = res['missingPermissions'];
      final missing = missingRaw is List
          ? missingRaw.map((e) => e.toString()).toList()
          : const <String>[];
      return BlePermissionCheckResult(
        granted: res['granted'] == true,
        locationServiceRequired: res['locationServiceRequired'] == true,
        permanentlyDenied: res['permanentlyDenied'] == true,
        androidSdkInt: res['sdkInt'] is num ? (res['sdkInt'] as num).toInt() : 0,
        missingPermissions: missing,
      );
    } on MissingPluginException {
      // Environnement de test ou plateforme sans channel natif enregistré
      return BlePermissionCheckResult.ok;
    } catch (_) {
      return BlePermissionCheckResult.ok;
    }
  }

  /// Ouvre les paramètres de l'application ou de localisation sur Android.
  static Future<void> openSettings({bool locationSettings = false}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod(
        locationSettings ? 'openLocationSettings' : 'openAppSettings',
      );
    } catch (_) {}
  }
}
