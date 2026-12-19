import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/utils/wakelock_service.dart';

void main() {
  group('WakelockService', () {
    late List<bool> calls;
    late WakelockService service;

    setUp(() {
      calls = [];
      service = WakelockService(
        observeLifecycle: false,
        toggle: (enable) async {
          calls.add(enable);
        },
      );
    });

    tearDown(() {
      service.dispose();
    });

    test('enables wakelock when BLE rower connects outside race and disables on disconnect', () async {
      await service.setBleConnected(true);
      expect(service.shouldKeepAwake, isTrue);
      expect(calls, [true]);

      // Idempotent call
      await service.setBleConnected(true);
      expect(calls, [true]);

      await service.setBleConnected(false);
      expect(service.shouldKeepAwake, isFalse);
      expect(calls, [true, false]);
    });

    test('enables wakelock on enterRaceScreen without BLE and disables on exitRaceScreen', () async {
      await service.enterRaceScreen();
      expect(service.shouldKeepAwake, isTrue);
      expect(calls, [true]);

      await service.exitRaceScreen();
      expect(service.shouldKeepAwake, isFalse);
      expect(calls, [true, false]);
    });

    test('keeps wakelock enabled when exiting RaceScreen while BLE rower is still connected', () async {
      await service.setBleConnected(true);
      await service.enterRaceScreen();
      expect(calls, [true]);

      await service.exitRaceScreen();
      expect(service.shouldKeepAwake, isTrue);
      expect(calls, [true]);

      await service.setBleConnected(false);
      expect(service.shouldKeepAwake, isFalse);
      expect(calls, [true, false]);
    });

    test('keeps wakelock enabled when BLE disconnects during RaceScreen', () async {
      await service.setBleConnected(true);
      await service.enterRaceScreen();
      expect(calls, [true]);

      await service.setBleConnected(false);
      expect(service.shouldKeepAwake, isTrue);
      expect(calls, [true]);

      await service.exitRaceScreen();
      expect(service.shouldKeepAwake, isFalse);
      expect(calls, [true, false]);
    });

    test('handles overlapping RaceScreen transitions safely with counter', () async {
      await service.enterRaceScreen();
      await service.enterRaceScreen();
      expect(service.raceScreenCount, 2);
      expect(calls, [true]);

      await service.exitRaceScreen();
      expect(service.raceScreenCount, 1);
      expect(service.shouldKeepAwake, isTrue);
      expect(calls, [true]);

      await service.exitRaceScreen();
      expect(service.raceScreenCount, 0);
      expect(service.shouldKeepAwake, isFalse);
      expect(calls, [true, false]);

      // Extra exit does not go negative
      await service.exitRaceScreen();
      expect(service.raceScreenCount, 0);
      expect(calls, [true, false]);
    });

    test('reapplies current state on AppLifecycleState.resumed', () async {
      await service.setBleConnected(true);
      expect(calls, [true]);

      service.didChangeAppLifecycleState(AppLifecycleState.paused);
      expect(calls, [true]);

      service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(calls, [true, true]);

      await service.setBleConnected(false);
      expect(calls, [true, true, false]);

      service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(calls, [true, true, false, false]);
    });

    test('swallows platform errors without throwing', () async {
      final failing = WakelockService(
        observeLifecycle: false,
        toggle: (_) async => throw Exception('platform unavailable'),
      );
      await failing.setBleConnected(true);
      expect(failing.shouldKeepAwake, isTrue);
      failing.dispose();
    });
  });
}
