import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/ble/services/ble_ftms_service.dart';
import 'package:rower_race_mobile/features/ble/services/virtual_rower_engine.dart';
import 'package:rower_race_mobile/features/race/widgets/virtual_rower_control_bar.dart';

class _InMemorySecureStorage extends SecureStorageService {
  final Map<String, String> _data = {};

  @override
  Future<String?> readValue(String key) async => _data[key];

  @override
  Future<void> writeValue(String key, String value) async {
    _data[key] = value;
  }
}

void main() {
  group('VirtualRowerEngine', () {
    test('triggerStroke increases strokeCount and propels kayak forward on tick', () {
      final engine = VirtualRowerEngine();
      final t0 = DateTime(2026, 1, 1, 12, 0, 0);

      engine.triggerStroke(targetWatts: 220, now: t0);
      expect(engine.strokeCount, 1);
      expect(engine.speedMs, greaterThan(2.0));

      final metrics = engine.tick(1.0, now: t0.add(const Duration(seconds: 1)));
      expect(metrics.totalDistance, greaterThanOrEqualTo(2));
      expect(metrics.instantPower, greaterThan(0));
      expect(metrics.isMoving, isTrue);
    });

    test('water drag decelerates speed when no strokes are triggered', () {
      final engine = VirtualRowerEngine();
      final t0 = DateTime(2026, 1, 1, 12, 0, 0);

      engine.triggerStroke(targetWatts: 250, now: t0);
      final initialSpeed = engine.speedMs;

      for (int i = 1; i <= 10; i++) {
        engine.tick(0.5, now: t0.add(Duration(milliseconds: i * 500)));
      }
      expect(engine.speedMs, lessThan(initialSpeed * 0.5));
    });

    test('AutoRowPace defines expected SPM and intervals', () {
      expect(AutoRowPace.slow.spm, 18);
      expect(AutoRowPace.medium.spm, 24);
      expect(AutoRowPace.fast.spm, 30);
      expect(AutoRowPace.fast.strokeInterval.inMilliseconds, 2000);
    });
  });

  group('BleFtmsService virtual simulation freeze & resume', () {
    test('pauseVirtualRowerSimulation stops auto-row and ignores triggers while keeping virtual connection', () async {
      final service = BleFtmsService(_InMemorySecureStorage());
      addTearDown(service.dispose);

      await service.connectVirtualRower(deviceName: 'Test Rower');
      expect(service.isVirtualRower, isTrue);
      expect(service.isVirtualSimulationFrozen, isFalse);

      service.setVirtualAutoRowPace(AutoRowPace.fast);
      expect(service.autoRowPace, AutoRowPace.fast);
      final strokesBeforeFreeze = service.currentMetrics.strokeCount;
      expect(strokesBeforeFreeze, greaterThanOrEqualTo(1));

      service.pauseVirtualRowerSimulation();

      expect(service.isVirtualRower, isTrue);
      expect(service.isVirtualSimulationFrozen, isTrue);
      expect(service.autoRowPace, isNull);

      var emittedWhileFrozen = 0;
      final sub = service.metricsStream.listen((_) => emittedWhileFrozen++);
      addTearDown(sub.cancel);

      service.triggerVirtualStroke(targetWatts: 300);
      service.setVirtualAutoRowPace(AutoRowPace.medium);
      await Future<void>.delayed(const Duration(milliseconds: 350));

      expect(service.currentMetrics.strokeCount, strokesBeforeFreeze);
      expect(service.autoRowPace, isNull);
      expect(emittedWhileFrozen, 0);
    });

    test('resumeVirtualRowerSimulation and reTareToZero allow a clean next race', () async {
      final service = BleFtmsService(_InMemorySecureStorage());
      addTearDown(service.dispose);

      await service.connectVirtualRower(deviceName: 'Test Rower');
      service.triggerVirtualStroke(targetWatts: 250);
      expect(service.currentMetrics.strokeCount, 1);

      service.pauseVirtualRowerSimulation();
      expect(service.isVirtualSimulationFrozen, isTrue);

      service.resumeVirtualRowerSimulation(resetEngine: true);
      expect(service.isVirtualSimulationFrozen, isFalse);
      expect(service.currentMetrics.strokeCount, 0);
      expect(service.currentMetrics.totalDistance, 0);

      service.triggerVirtualStroke(targetWatts: 250);
      expect(service.currentMetrics.strokeCount, 1);

      service.reTareToZero();
      expect(service.currentMetrics.strokeCount, 0);
      expect(service.currentMetrics.totalDistance, 0);
    });
  });

  group('VirtualControlsVisibilityNotifier auto-hide', () {
    test('hides after inactivity timeout during active race and reappears on touch', () async {
      final notifier = VirtualControlsVisibilityNotifier(
        inactivityTimeout: const Duration(milliseconds: 80),
      );
      addTearDown(notifier.dispose);

      expect(notifier.state, isTrue);

      notifier.syncAutoHideState(true);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(notifier.state, isFalse);

      // Touching screen reveals controls immediately and restarts timer
      notifier.onUserInteraction(shouldAutoHide: true);
      expect(notifier.state, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(notifier.state, isFalse);

      // Leaving active race cancels auto-hide and restores visibility
      notifier.syncAutoHideState(false);
      expect(notifier.state, isTrue);
    });
  });
}
