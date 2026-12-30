import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_de.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_en.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_es.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_fr.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_it.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_nl.dart';
import 'package:rower_race_mobile/core/localization/locales/strings_pt.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/network/realtime_socket_service.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/auth/controllers/auth_controller.dart';
import 'package:rower_race_mobile/features/auth/models/user_profile.dart';
import 'package:rower_race_mobile/features/ble/services/garmin_pairing_service.dart';
import 'package:rower_race_mobile/features/private_rooms/models/private_room_models.dart';
import 'package:rower_race_mobile/features/private_rooms/widgets/create_room_tab.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/widgets/private_room_waiting_overlay.dart';

class _FakeStorageService extends SecureStorageService {
  final Map<String, String> _kv = {};
  String? lang = 'fr';
  @override
  Future<String?> getLanguage() async => lang;
  @override
  Future<void> saveLanguage(String value) async => lang = value;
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
  @override
  Future<String?> readValue(String key) async => _kv[key];
  @override
  Future<void> writeValue(String key, String value) async {
    _kv[key] = value;
  }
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

class _FakeAuthController extends AuthController {
  _FakeAuthController(
    ApiClient apiClient,
    SecureStorageService storage,
    Ref ref,
    UserProfile initialUser,
  ) : super(apiClient, storage, ref) {
    state = AsyncValue.data(initialUser);
  }

  @override
  Future<void> init() async {}

  @override
  Future<String> ensureDeviceToken({String? guestName}) async => '';
}

class _FakeApiClient extends ApiClient {
  Map<String, dynamic>? lastCreatePayload;

  _FakeApiClient(super.storage);

  @override
  Future<Response> createPrivateRace(Map<String, dynamic> payload) async {
    lastCreatePayload = payload;
    return Response(
      requestOptions: RequestOptions(path: '/api/v1/races/private'),
      statusCode: 201,
      data: {
        'id': 'room_no_garmin_1',
        'code': 'FTMS01',
        'pinCode': '4321',
        'title': payload['title'] ?? 'Solo 2000m',
        'targetDistance': payload['targetDistance'] ?? 2000,
        'maxParticipants': payload['maxParticipants'] ?? 1,
        'hostUserId': payload['hostUserId'] ?? 'usr_ftms',
        'isSolo': payload['isSolo'] == true,
        'gameMode': payload['gameMode'] ?? 'solo',
      },
    );
  }
}

void main() {
  testWidgets(
      'CreateRoomTab allows creating a private room without a linked Garmin watch',
      (tester) async {
    final storage = _FakeStorageService();
    final fakeApi = _FakeApiClient(storage);
    const user = UserProfile(
      id: 'usr_ftms',
      login: 'ftms_rower',
      name: 'FTMS Rower',
      subscriptionTier: 'free',
      deviceToken: null,
    );
    const quota = RoomCreationQuotaInfo(
      isWatchConnected: false,
      isUserAdmin: false,
      tier: 'free',
      maxDistance: 2000,
      maxParticipants: 2,
      maxBots: 1,
      canCreateDuel1v1: true,
      concurrent: QuotaCounter(current: 0, max: 1, remaining: 1),
      weekly: QuotaCounter(current: 0, max: 5, remaining: 5),
    );

    PrivateRoomSummary? createdRoom;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          i18nProvider.overrideWith(
            (ref) => _FakeI18nNotifier(storage, initialLang: 'fr'),
          ),
          apiClientProvider.overrideWithValue(fakeApi),
          garminPairingProvider.overrideWith(
            (ref) => _FakeGarminPairingNotifier(
              ref.watch(apiClientProvider),
              ref.watch(realtimeSocketServiceProvider),
              ref.watch(secureStorageServiceProvider),
              ref,
              const GarminPairingState(isPaired: false),
            ),
          ),
          authControllerProvider.overrideWith(
            (ref) => _FakeAuthController(
              ref.watch(apiClientProvider),
              ref.watch(secureStorageServiceProvider),
              ref,
              user,
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: CreateRoomTab(
              user: user,
              quota: quota,
              isLoadingQuota: false,
              onRefreshQuota: () {},
              onRoomCreated: (room) => createdRoom = room,
              onDuelCreated: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final submitBtn = find.text(stringsFr['room_create_submit_room']!);
    expect(submitBtn, findsOneWidget);

    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(fakeApi.lastCreatePayload, isNotNull);
    expect(fakeApi.lastCreatePayload!['hostUserId'], 'usr_ftms');
    expect(fakeApi.lastCreatePayload!.containsKey('deviceToken'), isFalse);
    expect(createdRoom, isNotNull);
    expect(createdRoom!.id, 'room_no_garmin_1');
  });

  testWidgets(
      'PrivateRoomWaitingOverlay hides Garmin PIN hint when no Garmin watch is active',
      (tester) async {
    final storage = _FakeStorageService();
    const state = RaceSessionState(
      phase: RacePhase.lobbyWaiting,
      isPrivateSalon: true,
      privateRoomPin: '4321',
      privateRoomCode: 'FTMS01',
      isOrganizer: true,
      activeTelemetrySource: 'ftms',
      isWatchConnectedInRoom: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          i18nProvider.overrideWith(
            (ref) => _FakeI18nNotifier(storage, initialLang: 'fr'),
          ),
          garminPairingProvider.overrideWith(
            (ref) => _FakeGarminPairingNotifier(
              ref.watch(apiClientProvider),
              ref.watch(realtimeSocketServiceProvider),
              ref.watch(secureStorageServiceProvider),
              ref,
              const GarminPairingState(isPaired: false),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PrivateRoomWaitingOverlay(
              sessionState: state,
              onStartRace: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(stringsFr['race_private_garmin_pin_hint']!), findsNothing);
    expect(
      find.text(
        stringsFr['race_private_garmin_auto_hint']!.replaceAll('{pin}', '4321'),
      ),
      findsNothing,
    );
  });

  testWidgets(
      'PrivateRoomWaitingOverlay shows Garmin PIN hint when Garmin telemetry mode is active',
      (tester) async {
    final storage = _FakeStorageService();
    const state = RaceSessionState(
      phase: RacePhase.lobbyWaiting,
      isPrivateSalon: true,
      privateRoomPin: '4321',
      privateRoomCode: 'GARMIN1',
      isOrganizer: true,
      activeTelemetrySource: 'garmin',
      isWatchConnectedInRoom: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          i18nProvider.overrideWith(
            (ref) => _FakeI18nNotifier(storage, initialLang: 'fr'),
          ),
          garminPairingProvider.overrideWith(
            (ref) => _FakeGarminPairingNotifier(
              ref.watch(apiClientProvider),
              ref.watch(realtimeSocketServiceProvider),
              ref.watch(secureStorageServiceProvider),
              ref,
              const GarminPairingState(isPaired: false),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PrivateRoomWaitingOverlay(
              sessionState: state,
              onStartRace: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(stringsFr['race_private_garmin_pin_hint']!), findsOneWidget);
  });

  test('Flutter i18n strings never claim Garmin watch is required for room creation',
      () {
    final allLocales = {
      'fr': stringsFr,
      'en': stringsEn,
      'de': stringsDe,
      'es': stringsEs,
      'it': stringsIt,
      'pt': stringsPt,
      'nl': stringsNl,
    };
    final forbiddenRoomClaim = RegExp(
      r'garmin.*(requis|obligat|required|requerid|erforderlich|obbligat).*(salon|room|sala|raum|stanza|créer|create|crear|erstellen|creare|criar)',
      caseSensitive: false,
    );

    for (final entry in allLocales.entries) {
      for (final kv in entry.value.entries) {
        expect(
          forbiddenRoomClaim.hasMatch(kv.value),
          isFalse,
          reason:
              'Locale ${entry.key} key ${kv.key} falsely requires Garmin watch: ${kv.value}',
        );
      }
    }
  });
}
