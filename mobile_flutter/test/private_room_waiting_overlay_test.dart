import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/network/realtime_socket_service.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/ble/services/ble_ftms_service.dart';
import 'package:rower_race_mobile/features/ble/services/garmin_pairing_service.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/widgets/private_room_waiting_overlay.dart';

class _FakeStorageService extends SecureStorageService {
  final String language;

  _FakeStorageService({this.language = 'fr'});

  @override
  Future<String?> getLanguage() async => language;
  @override
  Future<void> saveLanguage(String value) async {}
  @override
  Future<String?> getUserId() async => null;
  @override
  Future<String?> getDisplayPseudo() async => null;
  @override
  Future<String?> getJwtToken() async => null;
  @override
  Future<String?> getDeviceToken() async => null;
  @override
  Future<void> saveDeviceToken(String token) async {}
  @override
  Future<String> getOrCreateDeviceId() async => 'test-device-id';
  @override
  Future<bool> getGarminWatchPaired() async => false;
  @override
  Future<String?> getGarminWatchDeviceId() async => null;
}

class _FakeI18nNotifier extends I18nNotifier {
  _FakeI18nNotifier(super.storage, {String initialLang = 'fr'}) {
    state = initialLang;
  }
}

class _FakeGarminPairingNotifier extends GarminPairingNotifier {
  _FakeGarminPairingNotifier(
    ApiClient apiClient,
    RealtimeSocketService socketService,
    SecureStorageService storage,
    Ref ref,
    GarminPairingState initial,
  ) : super(apiClient, socketService, storage, ref) {
    state = initial;
  }

  @override
  Future<void> initFromStorageAndServer() async {}
}

Widget _wrap({
  required RaceSessionState sessionState,
  required VoidCallback onStartRace,
  VoidCallback? onGoToWaterLine,
  VoidCallback? onConnectHardware,
  Future<GarminPinPushResult> Function()? onForcePushPin,
  GarminPairingState garminState = const GarminPairingState(),
  BleConnectionStatus bleStatus = BleConnectionStatus.disconnected,
  Size size = const Size(390, 844),
  String lang = 'fr',
}) {
  final storage = _FakeStorageService(language: lang);
  return ProviderScope(
    overrides: [
      secureStorageServiceProvider.overrideWithValue(storage),
      i18nProvider.overrideWith(
        (ref) => _FakeI18nNotifier(storage, initialLang: lang),
      ),
      garminPairingProvider.overrideWith(
        (ref) => _FakeGarminPairingNotifier(
          ref.watch(apiClientProvider),
          ref.watch(realtimeSocketServiceProvider),
          ref.watch(secureStorageServiceProvider),
          ref,
          garminState,
        ),
      ),
      bleConnectionStatusProvider.overrideWith(
        (ref) => Stream.value(bleStatus),
      ),
    ],
    child: MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Scaffold(
          backgroundColor: Colors.black,
          body: PrivateRoomWaitingOverlay(
            sessionState: sessionState,
            onStartRace: onStartRace,
            onGoToWaterLine: onGoToWaterLine,
            onConnectHardware: onConnectHardware,
            onForcePushPin: onForcePushPin,
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
      'Shows hardware prerequisite when neither Garmin watch nor BLE rower is connected',
      (tester) async {
    bool connectHardwareCalled = false;
    bool waterLineCalled = false;

    const state = RaceSessionState(
      phase: RacePhase.lobbyWaiting,
      isPrivateSalon: true,
      privateRoomPin: '1234',
      isOrganizer: false,
      totalRacers: 3,
    );

    await tester.pumpWidget(
      _wrap(
        sessionState: state,
        onStartRace: () {},
        onGoToWaterLine: () => waterLineCalled = true,
        onConnectHardware: () => connectHardwareCalled = true,
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('overlay_connect_hardware_btn')), findsOneWidget);
    expect(find.text("Aller sur la ligne d'eau"), findsNothing);

    await tester.tap(find.byKey(const Key('overlay_connect_hardware_btn')));
    await tester.pump();

    expect(connectHardwareCalled, isTrue);
    expect(waterLineCalled, isFalse);
  });

  testWidgets(
      'Shows "Go to starting line" button when Garmin watch is paired and calls callback',
      (tester) async {
    bool startCalled = false;
    bool waterLineCalled = false;

    const state = RaceSessionState(
      phase: RacePhase.lobbyWaiting,
      isPrivateSalon: true,
      privateRoomPin: '1234',
      isOrganizer: false,
      totalRacers: 3,
    );

    await tester.pumpWidget(
      _wrap(
        sessionState: state,
        onStartRace: () => startCalled = true,
        onGoToWaterLine: () => waterLineCalled = true,
        garminState: const GarminPairingState(isPaired: true),
      ),
    );
    await tester.pump();

    final btnFinder = find.text("Aller sur la ligne d'eau");
    expect(btnFinder, findsOneWidget);

    await tester.tap(btnFinder);
    await tester.pump();

    expect(waterLineCalled, isTrue);
    expect(startCalled, isFalse);
  });

  testWidgets('Hides "Go to starting line" button during 15s..4s pre-countdown',
      (tester) async {
    const state = RaceSessionState(
      phase: RacePhase.countdown15s,
      countdownSeconds: 10,
      isPrivateSalon: true,
      privateRoomPin: '1234',
      isOrganizer: true,
    );

    await tester.pumpWidget(
      _wrap(
        sessionState: state,
        onStartRace: () {},
        onGoToWaterLine: () {},
        garminState: const GarminPairingState(isPaired: true),
      ),
    );
    await tester.pump();

    expect(find.text("Aller sur la ligne d'eau"), findsNothing);
  });

  testWidgets(
      'Collapses PIN card when watch is connected in room and fits 800x360 landscape without scroll',
      (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = RaceSessionState(
      phase: RacePhase.lobbyWaiting,
      isPrivateSalon: true,
      privateRoomPin: '5678',
      isWatchConnectedInRoom: true,
      isOrganizer: true,
      totalRacers: 4,
      scheduledStartTime:
          DateTime.now().add(const Duration(minutes: 10)).toIso8601String(),
    );

    await tester.pumpWidget(
      _wrap(
        sessionState: state,
        onStartRace: () {},
        onGoToWaterLine: () {},
        garminState: const GarminPairingState(isPaired: true),
        size: const Size(800, 360),
        lang: 'en',
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('overlay_pin_collapsed_pill')), findsOneWidget);
    expect(find.byKey(const Key('overlay_pin_expanded_card')), findsNothing);

    final startBtn = find.text('Start race now');
    final waterLineBtn = find.text('Go to starting line');
    expect(startBtn, findsOneWidget);
    expect(waterLineBtn, findsOneWidget);

    // Vérifie que les boutons principaux sont entièrement visibles dans le viewport 800x360 sans scroll
    expect(tester.getBottomRight(startBtn).dy, lessThanOrEqualTo(360.0));
    expect(tester.getBottomRight(waterLineBtn).dy, lessThanOrEqualTo(360.0));
  });

  testWidgets(
      'Tapping Garmin watch icon in overlay header forces PIN resend and shows feedback',
      (tester) async {
    int pushCalls = 0;

    const state = RaceSessionState(
      phase: RacePhase.lobbyWaiting,
      isPrivateSalon: true,
      privateRoomPin: '9912',
      isOrganizer: false,
      totalRacers: 2,
    );

    await tester.pumpWidget(
      _wrap(
        sessionState: state,
        onStartRace: () {},
        onGoToWaterLine: () {},
        garminState: const GarminPairingState(isPaired: true),
        onForcePushPin: () async {
          pushCalls++;
          return const GarminPinPushResult(success: true, pin: '9912');
        },
      ),
    );
    await tester.pump();

    final watchIconBtn = find.byKey(const Key('overlay_garmin_resend_pin_btn'));
    expect(watchIconBtn, findsOneWidget);

    await tester.tap(watchIconBtn);
    await tester.pumpAndSettle();

    expect(pushCalls, 1);
    expect(find.text('Code PIN renvoyé vers la montre Garmin'), findsOneWidget);
  });
}
