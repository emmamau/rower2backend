import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rower_race_mobile/core/localization/app_strings.dart';
import 'package:rower_race_mobile/core/localization/i18n_service.dart';
import 'package:rower_race_mobile/core/network/api_client.dart';
import 'package:rower_race_mobile/core/storage/secure_storage_service.dart';
import 'package:rower_race_mobile/features/auth/controllers/auth_controller.dart';
import 'package:rower_race_mobile/features/auth/models/user_profile.dart';
import 'package:rower_race_mobile/features/private_rooms/models/favorite_private_challenge.dart';
import 'package:rower_race_mobile/features/private_rooms/models/private_room_models.dart';
import 'package:rower_race_mobile/features/private_rooms/models/room_creation_prefs.dart';
import 'package:rower_race_mobile/features/private_rooms/widgets/create_room_tab.dart';
import 'package:rower_race_mobile/features/race/widgets/hot_start_context_overlay.dart';
import 'package:rower_race_mobile/features/splash/controllers/startup_bootstrap_service.dart';

class _FakeStorageService extends SecureStorageService {
  final Map<String, String> _store = {};

  @override
  Future<String?> readString(String key) async => _store[key];

  @override
  Future<void> writeString(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<String?> readValue(String key) async => _store[key];

  @override
  Future<void> writeValue(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<String?> getJwtToken() async => null;

  @override
  Future<String?> getUserId() async => 'u-member';

  @override
  Future<String?> getLanguage() async => _store['user_language'] ?? 'fr';

  @override
  Future<void> saveLanguage(String lang) async {
    _store['user_language'] = lang;
  }

  @override
  Future<String> getOrCreateGuestPseudo() async => 'Guest_1234';
}

class _FakeAuthController extends AuthController {
  final UserProfile? _initialUser;
  final bool _authenticatedMember;

  _FakeAuthController({
    required ApiClient apiClient,
    required SecureStorageService storage,
    required Ref ref,
    UserProfile? user,
    bool isAuthenticatedMember = true,
  })  : _initialUser = user,
        _authenticatedMember = isAuthenticatedMember,
        super(apiClient, storage, ref) {
    state = AsyncValue.data(user);
  }

  @override
  Future<void> init() async {}

  @override
  bool get isAuthenticatedMember => _authenticatedMember && _initialUser != null;

  @override
  Future<String> ensureDeviceToken({String? guestName}) async => 'dev-tok-fav';
}

class _FakeApiClient extends ApiClient {
  Map<String, dynamic>? lastPrivateRacePayload;
  Map<String, dynamic>? lastDuelPayload;

  _FakeApiClient(SecureStorageService storage) : super(storage);

  @override
  Future<Response> getNextPublicRace() async {
    return Response(
      requestOptions: RequestOptions(path: '/api/public-race/next'),
      statusCode: 200,
      data: {'secondsRemaining': 120, 'targetDistance': 2000},
    );
  }

  @override
  Future<Response> createPrivateRace(Map<String, dynamic> payload) async {
    lastPrivateRacePayload = Map<String, dynamic>.from(payload);
    return Response(
      requestOptions: RequestOptions(path: '/api/v1/races/private'),
      statusCode: 201,
      data: {
        'id': 'PRIV_fav_1',
        'raceId': 'PRIV_fav_1',
        'code': 'abc-def-ghi',
        'pinCode': '7K9P2',
        'lane': 1,
        'title': payload['title'],
        'targetDistance': payload['targetDistance'],
        'maxParticipants': payload['maxParticipants'],
        'startMode': payload['startMode'],
        'gameMode': payload['gameMode'],
        'hostUserId': payload['hostUserId'],
        'adminAsSpectator': false,
        'hostParticipates': true,
      },
    );
  }

  @override
  Future<Response> createDuelChallenge(Map<String, dynamic> payload) async {
    lastDuelPayload = Map<String, dynamic>.from(payload);
    return Response(
      requestOptions: RequestOptions(path: '/api/duels/challenge'),
      statusCode: 201,
      data: {'success': true, 'message': 'Défi Duel 1v1 envoyé !'},
    );
  }
}

UserProfile _memberUser() => const UserProfile(
      id: 'u-member',
      login: 'Manu',
      name: 'Manu',
      isSubscriber: true,
      subscriptionTier: 'club_elite',
      isAdmin: true,
    );

void main() {
  group('FavoritePrivateChallenge model & persistence', () {
    test('requiresDateSelection is true only for duel_1v1 and scheduled multi', () {
      const basePrefs = RoomCreationModePrefs(targetDistance: 2000);
      final solo = FavoritePrivateChallenge(
        gameModeApiValue: 'solo',
        prefs: basePrefs,
        savedAtIso: '2026-12-30T08:00:00Z',
      );
      final botDuel = FavoritePrivateChallenge(
        gameModeApiValue: 'bot_duel',
        prefs: basePrefs,
        savedAtIso: '2026-12-30T08:00:00Z',
      );
      final manualMulti = FavoritePrivateChallenge(
        gameModeApiValue: 'multi',
        prefs: const RoomCreationModePrefs(targetDistance: 2000, startMode: 'manual'),
        savedAtIso: '2026-12-30T08:00:00Z',
      );
      final scheduledMulti = FavoritePrivateChallenge(
        gameModeApiValue: 'multi',
        prefs: const RoomCreationModePrefs(targetDistance: 2000, startMode: 'scheduled'),
        savedTimeHour: 19,
        savedTimeMinute: 30,
        savedAtIso: '2026-12-30T08:00:00Z',
      );
      final duel = FavoritePrivateChallenge(
        gameModeApiValue: 'duel_1v1',
        prefs: const RoomCreationModePrefs(
          targetDistance: 2000,
          duelTargetLogin: 'Alice',
          duelDurationMinutes: 60,
        ),
        savedTimeHour: 20,
        savedTimeMinute: 15,
        savedAtIso: '2026-12-30T08:00:00Z',
      );

      expect(solo.requiresDateSelection, isFalse);
      expect(botDuel.requiresDateSelection, isFalse);
      expect(manualMulti.requiresDateSelection, isFalse);
      expect(scheduledMulti.requiresDateSelection, isTrue);
      expect(duel.requiresDateSelection, isTrue);
    });

    test('combineDateWithSavedTime preserves exact saved HH:mm on new date', () {
      final fav = FavoritePrivateChallenge(
        gameModeApiValue: 'multi',
        prefs: const RoomCreationModePrefs(targetDistance: 2000, startMode: 'scheduled'),
        savedTimeHour: 19,
        savedTimeMinute: 45,
        savedAtIso: '2026-12-30T08:00:00Z',
      );

      final combined = fav.combineDateWithSavedTime(DateTime(2027, 1, 5));
      expect(combined.year, 2027);
      expect(combined.month, 1);
      expect(combined.day, 5);
      expect(combined.hour, 19);
      expect(combined.minute, 45);
      expect(fav.formattedSavedTime, '19:45');
    });

    test('roundtrip serialization & repository replace previous favorite', () async {
      final storage = _FakeStorageService();
      final repo = SecureFavoritePrivateChallengeRepository(storage);

      final fav1 = FavoritePrivateChallenge(
        gameModeApiValue: 'bot_duel',
        prefs: const RoomCreationModePrefs(
          roomTitle: 'Mon Bot 2000m',
          targetDistance: 2000,
          sceneryName: 'venice',
          botMaxPace: 130,
          coachModeEnabled: true,
          coachModeType: 'ghost',
        ),
        savedAtIso: '2026-12-30T08:00:00Z',
      );
      await repo.save('u-member', fav1);
      final loaded1 = await repo.load('u-member');
      expect(loaded1, isNotNull);
      expect(loaded1!.gameMode, PrivateGameMode.botDuel);
      expect(loaded1.prefs.roomTitle, 'Mon Bot 2000m');
      expect(loaded1.prefs.sceneryName, 'venice');
      expect(loaded1.prefs.botMaxPace, 130);
      expect(loaded1.prefs.coachModeEnabled, isTrue);

      final fav2 = FavoritePrivateChallenge(
        gameModeApiValue: 'multi',
        prefs: const RoomCreationModePrefs(
          roomTitle: 'Régate Club',
          targetDistance: 5000,
          maxParticipants: 12,
          startMode: 'scheduled',
          multiBotCount: 2,
          requireApproval: true,
        ),
        savedTimeHour: 18,
        savedTimeMinute: 30,
        savedAtIso: '2026-12-30T08:05:00Z',
      );
      await repo.save('u-member', fav2);
      final loaded2 = await repo.load('u-member');
      expect(loaded2, isNotNull);
      expect(loaded2!.gameMode, PrivateGameMode.multi);
      expect(loaded2.prefs.targetDistance, 5000);
      expect(loaded2.prefs.maxParticipants, 12);
      expect(loaded2.savedTimeHour, 18);
      expect(loaded2.savedTimeMinute, 30);
    });

    test('buildCreatePrivateRacePayload preserves all options and mobile host participation', () {
      final fav = FavoritePrivateChallenge(
        gameModeApiValue: 'multi',
        prefs: const RoomCreationModePrefs(
          roomTitle: 'Régate Venise',
          targetDistance: 2000,
          sceneryName: 'venice',
          maxParticipants: 10,
          startMode: 'manual',
          multiBotCount: 2,
          botMinPace: 160,
          botMaxPace: 125,
          requireApproval: true,
          invitees: [
            SavedInviteeEntry(value: 'Alice', label: 'Alice', isResolvedUser: true),
          ],
        ),
        savedAtIso: '2026-12-30T08:00:00Z',
      );

      final payload = fav.buildCreatePrivateRacePayload(
        user: _memberUser(),
        deviceToken: 'tok-1',
        defaultTitle: 'Régate 2000m',
      );
      expect(payload['title'], 'Régate Venise');
      expect(payload['targetDistance'], 2000);
      expect(payload['maxParticipants'], 10);
      expect(payload['botCount'], 2);
      expect(payload['botMinPace'], 160);
      expect(payload['botMaxPace'], 125);
      expect(payload['requireApproval'], isTrue);
      expect(payload['invitees'], ['Alice']);
      expect(payload['scenery'], 'venice');
      expect(payload['adminAsSpectator'], isFalse);
      expect(payload['hostParticipates'], isTrue);
    });
  });

  group('HotStartContextOverlay favorite star integration', () {
    Widget buildOverlay({
      required _FakeStorageService storage,
      required _FakeApiClient api,
      FavoritePrivateChallenge? initialFavorite,
      void Function(PrivateRoomSummary room, Map<String, dynamic> rawPayload)?
          onFavoriteRoomCreated,
      ValueChanged<String>? onFavoriteDuelCreated,
    }) {
      final member = _memberUser();
      final repo = SecureFavoritePrivateChallengeRepository(storage);
      return ProviderScope(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          apiClientProvider.overrideWithValue(api),
          favoritePrivateChallengeRepositoryProvider.overrideWithValue(repo),
          authControllerProvider.overrideWith((ref) {
            return _FakeAuthController(
              apiClient: api,
              storage: storage,
              ref: ref,
              user: member,
              isAuthenticatedMember: true,
            );
          }),
          if (initialFavorite != null)
            favoritePrivateChallengeProvider.overrideWith((ref) {
              return FavoritePrivateChallengeNotifier(
                repo,
                member.id,
                initialState: initialFavorite,
              );
            }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: HotStartContextOverlay(
              startupContext: StartupContext(
                scenario: HotStartScenario.knownNoPrivateRoom,
                user: member,
                isAuthenticatedMember: true,
                nextPublicTargetDistance: 2000,
                nextPublicCountdownSec: 120,
              ),
              isJoiningPublic: false,
              onJoinPublicRace: (_) {},
              onOpenPrivateRooms: () {},
              onOpenLogin: () {},
              onFavoriteRoomCreated: onFavoriteRoomCreated,
              onFavoriteDuelCreated: onFavoriteDuelCreated,
            ),
          ),
        ),
      );
    }

    testWidgets('star icon is hidden when no favorite exists', (tester) async {
      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);

      await tester.pumpWidget(buildOverlay(storage: storage, api: api));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byKey(const Key('hotstart_favorite_btn')), findsNothing);
    });

    testWidgets('star icon is visible when a favorite exists and relaunches manual room directly',
        (tester) async {
      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);
      PrivateRoomSummary? createdRoom;

      final fav = FavoritePrivateChallenge(
        gameModeApiValue: 'solo',
        prefs: const RoomCreationModePrefs(
          roomTitle: 'Mon Solo 2000m',
          targetDistance: 2000,
          sceneryName: 'paris',
          soloStartMode: 'first_stroke',
        ),
        savedAtIso: '2026-12-30T08:00:00Z',
      );

      await tester.pumpWidget(buildOverlay(
        storage: storage,
        api: api,
        initialFavorite: fav,
        onFavoriteRoomCreated: (room, _) => createdRoom = room,
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final starFinder = find.byKey(const Key('hotstart_favorite_btn'));
      expect(starFinder, findsOneWidget);

      await tester.tap(starFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(api.lastPrivateRacePayload, isNotNull);
      expect(api.lastPrivateRacePayload!['title'], 'Mon Solo 2000m');
      expect(api.lastPrivateRacePayload!['targetDistance'], 2000);
      expect(api.lastPrivateRacePayload!['scenery'], 'paris');
      expect(api.lastPrivateRacePayload!['isSolo'], isTrue);
      expect(createdRoom, isNotNull);
      expect(createdRoom!.id, 'PRIV_fav_1');
    });

    testWidgets('tapping star for scheduled duel favorite prompts for date with saved HH:mm prefilled',
        (tester) async {
      final storage = _FakeStorageService();
      final api = _FakeApiClient(storage);
      String? duelMsg;

      final fav = FavoritePrivateChallenge(
        gameModeApiValue: 'duel_1v1',
        prefs: const RoomCreationModePrefs(
          roomTitle: 'Duel du soir',
          targetDistance: 2000,
          duelTargetLogin: 'Alice',
          duelDurationMinutes: 60,
          selectedTimezone: 'Europe/Paris',
        ),
        savedTimeHour: 21,
        savedTimeMinute: 30,
        savedAtIso: '2026-12-30T08:00:00Z',
      );

      await tester.pumpWidget(buildOverlay(
        storage: storage,
        api: api,
        initialFavorite: fav,
        onFavoriteDuelCreated: (msg) => duelMsg = msg,
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.byKey(const Key('hotstart_favorite_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Dialog must appear with preserved time 21:30 pre-filled
      expect(find.byKey(const Key('favorite_date_picker_date_btn')), findsOneWidget);
      expect(find.byKey(const Key('favorite_date_picker_time_btn')), findsOneWidget);
      expect(find.text('21:30'), findsOneWidget);
      expect(api.lastDuelPayload, isNull);

      // Confirm launch -> calls createDuelChallenge with preserved 21:30
      await tester.tap(find.byKey(const Key('favorite_date_picker_confirm_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(api.lastDuelPayload, isNotNull);
      expect(api.lastDuelPayload!['challengedLogin'], 'Alice');
      expect(api.lastDuelPayload!['targetDistance'], 2000);
      expect(duelMsg, isNotNull);
    });

    testWidgets('CreateRoomTab renders Favori button next to submit and saves favorite',
        (tester) async {
      final storage = _FakeStorageService();
      await storage.saveLanguage('fr');
      final api = _FakeApiClient(storage);
      final member = _memberUser();
      final favRepo = SecureFavoritePrivateChallengeRepository(storage);
      final prefsRepo = SecureRoomCreationPrefsRepository(storage);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(storage),
            apiClientProvider.overrideWithValue(api),
            i18nProvider.overrideWith((ref) => I18nNotifier(storage)),
            roomCreationPrefsRepositoryProvider.overrideWithValue(prefsRepo),
            favoritePrivateChallengeRepositoryProvider.overrideWithValue(favRepo),
            authControllerProvider.overrideWith((ref) {
              return _FakeAuthController(
                apiClient: api,
                storage: storage,
                ref: ref,
                user: member,
                isAuthenticatedMember: true,
              );
            }),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: CreateRoomTab(
                user: member,
                quota: const RoomCreationQuotaInfo(isUserAdmin: true, tier: 'admin'),
                isLoadingQuota: false,
                onRefreshQuota: () {},
                onRoomCreated: (_) {},
                onDuelCreated: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final favBtn = find.byKey(const Key('create_room_favorite_btn'));
      expect(favBtn, findsOneWidget);

      await tester.tap(favBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final saved = await favRepo.load(member.id);
      expect(saved, isNotNull);
      expect(saved!.gameMode, PrivateGameMode.solo);
      expect(saved.prefs.targetDistance, 2000);
    });

    test('favorite i18n keys exist in all 6 languages', () {
      const keys = [
        'room_favorite_btn_label',
        'room_favorite_btn_tooltip',
        'room_favorite_saved_toast',
        'room_favorite_created_toast',
        'room_favorite_pick_date_title',
        'room_favorite_pick_date_desc',
        'room_favorite_date_past_error',
        'room_favorite_launch_confirm',
        'room_favorite_mode_duel1v1',
        'hotstart_favorite_tooltip',
      ];
      for (final lang in ['fr', 'en', 'de', 'es', 'it', 'pt', 'nl']) {
        for (final key in keys) {
          expect(AppStrings.get(key, lang), isNot(key), reason: '$lang missing $key');
        }
      }
    });
  });
}
