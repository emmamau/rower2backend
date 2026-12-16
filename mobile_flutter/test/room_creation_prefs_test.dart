import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/network/realtime_socket_service.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/auth/controllers/auth_controller.dart';
import 'package:rower_race_mobile/features/auth/models/user_profile.dart';
import 'package:rower_race_mobile/features/ble/services/garmin_pairing_service.dart';
import 'package:rower_race_mobile/features/private_rooms/models/private_room_models.dart';
import 'package:rower_race_mobile/features/private_rooms/models/room_creation_prefs.dart';
import 'package:rower_race_mobile/features/private_rooms/widgets/create_room_tab.dart';
import 'package:rower_race_mobile/features/private_rooms/widgets/invitee_autocomplete_field.dart';

class _MemoryStorageService extends SecureStorageService {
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
  _FakeI18nNotifier(super.storage) {
    state = 'fr';
  }
}

class _FakeGarminPairingNotifier extends GarminPairingNotifier {
  _FakeGarminPairingNotifier(
    ApiClient apiClient,
    RealtimeSocketService socketService,
    SecureStorageService storage,
    Ref ref,
  ) : super(apiClient, socketService, storage, ref) {
    state = const GarminPairingState();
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
}

void main() {
  test('SecureRoomCreationPrefsRepository persists and isolates prefs per user and mode', () async {
    final storage = _MemoryStorageService();
    final repo = SecureRoomCreationPrefsRepository(storage);

    final empty = await repo.load('user_a');
    expect(empty.lastGameModeApiValue, isNull);
    expect(empty.modes, isEmpty);

    await repo.saveModePrefs(
      'user_a',
      'duel_1v1',
      const RoomCreationModePrefs(
        roomTitle: 'Mon Duel',
        targetDistance: 5000,
        sceneryName: 'paris',
        duelTargetLogin: 'adversaire_1',
        duelDurationMinutes: 90,
      ),
    );

    await repo.saveModePrefs(
      'user_a',
      'multi',
      const RoomCreationModePrefs(
        roomTitle: 'Régate Club',
        targetDistance: 2000,
        sceneryName: 'venice',
        maxParticipants: 6,
        startMode: 'manual',
        invitees: [
          SavedInviteeEntry(
            value: 'u_1',
            label: 'Rameur1',
            isResolvedUser: true,
            league: 'GOLD',
          ),
        ],
      ),
    );

    final loadedA = await repo.load('user_a');
    expect(loadedA.lastGameModeApiValue, 'multi');
    expect(loadedA.modes['duel_1v1']?.duelTargetLogin, 'adversaire_1');
    expect(loadedA.modes['duel_1v1']?.targetDistance, 5000);
    expect(loadedA.modes['duel_1v1']?.sceneryName, 'paris');
    expect(loadedA.modes['multi']?.invitees?.length, 1);
    expect(loadedA.modes['multi']?.invitees?.first.label, 'Rameur1');

    final loadedB = await repo.load('user_b');
    expect(loadedB.modes, isEmpty);
  });

  test('resolveForRestore resets past scheduled and duel dates to valid future values', () {
    final now = DateTime(2026, 12, 16, 14, 0, 0);
    final pastScheduled = now.subtract(const Duration(minutes: 45)).toUtc().toIso8601String();
    final pastDuel = now.subtract(const Duration(hours: 2)).toUtc().toIso8601String();

    final resolvedMulti = RoomCreationModePrefs(
      startMode: 'scheduled',
      scheduledDateTimeIso: pastScheduled,
      targetDistance: 2000,
    ).resolveForRestore(now: now);

    expect(resolvedMulti.startMode, 'manual');
    expect(
      DateTime.parse(resolvedMulti.scheduledDateTimeIso!).isAfter(now),
      isTrue,
    );

    final resolvedDuel = RoomCreationModePrefs(
      duelSlotStartIso: pastDuel,
    ).resolveForRestore(now: now);

    expect(
      DateTime.parse(resolvedDuel.duelSlotStartIso!).isAfter(now),
      isTrue,
    );

    final futureIso = now.add(const Duration(hours: 4)).toUtc().toIso8601String();
    final kept = RoomCreationModePrefs(
      startMode: 'scheduled',
      scheduledDateTimeIso: futureIso,
      duelSlotStartIso: futureIso,
    ).resolveForRestore(now: now);

    expect(kept.startMode, 'scheduled');
    expect(kept.scheduledDateTimeIso, futureIso);
    expect(kept.duelSlotStartIso, futureIso);
  });

  testWidgets('CreateRoomTab restores last mode, duel opponent, multi invitees, clear action, and renders cleanly in landscape', (tester) async {
    final storage = _MemoryStorageService();
    final repo = SecureRoomCreationPrefsRepository(storage);

    await repo.saveModePrefs(
      'u_test',
      'multi',
      const RoomCreationModePrefs(
        roomTitle: 'Sortie Groupe',
        targetDistance: 3000,
        sceneryName: 'paris',
        maxParticipants: 6,
        startMode: 'manual',
        invitees: [
          SavedInviteeEntry(
            value: 'u_bob',
            label: 'BobLeRameurAvecUnLongPseudo',
            isResolvedUser: true,
            league: 'GOLD',
          ),
          SavedInviteeEntry(
            value: 'alice@example.com',
            label: 'alice@example.com',
            isResolvedUser: false,
          ),
        ],
      ),
    );

    await repo.saveModePrefs(
      'u_test',
      'duel_1v1',
      const RoomCreationModePrefs(
        roomTitle: 'Revanche 1v1',
        targetDistance: 5000,
        sceneryName: 'paris',
        duelTargetLogin: 'adversaire_favori',
        duelDurationMinutes: 60,
      ),
    );

    const user = UserProfile(
      id: 'u_test',
      login: 'Tester',
      name: 'Tester',
      subscriptionTier: 'pro',
      isSubscriber: true,
    );

    const quota = RoomCreationQuotaInfo(
      tier: 'pro',
      tierName: 'Pro',
      maxDistance: 10000,
      maxParticipants: 10,
      maxBots: 5,
      canCreateDuel1v1: true,
      isWatchConnected: true,
    );

    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          roomCreationPrefsRepositoryProvider.overrideWithValue(repo),
          i18nProvider.overrideWith((ref) => _FakeI18nNotifier(storage)),
          garminPairingProvider.overrideWith(
            (ref) => _FakeGarminPairingNotifier(
              ref.read(apiClientProvider),
              ref.read(realtimeSocketServiceProvider),
              storage,
              ref,
            ),
          ),
          authControllerProvider.overrideWith(
            (ref) => _FakeAuthController(
              ref.read(apiClientProvider),
              storage,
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
              onRoomCreated: (_) {},
              onDuelCreated: (_) {},
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Last mode was duel_1v1 -> opponent and distance 5000 should be prefilled
    expect(find.text('adversaire_favori'), findsOneWidget);
    expect(find.text('5000'), findsOneWidget);

    // Switch to multi mode -> memorized invitees & clear button should appear without overflow
    final multiLabel = find.textContaining('Multi');
    expect(multiLabel, findsWidgets);
    await tester.tap(multiLabel.first);
    await tester.pumpAndSettle();

    expect(find.text('BobLeRameurAvecUnLongPseudo'), findsOneWidget);
    expect(find.text('alice@example.com'), findsOneWidget);
    expect(find.text('3000'), findsOneWidget);

    final clearBtn = find.text('Vider la liste');
    expect(clearBtn, findsOneWidget);
    await tester.ensureVisible(clearBtn);
    await tester.pumpAndSettle();
    await tester.tap(clearBtn);
    await tester.pumpAndSettle();

    expect(find.text('BobLeRameurAvecUnLongPseudo'), findsNothing);
    expect(find.text('alice@example.com'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
