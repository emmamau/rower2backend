import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../models/rowing_metrics.dart';
import 'ble_ftms_encoder.dart';
import 'ble_ftms_service.dart';
import 'garmin_pairing_service.dart';

class FtmsBroadcastState {
  final bool isEnabled;
  final bool isAdvertising;
  final int subscribedCount;
  final String? errorMessage;

  const FtmsBroadcastState({
    this.isEnabled = false,
    this.isAdvertising = false,
    this.subscribedCount = 0,
    this.errorMessage,
  });

  bool get hasConnectedWatch => subscribedCount > 0;

  FtmsBroadcastState copyWith({
    bool? isEnabled,
    bool? isAdvertising,
    int? subscribedCount,
    String? errorMessage,
    bool clearError = false,
  }) {
    return FtmsBroadcastState(
      isEnabled: isEnabled ?? this.isEnabled,
      isAdvertising: isAdvertising ?? this.isAdvertising,
      subscribedCount: subscribedCount ?? this.subscribedCount,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

final bleFtmsBroadcasterProvider =
    StateNotifierProvider<BleFtmsBroadcasterService, FtmsBroadcastState>((ref) {
  final storage = ref.watch(secureStorageServiceProvider);
  final bleService = ref.watch(bleFtmsServiceProvider);
  final service = BleFtmsBroadcasterService(
    storage,
    bleService,
    translate: (key, [params]) => ref.read(i18nProvider.notifier).t(key, params),
    canEnableBroadcast: () =>
        bleService.isPhysicalRowerConnected &&
        !ref.read(garminPairingProvider).isPaired,
  );
  ref.listen<GarminPairingState>(garminPairingProvider, (_, next) {
    if (next.isPaired && service.state.isEnabled) {
      service.setEnabled(false);
    }
  });
  ref.onDispose(() => service.dispose());
  return service;
});

/// Service de diffusion BLE FTMS (Peripheral GATT 0x1826 / 0x2AD1) vers les montres Garmin (rower.iq).
class BleFtmsBroadcasterService extends StateNotifier<FtmsBroadcastState> {
  static const String advertisedDeviceName = 'RowerRace FTMS';
  static const MethodChannel _methodChannel =
      MethodChannel('com.connectiq.rowerrace/ftms_broadcaster');
  static const EventChannel _eventChannel =
      EventChannel('com.connectiq.rowerrace/ftms_broadcaster_events');

  final SecureStorageService _storage;
  final BleFtmsService _bleService;
  final String Function(String key, [Map<String, dynamic>? params])? _translate;
  final bool Function()? _canEnableBroadcast;

  StreamSubscription<dynamic>? _nativeEventsSub;
  StreamSubscription<BleConnectionStatus>? _bleStatusSub;
  StreamSubscription<RowingMetrics>? _metricsSub;
  Timer? _heartbeatTimer;
  DateTime _lastPacketSentAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _disposed = false;

  BleFtmsBroadcasterService(
    this._storage,
    this._bleService, {
    String Function(String key, [Map<String, dynamic>? params])? translate,
    bool Function()? canEnableBroadcast,
  })  : _translate = translate,
        _canEnableBroadcast = canEnableBroadcast,
        super(const FtmsBroadcastState()) {
    _listenNativeEvents();
    _listenBleStatus();
    _restorePersistedState();
  }

  void _listenBleStatus() {
    _bleStatusSub = _bleService.statusStream.listen((_) {
      if (_disposed) return;
      if (state.isEnabled && !_bleService.isPhysicalRowerConnected) {
        setEnabled(false);
      }
    });
  }

  String _tr(String key, [Map<String, dynamic>? params]) {
    if (_translate != null) return _translate!(key, params);
    return key;
  }

  void _listenNativeEvents() {
    _nativeEventsSub = _eventChannel.receiveBroadcastStream().listen(
      (dynamic event) {
        if (_disposed || event is! Map) return;
        final isAdv = event['isAdvertising'] == true;
        final subCount = (event['subscribedCount'] as num?)?.toInt() ?? 0;
        final err = event['error'] as String?;

        final prevCount = state.subscribedCount;
        state = state.copyWith(
          isAdvertising: isAdv,
          subscribedCount: subCount,
          errorMessage: err,
          clearError: err == null,
        );

        // Envoie immédiatement une trame dès qu'une montre s'abonne au CCCD
        if (subCount > prevCount && state.isEnabled) {
          _sendMetrics(_bleService.currentMetrics);
        }
      },
      onError: (Object err) {
        if (kDebugMode) {
          debugPrint('[FTMS-Broadcast] EventChannel error: $err');
        }
      },
    );
  }

  Future<void> _restorePersistedState() async {
    try {
      final savedEnabled = await _storage.getFtmsBroadcastEnabled();
      if (!_disposed && savedEnabled) {
        if (_canEnableBroadcast != null && !_canEnableBroadcast!()) {
          return;
        }
        await setEnabled(true);
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FTMS-Broadcast] Restore error: $e');
      }
    }
  }

  /// Active ou désactive le mode broadcast BLE FTMS et persiste le choix utilisateur.
  Future<void> setEnabled(bool enabled) async {
    if (enabled && _canEnableBroadcast != null && !_canEnableBroadcast!()) {
      await _storage.saveFtmsBroadcastEnabled(false);
      await _stopInternal();
      if (!_disposed) {
        state = const FtmsBroadcastState(isEnabled: false);
      }
      return;
    }

    await _storage.saveFtmsBroadcastEnabled(enabled);

    if (!enabled) {
      await _stopInternal();
      if (!_disposed) {
        state = const FtmsBroadcastState(isEnabled: false);
      }
      return;
    }

    if (!_disposed) {
      state = state.copyWith(isEnabled: true, clearError: true);
    }

    try {
      final started = await _methodChannel.invokeMethod<bool>(
        'startBroadcast',
        {'deviceName': advertisedDeviceName},
      );
      if (started != true) {
        await _stopInternal();
        if (!_disposed) {
          state = state.copyWith(
            isEnabled: false,
            isAdvertising: false,
            errorMessage: _tr('ble_broadcast_err_start'),
          );
          await _storage.saveFtmsBroadcastEnabled(false);
        }
        return;
      }

      _startMetricsForwarding();
      if (!_disposed) {
        state = state.copyWith(isAdvertising: true, clearError: true);
      }
    } on PlatformException catch (e) {
      await _stopInternal();
      if (!_disposed) {
        state = state.copyWith(
          isEnabled: false,
          isAdvertising: false,
          errorMessage: e.message ?? _tr('ble_broadcast_err_code', {'code': e.code}),
        );
        await _storage.saveFtmsBroadcastEnabled(false);
      }
    } catch (e) {
      await _stopInternal();
      if (!_disposed) {
        state = state.copyWith(
          isEnabled: false,
          isAdvertising: false,
          errorMessage: _tr('ble_broadcast_err_unavailable'),
        );
        await _storage.saveFtmsBroadcastEnabled(false);
      }
    }
  }

  void _startMetricsForwarding() {
    _metricsSub?.cancel();
    _metricsSub = _bleService.broadcastMetricsStream.listen((metrics) {
      if (!state.isEnabled || state.subscribedCount <= 0) return;
      _sendMetrics(metrics);
    });

    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!state.isEnabled || state.subscribedCount <= 0) return;
      final elapsedMs = DateTime.now().difference(_lastPacketSentAt).inMilliseconds;
      if (elapsedMs >= 900) {
        _sendMetrics(_bleService.currentMetrics);
      }
    });
  }

  Future<void> _sendMetrics(RowingMetrics metrics) async {
    try {
      final payload = BleFtmsEncoder.encodeRowerData(metrics);
      _lastPacketSentAt = DateTime.now();
      await _methodChannel.invokeMethod<bool>(
        'updateRowerData',
        {'data': payload},
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FTMS-Broadcast] Notify error: $e');
      }
    }
  }

  Future<void> _stopInternal() async {
    _metricsSub?.cancel();
    _metricsSub = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    try {
      await _methodChannel.invokeMethod<void>('stopBroadcast');
    } catch (_) {
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _nativeEventsSub?.cancel();
    _bleStatusSub?.cancel();
    _metricsSub?.cancel();
    _heartbeatTimer?.cancel();
    super.dispose();
  }
}
