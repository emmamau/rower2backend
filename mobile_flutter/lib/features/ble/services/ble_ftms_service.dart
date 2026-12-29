import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/app_strings.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../race/models/cockpit_config.dart';
import '../models/ble_ftms_diagnostic.dart';
import '../models/rowing_metrics.dart';
import 'ble_ftms_decoder.dart';
import 'ble_heart_rate_service.dart';
import 'ble_permissions_service.dart';
import 'rowing_metrics_stabilizer.dart';
import 'virtual_rower_engine.dart';

export '../models/ble_ftms_diagnostic.dart';
export 'ble_ftms_decoder.dart';
export 'ble_heart_rate_service.dart';
export 'ble_permissions_service.dart';
export 'virtual_rower_engine.dart';

final bleFtmsServiceProvider = Provider<BleFtmsService>((ref) {
  final storage = ref.watch(secureStorageServiceProvider);
  final hrService = ref.watch(bleHeartRateServiceProvider);
  final service = BleFtmsService(storage, hrService: hrService);
  service.setSpmSmoothingWindow(ref.read(cockpitSpmWindowProvider));
  ref.listen<int>(cockpitSpmWindowProvider, (_, next) {
    service.setSpmSmoothingWindow(next);
  });
  ref.onDispose(() => service.dispose());
  return service;
});

final bleConnectionStatusProvider = StreamProvider<BleConnectionStatus>((ref) {
  final service = ref.watch(bleFtmsServiceProvider);
  return service.statusStream;
});

final connectedDeviceNameProvider = Provider<String?>((ref) {
  final service = ref.watch(bleFtmsServiceProvider);
  ref.watch(bleConnectionStatusProvider);
  return service.deviceName;
});

final rowingMetricsStreamProvider = StreamProvider<RowingMetrics>((ref) async* {
  final service = ref.watch(bleFtmsServiceProvider);
  yield service.currentMetrics;
  yield* service.metricsStream;
});

final bleDiagnosticStreamProvider =
    StreamProvider<BleFtmsDiagnosticSnapshot>((ref) async* {
  final service = ref.watch(bleFtmsServiceProvider);
  yield service.currentDiagnostic;
  yield* service.diagnosticStream;
});

/// Active/désactive le bandeau compact de diagnostic BLE FTMS sur l'écran de course
/// (accessible aussi en build Release pour diagnostiquer un téléphone Android sur le terrain).
final bleDiagnosticOverlayEnabledProvider = StateProvider<bool>((ref) => false);

void _bleLog(String msg) {
  if (kDebugMode) debugPrint('[BLE] $msg');
}

String _hex(List<int> v) => v.map((b) => (b & 0xFF).toRadixString(16).padLeft(2, '0')).join(' ');

class BleFtmsService {
  final SecureStorageService _storage;
  final BleFtmsDecoder _decoder = BleFtmsDecoder();
  final RowingMetricsStabilizer _stabilizer = RowingMetricsStabilizer();

  // UUIDs Bluetooth SIG FTMS standard (0x1826, 0x2AD1, 0x2AD9) - inclut le broadcast EXR de SmartRow
  static final Guid ftmsServiceUuid = Guid('00001826-0000-1000-8000-00805f9b34fb');
  static final Guid rowerDataCharUuid = Guid('00002ad1-0000-1000-8000-00805f9b34fb');
  static final Guid controlPointCharUuid = Guid('00002ad9-0000-1000-8000-00805f9b34fb');

  // UUIDs Poulie matérielle directe WaterRower SmartRow (0x1234, 0x1235 Write, 0x1236 Notify)
  static final Guid smartRowServiceUuid = Guid('00001234-0000-1000-8000-00805f9b34fb');
  static final Guid smartRowWriteCharUuid = Guid('00001235-0000-1000-8000-00805f9b34fb');
  static final Guid smartRowDataCharUuid = Guid('00001236-0000-1000-8000-00805f9b34fb');

  BluetoothDevice? _connectedDevice;
  BluetoothCharacteristic? _activeDataChar;
  BluetoothCharacteristic? _srWriteChar;
  StreamSubscription? _adapterStateSub;
  StreamSubscription? _scanResultsSub;
  StreamSubscription? _connectionStateSub;
  StreamSubscription? _charNotificationsSub;
  Timer? _watchdogTimer;

  final _statusController = StreamController<BleConnectionStatus>.broadcast();
  final _metricsController = StreamController<RowingMetrics>.broadcast();
  final _scanResultsController = StreamController<List<ScanResult>>.broadcast();
  final _diagnosticController =
      StreamController<BleFtmsDiagnosticSnapshot>.broadcast();

  Stream<BleConnectionStatus> get statusStream => _statusController.stream;
  Stream<RowingMetrics> get metricsStream => _metricsController.stream;
  Stream<List<ScanResult>> get scanResultsStream => _scanResultsController.stream;
  Stream<BleFtmsDiagnosticSnapshot> get diagnosticStream =>
      _diagnosticController.stream;

  BleFtmsDiagnosticSnapshot _currentDiagnostic =
      const BleFtmsDiagnosticSnapshot();
  BleFtmsDiagnosticSnapshot get currentDiagnostic => _currentDiagnostic;

  BlePermissionCheckResult _lastPermissionResult = BlePermissionCheckResult.ok;
  BlePermissionCheckResult get lastPermissionResult => _lastPermissionResult;

  int? _negotiatedMtu;
  bool _connectionPriorityHigh = false;
  bool _notifyEnabled = false;
  int _rxPacketCount = 0;

  BleConnectionStatus _currentStatus = BleConnectionStatus.disconnected;
  BleConnectionStatus get currentStatus => _currentStatus;

  String? _deviceName;
  String? get deviceName => _deviceName;

  int? _lastConnectedRssi;
  int? get lastConnectedRssi => _lastConnectedRssi;

  bool _hadPhysicalConnection = false;
  bool get hasLostSignal =>
      _hadPhysicalConnection &&
      _currentStatus == BleConnectionStatus.disconnected &&
      !_isVirtualRower;

  bool get isPhysicalRowerConnected =>
      _currentStatus == BleConnectionStatus.connected && !_isVirtualRower;

  bool isHardwareReady({required bool allowTestMode}) =>
      _currentStatus == BleConnectionStatus.connected &&
      (!_isVirtualRower || allowTestMode);

  bool get isHardwareOrTestReady =>
      _currentStatus == BleConnectionStatus.connected || _isVirtualRower;

  bool _isSmartRowDirect = false;
  bool get isSmartRowDirect => _isSmartRowDirect;

  // Mode Test : Rameur virtuel (simulation sans matériel BLE)
  final VirtualRowerEngine _virtualEngine = VirtualRowerEngine();
  bool _isVirtualRower = false;
  bool get isVirtualRower => _isVirtualRower;
  bool _isVirtualSimulationFrozen = false;
  bool get isVirtualSimulationFrozen => _isVirtualSimulationFrozen;
  AutoRowPace? _autoRowPace;
  AutoRowPace? get autoRowPace => _autoRowPace;
  Timer? _virtualTickTimer;
  Timer? _virtualAutoStrokeTimer;
  final _autoRowPaceController = StreamController<AutoRowPace?>.broadcast();
  Stream<AutoRowPace?> get autoRowPaceStream => _autoRowPaceController.stream;

  /// Flux pur issu du matériel (sans rétroaction alignDistance du serveur), destiné au broadcast BLE FTMS en série
  final _broadcastMetricsController = StreamController<RowingMetrics>.broadcast();
  Stream<RowingMetrics> get broadcastMetricsStream => _broadcastMetricsController.stream;

  RowingMetrics _currentMetrics = const RowingMetrics();
  RowingMetrics get currentMetrics => _currentMetrics;

  /// Configure la fenêtre de moyenne glissante SPM (nombre de coups valides).
  void setSpmSmoothingWindow(int strokes) {
    _stabilizer.spmSmoothingWindow = strokes;
  }

  StreamSubscription<int>? _hrBpmSub;
  int _dedicatedHeartRateBpm = 0;
  int _lastFtmsHeartRateBpm = 0;

  // État du handshake V2/V3 et file d'écriture SmartRow Direct
  final List<List<int>> _srWriteQueue = <List<int>>[];
  bool _srWriteBusy = false;
  bool _srPreferWithoutResponse = true;
  bool _hasReceivedAnyPacket = false;
  bool _isRetryingNotify = false;
  int _srHandshakeState = 0; // 0 = non initialisé, 1 = init envoyée, 2 = challenge demandé, 3 = déverrouillé
  bool _srChallengeRequested = false;
  String _srRxBuffer = '';
  int _srV3LockTicks = 0;
  int _secondsWithoutData = 0;

  BleFtmsService(this._storage, {BleHeartRateService? hrService}) {
    _statusController.add(BleConnectionStatus.disconnected);
    if (hrService != null) {
      _dedicatedHeartRateBpm = hrService.currentBpm;
      _hrBpmSub = hrService.bpmStream.listen((bpm) {
        _dedicatedHeartRateBpm = bpm;
        final nextHr = bpm > 0 ? bpm : _lastFtmsHeartRateBpm;
        if (_currentMetrics.heartRate != nextHr) {
          _currentMetrics = _currentMetrics.copyWith(heartRate: nextHr);
          if (!_metricsController.isClosed) {
            _metricsController.add(_currentMetrics);
          }
        }
      });
    }
  }

  /// Publie les métriques en appliquant la priorité du capteur cardio dédié (0x180D) sur le FTMS (0x2AD1).
  void _publishMetrics(RowingMetrics raw, {bool trackFtmsHr = true, bool emitToBroadcaster = true}) {
    if (trackFtmsHr) {
      _lastFtmsHeartRateBpm = raw.heartRate;
    }
    final effectiveHr = _dedicatedHeartRateBpm > 0 ? _dedicatedHeartRateBpm : _lastFtmsHeartRateBpm;
    _currentMetrics = raw.heartRate == effectiveHr ? raw : raw.copyWith(heartRate: effectiveHr);
    if (!_metricsController.isClosed) {
      _metricsController.add(_currentMetrics);
    }
    if (emitToBroadcaster && !_broadcastMetricsController.isClosed) {
      _broadcastMetricsController.add(_currentMetrics);
    }
  }

  /// Extrait le meilleur nom lisible d'un résultat de scan BLE (`platformName` ou `advName`)
  static String resolveScanResultName(ScanResult r, {String languageCode = 'en'}) {
    final pName = r.device.platformName.trim();
    final aName = r.advertisementData.advName.trim();
    if (pName.isNotEmpty) return pName;
    if (aName.isNotEmpty) return aName;
    if (isSmartRowDirectScanResult(r)) return 'WaterRower SmartRow';
    if (isFtmsOrExrScanResult(r)) return AppStrings.get('ble_device_ftms_fallback', languageCode);
    return AppStrings.get('ble_device_rower_fallback', languageCode);
  }

  /// Détecte si un résultat de scan correspond à une poulie WaterRower SmartRow directe (0x1234 / Mfg 0x1235)
  static bool isSmartRowDirectScanResult(ScanResult r) {
    final hasSrService = r.advertisementData.serviceUuids.any(
      (u) => u.toString().toLowerCase().contains('1234'),
    );
    final hasSrServiceData = r.advertisementData.serviceData.keys.any(
      (u) => u.toString().toLowerCase().contains('1234'),
    );
    final hasSrMfgData = r.advertisementData.manufacturerData.keys.any(
      (id) => id == 0x1235 || id == 0x1234 || id == 0x3512 || id == 0x3412,
    );
    if (hasSrService || hasSrServiceData || hasSrMfgData) {
      return true;
    }

    final combinedName = '${r.device.platformName} ${r.advertisementData.advName}'.toUpperCase();
    final hasFtmsUuid = r.advertisementData.serviceUuids.any(
      (u) => u.toString().toLowerCase().contains('1826'),
    );
    if (!hasFtmsUuid &&
        (combinedName.contains('SMARTROW') ||
            combinedName.contains('PULLEY') ||
            combinedName.contains('POULIE') ||
            combinedName.startsWith('SR-') ||
            combinedName.startsWith('SR_') ||
            combinedName.startsWith('SR '))) {
      return true;
    }
    return false;
  }

  /// Détecte si un résultat de scan expose explicitement le service FTMS (0x1826 - dont Broadcast EXR SmartRow)
  static bool isFtmsOrExrScanResult(ScanResult r) {
    final hasFtmsService = r.advertisementData.serviceUuids.any(
      (u) => u.toString().toLowerCase().contains('1826'),
    );
    final hasFtmsServiceData = r.advertisementData.serviceData.keys.any(
      (u) => u.toString().toLowerCase().contains('1826'),
    );
    if (hasFtmsService || hasFtmsServiceData) return true;

    final combinedName = '${r.device.platformName} ${r.advertisementData.advName}'.toUpperCase();
    return combinedName.contains('EXR') || combinedName.contains('FTMS');
  }

  /// Priorité de tri dans la liste de scan (3 = SmartRow Direct / FTMS UUID, 2 = Nom de rameur, 1 = Passerelle smartphone EXR, 0 = Non pertinent)
  static int getScanResultPriority(ScanResult r) {
    if (isSmartRowDirectScanResult(r) || isFtmsOrExrScanResult(r)) {
      return 3;
    }

    final combined = '${r.device.platformName} ${r.advertisementData.advName}'.toUpperCase().trim();
    if (combined.isEmpty) return 0;

    const rowerKeywords = <String>[
      'SMARTROW',
      'WATERROWER',
      'WATER',
      'EXR',
      'FTMS',
      'ROW',
      'ERG',
      'PM5',
      'CONCEPT',
      'S4',
      'COMMODULE',
      'PIROWFLO',
      'PULLEY',
      'POULIE',
      'SR-',
      'SR_',
      'SR ',
      'WR-',
      'WR_',
      'WR ',
      'MERACH',
      'MRK',
      'MR-',
      'NOVAROW',
      'DOMYOS',
      'SKILLROW',
      'RP3',
      'FITSHOW',
      'FS-',
      'ICONSOLE',
      'KINOMAP',
      'KINO',
      'QZ',
      'ZWIFT',
      'JOROTO',
      'YESOUL',
      'XEBEX',
      'FDF',
      'ROGUE',
      'COXSWAIN',
      'WHIPR',
      'KETTLER',
      'TUNTURI',
      'SCHWINN',
      'PROFORM',
      'NORDIC',
      'AVIRON',
      'HYDROW',
      'SKANDIKA',
      'SPORTPLUS',
      'CHRISTOPEIT',
      'FINNLO',
      'HAMMER',
      'MAXXUS',
      'TAURUS',
      'YOSUDA',
      'DRIPEX',
      'KINGSMITH',
      'MOBI',
      'TOORX',
      'INSPORTLINE',
      'HEUBOZEN',
      'VOWVIT',
      'VW3',
    ];

    for (final kw in rowerKeywords) {
      if (combined.contains(kw)) return 2;
    }
    if (combined == 'SR' || combined == 'WR') return 2;

    // Smartphones / Tablettes pouvant diffuser le broadcast EXR de l'application SmartRow
    const phoneBroadcasterKeywords = <String>[
      'GALAXY',
      'SAMSUNG',
      'S24',
      'S23',
      'S22',
      'IPHONE',
      'IPAD',
      'PIXEL',
      'XIAOMI',
      'REDMI',
      'ONEPLUS',
      'PHONE',
      'ANDROID',
    ];
    for (final kw in phoneBroadcasterKeywords) {
      if (combined.contains(kw)) return 1;
    }

    return 0;
  }

  static bool isMatchingRowerScanResult(ScanResult r) {
    return getScanResultPriority(r) > 0;
  }

  void _emitDiagnostic(BleFtmsDiagnosticSnapshot snapshot) {
    _currentDiagnostic = snapshot;
    if (!_diagnosticController.isClosed) {
      _diagnosticController.add(snapshot);
    }
  }

  /// Lance le scan BLE pour découvrir les poulies WaterRower SmartRow (0x1234),
  /// les broadcasts EXR SmartRow (0x1826) et tous les rameurs FTMS.
  Future<void> startScan() async {
    if (_currentStatus == BleConnectionStatus.scanning) return;

    final perm = await BlePermissionsService.ensurePermissions(
      requestIfMissing: true,
    );
    _lastPermissionResult = perm;
    if (!perm.granted) {
      _bleLog('Scan bloqué: permissions BLE/localisation manquantes (${perm.missingPermissions})');
      _setStatus(BleConnectionStatus.disconnected);
      return;
    }

    _setStatus(BleConnectionStatus.scanning);

    try {
      // Attente tolérante de l'état BluetoothAdapterState.on (évite l'échec sur l'état initial 'unknown')
      BluetoothAdapterState adapterState = FlutterBluePlus.adapterStateNow;
      if (adapterState != BluetoothAdapterState.on) {
        try {
          adapterState = await FlutterBluePlus.adapterState
              .where((s) => s != BluetoothAdapterState.unknown && s != BluetoothAdapterState.turningOn)
              .first
              .timeout(const Duration(seconds: 4));
        } catch (_) {
          adapterState = FlutterBluePlus.adapterStateNow;
        }
      }

      if (adapterState != BluetoothAdapterState.on) {
        _setStatus(BleConnectionStatus.disconnected);
        return;
      }

      _scanResultsSub?.cancel();
      _scanResultsSub = FlutterBluePlus.scanResults.listen((results) {
        final filtered = results.where(isMatchingRowerScanResult).toList();
        filtered.sort((a, b) {
          final prioCmp = getScanResultPriority(b).compareTo(getScanResultPriority(a));
          if (prioCmp != 0) return prioCmp;
          return b.rssi.compareTo(a.rssi);
        });
        _scanResultsController.add(filtered);
      });

      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 15),
      );
    } catch (_) {
      _setStatus(BleConnectionStatus.disconnected);
    }
  }

  /// Arrête le scan BLE
  Future<void> stopScan() async {
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
    if (_currentStatus == BleConnectionStatus.scanning) {
      _setStatus(BleConnectionStatus.disconnected);
    }
  }

  /// Vérifie si un rameur précédent a été mémorisé (et retourne son nom)
  Future<String?> getSavedLastDeviceName() async {
    final remoteId = await _storage.getLastBleRemoteId();
    if (remoteId == null || remoteId.isEmpty) return null;
    return await _storage.getLastBleDeviceName();
  }

  /// Tente une reconnexion immédiate en 1 tap au dernier rameur enregistré
  Future<bool> reconnectLastDevice() async {
    final remoteId = await _storage.getLastBleRemoteId();
    final savedName = await _storage.getLastBleDeviceName();
    if (remoteId == null || remoteId.isEmpty) return false;

    final device = BluetoothDevice.fromId(remoteId);
    return connectToDevice(device, knownName: savedName);
  }

  /// Connexion et abonnement aux notifications d'une poulie WaterRower SmartRow (0x1234/0x1236)
  /// ou d'un rameur / broadcast EXR FTMS (0x1826/0x2AD1).
  Future<bool> connectToDevice(
    BluetoothDevice device, {
    String? knownName,
    int? knownRssi,
  }) async {
    final perm = await BlePermissionsService.ensurePermissions(
      requestIfMissing: true,
    );
    _lastPermissionResult = perm;
    if (!perm.granted) {
      _bleLog('Connexion bloquée: permissions BLE manquantes (${perm.missingPermissions})');
      _setStatus(BleConnectionStatus.disconnected);
      return false;
    }

    await stopScan();
    _stopWatchdogTimer();
    _charNotificationsSub?.cancel();
    _connectionStateSub?.cancel();
    _lastConnectedRssi = knownRssi;
    _negotiatedMtu = null;
    _connectionPriorityHigh = false;
    _notifyEnabled = false;
    _rxPacketCount = 0;
    _setStatus(BleConnectionStatus.connecting);

    try {
      // Connexion GATT avec mtu: null (évite les blocages/crashs sur les chipsets Android
      // qui refusent la négociation MTU=512 pendant le handshake initial) + 1 retry GATT 133.
      bool connected = false;
      for (int attempt = 0; attempt < 2; attempt++) {
        try {
          await device.connect(
            autoConnect: false,
            mtu: null,
            timeout: const Duration(seconds: 12),
          );
          connected = true;
          break;
        } catch (e) {
          _bleLog('connect() attempt ${attempt + 1} failed: $e');
          if (attempt == 0) {
            try {
              await device.disconnect();
            } catch (_) {}
            await Future.delayed(const Duration(milliseconds: 450));
          }
        }
      }

      if (!connected) {
        _setStatus(BleConnectionStatus.disconnected);
        return false;
      }

      _connectedDevice = device;
      if (_lastConnectedRssi == null) {
        try {
          _lastConnectedRssi =
              await device.readRssi().timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
      final resolvedName = device.platformName.trim().isNotEmpty
          ? device.platformName.trim()
          : (knownName?.trim().isNotEmpty == true ? knownName!.trim() : AppStrings.get('ble_device_rower_fallback', 'en'));
      _deviceName = resolvedName;
      _decoder.deviceName = _deviceName;
      _decoder.reset();
      _decoder.isFirstPacket = true;
      _stabilizer.reset();

      // Laisser la pile GATT Android se stabiliser après connect() avant MTU / discoverServices()
      await Future.delayed(const Duration(milliseconds: 250));

      // Demande MTU=512 sécurisée sur Android avec fallback propre sur le MTU par défaut (23)
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        try {
          final mtu = await device
              .requestMtu(512)
              .timeout(const Duration(seconds: 3));
          _negotiatedMtu = mtu;
          _bleLog('MTU négocié: $mtu');
        } catch (e) {
          _negotiatedMtu = null;
          _bleLog('requestMtu(512) refusé/timeout, fallback MTU défaut: $e');
        }
        await Future.delayed(const Duration(milliseconds: 120));
      }

      // Découverte des services GATT (avec second essai si le cache GATT tarde à répondre)
      BluetoothCharacteristic? rowerDataChar;
      BluetoothCharacteristic? controlPointChar;
      BluetoothCharacteristic? srDataChar;
      BluetoothCharacteristic? srWriteChar;

      for (int discAttempt = 0; discAttempt < 2; discAttempt++) {
        final services = await device.discoverServices();

        for (final s in services) {
          final su = s.uuid.toString().toLowerCase();
          if (su.contains('1234')) {
            for (final c in s.characteristics) {
              final cu = c.uuid.toString().toLowerCase();
              if (cu.contains('1236')) {
                srDataChar = c;
              } else if (cu.contains('1235')) {
                srWriteChar = c;
              }
            }
          } else if (su.contains('1826')) {
            for (final c in s.characteristics) {
              final cu = c.uuid.toString().toLowerCase();
              if (cu.contains('2ad1')) {
                rowerDataChar = c;
              } else if (cu.contains('2ad9')) {
                controlPointChar = c;
              }
            }
          }
        }

        if (srDataChar != null || rowerDataChar != null) {
          break;
        }
        if (discAttempt == 0) {
          await Future.delayed(const Duration(milliseconds: 350));
        }
      }

      if (srDataChar == null && rowerDataChar == null) {
        await device.disconnect();
        _connectedDevice = null;
        _setStatus(BleConnectionStatus.disconnected);
        return false;
      }

      // Sauvegarde pour reconnexion 1-tap ultérieure
      await _storage.saveLastBleDevice(device.remoteId.str, _deviceName!);

      _connectionStateSub?.cancel();
      _connectionStateSub = device.connectionState.listen((state) {
        if (state == BluetoothConnectionState.disconnected) {
          _handleDisconnection();
        }
      });

      _secondsWithoutData = 0;
      _hasReceivedAnyPacket = false;
      _isRetryingNotify = false;

      // =======================================================================
      // MODE 1 : POULIE WATERROWER SMARTROW DIRECTE (Service 0x1234 / Char 0x1236)
      // =======================================================================
      if (srDataChar != null) {
        _isSmartRowDirect = true;
        _activeDataChar = srDataChar;
        _srWriteChar = srWriteChar;
        _srPreferWithoutResponse = srWriteChar?.properties.writeWithoutResponse ?? false;
        _srWriteQueue.clear();
        _srWriteBusy = false;
        _srHandshakeState = 0;
        _srChallengeRequested = false;
        _srRxBuffer = '';
        _srV3LockTicks = 0;

        _charNotificationsSub?.cancel();
        _charNotificationsSub = srDataChar.onValueReceived.listen(_onSmartRowDataReceived);
        await Future.delayed(const Duration(milliseconds: 180));
        _notifyEnabled = await _enableNotificationsWithRetry(srDataChar);
        await _requestHighConnectionPrioritySafely(device);
        // Laisser le CCCD (0x2902) se stabiliser côté poulie avant d'envoyer $\r et V@\r
        await Future.delayed(const Duration(milliseconds: 200));

        // Séquence de réveil et demande de version SmartRow ("$\r" puis "V@\r")
        _initSmartRowDirect();
        _startWatchdogTimer();

        _hadPhysicalConnection = true;
        _emitDiagnostic(BleFtmsDiagnosticSnapshot(
          protocolLabel: 'SmartRow 0x1236',
          negotiatedMtu: _negotiatedMtu,
          notifyEnabled: _notifyEnabled,
          connectionPriorityHigh: _connectionPriorityHigh,
          lastEvent: _notifyEnabled ? 'Notify OK' : 'Notify retry pending',
        ));
        _setStatus(BleConnectionStatus.connected);
        _metricsController.add(_currentMetrics);
        _bleLog('SmartRow direct connecte, notifications actives (noResp=$_srPreferWithoutResponse)');
        return true;
      }

      // =======================================================================
      // MODE 2 : RAMEUR FTMS STANDARD & BROADCAST EXR SMARTROW (Service 0x1826 / Char 0x2AD1)
      // =======================================================================
      _isSmartRowDirect = false;
      _activeDataChar = rowerDataChar;
      _srWriteChar = null;

      _charNotificationsSub?.cancel();
      _charNotificationsSub = rowerDataChar!.onValueReceived.listen(_onFtmsDataReceived);
      await Future.delayed(const Duration(milliseconds: 180));
      _notifyEnabled = await _enableNotificationsWithRetry(rowerDataChar);
      await _requestHighConnectionPrioritySafely(device);

      // Initialisation séquentielle du FTMS Control Point (0x2AD9) après abonnement à 0x2AD1
      if (controlPointChar != null) {
        await _initFtmsControlPoint(controlPointChar);
      }

      _startWatchdogTimer();
      _hadPhysicalConnection = true;
      _emitDiagnostic(BleFtmsDiagnosticSnapshot(
        protocolLabel: 'FTMS 0x2AD1',
        negotiatedMtu: _negotiatedMtu,
        notifyEnabled: _notifyEnabled,
        connectionPriorityHigh: _connectionPriorityHigh,
        lastEvent: _notifyEnabled ? 'Notify OK' : 'Notify retry pending',
      ));
      _setStatus(BleConnectionStatus.connected);
      return true;
    } catch (_) {
      try {
        await device.disconnect();
      } catch (_) {}
      _connectedDevice = null;
      _setStatus(BleConnectionStatus.disconnected);
      return false;
    }
  }

  /// Active les notifications CCCD (0x2902) avec délai progressif et jusqu'à 3 essais
  /// + vérification de l'état réel `isNotifying`.
  Future<bool> _enableNotificationsWithRetry(BluetoothCharacteristic characteristic) async {
    const delaysMs = <int>[250, 450];
    for (int attempt = 0; attempt < 3; attempt++) {
      try {
        final ok = await characteristic
            .setNotifyValue(true)
            .timeout(const Duration(seconds: 3));
        if (ok || characteristic.isNotifying) {
          _bleLog('CCCD notify activé (essai ${attempt + 1}, isNotifying=${characteristic.isNotifying})');
          return true;
        }
      } catch (e) {
        _bleLog('setNotifyValue(true) essai ${attempt + 1} échoué: $e');
      }
      if (attempt < delaysMs.length) {
        await Future.delayed(Duration(milliseconds: delaysMs[attempt]));
      }
    }
    return characteristic.isNotifying;
  }

  /// Demande non-bloquante de priorité de connexion haute sur Android (évite tout crash
  /// ou arrêt silencieux sur les chipsets qui ne la supportent pas).
  Future<void> _requestHighConnectionPrioritySafely(BluetoothDevice device) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await device
          .requestConnectionPriority(
            connectionPriorityRequest: ConnectionPriority.high,
          )
          .timeout(const Duration(seconds: 2));
      _connectionPriorityHigh = true;
      _bleLog('ConnectionPriority.high accepté');
    } catch (e) {
      _connectionPriorityHigh = false;
      _bleLog('ConnectionPriority.high ignoré sans blocage: $e');
    }
  }

  /// Envoie Request Control (0x00) puis Start/Resume (0x07) sur le FTMS Control Point (0x2AD9)
  /// de façon non-bloquante afin de ne jamais perturber les broadcasts EXR / SmartRow.
  Future<void> _initFtmsControlPoint(BluetoothCharacteristic controlPointChar) async {
    try {
      final bool useWithoutResponse =
          !controlPointChar.properties.write && controlPointChar.properties.writeWithoutResponse;
      if (controlPointChar.properties.indicate || controlPointChar.properties.notify) {
        try {
          await controlPointChar.setNotifyValue(true).timeout(const Duration(seconds: 1));
        } catch (_) {}
      }
      await controlPointChar
          .write([0x00], withoutResponse: useWithoutResponse)
          .timeout(const Duration(seconds: 1));
      await Future.delayed(const Duration(milliseconds: 120));
      await controlPointChar
          .write([0x07], withoutResponse: useWithoutResponse)
          .timeout(const Duration(seconds: 1));
    } catch (_) {}
  }

  // ===========================================================================
  // PROTOCOLE SMARTROW DIRECT : HANDSHAKE V2/V3 KEYLOCK, KEEP-ALIVE & RÉCEPTION
  // ===========================================================================

  void _initSmartRowDirect() {
    _srHandshakeState = 1;
    _srChallengeRequested = false;
    _srRxBuffer = '';
    _srV3LockTicks = 0;
    _srWriteQueue.clear();
    // Envoi de "$\r" (wake ping) suivi de "V@\r" (version inquiry)
    _sendSmartRowPacket(const <int>[0x24, 0x0D]);
    _sendSmartRowPacket(const <int>[0x56, 0x40, 0x0D]);
  }

  void _sendSmartRowWakePing() {
    _sendSmartRowPacket(const <int>[0x24]); // '$' = 0x24
  }

  void _sendSmartRowPacket(List<int> bytes) {
    if (_srWriteChar == null) return;
    if (_srWriteBusy) {
      _srWriteQueue.add(bytes);
      return;
    }
    unawaited(_executeSmartRowWrite(bytes));
  }

  Future<void> _executeSmartRowWrite(List<int> bytes) async {
    final writeChar = _srWriteChar;
    if (writeChar == null) return;

    _srWriteBusy = true;
    try {
      final bool canWriteWithoutResp = writeChar.properties.writeWithoutResponse;
      final bool canWriteWithResp = writeChar.properties.write;
      final bool useWithoutResponse = canWriteWithoutResp && (_srPreferWithoutResponse || !canWriteWithResp);
      try {
        await writeChar
            .write(bytes, withoutResponse: useWithoutResponse)
            .timeout(const Duration(seconds: 2));
      } catch (_) {
        final bool fallbackWithoutResponse = !useWithoutResponse;
        if ((fallbackWithoutResponse && canWriteWithoutResp) ||
            (!fallbackWithoutResponse && canWriteWithResp)) {
          _srPreferWithoutResponse = fallbackWithoutResponse;
          await writeChar
              .write(bytes, withoutResponse: fallbackWithoutResponse)
              .timeout(const Duration(seconds: 2));
        }
      }
    } catch (e) {
      _bleLog('SmartRow write error: $e');
    } finally {
      if (_srWriteQueue.isNotEmpty) {
        // Cadencement Android BLE : éviter d'empiler deux écritures 0x1235 à 0 ms d'écart
        await Future.delayed(const Duration(milliseconds: 100));
      }
      _srWriteBusy = false;
      if (_srWriteQueue.isNotEmpty && _srWriteChar != null) {
        final next = _srWriteQueue.removeAt(0);
        unawaited(_executeSmartRowWrite(next));
      }
    }
  }

  void _onFtmsDataReceived(List<int> value) {
    if (value.isEmpty) return;
    _hasReceivedAnyPacket = true;
    _secondsWithoutData = 0;
    _rxPacketCount++;
    final hexStr = _hex(value);
    final flagsHex = value.length >= 2
        ? '0x${(((value[0] & 0xFF) | ((value[1] & 0xFF) << 8)).toRadixString(16).padLeft(4, '0'))}'
        : null;
    final decoded = _decoder.decode(value, _currentMetrics);
    final stabilized = _stabilizer.stabilize(decoded);
    _publishMetrics(stabilized);
    final diag = BleFtmsDiagnosticSnapshot(
      protocolLabel: 'FTMS 0x2AD1',
      rawHex: hexStr,
      length: value.length,
      receivedAt: DateTime.now(),
      flagsHex: flagsHex,
      watts: stabilized.instantPower,
      distance: stabilized.totalDistance,
      strokeRate: stabilized.strokeRate,
      pace: stabilized.instantPace,
      strokeCount: stabilized.strokeCount,
      packetCount: _rxPacketCount,
      negotiatedMtu: _negotiatedMtu,
      notifyEnabled: _notifyEnabled,
      connectionPriorityHigh: _connectionPriorityHigh,
      usingSyntheticDistance: _decoder.isUsingSyntheticDistance,
      lastEvent: 'OK',
    );
    _emitDiagnostic(diag);
    _bleLog(diag.formatCompactLine());
  }

  void _onSmartRowDataReceived(List<int> value) {
    if (value.isEmpty) return;
    _hasReceivedAnyPacket = true;
    _secondsWithoutData = 0;
    _bleLog('SmartRow rx (hs=$_srHandshakeState): ${_hex(value)}');

    // 1. Accumulation ASCII imprimable pour détecter les messages de version V3 et KEYLOCK= fragmentés
    final bool hasRawLineBreak = value.any((b) => (b & 0xFF) == 0x0D || (b & 0xFF) == 0x0A);
    final StringBuffer chunkBuf = StringBuffer();
    for (final int b in value) {
      final int byte = b & 0xFF;
      if (byte >= 0x20 && byte <= 0x7E) {
        chunkBuf.writeCharCode(byte);
      }
    }
    final String msgStr = chunkBuf.toString();
    if (msgStr.isNotEmpty) {
      _srRxBuffer += msgStr;
      if (_srRxBuffer.length > 96) {
        _srRxBuffer = _srRxBuffer.substring(_srRxBuffer.length - 96);
      }
    }

    // 2. Défi SmartRow V3 KEYLOCK=XXXXXXXX (16 caractères)
    final int keylockIdx = _srRxBuffer.indexOf('KEYLOCK=');
    if (keylockIdx >= 0) {
      final String rem = _srRxBuffer.substring(keylockIdx);
      if (rem.length >= 16) {
        _srRxBuffer = rem.length > 16 ? rem.substring(16) : '';
        final List<int>? unlockPacket = BleFtmsDecoder.computeSmartRowKeylockResponse(rem);
        if (unlockPacket != null) {
          _srHandshakeState = 3;
          _srChallengeRequested = false;
          _srV3LockTicks = 0;
          _sendSmartRowPacket(unlockPacket);
        } else {
          _sendSmartRowPacket(const <int>[0x23]); // '#' = redemander le challenge
        }
        return;
      } else if (!hasRawLineBreak) {
        // Attendre la notification BLE suivante pour compléter les 16 caractères du challenge KEYLOCK
        return;
      } else {
        _srRxBuffer = '';
        _sendSmartRowPacket(const <int>[0x23]);
        return;
      }
    }

    // 3. Réponse de version de la poulie (ex: "SmartRow 'V3.10'") -> demander le challenge '#' (0x23)
    if (_srRxBuffer.contains('V3') && !_srChallengeRequested) {
      _srChallengeRequested = true;
      _srHandshakeState = 2;
      _srRxBuffer = '';
      _sendSmartRowPacket(const <int>[0x23]); // '#' = CHALLENGE_REQUEST
      if (msgStr.contains('V3')) {
        return;
      }
    } else if (_srRxBuffer.contains('V2') && _srHandshakeState < 3) {
      _srHandshakeState = 3;
      _srRxBuffer = '';
    }

    // 4. Vérifier si la trame de télémétrie reçue est encore verrouillée V3 (octets 1..5 dans 0x40..0x49)
    if (BleFtmsDecoder.isSmartRowV3LockedFrame(value)) {
      _srHandshakeState = 2;
      _srV3LockTicks++;
      if (!_srChallengeRequested ||
          (_srV3LockTicks >= 2 && _srWriteQueue.isEmpty && !_srWriteBusy)) {
        _srChallengeRequested = true;
        _sendSmartRowPacket(const <int>[0x23]);
      }
    } else if (value.length >= 6) {
      for (int i = 0; i <= value.length - 6; i++) {
        final int vb = value[i] & 0xFF;
        final bool isRec = (vb == 0x61 ||
            vb == 0x62 ||
            vb == 0x63 ||
            vb == 0x64 ||
            vb == 0x65 ||
            vb == 0x66 ||
            vb == 0x78 ||
            vb == 0x79 ||
            vb == 0x7A);
        if (isRec && (i == 0 || value[i - 1] == 0x0D || value[i - 1] == 0x0A)) {
          _srHandshakeState = 3;
          _srV3LockTicks = 0;
          break;
        }
      }
    }

    // 5. Décodage temps réel de la télémétrie SmartRow + stabilisation anti-scintillement
    _rxPacketCount++;
    final decoded = _decoder.decodeSmartRowBytes(value, _currentMetrics);
    final stabilized = _stabilizer.stabilize(decoded);
    _publishMetrics(stabilized);
    _emitDiagnostic(BleFtmsDiagnosticSnapshot(
      protocolLabel: 'SmartRow 0x1236',
      rawHex: _hex(value),
      length: value.length,
      receivedAt: DateTime.now(),
      watts: stabilized.instantPower,
      distance: stabilized.totalDistance,
      strokeRate: stabilized.strokeRate,
      pace: stabilized.instantPace,
      strokeCount: stabilized.strokeCount,
      packetCount: _rxPacketCount,
      negotiatedMtu: _negotiatedMtu,
      notifyEnabled: _notifyEnabled,
      connectionPriorityHigh: _connectionPriorityHigh,
      usingSyntheticDistance: false,
      lastEvent: 'hs=$_srHandshakeState',
    ));
  }

  /// Cadenceur 1 Hz de surveillance de liaison BLE, keep-alive SmartRow ('$') et retour au repos (4s)
  void _startWatchdogTimer() {
    _stopWatchdogTimer();
    _watchdogTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_currentStatus != BleConnectionStatus.connected) return;

      _secondsWithoutData++;

      // Si aucun paquet BLE n'a encore été reçu depuis la connexion, forcer la réécriture CCCD
      // toutes les 4s (cycle false -> true pour contourner le cache isNotifying Android).
      if (!_hasReceivedAnyPacket &&
          _secondsWithoutData >= 4 &&
          (_secondsWithoutData % 4 == 0) &&
          _activeDataChar != null &&
          !_isRetryingNotify) {
        _isRetryingNotify = true;
        unawaited(() async {
          try {
            try {
              await _activeDataChar
                  ?.setNotifyValue(false)
                  .timeout(const Duration(seconds: 2));
              await Future.delayed(const Duration(milliseconds: 150));
            } catch (_) {}
            final ok = await _activeDataChar
                    ?.setNotifyValue(true)
                    .timeout(const Duration(seconds: 3)) ??
                false;
            _notifyEnabled = ok || (_activeDataChar?.isNotifying ?? false);
            _emitDiagnostic(_currentDiagnostic.copyWith(
              notifyEnabled: _notifyEnabled,
              lastEvent: 'CCCD re-enabled (${_secondsWithoutData}s)',
            ));
            _bleLog('CCCD notification re-enabled after silence (ok=$_notifyEnabled)');
          } catch (_) {
          } finally {
            _isRetryingNotify = false;
          }
        }());
      }

      // Remise à zéro des métriques instantanées dès expiration du délai de maintien (4,5 s),
      // même lorsque le rameur continue d'émettre des trames idle à 0 W (_secondsWithoutData == 0).
      final resetMetrics = _stabilizer.checkIdleTimeout(_currentMetrics);
      if (resetMetrics != null) {
        _publishMetrics(resetMetrics, trackFtmsHr: false);
      }

      // Gestion du handshake V3 et du keep-alive '$' sur la poulie SmartRow directe
      if (_isSmartRowDirect && _srWriteChar != null) {
        if (_srHandshakeState < 3) {
          _srV3LockTicks++;
          if (_secondsWithoutData >= 3 &&
              (_secondsWithoutData % 3 == 0) &&
              _srWriteQueue.isEmpty &&
              !_srWriteBusy) {
            // Si aucun paquet n'a encore été reçu et que 0x1235 supporte les deux modes d'écriture,
            // alterner writeWithoutResponse / writeWithResponse pour couvrir toutes les révisions firmware.
            if (!_hasReceivedAnyPacket &&
                _srWriteChar!.properties.write &&
                _srWriteChar!.properties.writeWithoutResponse) {
              _srPreferWithoutResponse = !_srPreferWithoutResponse;
            }
            _initSmartRowDirect();
          } else if (_srV3LockTicks >= 3 &&
              (_srV3LockTicks % 3 == 0) &&
              _srWriteQueue.isEmpty &&
              !_srWriteBusy) {
            _srChallengeRequested = true;
            _srHandshakeState = 2;
            _sendSmartRowPacket(const <int>[0x23]);
          }
        } else {
          // Poulie déverrouillée : envoyer '$' toutes les 2s d'inactivité pour maintenir la poulie éveillée
          if (_secondsWithoutData >= 2 &&
              (_secondsWithoutData % 2 == 0) &&
              _srWriteQueue.isEmpty &&
              !_srWriteBusy) {
            _sendSmartRowWakePing();
          }
        }
      }
    });
  }

  void _stopWatchdogTimer() {
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
  }

  /// Déconnexion manuelle
  Future<void> disconnect() async {
    _stopVirtualRowerTimers();
    _hadPhysicalConnection = false;
    _isVirtualRower = false;
    _isVirtualSimulationFrozen = false;
    _autoRowPace = null;
    if (!_autoRowPaceController.isClosed) {
      _autoRowPaceController.add(null);
    }
    _stopWatchdogTimer();
    _charNotificationsSub?.cancel();
    _connectionStateSub?.cancel();
    _srWriteQueue.clear();
    _srWriteBusy = false;
    _activeDataChar = null;
    _srWriteChar = null;
    _isSmartRowDirect = false;
    _hasReceivedAnyPacket = false;
    _isRetryingNotify = false;
    try {
      await _connectedDevice?.disconnect();
    } catch (_) {}
    _connectedDevice = null;
    _lastConnectedRssi = null;
    _negotiatedMtu = null;
    _connectionPriorityHigh = false;
    _notifyEnabled = false;
    _rxPacketCount = 0;
    _emitDiagnostic(const BleFtmsDiagnosticSnapshot());
    _setStatus(BleConnectionStatus.disconnected);
  }

  void _handleDisconnection() {
    _stopWatchdogTimer();
    _charNotificationsSub?.cancel();
    _srWriteQueue.clear();
    _srWriteBusy = false;
    _activeDataChar = null;
    _srWriteChar = null;
    _isSmartRowDirect = false;
    _hasReceivedAnyPacket = false;
    _isRetryingNotify = false;
    _connectedDevice = null;
    _lastConnectedRssi = null;
    _negotiatedMtu = null;
    _connectionPriorityHigh = false;
    _notifyEnabled = false;
    _rxPacketCount = 0;
    _emitDiagnostic(const BleFtmsDiagnosticSnapshot());
    _setStatus(BleConnectionStatus.disconnected);
  }

  void _setStatus(BleConnectionStatus s) {
    _currentStatus = s;
    if (!_statusController.isClosed) {
      _statusController.add(s);
    }
  }

  /// Réinitialise la tare matérielle à zéro (au départ de course T=0 ou après alerte faux départ)
  void reTareToZero() {
    _decoder.reTareToZero();
    _stabilizer.reset();
    if (_isVirtualRower) {
      _virtualEngine.reset();
    }
    final alreadyZero = _currentMetrics.totalDistance == 0 &&
        _currentMetrics.strokeCount == 0 &&
        _currentMetrics.elapsedTime == 0 &&
        _currentMetrics.instantPower == 0 &&
        _currentMetrics.avgPower == 0 &&
        _currentMetrics.strokeRate == 0.0 &&
        _currentMetrics.avgStrokeRate == 0.0 &&
        _currentMetrics.instantPace == 0 &&
        _currentMetrics.avgPace == 0 &&
        _currentMetrics.calories == 0 &&
        !_currentMetrics.isMoving;
    if (alreadyZero) return;
    _currentMetrics = RowingMetrics(
      heartRate: _dedicatedHeartRateBpm > 0 ? _dedicatedHeartRateBpm : 0,
    );
    _publishMetrics(_currentMetrics, trackFtmsHr: false, emitToBroadcaster: false);
  }

  /// Aligne la distance avec une valeur officielle renvoyée par le serveur
  /// sans polluer le flux broadcast BLE FTMS vers les clients secondaires.
  void alignDistance(int authoritativeDistance) {
    _decoder.alignDistance(authoritativeDistance, _currentMetrics.totalDistance);
    if (authoritativeDistance > _currentMetrics.totalDistance) {
      _publishMetrics(
        _currentMetrics.copyWith(totalDistance: authoritativeDistance),
        trackFtmsHr: false,
        emitToBroadcaster: false,
      );
    }
  }

  void _stopVirtualRowerTimers() {
    _virtualTickTimer?.cancel();
    _virtualTickTimer = null;
    _virtualAutoStrokeTimer?.cancel();
    _virtualAutoStrokeTimer = null;
  }

  void _startVirtualTickTimer() {
    if (_virtualTickTimer != null && _virtualTickTimer!.isActive) return;
    _virtualTickTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!_isVirtualRower ||
          _isVirtualSimulationFrozen ||
          _metricsController.isClosed) {
        return;
      }
      _publishMetrics(_virtualEngine.tick(0.25));
    });
  }

  /// Fige immédiatement la simulation virtuelle (fin de course / DNF / pause)
  /// tout en gardant le rameur virtuel connecté pour une course suivante.
  void pauseVirtualRowerSimulation() {
    if (!_isVirtualRower) return;
    _isVirtualSimulationFrozen = true;
    _stopVirtualRowerTimers();
    _autoRowPace = null;
    if (!_autoRowPaceController.isClosed) {
      _autoRowPaceController.add(null);
    }
  }

  /// Reprend la simulation virtuelle (nouvelle course / reprise après pause).
  void resumeVirtualRowerSimulation({bool resetEngine = false}) {
    if (!_isVirtualRower) return;
    _isVirtualSimulationFrozen = false;
    if (resetEngine) {
      _virtualEngine.reset();
      _stabilizer.reset();
      _publishMetrics(const RowingMetrics(), trackFtmsHr: false);
    }
    _startVirtualTickTimer();
  }

  /// Active le rameur virtuel (Mode Test) sans appareil Bluetooth physique.
  Future<void> connectVirtualRower({String? deviceName}) async {
    await disconnect();
    _virtualEngine.reset();
    _stabilizer.reset();
    _isVirtualRower = true;
    _isVirtualSimulationFrozen = false;
    _deviceName = (deviceName != null && deviceName.trim().isNotEmpty)
        ? deviceName.trim()
        : AppStrings.get('ble_device_virtual_test', 'en');
    _lastFtmsHeartRateBpm = 0;
    _publishMetrics(const RowingMetrics());
    _currentStatus = BleConnectionStatus.connected;
    _statusController.add(_currentStatus);

    _startVirtualTickTimer();
  }

  /// Déclenche un coup de rame manuel sur le rameur virtuel.
  void triggerVirtualStroke({int targetWatts = 220}) {
    if (!_isVirtualRower || _isVirtualSimulationFrozen) return;
    _virtualEngine.triggerStroke(targetWatts: targetWatts);
    _publishMetrics(_virtualEngine.currentMetrics());
  }

  /// Active ou désactive l'auto-rame à une cadence prédéfinie (Lent / Moyen / Rapide).
  void setVirtualAutoRowPace(AutoRowPace? pace) {
    _virtualAutoStrokeTimer?.cancel();
    _virtualAutoStrokeTimer = null;
    if (pace != null && (!_isVirtualRower || _isVirtualSimulationFrozen)) {
      return;
    }
    _autoRowPace = pace;
    if (!_autoRowPaceController.isClosed) {
      _autoRowPaceController.add(pace);
    }
    if (pace == null) return;

    // Coup initial immédiat puis cadence régulière
    triggerVirtualStroke(targetWatts: pace.targetWatts);
    _virtualAutoStrokeTimer = Timer.periodic(pace.strokeInterval, (_) {
      if (!_isVirtualRower || _isVirtualSimulationFrozen) return;
      triggerVirtualStroke(targetWatts: pace.targetWatts);
    });
  }

  void dispose() {
    _hrBpmSub?.cancel();
    _stopVirtualRowerTimers();
    _autoRowPaceController.close();
    _stopWatchdogTimer();
    stopScan();
    disconnect();
    _adapterStateSub?.cancel();
    _scanResultsSub?.cancel();
    _connectionStateSub?.cancel();
    _charNotificationsSub?.cancel();
    _statusController.close();
    _metricsController.close();
    _broadcastMetricsController.close();
    _scanResultsController.close();
    _diagnosticController.close();
  }
}
