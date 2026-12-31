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
  List<Map<String, dynamic>> leaderboardResponse = const [];

  @override
  Future<Response> getRaceLeaderboard(String raceId) async {
    return Response(
      requestOptions: RequestOptions(path: '/api/races/$raceId/leaderboard'),
      statusCode: 200,
      data: {'leaderboard': leaderboardResponse},
    );
  }

  @override
  Future<Response> getPrivateRace(String raceId) async {
    return Response(
      requestOptions: RequestOptions(path: '/api/rooms/$raceId'),
      statusCode: 200,
      data: {
        'race': {
          'id': raceId,
          'hostUserId': 'manu67_id',
        },
      },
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
  String? get socketId => 'sock_org_1';

  @override
  int getSyncedServerNowMs() => DateTime.now().millisecondsSinceEpoch;

  @override
  void seedClockOffsetFromServerNow(int? serverNowMs) {}

  @override
  Future<void> connect({String? userId}) async {}

  @override
  void joinRace(String raceId) {}

  @override
  void leaveRace(String raceId) {}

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
  void reTareToZero() {}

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
  Future<String?> getUserId() async => 'manu67_id';

  @override
  Future<String?> getDeviceToken() async => 'dev_tok_org';

  @override
  Future<String> getOrCreateDeviceId() async => 'device_org_12345678';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Organizer sees strictly 2 kayaks before/after early start and guest telemetry only moves guest', () async {
    final api = _FakeApiClient();
    final socket = _FakeSocketService();
    final ble = _FakeBleService();
    final storage = _FakeStorage();

    // Server returns organizer with uppercase casing alias and guest
    api.leaderboardResponse = [
      {
        'lane': 1,
        'userId': 'MANU67_ID',
        'name': 'Manu67',
        'dist': 0,
        'exactDist': 0,
        'watts': 0,
        'spm': 0,
        'split': 120,
        'status': 'waiting',
      },
      {
        'lane': 2,
        'userId': 'manu_guest_id',
        'name': 'Manu',
        'dist': 0,
        'exactDist': 0,
        'watts': 0,
        'spm': 0,
        'split': 120,
        'status': 'waiting',
      },
    ];

    final controller = RaceController(api, socket, ble, storage, 'Manu67');
    addTearDown(() {
      controller.dispose();
      socket.dispose();
      ble.dispose();
    });

    // 1. Setup private room with duplicate casing for organizer
    controller.setupFromPrivateRoom({
      'raceId': 'race_duel_1',
      'userId': 'manu67_id',
      'hostUserId': 'manu67_id',
      'lane': 1,
      'targetDistance': 2000,
      'gameMode': 'multi',
      'pinCode': '1234',
      'code': 'DUEL1',
      'participants': [
        {
          'lane': 1,
          'userId': 'manu67_id',
          'name': 'Manu67',
          'dist': 0,
          'watts': 0,
          'spm': 0,
          'status': 'waiting',
        },
        {
          'lane': 1,
          'userId': 'MANU67_ID',
          'name': 'Manu67',
          'dist': 0,
          'watts': 0,
          'spm': 0,
          'status': 'waiting',
        },
        {
          'lane': 2,
          'userId': 'manu_guest_id',
          'name': 'Manu',
          'dist': 0,
          'watts': 0,
          'spm': 0,
          'status': 'waiting',
        },
      ],
    });

    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(controller.state.racers.length, 2, reason: 'Strictly 2 kayaks before early start');

    // 2. Early start status change -> racing
    socket.statusChangeController.add({
      'raceId': 'race_duel_1',
      'status': 'in_progress',
      'startAtServerMs': DateTime.now().millisecondsSinceEpoch,
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(controller.state.phase, RacePhase.racing);
    expect(controller.state.racers.length, 2, reason: 'Strictly 2 kayaks right after early start');

    // 3. Guest rows while organizer does NOT row
    socket.leaderboardController.add(
      LeaderboardPayload(
        raceId: 'race_duel_1',
        seq: 2,
        timestamp: DateTime.now().millisecondsSinceEpoch,
        leaderboard: [
          LiveRacerMetric(
            lane: 1,
            userId: 'manu67_id',
            name: 'Manu67',
            dist: 0,
            exactDist: 0,
            split: 120,
            watts: 0,
            spm: 0,
            status: 'in_progress',
          ),
          LiveRacerMetric(
            lane: 2,
            userId: 'manu_guest_id',
            name: 'Manu',
            dist: 145,
            exactDist: 145,
            split: 118,
            watts: 210,
            spm: 27,
            status: 'in_progress',
          ),
        ],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(controller.state.racers.length, 2, reason: 'Strictly 2 kayaks during race');
    final org = controller.state.racers.firstWhere((r) => r.userId.toLowerCase() == 'manu67_id');
    final guest = controller.state.racers.firstWhere((r) => r.userId.toLowerCase() == 'manu_guest_id');

    expect(org.exactDist, 0.0, reason: 'Organizer kayak must stay at 0m when not rowing');
    expect(org.watts, 0);
    expect(org.spm, 0.0);
    expect(guest.exactDist, 145.0, reason: 'Guest telemetry must update only guest kayak');
    expect(guest.watts, 210);
  });

  test('Hydration does not inject synthetic local organizer kayak when server omits matching ID', () async {
    final api = _FakeApiClient();
    final socket = _FakeSocketService();
    final ble = _FakeBleService();
    final storage = _FakeStorage();

    // Server returns 2 participants under different IDs than state.myUserId
    api.leaderboardResponse = [
      {
        'lane': 1,
        'userId': 'server_org_alias',
        'name': 'Manu67',
        'dist': 0,
        'exactDist': 0,
        'watts': 0,
        'spm': 0,
        'split': 120,
        'status': 'waiting',
      },
      {
        'lane': 2,
        'userId': 'manu_guest_id',
        'name': 'Manu',
        'dist': 0,
        'exactDist': 0,
        'watts': 0,
        'spm': 0,
        'split': 120,
        'status': 'waiting',
      },
    ];

    final controller = RaceController(api, socket, ble, storage, 'Manu67');
    addTearDown(() {
      controller.dispose();
      socket.dispose();
      ble.dispose();
    });

    controller.setupFromPrivateRoom({
      'raceId': 'race_duel_2',
      'userId': 'manu67_id',
      'hostUserId': 'manu67_id',
      'lane': 1,
      'targetDistance': 2000,
      'gameMode': 'multi',
      'participants': const [],
    });

    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      controller.state.racers.length,
      2,
      reason: 'Must never inject a 3rd synthetic local kayak alongside server participants',
    );
  });

  test('3-player multiplayer private room assigns unique lanes and advances all 3 kayaks', () async {
    final api = _FakeApiClient();
    final socket = _FakeSocketService();
    final ble = _FakeBleService();
    final storage = _FakeStorage();

    api.leaderboardResponse = [
      {
        'lane': 1,
        'userId': 'org_id',
        'name': 'Org',
        'dist': 0,
        'exactDist': 0,
        'watts': 0,
        'spm': 0,
        'split': 120,
        'status': 'waiting',
      },
      {
        'lane': 2,
        'userId': 'player2_id',
        'name': 'Player2',
        'dist': 0,
        'exactDist': 0,
        'watts': 0,
        'spm': 0,
        'split': 120,
        'status': 'waiting',
      },
      {
        'lane': 0,
        'userId': 'player3_id',
        'name': 'Player3',
        'dist': 0,
        'exactDist': 0,
        'watts': 0,
        'spm': 0,
        'split': 120,
        'status': 'waiting',
      },
    ];

    final controller = RaceController(api, socket, ble, storage, 'Org');
    addTearDown(() {
      controller.dispose();
      socket.dispose();
      ble.dispose();
    });

    controller.setupFromPrivateRoom({
      'raceId': 'race_multi_3',
      'userId': 'org_id',
      'hostUserId': 'org_id',
      'lane': 1,
      'targetDistance': 2000,
      'gameMode': 'multi',
      'participants': const [],
    });

    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(controller.state.racers.length, 3);
    final initialLanes = controller.state.racers.map((r) => r.lane).toSet();
    expect(initialLanes.length, 3, reason: 'All 3 participants must have distinct lanes');
    expect(initialLanes.every((l) => l > 0), isTrue);

    socket.statusChangeController.add({
      'raceId': 'race_multi_3',
      'status': 'RUNNING',
      'startAtServerMs': DateTime.now().millisecondsSinceEpoch,
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));

    socket.leaderboardController.add(
      LeaderboardPayload(
        raceId: 'race_multi_3',
        seq: 1,
        timestamp: DateTime.now().millisecondsSinceEpoch,
        leaderboard: [
          LiveRacerMetric(
            lane: 1,
            userId: 'org_id',
            name: 'Org',
            dist: 120,
            exactDist: 120.4,
            split: 118,
            watts: 215,
            spm: 26,
            status: 'in_progress',
            isSimulated: true,
          ),
          LiveRacerMetric(
            lane: 2,
            userId: 'player2_id',
            name: 'Player2',
            dist: 112,
            exactDist: 112.1,
            split: 121,
            watts: 200,
            spm: 25,
            status: 'in_progress',
            isSimulated: true,
          ),
          LiveRacerMetric(
            lane: 3,
            userId: 'PLAYER3_ID',
            name: 'Player3',
            dist: 105,
            exactDist: 105.7,
            split: 123,
            watts: 190,
            spm: 24,
            status: 'in_progress',
            isSimulated: true,
          ),
        ],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(controller.state.phase, RacePhase.racing);
    expect(controller.state.racers.length, 3);
    final updatedLanes = controller.state.racers.map((r) => r.lane).toSet();
    expect(updatedLanes.length, 3, reason: 'All 3 boats must keep unique lanes after telemetry updates');

    final org = controller.state.racers.firstWhere((r) => r.userId.toLowerCase() == 'org_id');
    final p2 = controller.state.racers.firstWhere((r) => r.userId.toLowerCase() == 'player2_id');
    final p3 = controller.state.racers.firstWhere((r) => r.userId.toLowerCase() == 'player3_id');

    expect(org.exactDist, greaterThan(0));
    expect(p2.exactDist, greaterThan(0));
    expect(p3.exactDist, greaterThan(0), reason: '3rd player must advance and not stay frozen at 0m');
    expect(p3.exactDist, closeTo(105.7, 0.01));
    expect(p3.watts, 190);
    expect(p3.lane, 3);
  });

  test('Rejects out-of-order leaderboard seq and locks remote/local players on player_finished', () async {
    final api = _FakeApiClient();
    final socket = _FakeSocketService();
    final ble = _FakeBleService();
    final storage = _FakeStorage();

    api.leaderboardResponse = [
      {
        'lane': 1,
        'userId': 'org_id',
        'name': 'Org',
        'dist': 0,
        'exactDist': 0,
        'watts': 0,
        'spm': 0,
        'split': 120,
        'status': 'in_progress',
      },
      {
        'lane': 2,
        'userId': 'player2_id',
        'name': 'Player2',
        'dist': 0,
        'exactDist': 0,
        'watts': 0,
        'spm': 0,
        'split': 120,
        'status': 'in_progress',
      },
    ];

    final controller = RaceController(api, socket, ble, storage, 'Org');
    addTearDown(() {
      controller.dispose();
      socket.dispose();
      ble.dispose();
    });

    controller.setupFromPrivateRoom({
      'raceId': 'race_sync_fin',
      'userId': 'org_id',
      'hostUserId': 'org_id',
      'lane': 1,
      'targetDistance': 1000,
      'gameMode': 'multi',
      'participants': const [],
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));

    socket.statusChangeController.add({
      'raceId': 'race_sync_fin',
      'status': 'RUNNING',
      'startAtServerMs': DateTime.now().millisecondsSinceEpoch,
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // seq 5 advances both players
    socket.leaderboardController.add(
      LeaderboardPayload(
        raceId: 'race_sync_fin',
        seq: 5,
        timestamp: DateTime.now().millisecondsSinceEpoch,
        leaderboard: [
          LiveRacerMetric(
            lane: 1,
            userId: 'org_id',
            name: 'Org',
            dist: 900,
            exactDist: 900.5,
            split: 118,
            watts: 215,
            spm: 27,
            status: 'in_progress',
          ),
          LiveRacerMetric(
            lane: 2,
            userId: 'player2_id',
            name: 'Player2',
            dist: 992,
            exactDist: 992.2,
            split: 115,
            watts: 235,
            spm: 29,
            status: 'in_progress',
          ),
        ],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // Stale seq 4 must be ignored (no rollback)
    socket.leaderboardController.add(
      LeaderboardPayload(
        raceId: 'race_sync_fin',
        seq: 4,
        timestamp: DateTime.now().millisecondsSinceEpoch,
        leaderboard: [
          LiveRacerMetric(
            lane: 1,
            userId: 'org_id',
            name: 'Org',
            dist: 820,
            exactDist: 820.0,
            split: 120,
            watts: 200,
            spm: 25,
            status: 'in_progress',
          ),
          LiveRacerMetric(
            lane: 2,
            userId: 'player2_id',
            name: 'Player2',
            dist: 880,
            exactDist: 880.0,
            split: 120,
            watts: 200,
            spm: 25,
            status: 'in_progress',
          ),
        ],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(
      controller.state.racers.firstWhere((r) => r.userId == 'org_id').exactDist,
      closeTo(900.5, 0.01),
    );

    // Remote player finishes: must lock Player2 at 1000m with speedMs=0 without ending local race
    socket.playerFinishedController.add({
      'raceId': 'RACE_SYNC_FIN',
      'userId': 'PLAYER2_ID',
      'rank': 1,
      'elapsedTime': 210,
      'finishedAtMs': 1765024200150,
      'distance': 1000,
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final p2AfterFinish =
        controller.state.racers.firstWhere((r) => r.userId.toLowerCase() == 'player2_id');
    expect(controller.state.phase, RacePhase.racing);
    expect(p2AfterFinish.status, 'finished');
    expect(p2AfterFinish.exactDist, 1000.0);
    expect(p2AfterFinish.speedMs, 0.0);
    expect(p2AfterFinish.elapsedTime, 210);
    expect(p2AfterFinish.finishedAtMs, 1765024200150);
    expect(controller.state.myRank, 2);

    // Local player finishes: locks local race phase and distance
    api.leaderboardResponse = [
      {
        'lane': 2,
        'position': 1,
        'userId': 'player2_id',
        'name': 'Player2',
        'dist': 1000,
        'netDistance': 1000,
        'elapsedTime': 210,
        'status': 'finished',
      },
      {
        'lane': 1,
        'position': 2,
        'userId': 'org_id',
        'name': 'Org',
        'dist': 1000,
        'netDistance': 1000,
        'elapsedTime': 220,
        'status': 'finished',
      },
    ];
    socket.playerFinishedController.add({
      'raceId': 'race_sync_fin',
      'userId': 'org_id',
      'rank': 2,
      'elapsedTime': 220,
      'finishedAtMs': 1765024210200,
      'distance': 1000,
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(controller.state.phase, RacePhase.finished);
    expect(controller.state.myMetrics.totalDistance, 1000);
    expect(controller.state.myRank, 2);
  });
}
