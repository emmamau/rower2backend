import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/network/network_quality_status.dart';
import 'package:rower_race_mobile/core/network/realtime_socket_service.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/ble/services/ble_ftms_service.dart';
import 'package:rower_race_mobile/features/race/controllers/race_controller.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';

class _FakeApiClient implements ApiClient {
  Response<dynamic>? nextBoostResponse;
  final List<Map<String, dynamic>> sentBoostPayloads = [];

  @override
  Future<Response> sendBoostTelemetry(Map<String, dynamic> payload) async {
    sentBoostPayloads.add(Map<String, dynamic>.from(payload));
    if (nextBoostResponse != null) {
      return nextBoostResponse!;
    }
    return Response(
      requestOptions: RequestOptions(path: '/api/garmin/boost'),
      statusCode: 200,
      data: {
        'accepted': true,
        'normDistM': payload['currentDistance'] ?? 0,
        'exactDistM': (payload['currentDistance'] as num?)?.toDouble() ?? 0.0,
        'isFinished': false,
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
      data: {'race': {'id': raceId}},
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
  Stream<Map<String, dynamic>> get publicParticipantJoinedStream => publicJoinedController.stream;

  @override
  Stream<Map<String, dynamic>> get publicParticipantLeftStream => const Stream.empty();

  @override
  Stream<Map<String, dynamic>> get playerFinishedStream => playerFinishedController.stream;

  @override
  Stream<Map<String, dynamic>> get falseStartStream => falseStartController.stream;

  @override
  Stream<Map<String, dynamic>> get platformSettingsUpdatedStream => const Stream.empty();

  @override
  String? get socketId => 'sock_test_1';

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
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeBleService implements BleFtmsService {
  final _metricsController = StreamController<RowingMetrics>.broadcast();
  int reTareCount = 0;
  BleConnectionStatus fakeStatus = BleConnectionStatus.disconnected;
  bool fakeVirtual = false;
  bool fakePhysical = false;

  @override
  Stream<RowingMetrics> get metricsStream => _metricsController.stream;

  @override
  RowingMetrics get currentMetrics => const RowingMetrics();

  @override
  BleConnectionStatus get currentStatus => fakeStatus;

  @override
  bool get isVirtualRower => fakeVirtual;

  @override
  bool get isPhysicalRowerConnected => fakePhysical;

  @override
  String? get deviceName => null;

  @override
  void alignDistance(int authoritativeDistance) {}

  @override
  void reTareToZero() {
    reTareCount++;
  }

  @override
  void pauseVirtualRowerSimulation() {}

  @override
  void resumeVirtualRowerSimulation({bool resetEngine = false}) {}

  @override
  void dispose() {
    _metricsController.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStorage implements SecureStorageService {
  @override
  Future<String?> getUserId() async => 'usr_garmin_1';

  @override
  Future<String?> getDeviceToken() async => 'dev_tok_1';

  @override
  Future<String> getOrCreateDeviceId() async => 'device_12345678';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _roomPayload(String raceId, String pin) {
  return {
    'raceId': raceId,
    'userId': 'usr_garmin_1',
    'lane': 1,
    'targetDistance': 500,
    'gameMode': 'bot_duel',
    'botStartMode': 'first_stroke',
    'pinCode': pin,
    'code': pin,
    'isOrganizer': true,
    'participants': const [],
  };
}

LeaderboardPayload _garminLeaderboard({
  required String raceId,
  required int seq,
  required int watts,
  required double spm,
  required int split,
  required int dist,
  String status = 'in_progress',
  int elapsedTime = 10,
}) {
  return LeaderboardPayload(
    raceId: raceId,
    seq: seq,
    timestamp: DateTime.now().millisecondsSinceEpoch,
    leaderboard: [
      LiveRacerMetric(
        lane: 1,
        userId: 'usr_garmin_1',
        name: 'Emma',
        dist: dist,
        exactDist: dist.toDouble(),
        split: split,
        watts: watts,
        spm: spm,
        status: status,
        elapsedTime: elapsedTime,
        telemetrySource: 'garmin',
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RaceController consecutive Garmin races reset', () {
    late _FakeApiClient apiClient;
    late _FakeSocketService socketService;
    late _FakeBleService bleService;
    late _FakeStorage storage;
    late RaceController controller;

    setUp(() {
      apiClient = _FakeApiClient();
      socketService = _FakeSocketService();
      bleService = _FakeBleService();
      storage = _FakeStorage();
      controller = RaceController(
        apiClient,
        socketService,
        bleService,
        storage,
        'Emma',
        isGarminPaired: () => true,
      );
    });

    tearDown(() {
      controller.dispose();
      socketService.dispose();
      bleService.dispose();
    });

    test('accepts seq=1 Garmin telemetry in race 2 after reset()', () async {
      // Course 1
      controller.setupFromPrivateRoom(_roomPayload('race_1', 'AAAAA'));
      expect(controller.state.raceId, 'race_1');

      socketService.leaderboardController.add(
        _garminLeaderboard(
          raceId: 'race_1',
          seq: 10,
          watts: 185,
          spm: 26,
          split: 122,
          dist: 120,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.myMetrics.instantPower, 185);
      expect(controller.state.myMetrics.strokeRate, 26);
      expect(controller.state.myMetrics.instantPace, 124);
      expect(controller.state.isReadOnlyViewer, isTrue);
      expect(controller.state.activeTelemetrySource, 'garmin');

      // Fin Course 1 + sortie
      socketService.leaderboardController.add(
        _garminLeaderboard(
          raceId: 'race_1',
          seq: 25,
          watts: 190,
          spm: 27,
          split: 120,
          dist: 500,
          status: 'finished',
          elapsedTime: 120,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      controller.reset();
      expect(socketService.leftRaces, contains('race_1'));
      expect(controller.state.raceId, isEmpty);
      expect(controller.state.isReadOnlyViewer, isFalse);
      expect(controller.state.activeTelemetrySource, isNull);

      // Course 2 (backend repart à seq = 1)
      controller.setupFromPrivateRoom(_roomPayload('race_2', 'V55PC'));
      expect(controller.state.raceId, 'race_2');
      expect(controller.state.myMetrics.instantPower, 0);
      expect(controller.state.myMetrics.strokeRate, 0.0);

      socketService.leaderboardController.add(
        _garminLeaderboard(
          raceId: 'race_2',
          seq: 1,
          watts: 210,
          spm: 28,
          split: 118,
          dist: 25,
          elapsedTime: 6,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.myMetrics.instantPower, 210);
      expect(controller.state.myMetrics.strokeRate, 28);
      expect(controller.state.myMetrics.instantPace, 119);
      expect(controller.state.myMetrics.totalDistance, 25);
    });

    test('accepts seq=1 Garmin telemetry in race 2 when switching directly without reset()', () async {
      // Course 1 avec seq élevé
      controller.setupFromPrivateRoom(_roomPayload('race_1', 'AAAAA'));
      socketService.leaderboardController.add(
        _garminLeaderboard(
          raceId: 'race_1',
          seq: 42,
          watts: 175,
          spm: 25,
          split: 125,
          dist: 300,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.myMetrics.instantPower, 175);

      // Passage direct à Course 2 sans appeler reset()
      controller.setupFromPrivateRoom(_roomPayload('race_2', 'V55PC'));
      expect(socketService.leftRaces, contains('race_1'));
      expect(controller.state.raceId, 'race_2');
      expect(controller.state.isReadOnlyViewer, isFalse);
      expect(controller.state.activeTelemetrySource, isNull);
      expect(controller.state.myMetrics.instantPower, 0);
      expect(controller.state.isAbandoned, isFalse);

      // Un événement private_update tardif de race_1 doit être ignoré
      socketService.privateUpdateController.add({
        'raceId': 'race_1',
        'waitingStatusMessage': 'STALE_RACE_1_MSG',
      });
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.waitingStatusMessage, isNot('STALE_RACE_1_MSG'));

      // Réception télémétrie Garmin Course 2 avec seq=1 (< 42)
      socketService.leaderboardController.add(
        _garminLeaderboard(
          raceId: 'race_2',
          seq: 1,
          watts: 220,
          spm: 29,
          split: 115,
          dist: 30,
          elapsedTime: 7,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.myMetrics.instantPower, 220);
      expect(controller.state.myMetrics.strokeRate, 29);
      expect(controller.state.myMetrics.instantPace, 117);
      expect(controller.state.myMetrics.totalDistance, 30);
    });

    test('second 500m multiplayer race starts strictly at 0m without inheriting finished 500m distance from race 1', () async {
      // Course 1 (500 m) terminée à 500 m
      controller.setupFromPrivateRoom({
        'raceId': 'multi_500_1',
        'userId': 'usr_garmin_1',
        'lane': 1,
        'targetDistance': 500,
        'gameMode': 'multi',
        'pinCode': 'M1111',
        'code': 'M1111',
        'isOrganizer': true,
        'participants': const [],
      });
      socketService.statusChangeController.add({
        'raceId': 'multi_500_1',
        'status': 'RUNNING',
      });
      await Future<void>.delayed(Duration.zero);

      socketService.leaderboardController.add(
        _garminLeaderboard(
          raceId: 'multi_500_1',
          seq: 15,
          watts: 210,
          spm: 28,
          split: 118,
          dist: 500,
          status: 'finished',
          elapsedTime: 118,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.phase, RacePhase.finished);
      expect(controller.state.myMetrics.totalDistance, 500);

      // Lancement immédiat d'une 2e course multijoueur de 500 m (même distance, sans reset() intermédiaire)
      controller.setupFromPrivateRoom({
        'raceId': 'multi_500_2',
        'userId': 'usr_garmin_1',
        'lane': 1,
        'targetDistance': 500,
        'gameMode': 'multi',
        'pinCode': 'M2222',
        'code': 'M2222',
        'isOrganizer': true,
        'participants': const [],
      });

      expect(controller.state.raceId, 'multi_500_2');
      expect(controller.state.phase, RacePhase.lobbyWaiting);
      expect(controller.state.myMetrics.totalDistance, 0);
      expect(controller.state.myMetrics.instantPower, 0);
      expect(controller.state.racers.length, 1);
      expect(controller.state.racers.first.dist, 0);
      expect(controller.state.racers.first.exactDist, 0.0);
      expect(controller.state.racers.first.isFinished, isFalse);

      // Démarrage de la course 2 : ne doit PAS se clôturer immédiatement
      socketService.statusChangeController.add({
        'raceId': 'multi_500_2',
        'status': 'RUNNING',
      });
      await Future<void>.delayed(Duration.zero);
      expect(controller.state.phase, RacePhase.racing);
      expect(controller.state.myMetrics.totalDistance, 0);
    });

    test('local BLE/virtual boat stays aligned with server distance near finish instead of stalling 1m behind line', () async {
      bleService.fakeStatus = BleConnectionStatus.connected;
      bleService.fakePhysical = true;

      controller.setupFromPrivateRoom({
        'raceId': 'multi_finish_sync',
        'userId': 'usr_garmin_1',
        'lane': 1,
        'targetDistance': 500,
        'gameMode': 'multi',
        'pinCode': 'F5001',
        'code': 'F5001',
        'isOrganizer': true,
        'participants': const [],
      });
      socketService.statusChangeController.add({
        'raceId': 'multi_finish_sync',
        'status': 'RUNNING',
      });
      await Future<void>.delayed(Duration.zero);

      // Le serveur rapporte 485 m (ex. intégration Concept2 légèrement en retrait d'un odomètre BLE)
      apiClient.nextBoostResponse = Response(
        requestOptions: RequestOptions(path: '/api/garmin/boost'),
        statusCode: 200,
        data: {
          'accepted': true,
          'normDistM': 485,
          'exactDistM': 485.0,
          'isFinished': false,
        },
      );
      bleService._metricsController.add(
        const RowingMetrics(
          totalDistance: 492,
          instantPower: 220,
          instantPace: 117,
          strokeRate: 28.0,
          strokeCount: 45,
          isMoving: true,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Même si le rameur local atteint déjà 500 m, le kayak ne doit PAS foncer à 499.95 m
      // pour y rester figé plusieurs secondes : il reste aligné à <= 1.5 m devant le serveur (<= 486.5 m).
      bleService._metricsController.add(
        const RowingMetrics(
          totalDistance: 500,
          instantPower: 220,
          instantPace: 117,
          strokeRate: 28.0,
          strokeCount: 46,
          isMoving: true,
        ),
      );
      await Future<void>.delayed(Duration.zero);

      final myRacerBeforeFinish = controller.state.racers
          .firstWhere((r) => r.userId == 'usr_garmin_1');
      expect(myRacerBeforeFinish.exactDist, lessThanOrEqualTo(486.5));
      expect(myRacerBeforeFinish.exactDist, greaterThanOrEqualTo(485.0));

      // Dès que le serveur confirme isFinished: true, franchissement immédiat à 500 m
      apiClient.nextBoostResponse = Response(
        requestOptions: RequestOptions(path: '/api/garmin/boost'),
        statusCode: 200,
        data: {
          'accepted': true,
          'normDistM': 500,
          'exactDistM': 500.0,
          'isFinished': true,
          'elapsedTime': 118,
          'finalRank': 1,
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 350));

      expect(controller.state.phase, RacePhase.finished);
      final myRacerAfterFinish = controller.state.racers
          .firstWhere((r) => r.userId == 'usr_garmin_1');
      expect(myRacerAfterFinish.exactDist, 500.0);
      expect(myRacerAfterFinish.isFinished, isTrue);
    });

    test('finishes immediately on server alias userId without waiting for last kayak COMPLETED event', () async {
      controller.setupFromPrivateRoom({
        'raceId': 'multi_alias_finish',
        'userId': 'usr_local_alias_99',
        'lane': 1,
        'targetDistance': 500,
        'gameMode': 'multi',
        'pinCode': 'A5002',
        'code': 'A5002',
        'isOrganizer': true,
        'participants': const [],
      });
      socketService.statusChangeController.add({
        'raceId': 'multi_alias_finish',
        'status': 'RUNNING',
      });
      await Future<void>.delayed(Duration.zero);

      // Le serveur diffuse le joueur local sous un alias canonique ("EmmaCanonical") avec un autre joueur encore en course
      socketService.leaderboardController.add(
        LeaderboardPayload(
          raceId: 'multi_alias_finish',
          seq: 10,
          timestamp: DateTime.now().millisecondsSinceEpoch,
          leaderboard: [
            const LiveRacerMetric(
              lane: 1,
              userId: 'EmmaCanonical',
              name: 'Emma',
              dist: 499,
              exactDist: 499.0,
              split: 120,
              watts: 210,
              spm: 28,
              status: 'in_progress',
              elapsedTime: 118,
              telemetrySource: 'garmin',
            ),
            const LiveRacerMetric(
              lane: 2,
              userId: 'guest_slow_1',
              name: 'SlowGuest',
              dist: 320,
              exactDist: 320.0,
              split: 145,
              watts: 130,
              spm: 22,
              status: 'in_progress',
              elapsedTime: 118,
            ),
          ],
        ),
      );
      await Future<void>.delayed(Duration.zero);

      // Le contrôleur doit adopter l'ID canonique serveur dès réception du leaderboard
      expect(controller.state.myUserId, 'EmmaCanonical');
      expect(controller.state.phase, RacePhase.racing);

      // Le joueur local franchit la ligne alors que SlowGuest est encore à 320 m (pas de COMPLETED global)
      socketService.playerFinishedController.add({
        'raceId': 'multi_alias_finish',
        'userId': 'EmmaCanonical',
        'userName': 'Emma',
        'rank': 1,
        'elapsedTime': 119,
        'distance': 500,
      });
      await Future<void>.delayed(Duration.zero);

      expect(controller.state.phase, RacePhase.finished);
      expect(controller.state.myRank, 1);
      final localAfter = controller.state.racers
          .firstWhere((r) => r.userId == 'EmmaCanonical');
      expect(localAfter.isFinished, isTrue);
      expect(localAfter.exactDist, 500.0);
    });
  });
}
