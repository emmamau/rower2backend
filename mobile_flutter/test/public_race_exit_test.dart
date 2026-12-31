import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/network/network_quality_status.dart';
import 'package:rower_race_mobile/core/network/realtime_socket_service.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/core/utils/wakelock_service.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/ble/services/ble_ftms_service.dart';
import 'package:rower_race_mobile/features/race/controllers/race_controller.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/screens/race_screen.dart';
import 'package:rower_race_mobile/features/race/services/garmin_public_race_auto_join_service.dart';
import 'package:rower_race_mobile/features/race/widgets/hot_start_context_overlay.dart';

class _FakeApiClient implements ApiClient {
  bool returnInProgress = false;
  String raceId = 'pub_exit_1';
  final List<Map<String, dynamic>> sentBoosts = [];
  final List<Map<String, dynamic>> leaveRoomCalls = [];

  @override
  Future<Response> joinPublicRace({
    required String userId,
    required String userName,
    required String deviceId,
    String? deviceToken,
    String action = 'join',
  }) async {
    return Response(
      requestOptions: RequestOptions(path: '/api/race/join'),
      statusCode: 200,
      data: {
        'success': true,
        'raceId': raceId,
        'userId': userId,
        'lane': 2,
        'secondsRemaining': returnInProgress ? 0 : 60,
        'remainingSeconds': 1800,
        'targetDistance': 2000,
        'isRaceInProgress': returnInProgress,
        'race': {
          'id': raceId,
          'status': returnInProgress ? 'in_progress' : 'waiting',
          'targetDistance': 2000,
          'participants': [
            {
              'userId': userId,
              'name': userName,
              'lane': 2,
              'status': returnInProgress ? 'in_progress' : 'waiting',
            },
            {
              'userId': 'bot_1',
              'name': 'Bot Alpha',
              'lane': 3,
              'isBot': true,
              'status': returnInProgress ? 'in_progress' : 'waiting',
            },
          ],
        },
      },
    );
  }

  @override
  Future<Response> getNextPublicRace() async {
    return Response(
      requestOptions: RequestOptions(path: '/api/race/next'),
      statusCode: 200,
      data: {
        'race': {
          'id': 'pub_next_1',
          'targetDistance': 2000,
          'participants': const [],
        },
        'secondsRemaining': 120,
        'remainingSeconds': 1800,
      },
    );
  }

  @override
  Future<Response> getWaterBrandingSettings() async {
    return Response(
      requestOptions: RequestOptions(path: '/api/race/water-branding'),
      statusCode: 200,
      data: {'success': true, 'waterBrandingEnabled': true},
    );
  }

  @override
  Future<Response> getGarminPairingStatus({
    String? userId,
    String? pairingCode,
    String? deviceToken,
  }) async {
    return Response(
      requestOptions: RequestOptions(path: '/api/garmin/pairing-status'),
      statusCode: 200,
      data: {'paired': false},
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
  Future<Response> sendBoostTelemetry(Map<String, dynamic> payload) async {
    sentBoosts.add(Map<String, dynamic>.from(payload));
    return Response(
      requestOptions: RequestOptions(path: '/boost'),
      statusCode: 200,
      data: {'success': true},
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
    leaveRoomCalls.add({
      'roomId': roomId,
      'userId': userId,
      'deviceToken': deviceToken,
      'socketId': socketId,
      'detachOnly': detachOnly,
      'forceAbandon': forceAbandon,
    });
    return Response(
      requestOptions: RequestOptions(path: '/api/rooms/leave'),
      statusCode: 200,
      data: {'success': true, 'roomClosed': false, 'remainingParticipants': 0},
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
  final publicLeftController = StreamController<Map<String, dynamic>>.broadcast();
  final playerFinishedController = StreamController<Map<String, dynamic>>.broadcast();
  final falseStartController = StreamController<Map<String, dynamic>>.broadcast();
  final garminPairedController = StreamController<Map<String, dynamic>>.broadcast();

  final List<String> leftRaces = [];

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
      publicLeftController.stream;

  @override
  Stream<Map<String, dynamic>> get playerFinishedStream => playerFinishedController.stream;

  @override
  Stream<Map<String, dynamic>> get falseStartStream => falseStartController.stream;

  @override
  Stream<Map<String, dynamic>> get garminPairedStream => garminPairedController.stream;

  @override
  Stream<Map<String, dynamic>> get platformSettingsUpdatedStream => const Stream.empty();

  @override
  String? get socketId => 'sock_exit_test';

  @override
  int getSyncedServerNowMs() => DateTime.now().millisecondsSinceEpoch;

  @override
  void seedClockOffsetFromServerNow(int? serverNowMs) {}

  @override
  Future<void> connect({String? userId}) async {}

  @override
  void joinRace(String raceId) {}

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
    publicLeftController.close();
    playerFinishedController.close();
    falseStartController.close();
    garminPairedController.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeBleService implements BleFtmsService {
  final _metricsController = StreamController<RowingMetrics>.broadcast();
  final _statusController = StreamController<BleConnectionStatus>.broadcast();

  @override
  Stream<RowingMetrics> get metricsStream => _metricsController.stream;

  @override
  Stream<BleConnectionStatus> get statusStream => _statusController.stream;

  @override
  RowingMetrics get currentMetrics => const RowingMetrics();

  @override
  BleConnectionStatus get currentStatus => BleConnectionStatus.disconnected;

  @override
  bool get isVirtualRower => false;

  @override
  bool get isPhysicalRowerConnected => false;

  @override
  bool get hasLostSignal => false;

  @override
  Future<void> disconnect() async {}

  @override
  bool isHardwareReady({bool allowTestMode = false}) => true;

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
    _statusController.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeStorage implements SecureStorageService {
  @override
  Future<String> getOrCreateDeviceId() async => 'dev_exit_1234';

  @override
  Future<String?> getDeviceToken() async => 'tok_exit';

  @override
  Future<String?> getUserId() async => 'user_exit';

  @override
  Future<String?> getDisplayPseudo() async => 'EmmaTest';

  @override
  Future<void> saveDisplayPseudo(String pseudo) async {}

  @override
  Future<void> saveDeviceToken(String token) async {}

  @override
  Future<String?> getGuestPseudo() async => 'Guest123';

  @override
  Future<void> saveGuestPseudo(String pseudo) async {}

  @override
  Future<String> getOrCreateGuestPseudo() async => 'Guest123';

  @override
  Future<String?> getJwtToken() async => null;

  @override
  Future<String?> getLanguage() async => 'fr';

  @override
  Future<void> saveLanguage(String lang) async {}

  @override
  Future<bool> getGarminWatchPaired() async => false;

  @override
  Future<String?> getGarminWatchDeviceId() async => null;

  @override
  Future<String?> getCustomApiUrl() async => null;

  @override
  Future<String?> readString(String key) async => null;

  @override
  Future<void> writeString(String key, String value) async {}

  @override
  Future<String?> readValue(String key) async => null;

  @override
  Future<void> writeValue(String key, String value) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeWakelockService extends WakelockService {
  _FakeWakelockService() : super(toggle: (_) async {}, observeLifecycle: false);

  @override
  Future<void> enterRaceScreen() async {}

  @override
  Future<void> exitRaceScreen() async {}
}

class _TestRegattaPrefsNotifier extends RegattaPreferencesNotifier {
  _TestRegattaPrefsNotifier(SecureStorageService storage, ApiClient apiClient)
      : super(storage, apiClient) {
    state = const RegattaPreferences(enable3DView: false);
  }
}

/// Pump borné : RegattaWaterView utilise un AnimationController..repeat(),
/// donc pumpAndSettle() ne termine jamais et sature les logs de test.
Future<void> _pumpUi(WidgetTester tester, {int steps = 8}) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  testWidgets(
      'quitter une course publique en attente via la croix (sans canPop ni startupContext) revient sur la modale principale et bloque le re-join auto',
      (tester) async {
    final api = _FakeApiClient();
    final socket = _FakeSocketService();
    final ble = _FakeBleService();
    final storage = _FakeStorage();

    final container = ProviderContainer(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        realtimeSocketServiceProvider.overrideWithValue(socket),
        bleFtmsServiceProvider.overrideWithValue(ble),
        secureStorageServiceProvider.overrideWithValue(storage),
        wakelockServiceProvider.overrideWithValue(_FakeWakelockService()),
        regattaPreferencesProvider.overrideWith((ref) => _TestRegattaPrefsNotifier(storage, api)),
      ],
    );
    var containerDisposed = false;
    addTearDown(() {
      if (!containerDisposed) {
        containerDisposed = true;
        container.dispose();
      }
      socket.dispose();
      ble.dispose();
    });

    // Simule l'entrée en course publique via GarminPublicRaceAutoJoinService (pile vide, pas de startupContext)
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: RaceScreen(
            mode: RaceEntryMode.publicRace,
            roomId: 'pub_exit_1',
            targetDistance: 2000,
          ),
        ),
      ),
    );
    await _pumpUi(tester);

    expect(container.read(raceControllerProvider).phase, RacePhase.lobbyWaiting);
    expect(container.read(raceControllerProvider).raceId, 'pub_exit_1');
    expect(find.byType(HotStartContextOverlay), findsNothing);

    final closeBtn = find.byIcon(Icons.close);
    expect(closeBtn, findsOneWidget);

    await tester.tap(closeBtn);
    await _pumpUi(tester);

    // L'utilisateur est revenu sur la modale principale d'attente / accueil
    expect(find.byType(HotStartContextOverlay), findsOneWidget);
    expect(container.read(raceControllerProvider).phase, RacePhase.idle);
    expect(container.read(raceControllerProvider).raceId, isEmpty);
    expect(socket.leftRaces, contains('pub_exit_1'));

    // Le serveur est immédiatement notifié via /api/rooms/leave pour libérer la place
    expect(api.leaveRoomCalls, hasLength(1));
    expect(api.leaveRoomCalls.first['roomId'], 'pub_exit_1');
    expect(api.leaveRoomCalls.first['userId'], 'user_exit');
    expect(api.leaveRoomCalls.first['forceAbandon'], isFalse);

    // La course publique quittée est marquée pour empêcher un ré-engagement automatique
    final autoJoin = container.read(garminPublicRaceAutoJoinProvider);
    expect(autoJoin.isRaceManuallyLeft('pub_exit_1'), isTrue);
    final rejoined = await autoJoin.handlePublicParticipantJoined({
      'raceId': 'pub_exit_1',
      'action': 'join',
      'userId': 'user_exit',
    });
    expect(rejoined, isFalse);

    // Démonte l'arbre avant la vérification !timersPending (timers de HotStartContextOverlay / RaceController)
    await tester.pumpWidget(const SizedBox.shrink());
    containerDisposed = true;
    container.dispose();
    await tester.pump();
  });

  testWidgets(
      'quitter une course publique en cours via la croix envoie abandon avec le bon raceId et revient sur la modale principale',
      (tester) async {
    final api = _FakeApiClient()..returnInProgress = true;
    final socket = _FakeSocketService();
    final ble = _FakeBleService();
    final storage = _FakeStorage();

    final container = ProviderContainer(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        realtimeSocketServiceProvider.overrideWithValue(socket),
        bleFtmsServiceProvider.overrideWithValue(ble),
        secureStorageServiceProvider.overrideWithValue(storage),
        wakelockServiceProvider.overrideWithValue(_FakeWakelockService()),
        regattaPreferencesProvider.overrideWith((ref) => _TestRegattaPrefsNotifier(storage, api)),
      ],
    );
    var containerDisposed = false;
    addTearDown(() {
      if (!containerDisposed) {
        containerDisposed = true;
        container.dispose();
      }
      socket.dispose();
      ble.dispose();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: RaceScreen(
            mode: RaceEntryMode.publicRace,
            roomId: 'pub_exit_1',
            targetDistance: 2000,
          ),
        ),
      ),
    );
    await _pumpUi(tester);

    expect(container.read(raceControllerProvider).phase, RacePhase.racing);

    await tester.tap(find.byIcon(Icons.close));
    await _pumpUi(tester);

    final i18n = container.read(i18nProvider.notifier);
    final abandonBtn = find.text(i18n.t('race_quit_abandon'));
    expect(abandonBtn, findsOneWidget);

    await tester.tap(abandonBtn);
    await _pumpUi(tester);

    // Retour immédiat sur la modale principale d'attente / accueil
    expect(find.byType(HotStartContextOverlay), findsOneWidget);
    expect(container.read(raceControllerProvider).phase, RacePhase.idle);

    // Le payload d'abandon envoyé à /boost conserve bien le raceId initial
    final abandonPayload = api.sentBoosts.firstWhere(
      (p) => p['status'] == 'abandoned',
      orElse: () => <String, dynamic>{},
    );
    expect(abandonPayload['raceId'], 'pub_exit_1');
    // Le serveur est également notifié via /api/rooms/leave (forceAbandon: true) pour libérer immédiatement la place
    expect(api.leaveRoomCalls, hasLength(1));
    expect(api.leaveRoomCalls.first['roomId'], 'pub_exit_1');
    expect(api.leaveRoomCalls.first['forceAbandon'], isTrue);
    expect(
      container
          .read(garminPublicRaceAutoJoinProvider)
          .isRaceManuallyLeft('pub_exit_1'),
      isTrue,
    );

    // Démonte l'arbre avant la vérification !timersPending (timers de HotStartContextOverlay / RaceController)
    await tester.pumpWidget(const SizedBox.shrink());
    containerDisposed = true;
    container.dispose();
    await tester.pump();
  });

  testWidgets(
      'réception de race:public_participant_left retire immédiatement le kayak du participant parti',
      (tester) async {
    final api = _FakeApiClient();
    final socket = _FakeSocketService();
    final ble = _FakeBleService();
    final storage = _FakeStorage();

    final container = ProviderContainer(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        realtimeSocketServiceProvider.overrideWithValue(socket),
        bleFtmsServiceProvider.overrideWithValue(ble),
        secureStorageServiceProvider.overrideWithValue(storage),
        wakelockServiceProvider.overrideWithValue(_FakeWakelockService()),
        regattaPreferencesProvider.overrideWith((ref) => _TestRegattaPrefsNotifier(storage, api)),
      ],
    );
    var containerDisposed = false;
    addTearDown(() {
      if (!containerDisposed) {
        containerDisposed = true;
        container.dispose();
      }
      socket.dispose();
      ble.dispose();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: RaceScreen(
            mode: RaceEntryMode.publicRace,
            roomId: 'pub_exit_1',
            targetDistance: 2000,
          ),
        ),
      ),
    );
    await _pumpUi(tester);

    socket.publicJoinedController.add({
      'raceId': 'pub_exit_1',
      'userId': 'other_user',
      'userName': 'OtherRower',
      'lane': 4,
    });
    await tester.pump();

    expect(
      container.read(raceControllerProvider).racers.any((r) => r.userId == 'other_user'),
      isTrue,
    );

    socket.publicLeftController.add({
      'raceId': 'pub_exit_1',
      'userId': 'other_user',
      'remainingParticipants': 2,
    });
    await tester.pump();

    expect(
      container.read(raceControllerProvider).racers.any((r) => r.userId == 'other_user'),
      isFalse,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    containerDisposed = true;
    container.dispose();
    await tester.pump();
  });
}
