import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../models/rowing_metrics.dart';

final bleHeartRateServiceProvider = Provider<BleHeartRateService>((ref) {
  final storage = ref.watch(secureStorageServiceProvider);
  final service = BleHeartRateService(storage);
  ref.onDispose(() => service.dispose());
  return service;
});

final hrConnectionStatusProvider = StreamProvider<BleConnectionStatus>((ref) {
  final service = ref.watch(bleHeartRateServiceProvider);
  return service.statusStream;
});

final hrDeviceNameProvider = Provider<String?>((ref) {
  final service = ref.watch(bleHeartRateServiceProvider);
  ref.watch(hrConnectionStatusProvider);
  return service.deviceName;
});

final hrBpmStreamProvider = StreamProvider<int>((ref) async* {
  final service = ref.watch(bleHeartRateServiceProvider);
  yield service.currentBpm;
  yield* service.bpmStream;
});

void _hrLog(String msg) {
  if (kDebugMode) debugPrint('[BLE-HR] $msg');
}

/// Décode la caractéristique standard BLE Heart Rate Measurement (0x2A37).
/// Retourne le BPM (0..255+ si valide), ou null si le paquet est invalide.
int? decodeHeartRateMeasurement(List<int> bytes) {
  if (bytes.length < 2) return null;
  final flags = bytes[0] & 0xFF;
  final isUint16 = (flags & 0x01) != 0;
  if (isUint16) {
    if (bytes.length < 3) return null;
    final bpm = (bytes[1] & 0xFF) | ((bytes[2] & 0xFF) << 8);
    return bpm.clamp(0, 300);
  }
  final bpm = bytes[1] & 0xFF;
  return bpm.clamp(0, 300);
}

class BleHeartRateService {
  final SecureStorageService _storage;

  // UUIDs Bluetooth SIG Heart Rate Service (0x180D) & Heart Rate Measurement (0x2A37)
  static final Guid heartRateServiceUuid = Guid('0000180d-0000-1000-8000-00805f9b34fb');
  static final Guid heartRateMeasurementCharUuid = Guid('00002a37-0000-1000-8000-00805f9b34fb');

  BluetoothDevice? _connectedDevice;
  BluetoothCharacteristic? _hrChar;
  StreamSubscription? _scanResultsSub;
  StreamSubscription? _connectionStateSub;
  StreamSubscription? _charNotificationsSub;

  final _statusController = StreamController<BleConnectionStatus>.broadcast();
  final _bpmController = StreamController<int>.broadcast();
  final _scanResultsController = StreamController<List<ScanResult>>.broadcast();

  Stream<BleConnectionStatus> get statusStream => _statusController.stream;
  Stream<int> get bpmStream => _bpmController.stream;
  Stream<List<ScanResult>> get scanResultsStream => _scanResultsController.stream;

  BleConnectionStatus _currentStatus = BleConnectionStatus.disconnected;
  BleConnectionStatus get currentStatus => _currentStatus;

  String? _deviceName;
  String? get deviceName => _deviceName;

  int _currentBpm = 0;
  int get currentBpm => _currentBpm;

  BleHeartRateService(this._storage) {
    _statusController.add(BleConnectionStatus.disconnected);
  }

  static String resolveScanResultName(ScanResult r, {String languageCode = 'en'}) {
    final pName = r.device.platformName.trim();
    final aName = r.advertisementData.advName.trim();
    if (pName.isNotEmpty) return pName;
    if (aName.isNotEmpty) return aName;
    return AppStrings.get('ble_device_hr_fallback', languageCode);
  }

  /// Détecte si un résultat de scan expose le service Heart Rate (0x180D) ou un nom de capteur/montre cardio.
  static int getScanResultPriority(ScanResult r) {
    final hasHrService = r.advertisementData.serviceUuids.any(
      (u) => u.toString().toLowerCase().contains('180d'),
    );
    final hasHrServiceData = r.advertisementData.serviceData.keys.any(
      (u) => u.toString().toLowerCase().contains('180d'),
    );
    if (hasHrService || hasHrServiceData) return 3;

    final combined = '${r.device.platformName} ${r.advertisementData.advName}'.toUpperCase().trim();
    if (combined.isEmpty) return 0;

    const hrKeywords = <String>[
      'HRM',
      'HEART',
      'CARDIO',
      'POLAR',
      'GARMIN',
      'WAHOO',
      'TICKR',
      'COOSPO',
      'COROS',
      'SUUNTO',
      'WHOOP',
      'MYZONE',
      'MAGENE',
      'IGPSPORT',
      'SIGMA',
      'VERITY',
      'OH1',
      'H10',
      'H9',
      'H7',
      'FORERUNNER',
      'FENIX',
      'EPIX',
      'VENU',
      'INSTINCT',
    ];
    for (final kw in hrKeywords) {
      if (combined.contains(kw)) return 2;
    }
    return 0;
  }

  static bool isHeartRateScanResult(ScanResult r) => getScanResultPriority(r) > 0;

  /// Écoute les résultats de scan BLE et filtre les capteurs cardio potentiels.
  void attachScanResultsListener() {
    _scanResultsSub?.cancel();
    _scanResultsSub = FlutterBluePlus.scanResults.listen((results) {
      final filtered = results.where((r) => isHeartRateScanResult(r)).toList();
      filtered.sort((a, b) {
        final prioCmp = getScanResultPriority(b).compareTo(getScanResultPriority(a));
        if (prioCmp != 0) return prioCmp;
        return b.rssi.compareTo(a.rssi);
      });
      if (!_scanResultsController.isClosed) {
        _scanResultsController.add(filtered);
      }
    });
  }

  Future<String?> getSavedLastDeviceName() async {
    final remoteId = await _storage.getLastHrBleRemoteId();
    if (remoteId == null || remoteId.isEmpty) return null;
    return await _storage.getLastHrBleDeviceName();
  }

  Future<bool> reconnectLastDevice() async {
    final remoteId = await _storage.getLastHrBleRemoteId();
    final savedName = await _storage.getLastHrBleDeviceName();
    if (remoteId == null || remoteId.isEmpty) return false;
    final device = BluetoothDevice.fromId(remoteId);
    return connectToDevice(device, knownName: savedName);
  }

  /// Connexion à une ceinture cardio ou montre en mode broadcast BLE (service 0x180D / 0x2A37).
  Future<bool> connectToDevice(BluetoothDevice device, {String? knownName}) async {
    await disconnect();
    _setStatus(BleConnectionStatus.connecting);

    try {
      bool connected = false;
      for (int attempt = 0; attempt < 2; attempt++) {
        try {
          await device.connect(
            autoConnect: false,
            timeout: const Duration(seconds: 12),
          );
          connected = true;
          break;
        } catch (_) {
          if (attempt == 0) {
            try {
              await device.disconnect();
            } catch (_) {}
            await Future.delayed(const Duration(milliseconds: 400));
          }
        }
      }
      if (!connected) {
        _setStatus(BleConnectionStatus.disconnected);
        return false;
      }

      _connectedDevice = device;
      _deviceName = (knownName != null && knownName.trim().isNotEmpty)
          ? knownName.trim()
          : (device.platformName.trim().isNotEmpty ? device.platformName.trim() : AppStrings.get('ble_device_hr_fallback', 'en'));

      final services = await device.discoverServices();
      BluetoothCharacteristic? foundChar;

      for (final s in services) {
        if (s.uuid == heartRateServiceUuid ||
            s.uuid.toString().toLowerCase().contains('180d')) {
          for (final c in s.characteristics) {
            if (c.uuid == heartRateMeasurementCharUuid ||
                c.uuid.toString().toLowerCase().contains('2a37')) {
              foundChar = c;
              break;
            }
          }
        }
        if (foundChar != null) break;
      }

      if (foundChar == null) {
        _hrLog('Service 0x180D / caractéristique 0x2A37 introuvable sur $_deviceName');
        await disconnect();
        return false;
      }

      _hrChar = foundChar;
      _connectionStateSub?.cancel();
      _connectionStateSub = device.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected &&
            _currentStatus != BleConnectionStatus.disconnected) {
          _hrLog('Capteur cardio déconnecté: $_deviceName');
          _handleUnexpectedDisconnect();
        }
      });

      _charNotificationsSub?.cancel();
      _charNotificationsSub = foundChar.onValueReceived.listen((bytes) {
        final bpm = decodeHeartRateMeasurement(bytes);
        if (bpm != null) {
          _setBpm(bpm);
        }
      });

      await foundChar.setNotifyValue(true);
      await _storage.saveLastHrBleDevice(device.remoteId.str, _deviceName!);
      _setStatus(BleConnectionStatus.connected);
      _hrLog('Capteur cardio connecté: $_deviceName');
      return true;
    } catch (e) {
      _hrLog('Erreur connexion cardio: $e');
      await disconnect();
      return false;
    }
  }

  void _handleUnexpectedDisconnect() {
    _charNotificationsSub?.cancel();
    _charNotificationsSub = null;
    _hrChar = null;
    _connectedDevice = null;
    _setBpm(0);
    _setStatus(BleConnectionStatus.disconnected);
  }

  Future<void> disconnect() async {
    _charNotificationsSub?.cancel();
    _charNotificationsSub = null;
    _connectionStateSub?.cancel();
    _connectionStateSub = null;
    if (_hrChar != null) {
      try {
        await _hrChar!.setNotifyValue(false);
      } catch (_) {}
    }
    _hrChar = null;
    if (_connectedDevice != null) {
      try {
        await _connectedDevice!.disconnect();
      } catch (_) {}
    }
    _connectedDevice = null;
    _setBpm(0);
    _setStatus(BleConnectionStatus.disconnected);
  }

  void _setStatus(BleConnectionStatus s) {
    _currentStatus = s;
    if (!_statusController.isClosed) {
      _statusController.add(s);
    }
  }

  void _setBpm(int bpm) {
    _currentBpm = bpm;
    if (!_bpmController.isClosed) {
      _bpmController.add(bpm);
    }
  }

  void dispose() {
    _scanResultsSub?.cancel();
    _connectionStateSub?.cancel();
    _charNotificationsSub?.cancel();
    disconnect();
    _statusController.close();
    _bpmController.close();
    _scanResultsController.close();
  }
}
