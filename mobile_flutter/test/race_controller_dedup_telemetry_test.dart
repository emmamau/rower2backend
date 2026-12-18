import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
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

  @override
  Stream<LeaderboardPayload> get leaderboardStream => leaderboardController.stream;

  @override
  Stream<Map<String, dynamic>> get statusChangeStream => statusChangeController.stream;

  @override
  Stream<Map<String, dynamic>> get privateUpdateStream => privateUpdateController.stream;

  @override
  Stream<Map<String, dynamic>> get publicParticipantJoinedStream => publicJoinedController.stream;

  @override
  Stream<Map<String, dynamic>> get playerFinishedStream => playerFinishedController.stream;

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
}
