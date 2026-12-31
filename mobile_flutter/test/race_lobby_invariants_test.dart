import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/network/clock_sync_utils.dart';
import 'package:rower_race_mobile/core/network/network_quality_status.dart';
import 'package:rower_race_mobile/core/network/realtime_socket_service.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/ble/services/ble_ftms_service.dart';
import 'package:rower_race_mobile/features/race/controllers/race_controller.dart';
import 'package:rower_race_mobile/features/race/models/live_racer_metric.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_hud_overlay.dart';

class _FakeApiClient implements ApiClient {
  List<Map<String, dynamic>> leaderboardResponse = const [];
  Map<String, dynamic> privateRaceResponse = const {};
  Map<String, dynamic> nextPublicRaceResponse = const {};
  int startPrivateRaceCalls = 0;
  int joinPublicRaceCalls = 0;
  int leaveRoomCalls = 0;

  @override
  Future<Response> getNextPublicRace() async {
    return Response(
      requestOptions: RequestOptions(path: '/api/race/next'),
      statusCode: 200,
      data: nextPublicRaceResponse.isNotEmpty
          ? nextPublicRaceResponse
          : {
              'race': {
                'id': 'RACE_PUB_WATCH_1',
                'status': 'in_progress',
                'targetDistance': 2000,
                'participants': [
                  {'lane': 1, 'userId': 'alice', 'name': 'Alice', 'dist': 250, 'status': 'in_progress'},
                  {'lane': 2, 'userId': 'bob', 'name': 'Bob', 'dist': 210, 'status': 'in_progress'},
                ],
              },
              'isRaceInProgress': true,
              'secondsRemaining': 0,
              'remainingSeconds': 3000,
              'targetDistance': 2000,
            },
    );
  }

  @override
  Future<Response> joinPublicRace({
    required String userId,
    required String userName,
    required String deviceId,
    String? deviceToken,
    String action = 'join',
  }) async {
    joinPublicRaceCalls++;
    return Response(
      requestOptions: RequestOptions(path: '/api/race/join'),
      statusCode: 200,
      data: {'success': true, 'raceId': 'RACE_PUB_WATCH_1', 'userId': userId, 'lane': 3},
    );
  }

  @override
  Future<Response> leaveRoom({
    required String roomId,
    required String userId,
    String? deviceToken,
    String? socketId,
    bool? detachOnly,
    bool? forceAbandon,
  }) async {
    leaveRoomCalls++;
    return Response(
      requestOptions: RequestOptions(path: '/api/rooms/$roomId/leave'),
      statusCode: 200,
      data: {'success': true},
    );
  }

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
      data: privateRaceResponse.isNotEmpty
          ? privateRaceResponse
          : {
              'race': {
                'id': raceId,
                'hostUserId': 'player_1',
                'status': 'waiting',
                'internalStatus': 'LOBBY',
                'autoStart': false,
              },
              'secondsRemaining': 0,
            },
    );
  }

  @override
  Future<Response> startPrivateRace(
    String raceId, {
    String? userId,
    int countdownSeconds = 15,
    String? botStartMode,
  }) async {
    startPrivateRaceCalls++;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return Response(
      requestOptions: RequestOptions(path: '/api/v1/races/private/$raceId/start'),
      statusCode: 200,
      data: {
        'status': 'COUNTDOWN',
        'countdownSeconds': countdownSeconds,
        'secondsRemaining': countdownSeconds,
        'startAtServerMs': nowMs + countdownSeconds * 1000,
        'serverNowMs': nowMs,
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
        latencyMs: 30,
        isConnected: true,
      );

  @override
  int? get lastLatencyMs => 30;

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
  String? get socketId => 'sock_1';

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
  Stream<BleConnectionStatus> get statusStream => const Stream.empty();

  @override
  Stream<RowingMetrics> get metricsStream => _metricsController.stream;

  @override
  RowingMetrics get currentMetrics => const RowingMetrics();

  @override
  BleConnectionStatus get currentStatus => BleConnectionStatus.disconnected;

  @override
  bool get isConnected => false;

  @override
  bool get isVirtualRower => false;

  @override
  bool get isPhysicalRowerConnected => false;

  @override
  bool get hasLostSignal => false;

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
  Future<String?> getUserId() async => 'player_1';

  @override
  Future<String?> getJwtToken() async => null;

  @override
  Future<String?> getLanguage() async => 'fr';

  @override
  Future<String?> readString(String key) async => null;

  @override
  Future<void> writeString(String key, String value) async {}

  @override
  Future<String?> getDeviceToken() async => 'dev_tok_1';

  @override
  Future<String> getOrCreateDeviceId() async => 'device_12345678';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Invariant 1 — Immediate kayak presence at 0m across all modes', () {
    for (final modeCase in [
      (
        label: 'solo',
        gameMode: 'solo',
        extra: {'isSolo': true, 'botStartMode': 'first_stroke'},
        initialParticipants: <Map<String, dynamic>>[],
      ),
      (
        label: 'duel_bot (bot already present)',
        gameMode: 'bot_duel',
        extra: {'isBotDuel': true, 'botStartMode': 'first_stroke'},
        initialParticipants: <Map<String, dynamic>>[
          {'lane': 2, 'userId': 'bot_1', 'name': 'Bot Régulier', 'isBot': true, 'dist': 0},
        ],
      ),
      (
        label: 'duel_player (opponent already present)',
        gameMode: 'duel_1v1',
        extra: {'isDuel1v1': true},
        initialParticipants: <Map<String, dynamic>>[
          {'lane': 2, 'userId': 'opponent_2', 'name': 'Adversaire', 'dist': 0},
        ],
      ),
      (
        label: 'multiplayer (other player already present)',
        gameMode: 'multi',
        extra: <String, dynamic>{},
        initialParticipants: <Map<String, dynamic>>[
          {'lane': 2, 'userId': 'other_player', 'name': 'Rameur 2', 'dist': 0},
        ],
      ),
    ]) {
      test('Kayak appears immediately at 0m on entry in ${modeCase.label} and survives lobby leaderboard hydration', () async {
        final api = _FakeApiClient();
        final socket = _FakeSocketService();
        final ble = _FakeBleService();
        final storage = _FakeStorage();

        // Leaderboard hydration returns only opponent/bot (omits local player)
        api.leaderboardResponse = modeCase.initialParticipants;

        final controller = RaceController(api, socket, ble, storage, 'Emma');
        addTearDown(() {
          controller.dispose();
          socket.dispose();
          ble.dispose();
        });

        controller.setupFromPrivateRoom({
          'raceId': 'race_${modeCase.gameMode}',
          'userId': 'player_1',
          'lane': 1,
          'gameMode': modeCase.gameMode,
          'targetDistance': 2000,
          'race': {
            'id': 'race_${modeCase.gameMode}',
            'status': 'waiting',
            'internalStatus': 'LOBBY',
            'autoStart': false,
            'startTime': DateTime.now().add(const Duration(hours: 24)).toUtc().toIso8601String(),
            'participants': modeCase.initialParticipants,
            ...modeCase.extra,
          },
          ...modeCase.extra,
        });

        // Immediately visible at 0m on entry
        final myBoatImmediate = controller.state.racers.where((r) => r.userId == 'player_1').toList();
        expect(myBoatImmediate, hasLength(1));
        expect(myBoatImmediate.first.dist, 0);
        expect(myBoatImmediate.first.exactDist, 0.0);

        // Still present after async leaderboard hydration & WS packet omitting player
        await Future<void>.delayed(const Duration(milliseconds: 20));
        socket.leaderboardController.add(LeaderboardPayload(
          raceId: 'race_${modeCase.gameMode}',
          timestamp: DateTime.now().millisecondsSinceEpoch,
          leaderboard: modeCase.initialParticipants
              .map((m) => LiveRacerMetric.fromMap(m))
              .toList(),
        ));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final myBoatAfterSync = controller.state.racers.where((r) => r.userId == 'player_1').toList();
        expect(myBoatAfterSync, hasLength(1));
        expect(myBoatAfterSync.first.dist, 0);
      });
    }
  });

  group('Invariant 2 — Start rules & no 24h (1439:52) parasite timer', () {
    test('extractTimingFromPayload ignores 24h lobbyEndsAt / startTime when waiting without countdown', () {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final in24hIso = DateTime.fromMillisecondsSinceEpoch(nowMs + 24 * 3600 * 1000)
          .toUtc()
          .toIso8601String();

      final soloTiming = extractTimingFromPayload(
        {
          'race': {
            'isSolo': true,
            'status': 'waiting',
            'internalStatus': 'LOBBY',
            'autoStart': false,
            'startTime': in24hIso,
          },
          'secondsRemaining': 0,
        },
        syncedServerNowMs: nowMs,
      );
      expect(soloTiming.startAtServerMs, isNull);

      final botTiming = extractTimingFromPayload(
        {
          'race': {
            'isBotDuel': true,
            'status': 'waiting',
            'internalStatus': 'LOBBY',
            'autoStart': false,
            'startTime': in24hIso,
          },
          'secondsRemaining': 0,
        },
        syncedServerNowMs: nowMs,
      );
      expect(botTiming.startAtServerMs, isNull);

      final manualMultiTiming = extractTimingFromPayload(
        {
          'waitingForHost': true,
          'race': {
            'status': 'waiting',
            'internalStatus': 'LOBBY',
            'autoStart': false,
            'startTime': in24hIso,
          },
          'secondsRemaining': 0,
        },
        syncedServerNowMs: nowMs,
      );
      expect(manualMultiTiming.startAtServerMs, isNull);
    });

    test('Solo and duel_bot never enter countdown and never show 24h timer even if server sends 24h startTime or COUNTDOWN', () async {
      final api = _FakeApiClient();
      final socket = _FakeSocketService();
      final ble = _FakeBleService();
      final storage = _FakeStorage();

      final controller = RaceController(api, socket, ble, storage, 'Emma');
      addTearDown(() {
        controller.dispose();
        socket.dispose();
        ble.dispose();
      });

      final in24hIso = DateTime.now().add(const Duration(hours: 24)).toUtc().toIso8601String();
      controller.setupFromPrivateRoom({
        'raceId': 'bot_room_1',
        'userId': 'player_1',
        'lane': 1,
        'gameMode': 'bot_duel',
        'isBotDuel': true,
        'isOrganizer': true,
        'race': {
          'id': 'bot_room_1',
          'isBotDuel': true,
          'status': 'waiting',
          'internalStatus': 'LOBBY',
          'autoStart': false,
          'startTime': in24hIso,
        },
      });

      expect(controller.state.phase, RacePhase.lobbyWaiting);
      expect(controller.state.botStartMode, 'first_stroke');
      expect(controller.state.countdownSeconds, 0);
      expect(controller.state.startAtServerMs, isNull);

      // Organizer calling startPrivateRace on bot_duel is a no-op
      await controller.startPrivateRace();
      expect(api.startPrivateRaceCalls, 0);
      expect(controller.state.phase, RacePhase.lobbyWaiting);
      expect(controller.state.countdownSeconds, 0);

      // Stray COUNTDOWN status from socket is ignored on bot_duel
      socket.statusChangeController.add({
        'raceId': 'bot_room_1',
        'status': 'COUNTDOWN',
        'countdownSeconds': 15,
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.state.phase, RacePhase.lobbyWaiting);
      expect(controller.state.countdownSeconds, 0);
    });

    test('duel_player / multiplayer starts via organizer 15s countdown (15 -> 0)', () async {
      final api = _FakeApiClient();
      final socket = _FakeSocketService();
      final ble = _FakeBleService();
      final storage = _FakeStorage();

      final controller = RaceController(api, socket, ble, storage, 'Emma');
      addTearDown(() {
        controller.dispose();
        socket.dispose();
        ble.dispose();
      });

      controller.setupFromPrivateRoom({
        'raceId': 'multi_room_1',
        'userId': 'player_1',
        'lane': 1,
        'gameMode': 'multi',
        'isOrganizer': true,
        'race': {
          'id': 'multi_room_1',
          'hostUserId': 'player_1',
          'status': 'waiting',
          'internalStatus': 'LOBBY',
          'autoStart': false,
          'startTime': DateTime.now().add(const Duration(hours: 24)).toUtc().toIso8601String(),
        },
      });

      expect(controller.state.phase, RacePhase.lobbyWaiting);
      expect(controller.state.countdownSeconds, 0);

      await controller.startPrivateRace();
      expect(api.startPrivateRaceCalls, 1);
      expect(controller.state.phase, RacePhase.countdown15s);
      expect(controller.state.countdownSeconds, inInclusiveRange(14, 15));
    });

    testWidgets('Regatta3DHudOverlay hides top-left timer in lobbyWaiting (solo, duel_bot, multi) and shows it in countdown15s / racing', (tester) async {
      tester.view.physicalSize = const Size(900, 450);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final storage = _FakeStorage();
      final api = _FakeApiClient();

      Widget buildOverlay(RaceSessionState state) {
        return ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(storage),
            apiClientProvider.overrideWithValue(api),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Regatta3DHudOverlay(
                sessionState: state,
                metrics: const RowingMetrics(),
                prefs: const RegattaPreferences(),
                myUserId: 'player_1',
                isLeaderboardOpen: false,
                onExit3D: () {},
                onToggleCockpit: () {},
                onCycleCamera: () {},
                onToggleLeaderboard: () {},
                onSelectFollow: () {},
                onOpenSettings: () {},
                onLeaveRace: () {},
              ),
            ),
          ),
        );
      }

      // 1. Solo waiting (even if countdownSeconds was accidentally non-zero) -> HIDDEN
      await tester.pumpWidget(buildOverlay(const RaceSessionState(
        phase: RacePhase.lobbyWaiting,
        isPrivateSalon: true,
        gameMode: 'solo',
        botStartMode: 'first_stroke',
        countdownSeconds: 86392,
      )));
      expect(find.byKey(const Key('hud_3d_top_left_timer')), findsNothing);
      expect(find.textContaining('1439:52'), findsNothing);

      // 2. Duel bot waiting -> HIDDEN
      await tester.pumpWidget(buildOverlay(const RaceSessionState(
        phase: RacePhase.lobbyWaiting,
        isPrivateSalon: true,
        gameMode: 'bot_duel',
        botStartMode: 'first_stroke',
        countdownSeconds: 86392,
      )));
      expect(find.byKey(const Key('hud_3d_top_left_timer')), findsNothing);

      // 3. Multiplayer waiting (before 15s countdown) -> HIDDEN
      await tester.pumpWidget(buildOverlay(const RaceSessionState(
        phase: RacePhase.lobbyWaiting,
        isPrivateSalon: true,
        gameMode: 'multi',
        botStartMode: 'countdown',
        countdownSeconds: 86392,
      )));
      expect(find.byKey(const Key('hud_3d_top_left_timer')), findsNothing);

      // 4. Multiplayer active 15s countdown -> VISIBLE (00:15)
      await tester.pumpWidget(buildOverlay(const RaceSessionState(
        phase: RacePhase.countdown15s,
        isPrivateSalon: true,
        gameMode: 'multi',
        botStartMode: 'countdown',
        countdownSeconds: 15,
      )));
      expect(find.byKey(const Key('hud_3d_top_left_timer')), findsOneWidget);
      expect(find.text('⏱ 00:15'), findsOneWidget);

      // 5. Racing -> VISIBLE (elapsed chrono 00:42)
      await tester.pumpWidget(buildOverlay(const RaceSessionState(
        phase: RacePhase.racing,
        isPrivateSalon: true,
        gameMode: 'solo',
        botStartMode: 'first_stroke',
        localElapsedSeconds: 42,
      )));
      expect(find.byKey(const Key('hud_3d_top_left_timer')), findsOneWidget);
      expect(find.text('⏱ 00:42'), findsOneWidget);

      // 6. Public race lobby waiting -> VISIBLE (inter-race countdown 01:35)
      await tester.pumpWidget(buildOverlay(const RaceSessionState(
        phase: RacePhase.lobbyWaiting,
        isPrivateSalon: false,
        gameMode: 'multi',
        botStartMode: 'countdown',
        countdownSeconds: 95,
      )));
      expect(find.byKey(const Key('hud_3d_top_left_timer')), findsOneWidget);
      expect(find.text('⏱ 01:35'), findsOneWidget);
    });

    test('manual duel_1v1 /api/rooms/join payload never leaks 24h lobbyEndsAt into startAtServerMs', () {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final timing = extractTimingFromPayload(
        {
          'status': 'waiting',
          'internalStatus': 'LOBBY',
          'gameMode': 'duel_1v1',
          'isDuel1v1': true,
          'startMode': 'manual',
          'secondsRemaining': 0,
          'lobbyEndsAt': DateTime.fromMillisecondsSinceEpoch(
            nowMs + const Duration(hours: 24).inMilliseconds,
          ).toUtc().toIso8601String(),
        },
        syncedServerNowMs: nowMs,
      );
      expect(timing.startAtServerMs, isNull);
    });

    test('pure spectator room (adminAsSpectator=true, lane=0) sets isSpectatorOnly and does not inject a phantom local kayak', () {
      final api = _FakeApiClient();
      final socket = _FakeSocketService();
      final ble = _FakeBleService();
      final storage = _FakeStorage();

      final controller = RaceController(api, socket, ble, storage, 'Manu');
      addTearDown(() {
        controller.dispose();
        socket.dispose();
        ble.dispose();
      });

      controller.setupFromPrivateRoom({
        'raceId': 'race_spectator_only',
        'userId': 'Manu',
        'lane': 0,
        'adminAsSpectator': true,
        'hostParticipates': false,
        'gameMode': 'multi',
        'targetDistance': 2000,
        'race': {
          'id': 'race_spectator_only',
          'status': 'waiting',
          'internalStatus': 'LOBBY',
          'adminAsSpectator': true,
          'hostParticipates': false,
          'participants': [
            {'lane': 1, 'userId': 'racer_1', 'name': 'Wouter', 'dist': 0},
          ],
        },
      });

      expect(controller.state.isSpectatorOnly, isTrue);
      expect(
        controller.state.racers.where((r) => r.userId == 'Manu'),
        isEmpty,
        reason: 'Pure spectator must not spawn a phantom local kayak',
      );
      expect(controller.state.racers, hasLength(1));
    });

    test('Hot Start "Voir" (watchPublicRace) enters pure spectator mode without registering a rower or leaving server room', () async {
      final api = _FakeApiClient();
      api.leaderboardResponse = [
        {'lane': 1, 'userId': 'alice', 'name': 'Alice', 'dist': 300, 'status': 'in_progress'},
        {'lane': 2, 'userId': 'other_manu', 'name': 'Manu', 'dist': 280, 'status': 'in_progress'},
      ];
      final socket = _FakeSocketService();
      final ble = _FakeBleService();
      final storage = _FakeStorage();

      final controller = RaceController(api, socket, ble, storage, 'Manu');
      addTearDown(() {
        controller.dispose();
        socket.dispose();
        ble.dispose();
      });

      await controller.watchPublicRace();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(api.joinPublicRaceCalls, 0, reason: 'watchPublicRace must never call POST /api/race/join');
      expect(controller.state.isSpectatorOnly, isTrue);
      expect(controller.state.myUserId, isEmpty);
      expect(controller.state.myAssignedLane, 0);
      expect(controller.state.racers.map((r) => r.userId).toList(), isNot(contains('player_1')));

      // Leaderboard update containing another racer with same displayName must not hijack spectator identity
      socket.leaderboardController.add(
        LeaderboardPayload(
          raceId: 'RACE_PUB_WATCH_1',
          leaderboard: [
            LiveRacerMetric(
              lane: 1,
              userId: 'alice',
              name: 'Alice',
              dist: 420,
              exactDist: 420,
              split: 120,
              watts: 210,
              spm: 26,
              status: 'in_progress',
            ),
            LiveRacerMetric(
              lane: 2,
              userId: 'other_manu',
              name: 'Manu',
              dist: 400,
              exactDist: 400,
              split: 122,
              watts: 200,
              spm: 25,
              status: 'in_progress',
            ),
          ],
          seq: 1,
          timestamp: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(controller.state.isSpectatorOnly, isTrue);
      expect(controller.state.myUserId, isEmpty);
      expect(controller.state.myAssignedLane, 0);
      expect(controller.state.racers, hasLength(2));

      // Leaving pure spectator view must NOT send a server leaveRoom request
      await controller.leavePublicRace();
      expect(api.leaveRoomCalls, 0);
    });
  });
}
