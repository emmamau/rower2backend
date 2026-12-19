import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../features/ble/models/rowing_metrics.dart';
import '../../features/ble/services/ble_ftms_service.dart';

typedef WakelockToggleFn = Future<void> Function(bool enable);

Future<void> _defaultWakelockToggle(bool enable) {
  return enable ? WakelockPlus.enable() : WakelockPlus.disable();
}

/// Centralise le maintien de l'écran allumé (`WakelockPlus`).
///
/// L'écran reste obligatoirement actif dès que :
/// 1. un rameur BLE physique est connecté (partout dans l'application), OU
/// 2. l'utilisateur est dans `RaceScreen` (course, attente, virtuel, spectateur).
///
/// L'état est automatiquement réappliqué au retour en premier plan
/// (`AppLifecycleState.resumed`) pour contrer un éventuel relâchement par l'OS.
class WakelockService with WidgetsBindingObserver {
  final WakelockToggleFn _toggle;
  final bool _observeLifecycle;

  bool _isBleConnected = false;
  int _raceScreenCount = 0;
  bool? _lastAppliedState;
  bool _disposed = false;

  WakelockService({
    WakelockToggleFn? toggle,
    bool observeLifecycle = true,
  })  : _toggle = toggle ?? _defaultWakelockToggle,
        _observeLifecycle = observeLifecycle {
    if (_observeLifecycle) {
      WidgetsBinding.instance.addObserver(this);
    }
  }

  bool get isBleConnected => _isBleConnected;

  int get raceScreenCount => _raceScreenCount;

  bool get shouldKeepAwake => _isBleConnected || _raceScreenCount > 0;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_disposed) {
      unawaited(reapply());
    }
  }

  Future<void> setBleConnected(bool connected) async {
    if (_isBleConnected == connected) return;
    _isBleConnected = connected;
    await _sync();
  }

  Future<void> enterRaceScreen() async {
    _raceScreenCount += 1;
    await _sync();
  }

  Future<void> exitRaceScreen() async {
    if (_raceScreenCount > 0) {
      _raceScreenCount -= 1;
    }
    await _sync();
  }

  /// Force la réapplication de l'état courant auprès de la plateforme.
  Future<void> reapply() => _sync(force: true);

  Future<void> _sync({bool force = false}) async {
    if (_disposed) return;
    final desired = shouldKeepAwake;
    if (!force && _lastAppliedState == desired) return;
    _lastAppliedState = desired;

    try {
      await _toggle(desired);
      if (kDebugMode) {
        debugPrint(
          '[Wakelock] ${desired ? 'ENABLED' : 'DISABLED'} '
          '(ble=$_isBleConnected, raceScreens=$_raceScreenCount, force=$force)',
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[Wakelock] Error toggling wakelock ($desired): $e');
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_observeLifecycle) {
      WidgetsBinding.instance.removeObserver(this);
    }
  }
}

final wakelockServiceProvider = Provider<WakelockService>((ref) {
  final bleService = ref.watch(bleFtmsServiceProvider);
  final service = WakelockService();

  // Synchronisation initiale
  unawaited(service.setBleConnected(bleService.isPhysicalRowerConnected));

  // Réaction immédiate à chaque changement de statut BLE
  ref.listen<AsyncValue<BleConnectionStatus>>(
    bleConnectionStatusProvider,
    (_, __) {
      unawaited(service.setBleConnected(bleService.isPhysicalRowerConnected));
    },
  );

  ref.onDispose(() {
    service.dispose();
  });

  return service;
});
