import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/localization/i18n_service.dart';
import '../../../core/storage/secure_storage_service.dart';
import '../../race/controllers/race_controller.dart';
import '../../race/models/race_session_state.dart';
import '../models/rowing_metrics.dart';
import 'ble_ftms_encoder.dart';
import 'ble_ftms_service.dart';
import 'garmin_pairing_service.dart';

class FtmsBroadcastState {
  final bool isEnabled;
  final bool isAdvertising;
  final int subscribedCount;
  final FtmsRaceLifecycleState lifecycleState;
  final String? errorMessage;

  const FtmsBroadcastState({
    this.isEnabled = false,
    this.isAdvertising = false,
    this.subscribedCount = 0,
    this.lifecycleState = FtmsRaceLifecycleState.waiting,
    this.errorMessage,
  });

  bool get hasConnectedWatch => subscribedCount > 0;

  FtmsBroadcastState copyWith({
    bool? isEnabled,
    bool? isAdvertising,
    int? subscribedCount,
    FtmsRaceLifecycleState? lifecycleState,
    String? errorMessage,
    bool clearError = false,
  }) {
    return FtmsBroadcastState(
      isEnabled: isEnabled ?? this.isEnabled,
      isAdvertising: isAdvertising ?? this.isAdvertising,
      subscribedCount: subscribedCount ?? this.subscribedCount,
      lifecycleState: lifecycleState ?? this.lifecycleState,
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
      service.setEnabled(false, persistPreference: false);
    } else if (!next.isPaired && bleService.isPhysicalRowerConnected) {
      service.tryAutoStartForConnectedRower();
    }
  });
  ref.listen<RaceSessionState>(raceControllerProvider, (_, next) {
    service.syncRaceSessionState(next);
  });
  ref.onDispose(() => service.dispose());
  return service;
});

/// Service de diffusion BLE FTMS (Peripheral GATT 0x1826 : 0x2AD1 Rower Data + 0x2AD3 Training Status)
/// vers les montres Garmin Connect IQ (bascule automatique Mode 2 Récepteur FTMS + .fit).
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
  bool _userOptedOut = false;

  // État de course synchronisé depuis RaceController (pour 0x2AD3 + métriques tarées de course sur 0x2AD1)
  FtmsRaceLifecycleState _lifecycleState = FtmsRaceLifecycleState.waiting;
  int _raceTargetDistance = 0;
  int _raceRank = 0;
  RowingMetrics? _activeRaceMetrics;
  bool _useRaceTaredMetrics = false;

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

  /// Convertit un [RaceSessionState] Flutter en état de cycle de vie FTMS (0x2AD3).
  static FtmsRaceLifecycleState resolveLifecycleState(RaceSessionState race) {
    switch (race.phase) {
      case RacePhase.idle:
      case RacePhase.lobbyWaiting:
        return FtmsRaceLifecycleState.waiting;
      case RacePhase.countdown15s:
        return FtmsRaceLifecycleState.countdown;
      case RacePhase.racing:
        return FtmsRaceLifecycleState.racing;
      case RacePhase.solo:
        switch (race.offlineStatus) {
          case OfflineSessionStatus.ready:
            return FtmsRaceLifecycleState.waiting;
          case OfflineSessionStatus.countdown:
            return FtmsRaceLifecycleState.countdown;
          case OfflineSessionStatus.running:
            return FtmsRaceLifecycleState.racing;
          case OfflineSessionStatus.paused:
            return FtmsRaceLifecycleState.paused;
        }
      case RacePhase.finished:
        return race.isAbandoned
            ? FtmsRaceLifecycleState.abandoned
            : FtmsRaceLifecycleState.finished;
      case RacePhase.abandoned:
        return FtmsRaceLifecycleState.abandoned;
    }
  }

  /// Met à jour l'état du cycle de vie et les métriques tarées depuis [RaceController].
  void syncRaceSessionState(RaceSessionState race) {
    if (_disposed) return;

    final nextLifecycle = resolveLifecycleState(race);
    final nextTarget = race.targetDistance > 0 ? race.targetDistance : 0;
    final nextRank =
        (race.phase == RacePhase.racing || race.phase == RacePhase.finished) &&
                !race.isSpectatorOnly &&
                race.myRank > 0
            ? race.myRank
            : 0;

    final isActiveRacePhase = nextLifecycle == FtmsRaceLifecycleState.racing ||
        nextLifecycle == FtmsRaceLifecycleState.paused ||
        nextLifecycle == FtmsRaceLifecycleState.finished;
    _useRaceTaredMetrics = isActiveRacePhase && !race.isSpectatorOnly;
    _activeRaceMetrics = _useRaceTaredMetrics ? race.myMetrics : null;

    final statusChanged = nextLifecycle != _lifecycleState ||
        nextTarget != _raceTargetDistance ||
        nextRank != _raceRank;

    _lifecycleState = nextLifecycle;
    _raceTargetDistance = nextTarget;
    _raceRank = nextRank;

    if (statusChanged) {
      state = state.copyWith(lifecycleState: nextLifecycle);
      if (state.isEnabled) {
        _sendRaceStatus();
        if (_activeRaceMetrics != null && state.subscribedCount > 0) {
          _sendMetrics(_activeRaceMetrics!);
        }
      }
    }
  }

  void _listenBleStatus() {
    _bleStatusSub = _bleService.statusStream.listen((_) {
      if (_disposed) return;
      if (_bleService.isPhysicalRowerConnected) {
        tryAutoStartForConnectedRower();
      } else if (state.isEnabled) {
        // Coupure du rameur physique : arrêt temporaire sans effacer le choix d'auto-activation
        setEnabled(false, persistPreference: false);
      }
    });
  }

  /// Démarre automatiquement la diffusion FTMS dès qu'un rameur physique est connecté,
  /// sauf si l'utilisateur l'a explicitement désactivée ou si une montre PIN est appairée.
  Future<void> tryAutoStartForConnectedRower() async {
    if (_disposed || _userOptedOut || state.isEnabled) return;
    if (_canEnableBroadcast != null && !_canEnableBroadcast!()) return;
    await setEnabled(true, persistPreference: false);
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

        // Envoie immédiatement le statut de course (0x2AD3) et une trame 0x2AD1 dès qu'une montre s'abonne
        if (subCount > prevCount && state.isEnabled) {
          _sendRaceStatus();
          _sendMetrics(_effectiveMetricsToBroadcast());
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
      bool enabledPref = true;
      try {
        final pref = await _storage.getFtmsBroadcastPreference();
        enabledPref = pref ?? true;
      } catch (_) {
        enabledPref = await _storage.getFtmsBroadcastEnabled();
      }
      _userOptedOut = !enabledPref;
      if (!_disposed && enabledPref) {
        if (_canEnableBroadcast != null && !_canEnableBroadcast!()) {
          return;
        }
        await setEnabled(true, persistPreference: false);
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FTMS-Broadcast] Restore error: $e');
      }
    }
  }

  RowingMetrics _effectiveMetricsToBroadcast() {
    if (_useRaceTaredMetrics && _activeRaceMetrics != null) {
      return _activeRaceMetrics!;
    }
    return _bleService.currentMetrics;
  }

  /// Active ou désactive le mode broadcast BLE FTMS.
  /// Lorsque [persistPreference] vaut `true` (action utilisateur), le choix est mémorisé.
  Future<void> setEnabled(
    bool enabled, {
    bool persistPreference = true,
  }) async {
    if (persistPreference) {
      _userOptedOut = !enabled;
    }

    if (enabled && _canEnableBroadcast != null && !_canEnableBroadcast!()) {
      if (persistPreference) {
        await _storage.saveFtmsBroadcastEnabled(false);
      }
      await _stopInternal();
      if (!_disposed) {
        state = FtmsBroadcastState(
          isEnabled: false,
          lifecycleState: _lifecycleState,
        );
      }
      return;
    }

    if (persistPreference) {
      await _storage.saveFtmsBroadcastEnabled(enabled);
    }

    if (!enabled) {
      await _stopInternal();
      if (!_disposed) {
        state = FtmsBroadcastState(
          isEnabled: false,
          lifecycleState: _lifecycleState,
        );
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
          if (persistPreference) {
            await _storage.saveFtmsBroadcastEnabled(false);
          }
        }
        return;
      }

      _startMetricsForwarding();
      await _sendRaceStatus();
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
        if (persistPreference) {
          await _storage.saveFtmsBroadcastEnabled(false);
        }
      }
    } catch (e) {
      await _stopInternal();
      if (!_disposed) {
        state = state.copyWith(
          isEnabled: false,
          isAdvertising: false,
          errorMessage: _tr('ble_broadcast_err_unavailable'),
        );
        if (persistPreference) {
          await _storage.saveFtmsBroadcastEnabled(false);
        }
      }
    }
  }

  void _startMetricsForwarding() {
    _metricsSub?.cancel();
    _metricsSub = _bleService.broadcastMetricsStream.listen((metrics) {
      if (!state.isEnabled || state.subscribedCount <= 0) return;
      if (_useRaceTaredMetrics && _activeRaceMetrics != null) {
        final raceM = _activeRaceMetrics!;
        _sendMetrics(
          raceM.copyWith(
            instantPower: metrics.instantPower,
            instantPace: metrics.instantPace,
            strokeRate: metrics.strokeRate,
          ),
        );
      } else {
        _sendMetrics(metrics);
      }
    });

    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!state.isEnabled || state.subscribedCount <= 0) return;
      final elapsedMs = DateTime.now().difference(_lastPacketSentAt).inMilliseconds;
      if (elapsedMs >= 900) {
        _sendMetrics(_effectiveMetricsToBroadcast());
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

  Future<void> _sendRaceStatus() async {
    try {
      final payload = BleFtmsEncoder.encodeTrainingStatus(
        lifecycleState: _lifecycleState,
        targetDistance: _raceTargetDistance,
        rank: _raceRank,
      );
      await _methodChannel.invokeMethod<bool>(
        'updateRaceStatus',
        {'data': payload},
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FTMS-Broadcast] RaceStatus notify error: $e');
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
