import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/network/realtime_socket_service.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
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
          const GarminPairingState(),
        ),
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
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
      'Shows discreet "Go to starting line" button in lobbyWaiting and calls callback',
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
      ),
    );
    await tester.pump();

    expect(find.text("Aller sur la ligne d'eau"), findsNothing);
  });

  testWidgets('Renders without overflow in landscape viewport', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const state = RaceSessionState(
      phase: RacePhase.lobbyWaiting,
      isPrivateSalon: true,
      privateRoomPin: '5678',
      isOrganizer: true,
      totalRacers: 4,
    );

    await tester.pumpWidget(
      _wrap(
        sessionState: state,
        onStartRace: () {},
        onGoToWaterLine: () {},
        size: const Size(844, 390),
        lang: 'en',
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Go to starting line'), findsOneWidget);
  });
}
