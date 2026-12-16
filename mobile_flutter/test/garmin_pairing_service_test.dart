import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/network/realtime_socket_service.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/auth/controllers/auth_controller.dart';
import 'package:rower_race_mobile/features/auth/models/user_profile.dart';
import 'package:rower_race_mobile/features/ble/services/garmin_pairing_service.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';

class _FakeStorage extends SecureStorageService {
  final bool delayedInit;
  bool paired;
  String? deviceToken;
  String? userId;

  _FakeStorage({
    this.delayedInit = false,
    this.paired = true,
    this.deviceToken = 'tok-watch-1',
    this.userId = 'user-1',
  });

  @override
  Future<bool> getGarminWatchPaired() async {
    if (delayedInit) {
      await Future.delayed(const Duration(milliseconds: 40));
    }
    return paired;
  }

  @override
  Future<String?> getGarminWatchDeviceId() async => 'fenix7';

  @override
  Future<String?> getDeviceToken() async => deviceToken;

  @override
  Future<String?> getUserId() async => userId;

  @override
  Future<void> saveGarminWatchPaired(bool value) async => paired = value;

  @override
  Future<void> saveGarminWatchDeviceId(String id) async {}

  @override
  Future<void> saveDeviceToken(String token) async => deviceToken = token;

  @override
  Future<void> clearGarminWatchPairing() async {
    paired = false;
    deviceToken = null;
  }
}

class _FakeApiClient extends ApiClient {
  _FakeApiClient() : super(_FakeStorage());

  int pushPinCalls = 0;
  final List<bool> resultsQueue = [];

  @override
  Future<Response> getGarminPairingStatus({
    String? userId,
    String? pairingCode,
    String? deviceToken,
  }) async {
    return Response(
      requestOptions: RequestOptions(path: '/api/garmin/pairing-status'),
      statusCode: 200,
      data: {'paired': true, 'deviceId': 'fenix7', 'deviceToken': deviceToken},
    );
  }

  @override
  Future<Response> pushPinToPrivateRoom({
    required String identifier,
    String? userId,
    String? deviceToken,
  }) async {
    pushPinCalls++;
    final shouldSucceed =
        resultsQueue.isNotEmpty ? resultsQueue.removeAt(0) : true;
    if (!shouldSucceed) {
      throw DioException(
        requestOptions: RequestOptions(path: '/api/rooms/$identifier/push-pin'),
        response: Response(
          requestOptions: RequestOptions(path: '/api/rooms/$identifier/push-pin'),
          statusCode: 503,
          data: {'success': false, 'code': 'TEMP_UNAVAILABLE', 'message': 'Busy'},
        ),
        type: DioExceptionType.badResponse,
      );
    }
    return Response(
      requestOptions: RequestOptions(path: '/api/rooms/$identifier/push-pin'),
      statusCode: 200,
      data: {'success': true, 'pin': '4821', 'message': 'PIN sent'},
    );
  }
}

class _FakeAuthController extends AuthController {
  _FakeAuthController(
    ApiClient apiClient,
    SecureStorageService storage,
    Ref ref,
  ) : super(apiClient, storage, ref) {
    state = const AsyncValue.data(
      UserProfile(id: 'user-1', login: 'user-1', name: 'User 1'),
    );
  }

  @override
  Future<void> init() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('GarminPairingState', () {
    test('formats countdown mm:ss and tracks active code', () {
      const empty = GarminPairingState();
      expect(empty.isPaired, isFalse);
      expect(empty.hasActiveCode, isFalse);
      expect(empty.formattedCountdown, '00:00');

      const pending = GarminPairingState(
        pairingCode: 'K8F2M',
        expiresInSeconds: 599,
      );
      expect(pending.hasActiveCode, isTrue);
      expect(pending.formattedCountdown, '09:59');

      final paired = pending.copyWith(
        isPaired: true,
        clearPairingCode: true,
        deviceToken: 'dev-tok-123',
        deviceId: 'fenix7',
      );
      expect(paired.isPaired, isTrue);
      expect(paired.hasActiveCode, isFalse);
      expect(paired.deviceToken, 'dev-tok-123');
      expect(paired.deviceId, 'fenix7');
    });
  });

  group('GarminPairingNotifier.pushRoomPinToWatch', () {
    test('waits for initFromStorageAndServer (race condition guard) before pushing PIN',
        () async {
      final api = _FakeApiClient();
      final storage = _FakeStorage(delayedInit: true);
      final container = ProviderContainer(
        overrides: [
          apiClientProvider.overrideWithValue(api),
          secureStorageServiceProvider.overrideWithValue(storage),
          realtimeSocketServiceProvider.overrideWithValue(
            RealtimeSocketService(storage),
          ),
          authControllerProvider.overrideWith(
            (ref) => _FakeAuthController(api, storage, ref),
          ),
        ],
      );
      addTearDown(container.dispose);

      // Appel immédiat avant la fin de initFromStorageAndServer()
      final notifier = container.read(garminPairingProvider.notifier);
      final res = await notifier.pushRoomPinToWatch(
        roomIdentifier: 'ROOM42',
        maxRetries: 0,
      );

      expect(res.success, isTrue);
      expect(api.pushPinCalls, 1);
    });

    test('retries after failure without poisoning cache, deduplicates auto-push, and force bypasses cache',
        () async {
      final api = _FakeApiClient()..resultsQueue.addAll([false, false, true, true]);
      final storage = _FakeStorage();
      final container = ProviderContainer(
        overrides: [
          apiClientProvider.overrideWithValue(api),
          secureStorageServiceProvider.overrideWithValue(storage),
          realtimeSocketServiceProvider.overrideWithValue(
            RealtimeSocketService(storage),
          ),
          authControllerProvider.overrideWith(
            (ref) => _FakeAuthController(api, storage, ref),
          ),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(garminPairingProvider.notifier);

      // 1. Échec complet (1 essai initial + 1 retry = 2 appels) -> ne doit PAS bloquer un futur envoi
      final firstFail = await notifier.pushRoomPinToWatch(
        roomIdentifier: 'ROOM99',
        maxRetries: 1,
      );
      expect(firstFail.success, isFalse);
      expect(api.pushPinCalls, 2);

      // 2. Nouvel envoi auto après reconnexion -> doit réessayer et réussir
      final retryOk = await notifier.pushRoomPinToWatch(
        roomIdentifier: 'ROOM99',
        maxRetries: 0,
      );
      expect(retryOk.success, isTrue);
      expect(api.pushPinCalls, 3);

      // 3. Doublon auto -> dédupliqué (0 nouvel appel réseau)
      final dupAuto = await notifier.pushRoomPinToWatch(
        roomIdentifier: 'ROOM99',
        force: false,
      );
      expect(dupAuto.success, isTrue);
      expect(api.pushPinCalls, 3);

      // 4. Appui manuel sur l'icône montre (force: true) -> contourne la déduplication
      final forced = await notifier.pushRoomPinToWatch(
        roomIdentifier: 'ROOM99',
        force: true,
      );
      expect(forced.success, isTrue);
      expect(api.pushPinCalls, 4);
    });
  });

  group('LiveRacerMetric Garmin telemetry parsing', () {
    test('parses telemetrySource garmin with watts, spm, split, dist, heartRate', () {
      final metric = LiveRacerMetric.fromMap({
        'lane': 2,
        'userId': 'user_42',
        'name': 'Emma',
        'exactDist': 345.6,
        'split': 118,
        'watts': 215,
        'spm': 28.5,
        'heartRate': 152,
        'status': 'in_progress',
        'telemetrySource': 'garmin',
      });

      expect(metric.telemetrySource, 'garmin');
      expect(metric.watts, 215);
      expect(metric.spm, 28.5);
      expect(metric.split, 118);
      expect(metric.dist, 346);
      expect(metric.heartRate, 152);

      final merged = metric.copyWith(
        dist: 400,
        exactDist: 400.0,
        status: 'finished',
      );
      expect(merged.telemetrySource, 'garmin');
      expect(merged.isFinished, isTrue);
      expect(merged.isAbandoned, isFalse);
    });
  });
}
