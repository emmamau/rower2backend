import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/network/network_quality_status.dart';
import 'package:rower_race_mobile/core/network/realtime_socket_service.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/ble/services/ble_ftms_service.dart';
import 'package:rower_race_mobile/features/race/controllers/race_controller.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/services/garmin_public_race_auto_join_service.dart';

class _FakeApiClient implements ApiClient {
  int joinPublicCalls = 0;
  int getNextPublicCalls = 0;
  bool returnWaitNext = false;
  String nextRaceId = 'public_race_101';
  int nextTargetDistance = 2000;

  @override
  Future<Response> joinPublicRace({
    required String userId,
    required String userName,
    required String deviceId,
    String? deviceToken,
    String action = 'join',
  }) async {
    joinPublicCalls++;
    if (returnWaitNext) {
      return Response(
        requestOptions: RequestOptions(path: '/api/race/join'),
        statusCode: 200,
        data: {
          'success': true,
          'action': 'wait_next',
          'userId': userId,
          'currentRaceRunning': true,
          'remainingSeconds': 120,
          'secondsRemaining': 300,
          'message': 'Course en cours. Pré-inscrit.',
        },
      );
    }
    return Response(
      requestOptions: RequestOptions(path: '/api/race/join'),
      statusCode: 200,
      data: {
        'success': true,
        'raceId': nextRaceId,
        'userId': userId,
        'lane': 3,
        'secondsRemaining': 45,
        'remainingSeconds': 1800,
        'targetDistance': nextTargetDistance,
        'isRaceInProgress': false,
        'race': {
          'id': nextRaceId,
          'status': 'waiting',
          'targetDistance': nextTargetDistance,
          'participants': [
            {
              'userId': userId,
              'name': userName,
              'lane': 3,
              'status': 'waiting',
            },
          ],
        },
      },
    );
  }

  @override
  Future<Response> getNextPublicRace() async {
    getNextPublicCalls++;
    return Response(
      requestOptions: RequestOptions(path: '/api/race/next'),
      statusCode: 200,
      data: {
        'race': {
          'id': nextRaceId,
          'targetDistance': nextTargetDistance,
          'participants': const [],
        },
        'remainingSeconds': 120,
        'secondsRemaining': 300,
      },
    );
  }

  @override
  Future<Response> getRaceLeaderboard(String raceId) async {
    return Response(
      requestOptions: RequestOptions(path: '/api/races/$raceId/leaderboard'),
      statusCode: 200,
      data: {'leaderboard': const []},
    );
  }

  @override
  Future<Response> getPrivateRace(String raceId) async {
    return Response(
      requestOptions: RequestOptions(path: '/api/rooms/$raceId'),
      statusCode: 200,
      data: {'race': {'id': raceId, 'status': 'waiting'}},
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSocketService implements RealtimeSocketService {
  final leaderboardController = StreamController<LeaderboardPayload>.broadcast();
  final statusChangeController = StreamController<Map<String, dynamic>>.broadcast();
  final privateUpdateController = StreamController<Map<String, dynamic>>.broadcast();
  final publicJoinedController = StreamController<Map<String, dynamic>>.broadcast();
  final playerFinishedController = StreamController<Map<String, dynamic>>.broadcast();
  final falseStartController = StreamController<Map<String, dynamic>>.broadcast();
  final garminPairedController = StreamController<Map<String, dynamic>>.broadcast();

  final List<String> joinedRaces = [];
  final List<String> leftRaces = [];
  String? lastConnectedUserId;

  @override
  Stream<NetworkQualitySnapshot> get networkQualityStream => const Stream.empty();

  @override
  NetworkQualitySnapshot get currentNetworkQuality => const NetworkQualitySnapshot(
        level: NetworkQualityLevel.good,
        latencyMs: 42,
        isConnected: true,
      );

  @override
  int? get lastLatencyMs => 42;

  @override
  Stream<LeaderboardPayload> get leaderboardStream => leaderboardController.stream;

  @override
  Stream<Map<String, dynamic>> get statusChangeStream => statusChangeController.stream;

  @override
  Stream<Map<String, dynamic>> get privateUpdateStream => privateUpdateController.stream;

  @override
  Stream<Map<String, dynamic>> get publicParticipantJoinedStream =>
      publicJoinedController.stream;

  @override
  Stream<Map<String, dynamic>> get publicParticipantLeftStream =>
      const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get playerFinishedStream => playerFinishedController.stream;

  @override
  Stream<Map<String, dynamic>> get falseStartStream => falseStartController.stream;

  @override
  Stream<Map<String, dynamic>> get platformSettingsUpdatedStream => const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get garminPairedStream => garminPairedController.stream;

  @override
  String? get socketId => 'sock_auto_join';

  @override
  int getSyncedServerNowMs() => DateTime.now().millisecondsSinceEpoch;

  @override
  void seedClockOffsetFromServerNow(int? serverNowMs) {}

  @override
  Future<void> connect({String? userId}) async {
    lastConnectedUserId = userId;
  }

  @override
  void joinRace(String raceId) {
    joinedRaces.add(raceId);
  }

  @override
  void leaveRace(String raceId) {
    leftRaces.add(raceId);
  }

  @override
  void dispose() {
    leaderboardController.close();
    statusChangeController.close();
    privateUpdateController.close();
    publicJoinedController.close();
    playerFinishedController.close();
    falseStartController.close();
    garminPairedController.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeBleService implements BleFtmsService {
  final _metricsController = StreamController<RowingMetrics>.broadcast();

  @override
  Stream<RowingMetrics> get metricsStream => _metricsController.stream;

  @override
  RowingMetrics get currentMetrics => const RowingMetrics();

  @override
  BleConnectionStatus get currentStatus => BleConnectionStatus.disconnected;

  @override
  bool get isVirtualRower => false;

  @override
  bool get isPhysicalRowerConnected => false;

  @override
  void reTareToZero() {}

  @override
  void pauseVirtualRowerSimulation() {}

  @override
  void resumeVirtualRowerSimulation({bool resetEngine = false}) {}

  @override
  void alignDistance(int serverDistanceM) {}

  @override
  void dispose() {
    _metricsController.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStorage implements SecureStorageService {
  String deviceId = 'dev_12345678';
  String? deviceToken = 'tok_garmin_abc';
  String? userId = 'user_42';

  @override
  Future<String> getOrCreateDeviceId() async => deviceId;

  @override
  Future<String?> getDeviceToken() async => deviceToken;

  @override
  Future<String?> getUserId() async => userId;

  @override
  Future<String?> getDisplayPseudo() async => null;

  @override
  Future<String?> getJwtToken() async => null;

  @override
  Future<String?> getLanguage() async => 'fr';

  @override
  Future<void> saveLanguage(String lang) async {}

  @override
  Future<String?> getGuestPseudo() async => null;

  @override
  Future<String> getOrCreateGuestPseudo() async => 'Invité-1234';

  @override
  Future<bool> getGarminWatchPaired() async => true;

  @override
  Future<String?> getGarminWatchDeviceId() async => 'garmin_watch_1';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('matchesCurrentUserForPublicJoin', () {
    test('matches by deviceToken even without userId', () {
      expect(
        matchesCurrentUserForPublicJoin(
          event: {'deviceToken': 'tok_123', 'userId': 'other'},
          storedDeviceToken: 'tok_123',
          storedUserId: 'user_1',
        ),
        isTrue,
      );
    });

    test('matches by userId or login case-insensitively', () {
      expect(
        matchesCurrentUserForPublicJoin(
          event: {'userId': 'USER_42'},
          authUserId: 'user_42',
        ),
        isTrue,
      );
      expect(
        matchesCurrentUserForPublicJoin(
          event: {'userId': 'Alice'},
          authLogin: 'alice',
        ),
        isTrue,
      );
      expect(
        matchesCurrentUserForPublicJoin(
          event: {'userId': 'guest_99'},
          raceMyUserId: 'guest_99',
        ),
        isTrue,
      );
    });

    test('rejects unrelated user and token', () {
      expect(
        matchesCurrentUserForPublicJoin(
          event: {'deviceToken': 'other_tok', 'userId': 'other_user'},
          storedDeviceToken: 'tok_123',
          storedUserId: 'user_42',
          authUserId: 'user_42',
          authLogin: 'emma',
        ),
        isFalse,
      );
    });
  });

  group('shouldBlockPublicAutoJoin', () {
    test('blocks when a race is currently RACING (private or public)', () {
      expect(
        shouldBlockPublicAutoJoin(
          currentState: const RaceSessionState(
            phase: RacePhase.racing,
            raceId: 'priv_1',
            isPrivateSalon: true,
          ),
          incomingRaceId: 'pub_2',
        ),
        isTrue,
      );
      expect(
        shouldBlockPublicAutoJoin(
          currentState: const RaceSessionState(
            phase: RacePhase.racing,
            raceId: 'pub_1',
            isPrivateSalon: false,
          ),
          incomingRaceId: 'pub_2',
        ),
        isTrue,
      );
    });

    test('blocks when countdown15s is active on a different room', () {
      expect(
        shouldBlockPublicAutoJoin(
          currentState: const RaceSessionState(
            phase: RacePhase.countdown15s,
            raceId: 'priv_99',
            isPrivateSalon: true,
          ),
          incomingRaceId: 'pub_2',
        ),
        isTrue,
      );
    });

    test('blocks duplicate join for the same active public race', () {
      expect(
        shouldBlockPublicAutoJoin(
          currentState: const RaceSessionState(
            phase: RacePhase.lobbyWaiting,
            raceId: 'pub_2',
            isPrivateSalon: false,
          ),
          incomingRaceId: 'pub_2',
        ),
        isTrue,
      );
    });

    test('allows auto-join from idle, private lobbyWaiting, finished, abandoned', () {
      for (final st in [
        const RaceSessionState(phase: RacePhase.idle),
        const RaceSessionState(
          phase: RacePhase.lobbyWaiting,
          raceId: 'priv_1',
          isPrivateSalon: true,
        ),
        const RaceSessionState(
          phase: RacePhase.finished,
          raceId: 'pub_1',
          isPrivateSalon: false,
        ),
        const RaceSessionState(
          phase: RacePhase.abandoned,
          raceId: 'pub_1',
          isPrivateSalon: false,
        ),
      ]) {
        expect(
          shouldBlockPublicAutoJoin(
            currentState: st,
            incomingRaceId: 'pub_2',
          ),
          isFalse,
        );
      }
    });
  });

  group('GarminPublicRaceAutoJoinService', () {
    late _FakeApiClient api;
    late _FakeSocketService socket;
    late _FakeBleService ble;
    late _FakeStorage storage;
    late ProviderContainer container;

    setUp(() {
      api = _FakeApiClient();
      socket = _FakeSocketService();
      ble = _FakeBleService();
      storage = _FakeStorage();
      container = ProviderContainer(
        overrides: [
          apiClientProvider.overrideWithValue(api),
          realtimeSocketServiceProvider.overrideWithValue(socket),
          bleFtmsServiceProvider.overrideWithValue(ble),
          secureStorageServiceProvider.overrideWithValue(storage),
        ],
      );
    });

    tearDown(() {
      container.dispose();
      socket.dispose();
      ble.dispose();
    });

    test('auto-engages kayak on matching join event and avoids duplicates', () async {
      final service = container.read(garminPublicRaceAutoJoinProvider);

      final handledFirst = await service.handlePublicParticipantJoined({
        'raceId': 'public_race_101',
        'type': 'public',
        'action': 'join',
        'status': 'LOBBY',
        'userId': 'user_42',
        'deviceToken': 'tok_garmin_abc',
      });
      final handledDuplicate = await service.handlePublicParticipantJoined({
        'raceId': 'public_race_101',
        'type': 'public',
        'action': 'join',
        'status': 'LOBBY',
        'userId': 'user_42',
        'deviceToken': 'tok_garmin_abc',
      });

      expect(handledFirst, isTrue);
      expect(handledDuplicate, isFalse);
      expect(api.joinPublicCalls, 1);

      final raceState = container.read(raceControllerProvider);
      expect(raceState.raceId, 'public_race_101');
      expect(raceState.isPrivateSalon, isFalse);
      expect(raceState.myAssignedLane, 3);
      expect(raceState.phase, RacePhase.lobbyWaiting);
      expect(socket.joinedRaces, contains('public_race_101'));
    });

    test('ignores wait_next event and does not auto-switch as spectator', () async {
      api.returnWaitNext = true;
      final service = container.read(garminPublicRaceAutoJoinProvider);

      final handled = await service.handlePublicParticipantJoined({
        'raceId': 'public_race_101',
        'type': 'public',
        'action': 'wait_next',
        'status': 'RUNNING',
        'userId': 'user_42',
        'deviceToken': 'tok_garmin_abc',
      });

      expect(handled, isFalse);
      expect(api.joinPublicCalls, 0);
      expect(api.getNextPublicCalls, 0);

      final raceState = container.read(raceControllerProvider);
      expect(raceState.phase, RacePhase.idle);
      expect(raceState.raceId, isEmpty);
    });

    test('ignores fromPendingQueue event and missing deviceToken', () async {
      final service = container.read(garminPublicRaceAutoJoinProvider);

      final pendingHandled = await service.handlePublicParticipantJoined({
        'raceId': 'public_race_101',
        'type': 'public',
        'action': 'join',
        'fromPendingQueue': true,
        'userId': 'user_42',
        'deviceToken': 'tok_garmin_abc',
      });
      final noTokenHandled = await service.handlePublicParticipantJoined({
        'raceId': 'public_race_101',
        'type': 'public',
        'action': 'join',
        'userId': 'user_42',
      });

      expect(pendingHandled, isFalse);
      expect(noTokenHandled, isFalse);
      expect(api.joinPublicCalls, 0);
    });

    test('ignores event belonging to another user/device', () async {
      final service = container.read(garminPublicRaceAutoJoinProvider);

      final handled = await service.handlePublicParticipantJoined({
        'raceId': 'public_race_101',
        'userId': 'someone_else',
        'deviceToken': 'other_token',
      });

      expect(handled, isFalse);
      expect(api.joinPublicCalls, 0);
    });

    test('does not interrupt an ongoing private race in RACING phase', () async {
      final raceCtrl = container.read(raceControllerProvider.notifier);
      raceCtrl.setupFromPrivateRoom({
        'raceId': 'priv_active_1',
        'userId': 'user_42',
        'lane': 1,
        'isRaceInProgress': true,
        'targetDistance': 2000,
      });

      final service = container.read(garminPublicRaceAutoJoinProvider);
      final handled = await service.handlePublicParticipantJoined({
        'raceId': 'public_race_101',
        'userId': 'user_42',
        'deviceToken': 'tok_garmin_abc',
      });

      expect(handled, isFalse);
      expect(api.joinPublicCalls, 0);
      expect(container.read(raceControllerProvider).raceId, 'priv_active_1');
      expect(container.read(raceControllerProvider).isPrivateSalon, isTrue);
    });

    test('allows re-entering public race after reset()', () async {
      final service = container.read(garminPublicRaceAutoJoinProvider);
      final raceCtrl = container.read(raceControllerProvider.notifier);

      final first = await service.handlePublicParticipantJoined({
        'raceId': 'public_race_101',
        'action': 'join',
        'userId': 'user_42',
        'deviceToken': 'tok_garmin_abc',
      });
      expect(first, isTrue);
      expect(api.joinPublicCalls, 1);

      raceCtrl.reset();
      expect(container.read(raceControllerProvider).phase, RacePhase.idle);

      api.nextRaceId = 'public_race_102';
      final second = await service.handlePublicParticipantJoined({
        'raceId': 'public_race_102',
        'action': 'join',
        'userId': 'user_42',
        'deviceToken': 'tok_garmin_abc',
      });
      expect(second, isTrue);
      expect(api.joinPublicCalls, 2);
      expect(container.read(raceControllerProvider).raceId, 'public_race_102');
    });

    test('blocks auto re-join on same race after manual leave but allows next race and manual clear', () async {
      final service = container.read(garminPublicRaceAutoJoinProvider);
      final raceCtrl = container.read(raceControllerProvider.notifier);

      final first = await service.handlePublicParticipantJoined({
        'raceId': 'public_race_101',
        'action': 'join',
        'userId': 'user_42',
        'deviceToken': 'tok_garmin_abc',
      });
      expect(first, isTrue);
      expect(api.joinPublicCalls, 1);

      // L'utilisateur quitte volontairement la course publique en attente
      service.markPublicRaceManuallyLeft('public_race_101');
      raceCtrl.reset();
      expect(service.isRaceManuallyLeft('public_race_101'), isTrue);

      // Un nouvel événement Garmin pour la MÊME course ne doit pas le ré-engager
      final blocked = await service.handlePublicParticipantJoined({
        'raceId': 'public_race_101',
        'action': 'join',
        'userId': 'user_42',
        'deviceToken': 'tok_garmin_abc',
      });
      expect(blocked, isFalse);
      expect(api.joinPublicCalls, 1);

      // Une nouvelle course publique (raceId différent) reste accessible automatiquement
      api.nextRaceId = 'public_race_102';
      final nextRace = await service.handlePublicParticipantJoined({
        'raceId': 'public_race_102',
        'action': 'join',
        'userId': 'user_42',
        'deviceToken': 'tok_garmin_abc',
      });
      expect(nextRace, isTrue);
      expect(api.joinPublicCalls, 2);

      // Après ré-engagement manuel (clearManuallyLeftPublicRace), la course 101 est de nouveau autorisée
      raceCtrl.reset();
      service.clearManuallyLeftPublicRace('public_race_101');
      api.nextRaceId = 'public_race_101';
      final afterClear = await service.handlePublicParticipantJoined({
        'raceId': 'public_race_101',
        'action': 'join',
        'userId': 'user_42',
        'deviceToken': 'tok_garmin_abc',
      });
      expect(afterClear, isTrue);
      expect(api.joinPublicCalls, 3);
    });
  });
}
