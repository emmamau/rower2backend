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
import 'package:rower_race_mobile/features/ble/models/rowing_metrics.dart';
import 'package:rower_race_mobile/features/private_rooms/models/pin_join_helper.dart';
import 'package:rower_race_mobile/features/race/models/race_session_state.dart';
import 'package:rower_race_mobile/features/race/models/regatta_preferences.dart';
import 'package:rower_race_mobile/features/race/widgets/hot_start_context_overlay.dart';
import 'package:rower_race_mobile/features/race/widgets/regatta_3d_hud_overlay.dart';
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
  Future<String?> getJwtToken() async => null;

  @override
  Future<String?> getUserId() async => 'u-member';

  @override
  Future<String?> getLanguage() async => _store['user_language'];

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
  Future<String> ensureDeviceToken({String? guestName}) async => 'dev-tok-test';
}

class _FakeApiClient extends ApiClient {
  String? lastJoinedCode;
  Response<dynamic> Function(String code)? onJoinRoom;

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
  Future<Response> joinRoom({
    required String code,
    required String userId,
    required String userName,
    String? deviceToken,
    String? pin,
    bool openOnly = false,
    bool ready = false,
  }) async {
    lastJoinedCode = code;
    if (onJoinRoom != null) {
      return onJoinRoom!(code);
    }
    return Response(
      requestOptions: RequestOptions(path: '/api/rooms/join'),
      statusCode: 200,
      data: {
        'raceId': 'room-42',
        'title': 'Sprint Test',
        'targetDistance': 1000,
        'startMode': 'manual',
        'internalStatus': 'WAITING',
      },
    );
  }
}

UserProfile _memberUser() => const UserProfile(
      id: 'u-member',
      login: 'Alice',
      name: 'Alice',
      email: 'alice@example.com',
    );

StartupContext _memberContext() => StartupContext(
      scenario: HotStartScenario.knownNoPrivateRoom,
      user: _memberUser(),
      isAuthenticatedMember: true,
      nextPublicCountdownSec: 90,
      nextPublicTargetDistance: 2000,
      nextPublicParticipantsCount: 3,
    );

StartupContext _guestContext() => const StartupContext(
      scenario: HotStartScenario.guest,
      guestPseudo: 'RowerGuest',
      isAuthenticatedMember: false,
      nextPublicCountdownSec: 90,
      nextPublicTargetDistance: 2000,
      nextPublicParticipantsCount: 3,
    );

void main() {
  testWidgets('Member sees PIN field and 2D/3D toggle without overflow in landscape',
      (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final storage = _FakeStorageService();
    final api = _FakeApiClient(storage);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          apiClientProvider.overrideWithValue(api),
          authControllerProvider.overrideWith(
            (ref) => _FakeAuthController(
              apiClient: api,
              storage: storage,
              ref: ref,
              user: _memberUser(),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                size: Size(800, 360),
                viewInsets: EdgeInsets.only(bottom: 160),
              ),
              child: HotStartContextOverlay(
                startupContext: _memberContext(),
                isJoiningPublic: false,
                onJoinPublicRace: (_) {},
                onWatchPublicRace: () {},
                onOpenPrivateRooms: () {},
                onOpenLogin: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('hotstart_pin_input')), findsOneWidget);
    expect(find.byKey(const Key('hotstart_pin_join_btn')), findsOneWidget);
    expect(find.byKey(const Key('hotstart_view_mode_toggle')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Guest does not see PIN field but still sees 2D/3D toggle',
      (tester) async {
    final storage = _FakeStorageService();
    final api = _FakeApiClient(storage);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          apiClientProvider.overrideWithValue(api),
          authControllerProvider.overrideWith(
            (ref) => _FakeAuthController(
              apiClient: api,
              storage: storage,
              ref: ref,
              user: null,
              isAuthenticatedMember: false,
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: HotStartContextOverlay(
              startupContext: _guestContext(),
              isJoiningPublic: false,
              onJoinPublicRace: (_) {},
              onOpenPrivateRooms: () {},
              onOpenLogin: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const Key('hotstart_pin_input')), findsNothing);
    expect(find.byKey(const Key('hotstart_pin_join_btn')), findsNothing);
    expect(find.byKey(const Key('hotstart_view_mode_toggle')), findsOneWidget);
  });

  testWidgets('Short PIN shows localized error; valid immediate PIN normalizes and joins',
      (tester) async {
    final storage = _FakeStorageService();
    final api = _FakeApiClient(storage);
    PinJoinResult? joinedResult;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          apiClientProvider.overrideWithValue(api),
          authControllerProvider.overrideWith(
            (ref) => _FakeAuthController(
              apiClient: api,
              storage: storage,
              ref: ref,
              user: _memberUser(),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: HotStartContextOverlay(
              startupContext: _memberContext(),
              isJoiningPublic: false,
              onJoinPublicRace: (_) {},
              onOpenPrivateRooms: () {},
              onJoinRoomByPin: (res) => joinedResult = res,
              onOpenLogin: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.enterText(find.byKey(const Key('hotstart_pin_input')), 'ab');
    await tester.tap(find.byKey(const Key('hotstart_pin_join_btn')));
    await tester.pump();

    expect(find.byKey(const Key('hotstart_pin_error')), findsOneWidget);
    expect(joinedResult, isNull);

    await tester.enterText(find.byKey(const Key('hotstart_pin_input')), 'ab 12-cd');
    await tester.tap(find.byKey(const Key('hotstart_pin_join_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(api.lastJoinedCode, 'AB12CD');
    expect(joinedResult, isNotNull);
    expect(joinedResult!.roomId, 'room-42');
  });

  testWidgets('Scheduled future PIN shows inline confirmation banner with My Rooms button',
      (tester) async {
    final storage = _FakeStorageService();
    final api = _FakeApiClient(storage);
    var openedMyRooms = false;
    api.onJoinRoom = (code) => Response(
          requestOptions: RequestOptions(path: '/api/rooms/join'),
          statusCode: 200,
          data: {
            'raceId': 'room-later',
            'title': 'Soirée Duel',
            'targetDistance': 2000,
            'startMode': 'scheduled',
            'internalStatus': 'WAITING',
            'scheduledStartTime':
                DateTime.now().toUtc().add(const Duration(hours: 2)).toIso8601String(),
          },
        );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          apiClientProvider.overrideWithValue(api),
          authControllerProvider.overrideWith(
            (ref) => _FakeAuthController(
              apiClient: api,
              storage: storage,
              ref: ref,
              user: _memberUser(),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: HotStartContextOverlay(
              startupContext: _memberContext(),
              isJoiningPublic: false,
              onJoinPublicRace: (_) {},
              onOpenPrivateRooms: () {},
              onOpenMyRooms: () => openedMyRooms = true,
              onOpenLogin: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.enterText(find.byKey(const Key('hotstart_pin_input')), 'FUTR1');
    await tester.tap(find.byKey(const Key('hotstart_pin_join_btn')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('hotstart_pin_pending_banner')), findsOneWidget);
    await tester.tap(find.byKey(const Key('hotstart_pin_view_rooms_btn')));
    await tester.pump();
    expect(openedMyRooms, isTrue);
  });

  testWidgets('2D/3D toggle synchronizes via regattaPreferencesProvider and 3D HUD shows 2D button on idle home',
      (tester) async {
    tester.view.physicalSize = const Size(900, 420);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final storage = _FakeStorageService();
    final api = _FakeApiClient(storage);
    late ProviderContainer container;
    var exited3D = false;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          apiClientProvider.overrideWithValue(api),
          authControllerProvider.overrideWith(
            (ref) => _FakeAuthController(
              apiClient: api,
              storage: storage,
              ref: ref,
              user: _memberUser(),
            ),
          ),
        ],
        child: Builder(
          builder: (context) {
            container = ProviderScope.containerOf(context, listen: false);
            return MaterialApp(
              home: Scaffold(
                body: Column(
                  children: [
                    SizedBox(
                      height: 120,
                      child: Regatta3DHudOverlay(
                        sessionState: const RaceSessionState(phase: RacePhase.idle),
                        metrics: const RowingMetrics(),
                        prefs: const RegattaPreferences(enable3DView: true),
                        myUserId: 'u-member',
                        isLeaderboardOpen: false,
                        onExit3D: () => exited3D = true,
                        onToggleCockpit: () {},
                        onCycleCamera: () {},
                        onToggleLeaderboard: () {},
                        onSelectFollow: () {},
                        onOpenSettings: () {},
                        onLeaveRace: () {},
                      ),
                    ),
                    Expanded(
                      child: HotStartContextOverlay(
                        startupContext: _memberContext(),
                        isJoiningPublic: false,
                        onJoinPublicRace: (_) {},
                        onOpenPrivateRooms: () {},
                        onOpenLogin: () {},
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();

    // 3D HUD button is visible even when phase == idle
    final hud2DButton = find.byKey(const Key('home_3d_toggle_to_2d'));
    expect(hud2DButton, findsOneWidget);
    await tester.tap(hud2DButton);
    await tester.pump();
    expect(exited3D, isTrue);

    // Hot Start modal toggle updates regattaPreferencesProvider
    final modalToggle = find.byKey(const Key('hotstart_view_mode_toggle'));
    expect(container.read(regattaPreferencesProvider).enable3DView, isTrue);
    expect(find.descendant(of: modalToggle, matching: find.text('3D')), findsOneWidget);

    await tester.tap(modalToggle);
    await tester.pump();

    expect(container.read(regattaPreferencesProvider).enable3DView, isFalse);
    expect(find.descendant(of: modalToggle, matching: find.text('2D')), findsOneWidget);

    await tester.tap(modalToggle);
    await tester.pump();

    expect(container.read(regattaPreferencesProvider).enable3DView, isTrue);
    expect(find.descendant(of: modalToggle, matching: find.text('3D')), findsOneWidget);
  });

  test('hotstart_join_public_cta is updated in all 7 languages and quick leagues key removed', () {
    expect(AppStrings.get('hotstart_join_public_cta', 'fr'), 'REJOINDRE LA COURSE PUBLIQUE');
    expect(AppStrings.get('hotstart_join_public_cta', 'en'), 'JOIN PUBLIC RACE');
    expect(AppStrings.get('hotstart_join_public_cta', 'de'), 'ÖFFENTLICHEM RENNEN BEITRETEN');
    expect(AppStrings.get('hotstart_join_public_cta', 'es'), 'UNIRSE A LA CARRERA PÚBLICA');
    expect(AppStrings.get('hotstart_join_public_cta', 'it'), 'PARTECIPA ALLA GARA PUBBLICA');
    expect(AppStrings.get('hotstart_join_public_cta', 'pt'), 'ENTRAR NA CORRIDA PÚBLICA');
    expect(AppStrings.get('hotstart_join_public_cta', 'nl'), 'DEELNEMEN AAN PUBLIEKE RACE');

    for (final lang in ['fr', 'en', 'de', 'es', 'it', 'pt', 'nl']) {
      expect(AppStrings.get('hotstart_quick_leagues', lang), 'hotstart_quick_leagues');
    }
  });

  testWidgets(
      'Landscape 800x360 shows header, 3 quick actions, public CTA and PIN field without scroll',
      (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final storage = _FakeStorageService();
    await storage.saveLanguage('fr');
    final api = _FakeApiClient(storage);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          apiClientProvider.overrideWithValue(api),
          i18nProvider.overrideWith((ref) => I18nNotifier(storage)),
          authControllerProvider.overrideWith(
            (ref) => _FakeAuthController(
              apiClient: api,
              storage: storage,
              ref: ref,
              user: _memberUser(),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(size: Size(800, 360)),
              child: HotStartContextOverlay(
                startupContext: _memberContext(),
                isJoiningPublic: false,
                onJoinPublicRace: (_) {},
                onWatchPublicRace: () {},
                onOpenPrivateRooms: () {},
                onOpenLogin: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // 1. No redundant "Ligues" tile; 3 balanced shortcuts present
    expect(find.text('Ligues'), findsNothing);
    expect(find.text('Mon compte'), findsOneWidget);
    expect(find.text('Classement'), findsOneWidget);
    expect(find.text('Historique'), findsOneWidget);

    // 2. Updated unified public race CTA
    expect(find.text('REJOINDRE LA COURSE PUBLIQUE'), findsOneWidget);
    expect(find.byKey(const Key('hotstart_join_public_btn')), findsOneWidget);

    // 3. Zero scroll required: header + PIN field + join button fully inside 800x360
    final headerFinder = find.text('Bon retour, Alice');
    final pinFinder = find.byKey(const Key('hotstart_pin_input'));
    final pinBtnFinder = find.byKey(const Key('hotstart_pin_join_btn'));

    expect(headerFinder, findsOneWidget);
    expect(pinFinder, findsOneWidget);
    expect(pinBtnFinder, findsOneWidget);

    final headerRect = tester.getRect(headerFinder);
    final pinRect = tester.getRect(pinFinder);
    final pinBtnRect = tester.getRect(pinBtnFinder);

    expect(headerRect.top, greaterThanOrEqualTo(0));
    expect(pinRect.bottom, lessThanOrEqualTo(360));
    expect(pinBtnRect.bottom, lessThanOrEqualTo(360));

    final scrollableState = tester.state<ScrollableState>(find.byType(Scrollable).first);
    expect(scrollableState.position.maxScrollExtent, 0.0);

    expect(tester.takeException(), isNull);
  });

  testWidgets('Watch button works for guest and member, and quit button uses exit_to_app_rounded',
      (tester) async {
    final storage = _FakeStorageService();
    await storage.saveLanguage('fr');
    final api = _FakeApiClient(storage);
    var watchCount = 0;
    var joinCount = 0;

    // Guest
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          apiClientProvider.overrideWithValue(api),
          i18nProvider.overrideWith((ref) => I18nNotifier(storage)),
          authControllerProvider.overrideWith(
            (ref) => _FakeAuthController(
              apiClient: api,
              storage: storage,
              ref: ref,
              user: null,
              isAuthenticatedMember: false,
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: HotStartContextOverlay(
              startupContext: _guestContext(),
              isJoiningPublic: false,
              onJoinPublicRace: (_) => joinCount++,
              onWatchPublicRace: () => watchCount++,
              onOpenPrivateRooms: () {},
              onOpenLogin: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byIcon(Icons.exit_to_app_rounded), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    expect(find.byKey(const Key('hotstart_watch_public_btn')), findsOneWidget);
    expect(find.text('Voir'), findsOneWidget);

    await tester.tap(find.byKey(const Key('hotstart_watch_public_btn')));
    await tester.pump();
    expect(watchCount, 1);
    expect(joinCount, 0);

    // Member
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(storage),
          apiClientProvider.overrideWithValue(api),
          i18nProvider.overrideWith((ref) => I18nNotifier(storage)),
          authControllerProvider.overrideWith(
            (ref) => _FakeAuthController(
              apiClient: api,
              storage: storage,
              ref: ref,
              user: _memberUser(),
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: HotStartContextOverlay(
              startupContext: _memberContext(),
              isJoiningPublic: false,
              onJoinPublicRace: (_) => joinCount++,
              onWatchPublicRace: () => watchCount++,
              onOpenPrivateRooms: () {},
              onOpenLogin: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byIcon(Icons.exit_to_app_rounded), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    // Official RowerRace logo asset (matching splash screen & web frontend) replaces emoji
    final logoFinder = find.byKey(const Key('hotstart_brand_logo'));
    expect(logoFinder, findsOneWidget);
    final logoWidget = tester.widget<Image>(logoFinder);
    expect(logoWidget.image, isA<AssetImage>());
    expect(
      (logoWidget.image as AssetImage).assetName,
      'assets/images/rowerrace-logo.png',
    );
    expect(find.text('🚣'), findsNothing);
    await tester.tap(find.byKey(const Key('hotstart_watch_public_btn')));
    await tester.pump();
    expect(watchCount, 2);
    expect(joinCount, 0);
  });

  test('spectator watch and join i18n keys exist in all 7 languages', () {
    for (final lang in ['fr', 'en', 'de', 'es', 'it', 'pt', 'nl']) {
      expect(
        AppStrings.get('hotstart_watch_public_cta', lang),
        isNot('hotstart_watch_public_cta'),
      );
      expect(
        AppStrings.get('hotstart_watch_public_tooltip', lang),
        isNot('hotstart_watch_public_tooltip'),
      );
      expect(
        AppStrings.get('race_spectator_pure_banner', lang),
        isNot('race_spectator_pure_banner'),
      );
      expect(
        AppStrings.get('race_spectator_join_cta', lang),
        isNot('race_spectator_join_cta'),
      );
    }
  });
}
