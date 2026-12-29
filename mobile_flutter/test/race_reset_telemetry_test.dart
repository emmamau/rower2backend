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
  String? get deviceName => null;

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
  });
}
